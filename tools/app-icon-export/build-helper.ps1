#requires -Version 5.1
<#
.SYNOPSIS
  构建 App 图标导出辅助 APK（纯 JDK + Android SDK build-tools，无 Gradle 依赖）。

.DESCRIPTION
  首次运行会用 keytool 生成工具专用签名（保存在 build\iconbridge.keystore），
  不会使用或修改项目发布密钥。输出：build\iconbridge.apk
  最后一行输出 APK 的绝对路径，供调用方捕获。

.PARAMETER SdkRoot
  Android SDK 根目录；缺省依次尝试 ANDROID_HOME、ANDROID_SDK_ROOT、%LOCALAPPDATA%\Android\Sdk。

.PARAMETER Force
  即使 APK 已是最新也重新构建。

.NOTES
  隐私提醒：主脚本导出的清单包含你设备上安装的应用信息，仅限本机生成自己的
  伪装形象使用，禁止提交仓库、公开发布或分发。
#>
param(
    [string]$SdkRoot,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$root = $PSScriptRoot
$manifest = Join-Path $root 'AndroidManifest.xml'
$javaSource = Join-Path $root 'src\com\ciphershield\iconbridge\ExportActivity.java'
$buildDir = Join-Path $root 'build'
$finalApk = Join-Path $buildDir 'iconbridge.apk'
$keystore = Join-Path $buildDir 'iconbridge.keystore'

if (-not (Test-Path -LiteralPath $javaSource)) { throw "找不到源码：$javaSource" }
if (-not (Test-Path -LiteralPath $manifest)) { throw "找不到清单：$manifest" }

if (-not $Force -and (Test-Path -LiteralPath $finalApk)) {
    $apkTime = (Get-Item -LiteralPath $finalApk).LastWriteTimeUtc
    $srcTime = (Get-Item -LiteralPath $javaSource).LastWriteTimeUtc
    $manTime = (Get-Item -LiteralPath $manifest).LastWriteTimeUtc
    if ($apkTime -ge $srcTime -and $apkTime -ge $manTime) {
        Write-Host "辅助 APK 已是最新：$finalApk"
        Write-Output $finalApk
        return
    }
}

# ---------- 定位 SDK 与构建工具 ----------
$sdkCandidates = @($SdkRoot, $env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, (Join-Path $env:LOCALAPPDATA 'Android\Sdk'))
$resolvedSdk = $null
foreach ($candidate in $sdkCandidates) {
    if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'platform-tools\adb.exe')) -and
        (Test-Path -LiteralPath (Join-Path $candidate 'build-tools'))) {
        $resolvedSdk = (Resolve-Path -LiteralPath $candidate).Path
        break
    }
}
if (-not $resolvedSdk) {
    throw '未找到 Android SDK。请通过 -SdkRoot 指定，或设置 ANDROID_HOME。'
}

$buildTools = Get-ChildItem -LiteralPath (Join-Path $resolvedSdk 'build-tools') -Directory |
    Sort-Object { try { [version]$_.Name } catch { [version]'0.0.0' } } -Descending |
    Where-Object {
        (Test-Path -LiteralPath (Join-Path $_.FullName 'aapt2.exe')) -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'zipalign.exe')) -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'lib\d8.jar')) -and
        (Test-Path -LiteralPath (Join-Path $_.FullName 'lib\apksigner.jar'))
    } | Select-Object -First 1
if (-not $buildTools) { throw '找不到包含 aapt2/zipalign/d8/apksigner 的 build-tools。' }
$bt = $buildTools.FullName
$aapt2 = Join-Path $bt 'aapt2.exe'
$zipalign = Join-Path $bt 'zipalign.exe'
$d8Jar = Join-Path $bt 'lib\d8.jar'
$apksignerJar = Join-Path $bt 'lib\apksigner.jar'

$platform = Get-ChildItem -LiteralPath (Join-Path $resolvedSdk 'platforms') -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'android.jar') } |
    Sort-Object Name -Descending | Select-Object -First 1
if (-not $platform) { throw '找不到 Android platform 的 android.jar。' }
$androidJar = Join-Path $platform.FullName 'android.jar'

function Find-Tool([string]$name) {
    $cmd = Get-Command "$name.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    if ($env:JAVA_HOME -and (Test-Path -LiteralPath (Join-Path $env:JAVA_HOME "bin\$name.exe"))) {
        return (Join-Path $env:JAVA_HOME "bin\$name.exe")
    }
    throw "未找到 $name，需要安装 JDK 17（或更新版本）。"
}
$java = Find-Tool 'java'
$javac = Find-Tool 'javac'
$keytool = Find-Tool 'keytool'

# 原生命令（javac 等）会把进度/弃用提示写到 stderr；在 Stop 模式下 2>&1 会被当成
# 终止错误，所以统一通过这个函数调用：合并输出、按退出码判断成败。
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

Write-Host "SDK: $resolvedSdk"
Write-Host "build-tools: $($buildTools.Name) | platform: $($platform.Name)"

# ---------- 准备干净目录 ----------
$work = Join-Path $buildDir 'work'
if (Test-Path -LiteralPath $work) {
    $resolvedWork = (Resolve-Path -LiteralPath $work).Path
    if (-not $resolvedWork.StartsWith((Resolve-Path -LiteralPath $root).Path, [StringComparison]::OrdinalIgnoreCase)) {
        throw "拒绝清理工作目录之外的路径：$resolvedWork"
    }
    Remove-Item -LiteralPath $resolvedWork -Recurse -Force
}
New-Item -ItemType Directory -Path $work -Force | Out-Null
New-Item -ItemType Directory -Path $buildDir -Force | Out-Null
$classesDir = Join-Path $work 'classes'
$dexDir = Join-Path $work 'dex'
$genDir = Join-Path $work 'gen'
New-Item -ItemType Directory -Path $classesDir, $dexDir, $genDir -Force | Out-Null

# ---------- 1. aapt2：生成资源 APK ----------
$aaptLink = Join-Path $work 'base-unsigned.apk'
Write-Host '[1/5] aapt2 link ...'
$r = Invoke-Native -Exe $aapt2 -Arguments @('link', '-o', $aaptLink, '-I', $androidJar, '--manifest', $manifest,
    '--java', $genDir, '--min-sdk-version', '26', '--target-sdk-version', '34', '--version-code', '1', '--version-name', '1.0')
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'aapt2 link 失败' }

# ---------- 2. javac ----------
Write-Host '[2/5] javac ...'
$r = Invoke-Native -Exe $javac -Arguments @('-J-Duser.language=en', '-J-Duser.country=US', '--release', '17', '-encoding', 'UTF-8', '-nowarn', '-classpath', $androidJar, '-d', $classesDir, $javaSource)
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'javac 编译失败' }
if ($r.Lines.Count -gt 0) { $r.Lines | ForEach-Object { Write-Host "  $_" } }
$classFiles = Get-ChildItem -LiteralPath $classesDir -Recurse -Filter *.class | ForEach-Object { $_.FullName }
if (-not $classFiles) { throw 'javac 未产生 class 文件' }

# ---------- 3. d8：生成 classes.dex ----------
Write-Host '[3/5] d8 ...'
$d8Args = @('-cp', $d8Jar, 'com.android.tools.r8.D8', '--release', '--min-api', '26', '--lib', $androidJar, '--output', $dexDir) + @($classFiles)
$r = Invoke-Native -Exe $java -Arguments $d8Args
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'd8 失败' }
$dexFile = Join-Path $dexDir 'classes.dex'
if (-not (Test-Path -LiteralPath $dexFile)) { throw 'd8 未产生 classes.dex' }

# ---------- 4. 把 classes.dex 追加到 APK，并 zipalign ----------
Write-Host '[4/5] 打包 classes.dex + zipalign ...'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [System.IO.Compression.ZipFile]::Open($aaptLink, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $null = [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $zip, $dexFile, 'classes.dex', [System.IO.Compression.CompressionLevel]::Optimal)
} finally {
    $zip.Dispose()
}
$alignedApk = Join-Path $work 'base-aligned.apk'
$r = Invoke-Native -Exe $zipalign -Arguments @('-f', '4', $aaptLink, $alignedApk)
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'zipalign 失败' }

# ---------- 5. 生成/复用本地调试签名并签名 ----------
Write-Host '[5/5] 签名 ...'
if (-not (Test-Path -LiteralPath $keystore)) {
    $r = Invoke-Native -Exe $keytool -Arguments @('-genkeypair', '-keystore', $keystore, '-storetype', 'PKCS12',
        '-storepass', 'android', '-keypass', 'android', '-alias', 'iconbridge', '-keyalg', 'RSA', '-keysize', '2048',
        '-validity', '10000', '-dname', 'CN=App Icon Exporter, O=Local, C=CN')
    if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'keytool 生成工具签名失败' }
}
$signedApk = Join-Path $work 'iconbridge-signed.apk'
$r = Invoke-Native -Exe $java -Arguments @('-jar', $apksignerJar, 'sign', '--ks', $keystore, '--ks-key-alias', 'iconbridge',
    '--ks-pass', 'pass:android', '--key-pass', 'pass:android', '--out', $signedApk, $alignedApk)
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'apksigner 签名失败' }
$r = Invoke-Native -Exe $java -Arguments @('-jar', $apksignerJar, 'verify', '--verbose', $signedApk)
if ($r.Code -ne 0) { $r.Lines | ForEach-Object { Write-Host $_ }; throw 'apksigner 校验失败' }

Copy-Item -LiteralPath $signedApk -Destination $finalApk -Force
Write-Host "辅助 APK 构建完成：$finalApk"
Write-Output $finalApk
