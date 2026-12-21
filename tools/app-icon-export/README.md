# App 图标导出器（adb）

通过 adb 连接 Android 手机，把**已安装应用的图标**批量导出到电脑，同时附带应用名、包名、版本等索引。无需 Root，不读取应用数据，不访问网络。

## 导出结果说明

- 环境示例：`<厂商> <型号>`（Android `<版本>` / SDK `<版本>`），无线调试或 USB 调试连接。
- 默认参数（仅第三方、256px、圆角方形）导出 256×256 RGBA PNG，圆角外透明。
- 一台典型手机上有数百个第三方应用（含系统应用与预装应用则更多）；默认过滤掉系统应用，传 `-All` 可把系统应用一并纳入导出。
- 导出物在 `output/app-icons-当前时间戳/` 与同名 `.zip`（`output/` 不入库）。

## 前置条件

- Windows 10/11，PowerShell 5.1 或更新版本。
- Android SDK：`platform-tools\adb.exe`，以及任一 `build-tools` 版本（需包含 `aapt2`、`zipalign`、`lib\d8.jar`、`lib\apksigner.jar`）和任一 `platforms\android-*\android.jar`。脚本会自动查找 `ANDROID_HOME`、`ANDROID_SDK_ROOT`、`%LOCALAPPDATA%\Android\Sdk`，也可用 `-SdkRoot` 指定。
- JDK 17 或更新版本（`java`、`javac`、`keytool` 在 PATH 中，或设置 `JAVA_HOME`）。仅首次构建辅助 APK 时需要。
- 手机：Android 8.0（API 26）及以上；已开启开发者选项和 USB 调试（或无线调试）；`adb devices` 中状态为 `device`。
- 小米/红米：还需要在开发者选项里开启 **USB 调试（安全设置）**，否则 `adb install` 可能失败。

## 快速开始

在仓库根目录或任意目录（使用 `.cmd` 的绝对路径）运行：

```bat
:: 默认：仅第三方应用、256px、圆角方形、导出后自动卸载辅助 APK
tools\app-icon-export\export-app-icons.cmd

:: 保留辅助 APK 方便下次复用，并额外打包 zip
tools\app-icon-export\export-app-icons.cmd -KeepHelper -Zip

:: 包含系统应用、512px、圆形
tools\app-icon-export\export-app-icons.cmd -All -Size 512 -Shape circle -Zip

:: 指定设备与输出目录（示例占位符，请替换为你自己的值）
tools\app-icon-export\export-app-icons.cmd -Serial <device-ip:port> -OutputDir <输出目录>
```

- 直接运行 `.cmd` 即可，包装器会带上 `-ExecutionPolicy Bypass`，不修改系统执行策略，也不会弹出执行策略拦截。
- 也可以直接调用 PowerShell：`powershell -NoProfile -ExecutionPolicy Bypass -File tools\app-icon-export\export-app-icons.ps1 -Zip`。
- 不传 `-OutputDir` 时，每次导出都会新建 `tools\app-icon-export\output\app-icons-<yyyyMMdd-HHmmss>\`，不会覆盖旧结果。

## 参数

| 参数 | 默认 | 说明 |
|---|---|---|
| `-OutputDir <目录>` | `output\app-icons-<时间戳>` | 导出目录（最终目录）。必须不存在或为空，避免覆盖已有导出。 |
| `-Serial <序列号>` | 自动 | `adb devices` 第一列的设备序列号；仅一台设备时可不传。同一台设备的 IP 与 mDNS 两条连接会按硬件序列号自动去重。 |
| `-Shape squircle\|circle\|square` | `squircle` | 图标形状：圆角方形（圆角约 22.37%）、圆形、不裁切。 |
| `-Size <32..1024>` | `256` | 输出 PNG 边长（像素）。 |
| `-All` | 关 | 同时导出系统应用；默认只导出第三方应用（`FLAG_SYSTEM == 0`）。 |
| `-KeepHelper` | 关 | 导出后保留手机上的辅助 APK（`com.ciphershield.iconbridge`）；默认导出后自动卸载。 |
| `-Zip` | 关 | 导出完成后打包为 `<OutputDir>.zip`。 |
| `-SdkRoot <目录>` | 自动探测 | 手动指定 Android SDK 根目录。 |

## 输出结构

```
app-icons-<时间戳>/
├─ icons/
│  ├─ <包名>.png                  文件名 = 包名（示例：com.example.app.png）
│  ├─ <包名>.png
│  └─ …                          共 <N> 个（随设备而定）
├─ apps.csv                       UTF-8 BOM，可直接用 Excel 打开
├─ apps.json                      完整索引
└─ status.json                    手机端最终状态与耗时
```

- `icons/<包名>.png`：256×256（默认）RGBA PNG，`squircle`/`circle` 模式下圆角外区域透明。
- `apps.csv` 列：`序号, 应用名称, 包名, 版本名, 版本号, 图标文件, 是否系统应用`。
- `apps.json` 字段：
  - `generatedAt`：UTC 时间；`device`：厂商/型号/Android 版本/SDK；`options`：本次参数。
  - `discovered.installed`：`getInstalledApplications` 返回的可见应用数；`discovered.launcher`：桌面入口查询条数（去重后包含在 `installed` 中）。
  - `total` / `exported` / `failedCount`：候选数 / 成功数 / 失败数（`total = exported + failedCount`）。
  - `apps[]`：`name`、`package`、`versionName`、`versionCode`、`file`（相对导出目录的图标路径）、`system`。
  - `failed[]`：失败应用的名称、包名和错误原因。
- 脚本落盘前会自动校验：`exported` 与 PNG 数量一致、索引内文件都存在、每个 PNG 的文件头和宽高都等于 `-Size`。

## 工作原理

1. 按需构建一个极小的辅助 APK（源码在 `src/`、清单 `AndroidManifest.xml`、构建脚本 `build-helper.ps1`）。纯 JDK + Android build-tools，不依赖 Gradle，也不改项目 App。
2. 临时安装并 `am start` 启动 `com.ciphershield.iconbridge/.ExportActivity`（先 `force-stop` 旧实例，确保拿到本次 Intent）。
3. 手机端用 `PackageManager` 枚举当前用户已安装应用：`getInstalledApplications`（依赖 `QUERY_ALL_PACKAGES`）合并 `MAIN/LAUNCHER` 的 `queryIntentActivities`（依赖清单 `<queries>`，作为定制系统兼容兜底）。
4. 默认跳过带 `FLAG_SYSTEM` 的系统应用和辅助工具自身；用系统当前语言读取应用名，按中文排序。
5. 用 `getApplicationIcon` 取系统已渲染的 `Drawable`：
   - `AdaptiveIconDrawable`：按 Android 自适应图标规范，绘制完整 108dp 图层，取中间 72dp 可见区，缩放到目标尺寸；
   - 其它位图/矢量图标：保持宽高比居中绘制；
   - `squircle` / `circle`：先按形状裁剪画布再绘制，形状外透明；`square` 不裁切。
6. 将 PNG、`apps.json`、`apps.csv`、`status.json` 写入 `/sdcard/Android/data/com.ciphershield.iconbridge/files/`。
7. 电脑端轮询 `status.json`（按本次随机 `runId` 匹配，不误读上次结果）→ `adb pull` → 校验 → 可选 zip → 默认 `adb uninstall` 辅助工具。

**为什么不用纯 adb 提取？** 现在多数应用的图标是自适应图标（前景/背景图层 + 混淆后的资源路径），还可能是 VectorDrawable、主题属性或颜色引用。直接拉 APK 解析既要传输几十 MB～几 GB 的整包，又难以还原系统实际渲染的图标。让手机上的辅助 APK 调用 `PackageManager.getApplicationIcon()` 是更准确、更快的做法（典型设备上数百个图标在手机端仅需数秒，导出产物通常只有几 MB 到几十 MB）。

## 隐私警告

导出清单（`apps.json` / `apps.csv` / `icons/`）记录了**你设备上安装的应用**：应用名称、包名、版本与图标。这属于个人隐私信息：

- 仅限本机用于生成你自己的伪装形象（配合 `tools/gen-disguise-apps.py --source`）；
- **禁止提交进仓库、公开发布、上传网盘或分发给他人**（`output/` 已被本目录 `.gitignore` 忽略，请勿强行加入版本控制）；
- 对外分享截图、日志前请检查是否包含清单内容或导出目录。

## 注意事项与限制

- 得到的是**应用自身声明的图标**与当前系统语言的标签；系统主题、第三方桌面替换后的图标不会体现。
- 每个包导出一个应用级图标（取 `getApplicationIcon`），不是逐个启动 Activity 的图标。
- 只处理当前用户可见的应用；其他用户/应用分身里安装、而当前用户 `installed=false` 的包不会出现。例如 `pm list packages -3` 可能比导出结果多出辅助工具自身，以及当前用户下并未安装的包。
- 导出的图标与名称版权归各应用开发者所有，仅限本机私人用途（如个人整理、研究与备份）；
  禁止随仓库提交、公开分发，或用于仿冒他人应用。
- 导出过程中请保持手机亮屏并停留在导出界面，不要按返回键。
- 输出目录不能是已存在且非空的目录（脚本会直接报错，避免覆盖）。

## 安全与清理

- 辅助 APK 只声明 `QUERY_ALL_PACKAGES`（normal 权限），**没有 INTERNET 权限**，不申请存储权限；只读取公开的应用名/版本/图标，不读取应用数据、不收集设备标识。
- `ExportActivity` 设为 `exported=true` 以便 `adb shell am start` 启动；它没有敏感接口，只在自身专属外部目录写 PNG 与索引。
- 默认导出完成后立即从手机卸载辅助 APK；用 `-KeepHelper` 保留时可随时手动卸载：`adb uninstall com.ciphershield.iconbridge`。
- 辅助 APK 用工具自带的本地调试签名：首次构建时由 `keytool` 生成在 `build/iconbridge.keystore`（口令 `android`，仅用于本工具，请勿用于发布）。不会读取或修改项目 `app/android` 的发布密钥。
- `build/` 与 `output/` 已通过本目录 `.gitignore` 忽略；`build/iconbridge.apk` 是构建产物，可随 `build/` 一起删除后自动重建。

## 故障排查

| 现象 | 处理 |
|---|---|
| 未找到 Android SDK / build-tools / JDK | 安装 Android SDK 与 JDK 17，设置 `ANDROID_HOME`、`JAVA_HOME`，或传 `-SdkRoot`。 |
| `adb devices` 显示 `unauthorized` | 在手机上允许 USB 调试；重新插拔/重连。 |
| 安装失败（小米/红米） | 在开发者选项开启 **USB 调试（安全设置）**；留意手机上的安装确认弹窗并允许。 |
| 检测到多台设备 | 用 `-Serial <序列号>` 指定；同一台手机的 IP 与 mDNS 双连接会自动去重。 |
| 等待手机端导出超时 | 保持手机解锁、亮屏并停留在导出界面后重跑。脚本已先 `force-stop` 辅助进程，避免旧 Activity 在 `onNewIntent` 中复用旧参数。还可在手机上查看导出页面显示的进度/错误。 |
| 图标是方形而非圆角 | 检查是否传了 `-Shape square`；`squircle`/`circle` 输出应为透明圆角。 |
| 想导出的应用不在列表里 | 默认只含第三方应用（去掉了 `FLAG_SYSTEM`）；换 `-All`。其他用户/分身中的包请在该用户下导出。 |

## 文件清单

| 文件 | 作用 |
|---|---|
| `export-app-icons.cmd` | 双击/命令行入口，绕过执行策略。 |
| `export-app-icons.ps1` | 主流程：选设备、安装、启动、轮询、拉取、校验、打包、卸载。 |
| `build-helper.ps1` | 手动构建辅助 APK；主脚本会自动调用（源码未变时复用缓存）。 |
| `src/com/ciphershield/iconbridge/ExportActivity.java` | 手机端导出逻辑。 |
| `AndroidManifest.xml` | 辅助 APK 清单（权限、`<queries>`、Activity）。 |
| `.gitignore` | 忽略 `build/` 与 `output/`。 |
