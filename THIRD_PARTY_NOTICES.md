# 第三方许可声明 · Third-Party Notices

密盾 CipherShield 本体以 [GPL-3.0-or-later](LICENSE) 发布。本文件列出随本项目分发的
第三方组件及其许可证。**这些许可证仅适用于各自的组件**，不改变本项目自身的许可证。

App 内「设置 → 关于 → 开源许可」页面由 Flutter `LicenseRegistry` **自动展示全部
pub 依赖的许可证全文**（构建时从依赖包收集，无需手工维护）；本文件是随源码分发的对应说明。

## 1. Flutter / Dart 依赖

UI 组件、状态管理、PDF 渲染、视频播放、图像编解码等直接依赖以 **MIT / BSD-3-Clause**
为主，完整清单见 [`app/pubspec.yaml`](app/pubspec.yaml) 与 `pubspec.lock`；其中随 APK
分发的 PDFium 二进制见 §3。App 内「设置 → 关于 → 开源许可」由 Flutter `LicenseRegistry`
在构建时自动收集并展示**全部**依赖（含传递依赖）的许可证全文，因此本文件不再逐条罗列。

## 2. Rust 依赖（`rust/cbx_core`、`rust/cbx_recover`）

Rust 侧主要依赖包括：`aes-gcm`、`argon2`、`hkdf`、`sha2`、`serde`、`serde_json`、
`zeroize`、`getrandom`、`hex`、`thiserror`、`libc`（`cbx_core`）；`proptest`（测试）；
`rfd`、`windows-sys`（`cbx_recover`）等。

这些 crate 以 **MIT / Apache-2.0 双许可**为主（部分为 MIT、Apache-2.0 或 BSD 类许可），
与 GPL-3.0-or-later 兼容。完整、精确的依赖与许可证清单见各自的 `Cargo.lock`，
可使用 [`cargo-about`](https://github.com/EmbarkStudios/cargo-about) /
[`cargo-deny`](https://github.com/EmbarkStudios/cargo-deny) 自行生成核对：

```bash
cargo about generate --config about.toml
cargo deny check licenses
```

## 3. 随包二进制：PDFium

App 内置的 PDF 渲染能力由 **PDFium** 提供（经 `pdfium_flutter` / `pdfrx_engine` 分发），
PDFium 以 **BSD-3-Clause** 许可发布（Copyright 2014 PDFium Authors）。
其源代码可从 <https://pdfium.googlesource.com/pdfium/> 获取。

## 4. Vendored 数据：SecLists 弱口令清单

主密码准入策略使用的常见弱口令数据来自 **SecLists** 的
`Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt`
（xato 10M 数据集的前 10,000 条），固定 commit
`c205c36a445bff37f8e58a9ec829105cd4975c58`。

- 许可证：**MIT**，Copyright (c) 2018 Daniel Miessler
- 许可证全文：[`tools/password_data/LICENSE.SecLists`](tools/password_data/LICENSE.SecLists)
  （逐字节保留的上游 `LICENSE` 原文）
- 来源与算法说明：[`tools/password_data/README.md`](tools/password_data/README.md)
- App 内已通过 Flutter `LicenseRegistry` 注册该许可（`app/lib/security/third_party_notices.dart`），
  可在「设置 → 关于 → 开源许可」查看

本项目只离线编译其「弱口令骨架」用于本地判定，不在 UI、日志或测试输出中展示原始口令条目，
也不联网更新。

## 5. 本项目原创资源

- `design/disguise-icons/` 下的伪装壳矢量图标，以及 App 内置的全部伪装形象图标与名称，
  **均为本项目原创**，不包含任何真实第三方应用的名称、图标或包名；
  与本项目其余部分相同，以 GPL-3.0-or-later 发布。
- 加密格式（CBOX / CBBX / `vault.meta`）、工具脚本与文档均为本项目原创。

## 6. 兼容性结论

本项目依赖的第三方组件许可证（BSD-3-Clause、MIT、Apache-2.0 及其组合）
均与 **GPL-3.0-or-later** 兼容。以源码或二进制形式再分发本项目时，
请一并保留本文件、各依赖的许可证文本（App 内置许可页即为其一），
并遵守 GPL-3.0-or-later 的源码提供义务（见 [LICENSE](LICENSE)）。
