# 贡献指南 · Contributing Guide

感谢你愿意为密盾 CipherShield 做出贡献！参与前请阅读
[行为准则](CODE_OF_CONDUCT.md)；报告安全问题请走 [SECURITY.md](SECURITY.md) 的私密渠道，
**不要**在公开 Issue 中披露漏洞细节。

## 1. 开发环境搭建

| 组件 | 版本 / 说明 |
|---|---|
| Flutter | 3.50.x（Dart SDK ^3.14.2，见 `app/pubspec.yaml`） |
| Rust | 1.94+（`rustc --version`） |
| Android SDK / NDK | 安装 SDK Platform + Build-Tools（含 `apksigner`）+ NDK；Rust 交叉编译需 `rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android` |
| JDK | 17 |
| Python 3 | 3.8+，需安装 `pycryptodome`（完整性清单生成/校验、弱口令表生成） |
| 平台 | 构建脚本为 bash；Windows 上可用 Git Bash / WSL。Android 目标（minSdk 26） |

初始化与自检：

```bash
# Flutter 侧（真实 FFI 测试需要宿主端 Rust 动态库，先编译内核）
cd app
flutter pub get
cd ..
cargo build --release --manifest-path rust/cbx_core/Cargo.toml
cd app
flutter analyze          # 必须 0 issue
flutter test             # 必须全部通过（动态库不在默认位置时用 CBX_CORE_LIB 指定路径）

# Rust 加密内核
cd ../rust/cbx_core
cargo test               # 必须全部通过（1 个 ignored 为耗时基准测试）

# Windows 离线恢复工具
cd ../cbx_recover
cargo test

# 完整性脚本自测（仓库根目录）
python tools/test_gen_integrity.py

# Android 内核交叉编译 + 调试构建（不需要发布签名）
cd ../..
bash tools/build-rust-android.sh   # 生成 app/android/app/src/main/jniLibs/（构建产物，不入库）
bash tools/build-apk.sh
```

## 2. 代码规范

- **质量门禁（PR 必须全绿）**：
  - `flutter analyze` **0 issue**；
  - `flutter test` **全部通过**；
  - `cargo test`（`rust/cbx_core` 与 `rust/cbx_recover`）**全部通过**；
  - 若改动完整性相关逻辑，`python tools/test_gen_integrity.py` 通过。
- **注释语言**：源码注释与文档统一使用**中文**。README 为英文主版（GitHub 默认展示），
  另有 [README.zh-CN.md](README.zh-CN.md) 中文版，两版内容需同步更新。
  公开 API、格式字节布局、安全边界等关键位置务必写清楚"为什么"，而不只是"做了什么"。
- **日志脱敏**：不得在日志中输出文件名、备注、路径、用户输入或任何密钥材料；只允许条目 id 与字节数。
- **明文不落盘**：新增任何文件/缓存/导出路径前先确认解密字节只存在于内存流中。
- **格式兼容**：CBOX/CBBX/`vault.meta`/索引的字节布局是用户数据的生命线，改动必须同步
  [docs/03-格式规格（M0实现版）.md](docs/03-格式规格（M0实现版）.md) 并补向量/属性测试；
  任何可能让旧数据不可读的改动都属于**不兼容大改**（见版本号规则）。
- **安全语义**：涉及防篡改、销毁、失败处置的逻辑必须保持"分级护栏"语义——确凿证据才允许破坏性处置，
  任何误判都可能销毁用户数据。破坏性功能必须显式开启、默认关闭。

## 3. Pull Request 流程

1. **Fork** 本仓库并克隆到本地（不要在主仓库分支上直接开发）。
2. **建分支**：从最新 `main` 拉出主题分支，命名简洁（如 `fix-video-seek`、`feat-album-sort`）。
3. **开发与测试**：小步提交，提交信息写清动机与影响面；完成本地全部门禁（第 2 节）。
4. **版本号**：若本次改动涉及会被构建交付的代码，按第 4 节规则递增版本号。
5. **提交 PR**：说明改了什么、为什么、如何验证（测试命令与结果）；关联相关 Issue。
6. **评审**：维护者会就安全边界、格式兼容、测试覆盖提出意见；请保持讨论聚焦技术内容。

**不要提交**的内容：

- 任何密钥材料：`*.jks` / `*.keystore` / `*.pem` / `*.key` / `key.properties`；
- 真实用户数据：`.cbbx` 备份、解密文件、`vault.meta`、恢复密钥、真实照片/视频/截图；
- 构建产物：`build/`、`target/`、`dist/`、`.dart_tool/`、APK/AAB；
- 从真实设备导出的应用清单/图标等个人信息（见第 7 节）。

## 4. 版本号规则

版本号写在 `app/pubspec.yaml` 的 `version:`（`versionName+versionCode`）：

1. **每次修改代码后的构建都必须提升版本号**，不允许用同一版本号重复交付。
2. **小更新 / 修复**：升小版本，如 `2.4.0+18` → `2.4.1+19`。
3. **大更新**（架构调整、重大功能或不兼容变更）：升大版本，如 `2.4.x` → `3.0.0+N`。
4. 每次构建的 `+N`（Android `versionCode`）**必须递增**，不允许回退（Android 禁止降级覆盖安装）。
5. **交付前必须核对**最终 APK 的实际 `versionCode` / `versionName` 与 `pubspec.yaml` 一致
   （`aapt dump badging <apk> | grep version`），并在交付说明里写明版本号。
6. 不要在普通文档/测试 PR 中机械递增版本号；**发布构建必升版本**。

## 5. Release 构建：只允许封闭发布循环

```bash
bash tools/build-apk.sh --release
```

内部流程（`tools/build-release-apk.sh`）：**构建 → 从 APK 生成完整性清单 → 再构建 → verify → 门禁**，
直至连续两轮产物与清单互相一致（默认最多 4 轮，`CBX_INTEGRITY_MAX_ROUNDS` 可调，最小 2），
随后执行 `tools/gen-integrity.py verify <apk>` 与 `tools/check-release-apk.sh <apk>` 两道门禁。

> **严禁用裸 `flutter build apk --release`（或 `flutter run --release`）作为交付包。**
> release 开启了严格完整性校验（`INTEGRITY_STRICT=true`），裸构建不会刷新随包的
> `assets/integrity.json` 全量清单。**陈旧清单会让已安装用户在冷启动时被误判为篡改，
> 并按确凿类处置自动销毁保险库（用户数据不可恢复）。** 任何代码、资源、manifest 变更都必须
> 重新走封闭发布循环生成新清单。

交付前必须确认：

```bash
python tools/gen-integrity.py verify <apk>     # 随包清单与 APK 条目逐条一致、RSA 验签通过
bash tools/check-release-apk.sh <apk>          # 签名证书钉扎、单签名器、v2/v3、非 debuggable、allowBackup=false 等
```

两者都通过才允许交付。换发布签名密钥属于发布事件：需先评审更新 `tools/release-cert.sha256`
（旧安装将无法覆盖升级），再走完整封闭循环。

## 6. 密钥管理

- **发布签名 keystore 与完整性 RSA 私钥绝不入库**（`*.jks` / `*.keystore` / `*.pem` / `*.key`
  一律不提交、不进 Issue/PR/附件）。私钥丢失意味着已安装用户无法再收到升级，请自行用密码管理器妥善备份。
- **Android 发布签名**：在 `app/android/key.properties` 配置（该文件被 gitignore），
  字段如下（路径/口令按你的 keystore 填写）：

  ```properties
  storeFile=/path/to/your-release.jks
  storePassword=<口令，勿提交>
  keyAlias=<key 别名>
  keyPassword=<口令，勿提交>
  ```

  存在 `key.properties` 时 release 会进入严格完整性模式并注入发布证书钉扎；缺失则回退 debug 签名
  （仅限调试，门禁会拒绝）。
- **完整性清单签名私钥**：发布构建通过 `CBX_INTEGRITY_KEY` 注入清单签名私钥（RSA-3072 PEM）路径；
  私钥不入库、不随包。`tools/keys/` 下自动生成的密钥**仅限本地调试**，不得用于对外发布。
- 随包的 `assets/integrity.pub` 是验签公钥，属于公开信息；`tools/release-cert.sha256`
  是发布证书指纹，同样公开。
- **换钥注意事项**：更换完整性密钥后，旧公钥无法验证新清单，需按发布流程同步评估升级路径；
  详见 [docs/02-实施方案-v2.md](docs/02-实施方案-v2.md) §7.8。

## 7. 环境变量约定

以下名称为构建/工具脚本的固定约定，**不得自行增改名**：

| 变量 | 用途 |
|---|---|
| `FLUTTER_BIN` | Flutter 可执行文件路径；未设置时使用 `PATH` 中的 `flutter` |
| `FLUTTER_STORAGE_BASE_URL` | Flutter 引擎/依赖下载镜像基址（离线或镜像环境用） |
| `ANDROID_SDK_ROOT` | Android SDK 根目录（`ANDROID_HOME` 亦可） |
| `CARGO_TARGET_DIR` | Rust 构建输出目录（跨平台/CI 隔离构建产物时用） |
| `CBX_INTEGRITY_KEY` | 完整性清单 RSA 签名私钥 PEM 路径（发布注入；缺省自动生成的调试密钥不可用于发布） |
| `CBX_INTEGRITY_MAX_ROUNDS` | 封闭发布循环最大构建轮数（默认 4，最小 2） |
| `CBX_EXPECTED_CERT_FILE` | 期望发布证书指纹文件（默认 `tools/release-cert.sha256`；仅负向测试/换钥演练） |
| `CBX_CORE_LIB` | 桌面/测试环境加载 `cbx_core` 动态库的显式路径 |
| `CIPHERSHIELD_CDN_DIR` | 可选：`tools/deploy-apk.sh` 把 `dist/` 产物同步到该目录 |

## 8. 伪装形象再生成（可选）

`tools/app-icon-export/` 可以从**你自己的设备**导出应用清单，生成个性化的伪装形象
（启动器图标与名称），供本机使用。用法见 `tools/app-icon-export/README.md`。

> **隐私警告**：导出的应用清单包含**你设备上安装的应用信息**（应用名、包名、图标），
> 属于个人隐私数据，也可能涉及第三方商标。**仅限本机使用，严禁提交到仓库、公开发布或分发给他人。**
> 该目录下的导出产物、构建产物一律不入库；提交贡献时请使用仓库内置的通用伪装形象。

## 9. 文档贡献

- 项目文档在 [docs/](docs/README.md)；修改设计文档时保持技术内容完整、面向用户表述，
  不写入本地绝对路径、真实设备信息或个人联系方式。
- 新增文档请同步更新 [docs/README.md](docs/README.md) 索引。
- 用户可见的行为变化请在 [CHANGELOG.md](CHANGELOG.md) 的 `[Unreleased]` 中记录。
