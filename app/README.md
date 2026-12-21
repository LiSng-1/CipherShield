# app · CipherShield Flutter 工程

密盾 CipherShield 的 Android 客户端（Flutter UI + Dart FFI ↔ Rust `cbx_core` 加密内核）。

- 项目介绍与功能列表：见 [根目录 README](../README.md)。
- 构建环境、测试与 release 封闭发布循环：见 [CONTRIBUTING.md](../CONTRIBUTING.md)。
- 设计与格式文档：见 [docs/README.md](../docs/README.md)。

## 快速开始

```bash
flutter pub get
flutter analyze     # 必须 0 issue
flutter test        # 必须全部通过
```

调试构建请在仓库根目录使用 `bash tools/build-apk.sh`；
**release 交付必须走 `bash tools/build-apk.sh --release` 封闭发布循环**，
禁止裸 `flutter build apk --release`（原因见 CONTRIBUTING.md「Release 构建」）。

## 目录速览

| 目录 | 内容 |
|---|---|
| `lib/ui/` | 页面、覆盖层、手势层与设计系统（`ds/`、主题、动效） |
| `lib/data/` | 状态管理、控制器与数据模型 |
| `lib/bridge/` | Dart FFI 与原生 MethodChannel 桥 |
| `lib/security/` | 完整性、防篡改、密码策略、硬件绑定等安全逻辑 |
| `android/` | Manifest、伪装壳 alias、原生 Kotlin 通道与服务 |
| `test/` | Dart 单测 / Widget 测试 |

版本号规则、密钥配置与发布门禁见 [CONTRIBUTING.md](../CONTRIBUTING.md)。
