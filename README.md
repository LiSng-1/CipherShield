# 密盾 CipherShield

> **TL;DR (English)**: CipherShield is an offline, local-only encrypted vault for Android
> (photos / videos / files), built with Flutter UI + Dart FFI + a Rust crypto core (CBOX/CBBX
> formats, AES-256-GCM, Argon2id) + Kotlin native layer (Android Keystore hardware binding,
> APK integrity verification). No telemetry, no cloud, no account — the only network socket
> is a `127.0.0.1` loopback used for streaming decrypted media playback on-device.
> Licensed under [GPL-3.0-or-later](LICENSE).

密盾 CipherShield 是一款 **Android 本地加密保险库**：照片、视频、文件导入后立即加密存储在本机，
浏览、播放、导出全程走内存流式加解密，**明文不落盘**。没有账号、没有云、没有遥测——你的数据
只在这台设备上，由你的主密码守护。

当前开源快照版本：**3.0.5+34**（见 [CHANGELOG.md](CHANGELOG.md)）。

---

## 目录

- [核心特性](#核心特性)
- [架构简述](#架构简述)
- [隐私承诺](#隐私承诺)
- [安全边界（诚实声明）](#安全边界诚实声明)
- [构建指南摘要](#构建指南摘要)
- [文档索引](#文档索引)
- [许可证](#许可证)

---

## 核心特性

**保险库与加密**

- 主密码 + 恢复密钥双解锁路径；Argon2id（默认 256MiB 内存档）派生，AES-256-GCM 流式加解密
- 硬件绑定（Android Keystore 不可导出密钥参与密码槽派生）：换机 / 卸载 / 清数据后需恢复密钥恢复
- CBBX v1 整库备份与恢复；附带 PC 端 **Windows 离线恢复工具**（`rust/cbx_recover`，绿色单文件，无网络）
- 安全删除 / 删除密码（删除密码触发加密销毁）、胁迫密码（假空保险箱）、解锁失败策略（延迟 / 锁定 / 销毁三档）
- 自动锁（切后台延迟 / 立即锁定 / 快捷设置磁贴一键锁）、入侵记录、生物识别仅用于已解锁后的二次确认

**相册与浏览**

- 时间轴分组（年 → 日）、平铺网格、捏合调列数、圆角/间距/缩略图质量可调
- 智能筛选胶囊（最近添加 / 收藏 / 大文件 / 收件箱 / 未整理等）与智能相簿（最近 30 天 / 截图 / 相机 / 下载）
- 多选批量：长按进入、拖动连选、边缘自动滚动；收藏、收件箱、移动到相簿、删除
- 缩略图异步解密 + 内存 LRU + 并发去重 + 视频真帧缩略图；可一键模糊预览
- 相簿管理（封面 / 排序 / 重命名 / 相簿内查重）、回收站（保留期可调）、存储分析、完全重复与相似图片查重

**查看与播放**

- 图片查看器：双击缩放、双指捏合 1–5x、双指旋转 90° 吸附、边缘接力翻页、上滑信息、下滑关闭、胶片条
- 视频播放器：单/双击手势、左右半屏亮度/音量、全屏横滑快进退、长按倍速、精细拖动（长按减速）
- 画中画（PiP）、后台播放（前台服务保活）、通知栏媒体控制、响度增强、记忆播放位置、自动连播、片头/片尾跳过
- 与其他音频应用**混音互不打断**（不抢占音频焦点，见 [docs/11](docs/11-视频音频混播与后台策略.md)）
- PDF 内置渲染（多页滚动 / 缩放，全程密文进内存、无明文落盘）

**导入 / 导出 / 系统集成**

- SAF 流式导入（单文件 / 多选 / 文件夹树）、系统分享接收、相机直拍
- 导出可剥离 EXIF；支持部分自选加密导出
- 伪装壳：300+ 内置伪装形象 + 10 个快捷切换别名（通用形象，可一键切换启动器图标与名称）
- 权限中心、安全评分、深色时间表、应用/锁屏背景自定义、液态玻璃 UI 与统一转场动效

---

## 架构简述

```mermaid
flowchart LR
    A[Flutter UI 层<br/>页面 / 覆盖层 / 手势 / 设计系统] --> B[Dart 服务层<br/>状态管理 / 编排 / 索引视图]
    B -->|Dart FFI 不透明句柄| C[Rust cbx_core<br/>CBOX/CBBX 格式 · AES-256-GCM<br/>Argon2id · 流式加解密<br/>127.0.0.1 loopback 流媒体]
    B -->|MethodChannel| D[Kotlin 原生层<br/>Android Keystore 硬件绑定<br/>APK 完整性校验<br/>FLAG_SECURE / 防窥遮罩<br/>伪装壳 alias 切换]
```

- **Flutter UI 层**：全部界面与手势；查看器/设置/相簿为叠加层，返回后滚动、筛选、多选状态保留。
- **Dart FFI ↔ Rust `cbx_core`**：Dart 只持有不透明会话句柄（`u64`），永远接触不到主密钥 / 对象密钥明文；
  密钥在 Rust 侧生成、使用、`zeroize` 清零。视频/PDF 播放与缩略图走内存流式解密。
- **Rust loopback 流媒体**：视频解密播放使用绑定在 `127.0.0.1` 的随机端口 + 每会话 128-bit 路径 token，
  明文字节只在本机回环内流动，不经过 Dart 堆、不落盘。
- **Kotlin 原生层**：Android Keystore 硬件秘密、APK 完整性校验（RSA-3072 全量清单 + 发布签名证书钉扎）、
  `FLAG_SECURE` 防截屏 / 防窥遮罩、伪装壳 activity-alias 切换、媒体前台服务等系统集成。

数据格式（CBOX 对象 / CBBX 备份 / `vault.meta` / 索引）的逐字节规格见
[docs/03-格式规格（M0实现版）.md](docs/03-格式规格（M0实现版）.md)。

---

## 隐私承诺

- **完全离线**：不声明外网能力、不发起任何外网请求；应用内唯一的网络套接字是
  `127.0.0.1`（本机回环）上的流式解密播放服务，用于把解密后的媒体字节喂给播放器，数据不出设备。
- **无遥测**：不收集、不上传任何使用数据、崩溃报告或设备信息；无统计 SDK、无第三方广告。
- **不进系统备份**：`allowBackup=false`，同时禁用云备份与换机迁移（`dataExtractionRules`），
  保险库数据不会经由系统备份通道离开设备。
- **日志脱敏**：不记录文件名、备注、路径或用户输入；只记录条目 id 与字节数。

---

## 安全边界（诚实声明）

密盾的设计目标是：**设备离线被拿到时，没有密码就无法解密数据**。以下边界请务必理解——
我们宁可把话说清楚，也不做过度承诺：

1. **不防御 root / Frida / 已解锁会话的内存取证**。设备已被 root 且攻击者能在你输入密码后
   dump 进程内存或 hook 运行中的应用时，没有本地加密方案可以保护数据；这是所有本地加密应用的共同边界。
2. **完整性校验防篡改，不防重打包克隆**。APK 完整性清单（RSA-3072 + 签名证书钉扎）可以发现被改动、
   被降级的安装包；但攻击者从源码重新编译并用自己的密钥重签，会得到"另一个应用"，本机制无法识别。
3. **硬件绑定有迁移代价**。换机、卸载、清除应用数据或 Keystore 硬件密钥丢失后，主密码将无法直接解锁，
   必须用**恢复密钥**重置并重建硬件绑定。**恢复密钥丢失 = 数据不可恢复**，请务必在创建保险库时离线抄写保存。
4. **CBBX 备份可被离线爆破**。整库备份文件仅由备份创建时的主密码（或恢复密钥）保护，
   不依赖任何设备硬件——这也意味着拿到备份文件的人可以离线暴力猜密码。**必须使用强主密码**
   （内置策略：≥12 位、弱口令黑名单、明显模式拒绝、可选 20 位随机密码生成器）。
5. **自毁 / 加密销毁是显式开启的高级功能**。防篡改自毁与"删除密码"触发的加密销毁**不可恢复**，
   误判或误输的代价是数据永久丢失；它们是显式开启的高级选项，请充分理解后再启用。
   解锁失败策略默认档为「锁定」（需恢复密钥找回，不销毁数据），可自行调整。
6. **弱口令黑名单不等于不可猜**。通过密码策略 ≠ 密码不可被猜解；离线爆破的真实成本由
   Argon2id 参数与密码熵共同决定。

详细的威胁模型（在范围 / 不在范围）见 [SECURITY.md](SECURITY.md)。

---

## 构建指南摘要

**环境要求**

| 组件 | 版本 / 说明 |
|---|---|
| Flutter | 3.50.x（Dart ^3.14.2，见 `app/pubspec.yaml`） |
| Rust | 1.94+（`rust/cbx_core`、`rust/cbx_recover`） |
| Android SDK / NDK | SDK + NDK（交叉编译 `libcbx_core.so` 需 `rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android`） |
| JDK | 17 |
| Python 3 | 需 `pycryptodome`（完整性清单生成 / 校验） |
| apksigner | Android SDK build-tools（release 门禁校验签名） |

**快速开始（调试包与测试）**

```bash
# Flutter 测试（真实 FFI 测试需要宿主端 Rust 动态库，先编译内核）
cd app
flutter pub get
cd ..
cargo build --release --manifest-path rust/cbx_core/Cargo.toml
cd app
flutter test           # 动态库不在默认位置时可用 CBX_CORE_LIB 指定路径

# Rust 内核测试
cd ../rust/cbx_core
cargo test

# Android 内核交叉编译（生成 app/android/app/src/main/jniLibs/，构建 APK 前必须执行）
cd ../..
bash tools/build-rust-android.sh

# 调试构建（不涉及发布签名与完整性清单）
bash tools/build-apk.sh
```

**release 构建（严格流程）**

release **只允许**走封闭发布循环 `bash tools/build-apk.sh --release`
（构建 → 从 APK 生成完整性清单 → 再构建 → verify → 门禁）。
**严禁**用裸 `flutter build apk --release` 交付：它不会刷新随包完整性清单，陈旧清单会让
已安装用户在冷启动时被误判为篡改并触发保险库销毁（数据不可恢复）。
完整流程、密钥管理、版本号规则与门禁说明见 [CONTRIBUTING.md](CONTRIBUTING.md)。

Windows 离线备份恢复工具（`rust/cbx_recover`）的构建与用法见
[rust/cbx_recover/README.md](rust/cbx_recover/README.md)。

---

## 文档索引

[docs/README.md](docs/README.md) 提供全部设计文档的索引，包括功能清单、实施方案、
格式规格、安全加固设计、UI 动效设计与媒体播放策略。

---

## 许可证

本项目以 **GPL-3.0-or-later**（GNU General Public License v3.0 或任何后续版本）发布，
全文见 [LICENSE](LICENSE)。第三方依赖与随包二进制的许可信息见
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)；App 内「设置 → 关于 → 开源许可」
由 Flutter `LicenseRegistry` 自动展示全部依赖许可。

- 贡献指南：[CONTRIBUTING.md](CONTRIBUTING.md)
- 行为准则：[CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)
- 漏洞报告：[SECURITY.md](SECURITY.md)
- 版本历史：[CHANGELOG.md](CHANGELOG.md)
