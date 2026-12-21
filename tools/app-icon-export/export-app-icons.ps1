#requires -Version 5.1
<#
.SYNOPSIS
  通过 adb 获取已连接手机上的已安装应用图标，导出为 PNG 并附带应用清单索引。

.DESCRIPTION
  流程：自动连接设备 → 构建并临时安装辅助 APK → 在手机端用 PackageManager 读取
  应用名/图标/版本 → 渲染为指定尺寸 PNG → adb pull 到电脑 → 校验 → 默认卸载辅助 APK。
  无需 Root；不访问网络；不读取应用数据。

.PARAMETER OutputDir
  导出目录（最终目录，必须不存在或为空）。缺省为 <脚本目录>\output\app-icons-<时间戳>。
  目录内：icons\<包名>.png、apps.csv、apps.json、status.json。

.PARAMETER Serial
  指定设备序列号（adb devices 中的第一列）。仅连接一台设备时可不传。

.PARAMETER Shape
  图标形状：squircle（默认，圆角方形）、circle（圆形）、square（不裁切原始图层）。

.PARAMETER Size
  输出 PNG 边长（像素），32–1024，默认 256。

.PARAMETER All
  同时导出系统应用；默认只导出用户安装的第三方应用（FLAG_SYSTEM == 0）。

.PARAMETER KeepHelper
  导出完成后保留手机上的辅助 APK（包名 com.ciphershield.iconbridge），方便下次复用。

.PARAMETER Zip
  导出完成后额外打包为 <OutputDir>.zip。

.PARAMETER SdkRoot
  手动指定 Android SDK 根目录。

.EXAMPLE
  .\export-app-icons.ps1

.EXAMPLE
  .\export-app-icons.ps1 -All -Size 512 -Shape circle -KeepHelper -Zip

.NOTES
  隐私警告：导出清单（apps.json / apps.csv / icons\）包含你设备上安装的应用名、
  包名与图标，属于个人隐私数据，仅限本机生成自己的伪装形象使用；
  禁止提交进仓库、公开发布或分发给他人。
#>
param(
    [string]$OutputDir,
    [string]$Serial,
    [ValidateSet('squircle', 'circle', 'square')]
    [string]$Shape = 'squircle',
    [ValidateRange(32, 1024)]
    [int]$Size = 256,
    [switch]$All,
    [switch]$KeepHelper,
    [switch]$Zip,
    [string]$SdkRoot
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$utf8 = New-Object System.Text.UTF8Encoding($false)
[Console]::OutputEncoding = $utf8
$OutputEncoding = $utf8

$helperPkg = 'com.ciphershield.iconbridge'

function Resolve-Sdk {
    param([string]$Explicit)
    $candidates = @($Explicit, $env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, (Join-Path $env:LOCALAPPDATA 'Android\Sdk'))
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'platform-tools\adb.exe')) -and
            (Test-Path -LiteralPath (Join-Path $candidate 'build-tools'))) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }
    throw '未找到 Android SDK（需要 platform-tools 与 build-tools）。请设置 ANDROID_HOME，或通过 -SdkRoot 指定。'
}

# 原生命令的 stderr 在 Stop 模式下会被当成终止错误，这里统一按退出码判断成败。
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & $Exe @Arguments 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    return [pscustomobject]@{ Code = $code; Lines = @($out | ForEach-Object { "$_" }) }
}

function Invoke-Adb {
    param([string[]]$AdbArgs, [string]$TargetSerial)
    if (-not $TargetSerial) { $TargetSerial = $script:deviceSerial }
    $r = Invoke-Native -Exe $adb -Arguments (@('-s', $TargetSerial) + @($AdbArgs))
    return [pscustomobject]@{ Code = $r.Code; Lines = $r.Lines }
}

$sdk = Resolve-Sdk -Explicit $SdkRoot
$adb = Join-Path $sdk 'platform-tools\adb.exe'
$null = Invoke-Native -Exe $adb -Arguments @('start-server')

# ---------- 1. 选择设备 ----------
$deviceList = @()
$devOut = Invoke-Native -Exe $adb -Arguments @('devices')
foreach ($line in $devOut.Lines) {
    if ("$line" -match '^(\S+)\s+(device|offline|unauthorized|authorizing|no permissions|recovery|sideload)\b') {
        $deviceList += [pscustomobject]@{ Serial = $Matches[1]; State = $Matches[2] }
    }
}
if ($Serial) {
    $picked = $deviceList | Where-Object { $_.Serial -eq $Serial } | Select-Object -First 1
    if (-not $picked) { throw "未找到设备 '$Serial'。当前连接：$(($deviceList | ForEach-Object { "$($_.Serial) [$($_.State)]" }) -join ', ')" }
    if ($picked.State -ne 'device') { throw "设备 '$Serial' 当前状态为 $($picked.State)，不是 device。请在手机上确认 USB 调试授权。" }
    $deviceSerial = $picked.Serial
} else {
    $online = @($deviceList | Where-Object { $_.State -eq 'device' })
    if ($online.Count -eq 0) {
        $hint = if ($deviceList.Count -gt 0) { "当前设备状态：$(($deviceList | ForEach-Object { "$($_.Serial) [$($_.State)]" }) -join ', ')。请在手机上允许 USB 调试后重试。" } else { '请先用 USB 或 adb connect 连接手机并开启 USB 调试。' }
        throw "没有处于 device 状态的设备。$hint"
    }
    if ($online.Count -eq 1) {
        $deviceSerial = $online[0].Serial
    } else {
        # 同一台手机可能同时以 IP:port 与 mDNS 名称注册两条 adb 连接，按硬件序列号去重。
        $hwIds = @()
        foreach ($d in $online) {
            $hwRes = Invoke-Adb -AdbArgs @('shell', 'getprop', 'ro.serialno') -TargetSerial $d.Serial
            $hw = ($hwRes.Lines -join '').Trim()
            if (-not $hw) {
                $hwRes = Invoke-Adb -AdbArgs @('shell', 'getprop', 'ro.boot.serialno') -TargetSerial $d.Serial
                $hw = ($hwRes.Lines -join '').Trim()
            }
            $hwIds += [pscustomobject]@{ Serial = $d.Serial; Hardware = $hw }
        }
        $uniqueHw = @($hwIds | Where-Object { $_.Hardware } | ForEach-Object { $_.Hardware } | Select-Object -Unique)
        if ($hwIds.Count -eq $online.Count -and $uniqueHw.Count -eq 1 -and @($hwIds | Where-Object { -not $_.Hardware }).Count -eq 0) {
            $deviceSerial = $online[0].Serial
            Write-Host "检测到 $($online.Count) 条连接指向同一台手机，使用 $deviceSerial"
        } else {
            $names = ($online | ForEach-Object { $_.Serial }) -join ', '
            throw "检测到多台设备：$names。请用 -Serial 指定其中一台。"
        }
    }
}
$modelRes = Invoke-Adb -AdbArgs @('shell', 'getprop', 'ro.product.model')
$modelName = ($modelRes.Lines -join ' ').Trim()
Write-Host "使用设备：$deviceSerial（$modelName）"

# ---------- 2. 输出目录 ----------
if (-not $OutputDir) {
    $OutputDir = Join-Path $PSScriptRoot ('output\app-icons-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
} else {
    $OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)
}
if ((Test-Path -LiteralPath $OutputDir) -and @(Get-ChildItem -LiteralPath $OutputDir -Force | Select-Object -First 1).Count -gt 0) {
    throw "输出目录已存在且非空：$OutputDir。为避免覆盖已有导出，请指定一个新目录或空目录。"
}

# ---------- 3. 构建并安装辅助 APK ----------
$buildScript = Join-Path $PSScriptRoot 'build-helper.ps1'
$buildResult = @(& $buildScript -SdkRoot $sdk)
$helperApk = [string]$buildResult[-1]
if (-not $helperApk -or -not (Test-Path -LiteralPath $helperApk)) {
    throw "构建辅助 APK 失败：`n$($buildResult -join [Environment]::NewLine)"
}

$helperInstalled = $false
try {
    Write-Host '正在安装辅助 APK（仅用于读取图标，不影响其它应用）…'
    $res = Invoke-Adb @('install', '-r', '-t', $helperApk)
    $installText = $res.Lines -join "`n"
    if ($res.Code -ne 0 -or $installText -notmatch 'Success') {
        if ($installText -match 'INSTALL_FAILED_UPDATE_INCOMPATIBLE|UPDATE_INCOMPATIBLE|signatures do not match') {
            Write-Host '检测到签名不同的旧版辅助工具，先卸载旧版再安装…'
            $null = Invoke-Adb @('uninstall', $helperPkg)
            $res = Invoke-Adb @('install', '-r', '-t', $helperApk)
            $installText = $res.Lines -join "`n"
        }
        if ($res.Code -ne 0 -or $installText -notmatch 'Success') {
            throw "安装辅助 APK 失败：`n$installText`n如果手机弹出安装确认，请先在手机上允许安装（小米/红米需开启开发者选项中的「USB 调试（安全设置）」）。"
        }
    }
    $helperInstalled = $true

    # ---------- 4. 启动手机端导出 ----------
    $remoteRoot = "/sdcard/Android/data/$helperPkg/files"
    $runId = [guid]::NewGuid().ToString('N')
    $includeSystemText = if ($All) { 'true' } else { 'false' }
    # 结束上一次残留的导出页面，确保这次是冷启动、onCreate 拿到的是本次的 Intent。
    $null = Invoke-Adb @('shell', 'am', 'force-stop', $helperPkg)
    Start-Sleep -Milliseconds 300
    $startArgs = @('shell', 'am', 'start', '-W', '-n', "$helperPkg/.ExportActivity",
        '--ei', 'size', "$Size", '--es', 'shape', $Shape, '--es', 'runId', $runId,
        '--ez', 'includeSystem', $includeSystemText)
    $res = Invoke-Adb $startArgs
    $startText = $res.Lines -join "`n"
    if ($startText -match '(?m)^Error:|Exception|Activity not started') {
        # 极少数情况下 force-stop 尚未生效：再等一下重试一次
        Start-Sleep -Milliseconds 600
        $null = Invoke-Adb @('shell', 'am', 'force-stop', $helperPkg)
        $res = Invoke-Adb $startArgs
        $startText = $res.Lines -join "`n"
        if ($startText -match '(?m)^Error:|Exception|Activity not started') {
            throw "无法启动手机端导出：`n$startText"
        }
    }
    Write-Host "正在手机上导出图标（$Size x $Size，形状 $Shape，$(if ($All) { '包含系统应用' } else { '仅第三方应用' })）…"
    Write-Host '  请保持屏幕点亮，不要在手机上按返回键。'

    # ---------- 5. 轮询完成状态 ----------
    $deadline = (Get-Date).AddSeconds(300)
    $lastLine = ''
    $final = $null
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        $res = Invoke-Adb @('shell', 'cat', "$remoteRoot/status.json")
        if ($res.Code -ne 0) { continue }
        $raw = ($res.Lines -join "`n").Trim()
        if (-not $raw) { continue }
        $status = $null
        try { $status = $raw | ConvertFrom-Json } catch { continue }
        if (-not $status -or $status.runId -ne $runId) { continue }   # 忽略上一次运行遗留的状态
        if ($status.state -eq 'error') { throw "手机端导出失败：$($status.message)" }
        $line = "已处理 $($status.processed)/$($status.total)，成功 $($status.exported)，失败 $($status.failed)"
        if ($line -ne $lastLine) { Write-Host "  $line"; $lastLine = $line }
        if ($status.state -eq 'done' -and $status.done) { $final = $status; break }
    }
    if (-not $final) {
        throw '等待手机端导出超时（300 秒）。请确认手机已解锁/停留在导出界面，然后重试。'
    }

    # ---------- 6. adb pull 到电脑 ----------
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    $stage = Join-Path ([IO.Path]::GetTempPath()) ('icons-pull-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    try {
        $res = Invoke-Adb @('pull', "$remoteRoot/icons", $stage)
        if ($res.Code -ne 0) { throw "拉取图标目录失败：`n$($res.Lines -join "`n")" }
        if (Test-Path -LiteralPath (Join-Path $stage 'icons')) {
            $pulled = Join-Path $stage 'icons'
        } elseif (@(Get-ChildItem -LiteralPath $stage -Filter *.png -File).Count -gt 0) {
            $pulled = $stage
        } else {
            throw "没有从设备拉取到任何 PNG 图标（$stage）。"
        }
        Move-Item -LiteralPath $pulled -Destination (Join-Path $OutputDir 'icons')
        foreach ($name in @('apps.json', 'apps.csv', 'status.json')) {
            $res = Invoke-Adb @('pull', "$remoteRoot/$name", (Join-Path $OutputDir $name))
            if ($res.Code -ne 0) { throw "拉取 $name 失败：`n$($res.Lines -join "`n")" }
        }
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }

    # ---------- 7. 校验导出完整性 ----------
    $indexPath = Join-Path $OutputDir 'apps.json'
    $index = Get-Content -LiteralPath $indexPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $iconDir = Join-Path $OutputDir 'icons'
    $pngs = @(Get-ChildItem -LiteralPath $iconDir -Filter *.png -File)
    if ($pngs.Count -ne [int]$index.exported) {
        throw "图标数量不一致：索引 exported=$($index.exported)，实际 PNG=$($pngs.Count)。"
    }
    if ([int]$index.exported + [int]$index.failedCount -ne [int]$index.total) {
        throw "索引自检失败：exported + failedCount != total。"
    }
    $missing = @($index.apps | Where-Object { -not (Test-Path -LiteralPath (Join-Path $OutputDir ($_.file -replace '/', '\'))) })
    if ($missing.Count -gt 0) { throw "索引中有 $($missing.Count) 个图标文件缺失。" }
    $bad = 0
    foreach ($png in $pngs) {
        $fs = [IO.File]::OpenRead($png.FullName)
        try {
            $buf = New-Object byte[] 24
            $read = $fs.Read($buf, 0, 24)
        } finally { $fs.Close() }
        if ($read -lt 24 -or $buf[0] -ne 0x89 -or $buf[1] -ne 0x50 -or $buf[2] -ne 0x4E -or $buf[3] -ne 0x47) { $bad++; continue }
        $w = ([int]$buf[16] -shl 24) -bor ([int]$buf[17] -shl 16) -bor ([int]$buf[18] -shl 8) -bor [int]$buf[19]
        $h = ([int]$buf[20] -shl 24) -bor ([int]$buf[21] -shl 16) -bor ([int]$buf[22] -shl 8) -bor [int]$buf[23]
        if ($w -ne $Size -or $h -ne $Size) { $bad++ }
    }
    if ($bad -gt 0) { throw "有 $bad 个 PNG 校验失败（文件头损坏或尺寸不是 ${Size}x${Size}）。" }

    # ---------- 8. 可选打包 ----------
    $zipPath = $null
    if ($Zip) {
        $zipPath = $OutputDir.TrimEnd('\', '/') + '.zip'
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        Compress-Archive -Path (Join-Path $OutputDir '*') -DestinationPath $zipPath -CompressionLevel Optimal
    }

    # ---------- 9. 摘要 ----------
    Write-Host ''
    Write-Host "导出完成：$($index.exported) 个应用图标（候选 $($index.total) 个，失败 $($index.failedCount) 个）"
    Write-Host "设备：$($index.device.manufacturer) $($index.device.model)，Android $($index.device.android)（SDK $($index.device.sdk)）"
    Write-Host "输出目录：$OutputDir"
    Write-Host "  icons\        图标 PNG（文件名 = 包名.png，${Size}x${Size}）"
    Write-Host "  apps.csv      应用名 / 包名 / 版本 / 图标文件 索引（UTF-8 BOM，可直接用 Excel 打开）"
    Write-Host "  apps.json     同上，附设备信息与失败列表"
    if ($zipPath) { Write-Host "  ZIP：$zipPath" }
    if ([int]$index.failedCount -gt 0) {
        Write-Host '失败的应用：'
        $index.failed | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.name)（$($_.package)）：$($_.error)" }
        if ([int]$index.failedCount -gt 10) { Write-Host "  …其余见 apps.json 的 failed 字段" }
    }
} finally {
    if ($helperInstalled) {
        if ($KeepHelper) {
            Write-Host '已保留手机上的辅助 APK（com.ciphershield.iconbridge），下次运行可复用。'
        } else {
            try {
                $null = Invoke-Adb @('uninstall', $helperPkg)
                Write-Host '已从手机卸载辅助 APK（传 -KeepHelper 可保留）。'
            } catch {
                Write-Warning "卸载辅助 APK 失败（不影响已导出的文件）：$($_.Exception.Message)"
            }
        }
    }
}
