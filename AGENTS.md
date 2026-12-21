# 项目协作规则（人类与 AI 贡献者均适用）

密盾 CipherShield 是 GPL-3.0-or-later 的 Android 本地加密保险库。
本文件是**协作纪律**：任何改动（人工提交或 AI 生成）都必须遵守。
更完整的贡献流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 1. 协作前先划分改动范围

- 动手前先明确本次改动涉及的**文件范围**，多人/多任务并行时避免同时改同一文件。
- 只改与本次目标直接相关的文件；发现范围外的问题**不要顺手修改**，
  记录下来在 PR 描述或 Issue 中说明，由维护者统一安排。
- 不要提交构建产物、密钥、真实数据或设备导出物（清单见 [CONTRIBUTING.md](CONTRIBUTING.md) 第 3 节）。

## 2. 版本号规则

版本号写在 `app/pubspec.yaml` 的 `version:`（`versionName+versionCode`）：

1. **每次修改代码后的构建都必须提升版本号**，不允许用同一版本号重复交付。
2. 小更新 / 修复：升小版本，如 `2.4.0+18` → `2.4.1+19`；
   大更新（架构调整、重大功能或不兼容变更）：升大版本，如 `2.4.x` → `3.0.0+N`。
3. 每次构建 `+N`（Android `versionCode`）**必须递增**（Android 禁止降级覆盖安装）。
4. 构建完成后必须核对 APK 的实际 `versionCode` / `versionName` 与 `pubspec.yaml` 一致，
   并在交付说明里写明版本号。
5. 普通文档/测试改动不强制递增；**发布构建必升版本**。

## 3. 发布构建只允许封闭循环

- 只允许用封闭发布循环：`bash tools/build-apk.sh --release`
  （内部调用 `tools/build-release-apk.sh`）：构建 → 从 APK 生成完整性清单 → 再构建 → verify → 门禁。
- **禁止用裸 `flutter build apk --release` / `flutter run --release` 作为交付包**：
  它不会刷新 `assets/integrity.json` 全量清单。release 开启了严格完整性校验
  （`INTEGRITY_STRICT=true`），**陈旧清单会让已安装用户在冷启动时被判定为篡改并自动销毁保险库**
  （用户需重新设置密码、数据不可恢复）。
- 交付前必须确认两道门禁均通过：

  ```bash
  python tools/gen-integrity.py verify <apk>
  bash tools/check-release-apk.sh <apk>
  ```

## 4. 质量门禁

改动完成后，与改动相关的检查必须全部通过：

- `flutter analyze` 0 issue；`flutter test` 全部通过；
- `cargo test`（`rust/cbx_core`、`rust/cbx_recover`）全部通过；
- 涉及完整性清单逻辑时：`python tools/test_gen_integrity.py` 通过；
- 涉及 CBOX/CBBX/`vault.meta` 格式时：同步更新
  [docs/03-格式规格（M0实现版）.md](docs/03-格式规格（M0实现版）.md) 并补向量/属性测试。

## 5. 安全底线（改动时不得违反）

- 明文不落盘：解密字节只允许存在于内存流中；日志不记录文件名/备注/路径/用户输入/密钥材料。
- 密钥材料（keystore、`*.pem`、`*.key`、`key.properties`）绝不入库。
- 破坏性处置（自毁 / 加密销毁 / 失败销毁）必须显式开启、默认关闭，且只对确凿证据触发；
  任何误判都会永久销毁用户数据。
- 密钥只在 Rust 侧存在，Dart 只持有不透明会话句柄；不要新增任何把密钥/明文暴露给 Dart 或日志的路径。
- 兼容用户数据：格式改动视为不兼容大改，必须给出迁移/恢复方案。

## 6. 文档同步

- 用户可见的行为变化写入 [CHANGELOG.md](CHANGELOG.md) 的 `[Unreleased]`；
- 新增/改动设计文档同步更新 [docs/README.md](docs/README.md) 索引；
- 文档中不出现本地绝对路径、真实设备信息、个人联系方式或未公开的内部过程。
