# 常见弱口令黑名单数据（SecLists xato top-10k）

本目录是 CipherShield 新主密码准入（弱口令黑名单）的 **vendored 上游原始数据与许可证**。
运行时 App 不读取本目录、不运行 Python、不联网；本目录只用于生成与离线复现校验。

- 设计与算法说明：见本文 §3「归一化算法」与 §5「运行时匹配规则」。
- 运行时消费方：`app/lib/security/password_policy.dart`（同步二分 + 弱核心剥离）。
- 生成物：`app/lib/security/password_blacklist.g.dart`（**生成文件，请勿手改**）。
- 生成/校验脚本：`tools/gen_password_blacklist.py`（仅 Python 标准库、**完全离线**）。

## 1. 来源、固定快照与许可证

| 项 | 值 |
|---|---|
| 上游仓库 | `danielmiessler/SecLists` — https://github.com/danielmiessler/SecLists |
| 数据文件 | `Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt` |
| 固定 commit | `c205c36a445bff37f8e58a9ec829105cd4975c58`（2025-05-08；目录整理提交，文件内容与当时 master 一致） |
| 原始文件 URL | https://raw.githubusercontent.com/danielmiessler/SecLists/c205c36a445bff37f8e58a9ec829105cd4975c58/Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt |
| 许可证 URL | https://raw.githubusercontent.com/danielmiessler/SecLists/c205c36a445bff37f8e58a9ec829105cd4975c58/LICENSE |
| 本地文件名 | `xato-net-10-million-passwords-10000.txt` |
| 原始大小 | **76,497 B** |
| 原始 SHA-256 | `c63d5e4ccc31344d662583cc39ca4bd5bd20517ff1d24501f0c4e0c22d9b722a` |
| 原始行数 | **9,999 条非空行**（9,916 个原始唯一值），全 ASCII，LF 换行，末尾有换行 |
| 许可证 | **MIT**（SecLists 仓库根 `LICENSE`），Copyright (c) 2018 Daniel Miessler |
| 许可证文件 | `LICENSE.SecLists`（逐字节保留，1,072 B） |
| 许可证 SHA-256 | `3dbdc93d5f8829de0941744841730a09c106d0732e5ae0e98ca1d77be7ded66c` |

获取命令（已在 2026-12-20 实际下载并核对哈希；如上游不可用，`--check` 仍可完全离线运行）：

```powershell
curl.exe -sS -L -o tools/password_data/xato-net-10-million-passwords-10000.txt `
  "https://raw.githubusercontent.com/danielmiessler/SecLists/c205c36a445bff37f8e58a9ec829105cd4975c58/Passwords/Common-Credentials/xato-net-10-million-passwords-10000.txt"
curl.exe -sS -L -o tools/password_data/LICENSE.SecLists `
  "https://raw.githubusercontent.com/danielmiessler/SecLists/c205c36a445bff37f8e58a9ec829105cd4975c58/LICENSE"
```

### 许可说明与边界

- SecLists 以 **MIT** 分发其仓库；原始 xato 数据的逐文件许可未在仓库内单独给出。本项目按
  SecLists 的 MIT 许可 + 完整来源/commit/哈希声明落地；`LICENSE.SecLists` 为仓库 LICENSE 原文，
  已内嵌到 `app/lib/security/third_party_notices.dart` 并通过 Flutter `LicenseRegistry` 注册，
  可在「设置 → 关于 → 开源许可」查看。
- 数据来自公开泄露口令聚合（xato 10M 数据集的前 10,000 条），可能包含冒犯性词条；本项目只
  编译其**数字骨架**用于本地判定，不在 UI、日志、遥测或测试输出中展示原始弱口令条目。
- 黑名单只用于防常见弱值，**不承诺**覆盖长尾泄露、定向字典、个人信息、其他语言或未来新泄露。
  通过策略 ≠ 口令不可猜；真正的离线猜解成本仍由 Argon2id 参数与口令真实熵决定。

## 2. 文件清单

| 文件 | 说明 |
|---|---|
| `xato-net-10-million-passwords-10000.txt` | 上游原始数据（76,497 B，SHA-256 见上；**逐字节保留，不修改**） |
| `LICENSE.SecLists` | 上游仓库 MIT LICENSE 原文（1,072 B） |
| `README.md` | 本说明（来源/许可/算法/统计/复现/边界） |
| `../gen_password_blacklist.py` | 离线生成与 `--check` 校验脚本（仅标准库） |
| `../../app/lib/security/password_blacklist.g.dart` | 生成物：9,832 条排序 ASCII 骨架 `const List<String>` |

生成物本身**不包含**原始明文弱口令，只包含归一化后的数字/字母骨架与来源注释。

## 3. 归一化算法：`weak-skeleton-v1`

同一算法存在两份实现，**必须保持一致**：

- Python（生成物来源）：`tools/gen_password_blacklist.py` 的 `fold_width` / `weak_skeleton` / `build_skeletons`；
- Dart（运行时匹配）：`app/lib/security/password_policy.dart` 的 `_foldWidth` / `_weakSkeleton` / `_matchesCommonPassword`。

按 **Unicode 码点**逐字符处理（不是 UTF-16 code unit）：

1. **全角/半角折叠**：`U+FF01–U+FF5E` 每个减 `0xFEE0` 映射为 ASCII `!`–`~`；`U+3000` 映射为
   空格 `U+0020`。其余不做 NFKC。
2. **小写**：对折叠后的串执行 `toLowerCase()`（数据表全 ASCII；候选中的非 ASCII 大小写不做
   额外 locale 映射）。
3. **逐码点映射**（同时产生等长 `strippable` 标记；该标记只在运行时匹配用，不写入生成物）：
   - leet 标点 → 数字骨架：`@→4`、`$→5`、`!→1`、`|→1`；`strippable = true`（“标点派生”）。
   - 字母 → 数字骨架：`a→4`、`b→8`、`e→3`、`g→9`、`i→1`、`l→1`、`o→0`、`s→5`、`t→7`、
     `z→2`；`strippable = false`。其余字母保留。
   - ASCII 数字 `0–9`：保留；`strippable = true`（“真实数字”）。
   - 分隔符/标点/空白：**丢弃**。范围：`U+0000–U+0020`、`U+007F`、`U+0021–U+002F`、
     `U+003A–U+0040`、`U+005B–U+0060`、`U+007B–U+007E`、`U+2000–U+206F`、`U+3000–U+303F`
     （先做宽窄折叠，因此全角标点已在 ASCII 范围内；leet 符号/数字/字母在上面的分支优先处理）。
   - 其余非 ASCII 码点（汉字、emoji 等）：保留；`strippable = false`。

**为什么用“字母 → 数字”骨架**：无需枚举 `2^数字位` 的 leet 变体；`password`、`p@ssw0rd`、
`P@ssw0rd`、`pa55word` 都落到同一骨架。`strippable` 用来区分“真实数字/leet 标点”与
“字母映射来的数字”，从而只剥离首尾真正的数字/标点后缀，不会把 `football` 里的 `b,a,l,l`
误当数字后缀。

### 生成步骤

1. 校验 `xato-net-10-million-passwords-10000.txt` 的 SHA-256、ASCII/UTF-8 可解码、非空行数 = 9,999；
   校验 `LICENSE.SecLists` 的 SHA-256。
2. 每一行做 `weak_skeleton`；丢弃骨架长度 `<3` 的项。
3. 去重、按 ASCII 码点升序排序（Python `sorted`；Dart `String.compareTo` 对 ASCII 一致）。
4. 断言统计与期望一致（见下）；渲染为 Dart `const List<String>`（每项一行、尾逗号，符合
   `dart format` 稳定输出），写入 `app/lib/security/password_blacklist.g.dart`。
5. `--check` 只重算并与现有生成文件**逐字节**比对，不写盘；不一致非零退出。

## 4. 生成结果（`weak-skeleton-v1`）

| 指标 | 值 |
|---|---|
| 原始行 | 9,999 非空行（9,916 个原始唯一值） |
| 原始唯一骨架 | 9,834 个（去重后） |
| 最终条目（过滤骨架长度 `<3`：`''`、`fk`） | **9,832 条** |
| 骨架总字符 | **65,411**（平均 6.65 字符） |
| 最短 / 最长骨架 | 3 / **16** |
| 首条 / 末条 | `'0000'` / `'yyyyyyyy'` |
| 字符集 | 纯 ASCII |
| 条目内容 SHA-256（以 `\n` 连接骨架） | `2117603e3ff1633435fb39c74e093dcf47c12d91d7b19dc24999649f9c2b3782` |
| 生成文件 `password_blacklist.g.dart` 大小 | **126,344 B** |
| 生成文件 SHA-256 | `7966c17fda42b7c34bdb96503f77e192604c281d662e2a54573d2a7067b432ac` |
| 生成脚本 `gen_password_blacklist.py` SHA-256 | `f17b01e1802b0bb82b6b39d4e09d2ccdae2abd8c76d9a0e67f77f1f81f650807` |

> 若未来因实现偏差导致数字不符，先核查映射/范围是否与 §3 一致，**不要直接修改脚本里的期望值**。

在仓库根目录执行：

```powershell
python tools/gen_password_blacklist.py            # 重新生成生成物（写盘）
python tools/gen_password_blacklist.py --check    # 只校验，不写盘；不一致非零退出
```

要求 Python 3.8+，仅标准库；**不联网**。App 构建不依赖 Python；`--check` 属于校验/CI 门禁。

## 5. 运行时匹配规则（`password_policy.dart`）

数据表只提供“排序骨架集合”；匹配逻辑在 Dart 侧（算法定义见 §3）：

1. 对候选 `p` 做宽窄折叠 + 小写；若其中 ASCII 字母/数字个数 `<4` → **跳过黑名单**（防止纯符号
   串 `!@#$%^&*+-=?` 的骨架 `145` 恰好命中表项而被误杀；全角弱口令折叠后正常计入，仍会命中）。
2. `weakSkeleton(p)` 的骨架**精确命中**排序表 → `commonPassword`。
3. **弱核心规则**（仅当折叠后 `p` 含至少一个 ASCII 字母时启用；纯数字只做精确匹配，避免 16 位
   随机数字因首尾剥离命中某个数字子串）：
   - 允许反复剥离骨架**开头或结尾**连续 `strippable == true` 的字符（真实数字或 `@,$,!,|`）；
   - 可先剥开头一段、再剥结尾一段（覆盖所有首/尾剥离量组合）；
   - 每次剥离后剩余长度 `≥3` 且命中排序表 → `commonPassword`；
   - 遇到不可剥离字符即停止；**不做任意子串扫描**。
4. 均未命中 → 非弱口令，继续后续/通过。

例：`password1234` → 骨架 `p455w0rd1234`，尾部真实数字 `1234` 剥离后 `p455w0rd` 命中；
`P@ssw0rd1234`、`Ｐ＠ｓｓｗ０ｒｄ１２３４`、`p-a-s-s-w-o-r-d-1-2-3-4`、`PASSWORD1234` 同骨架路径；
`2026password` → 剥离前导 `2026` 命中 `p455w0rd`；`football1234` → 剥离 `1234` 命中 `f0078411`；
`purpletest42`、`passwordtest2026`、`mypasswordbook2026` 不命中（已知边界，只做整体/首尾剥离）。

## 6. 更新流程（如未来更换数据）

1. 替换 `tools/password_data/` 两个文件；更新 `README.md` 的来源/commit/哈希/许可说明。
2. 更新 `tools/gen_password_blacklist.py` 顶部的 `SOURCE_COMMIT` / `SOURCE_URL` / `LICENSE_URL` /
   `SOURCE_SHA256` / `LICENSE_SHA256` / `SOURCE_LINE_COUNT`（以及条目数/统计期望）。
3. 运行 `python tools/gen_password_blacklist.py` 重新生成并审阅 diff；运行 `--check`。
4. 若需要，同步 `app/lib/security/third_party_notices.dart` 的说明与 `--check` 的文档门禁。
5. 重新跑策略/生成器/UI 测试与 `flutter analyze --no-pub`。

## 7. 已知边界

- 归一化有意简化：不做完整 NFKC/NFKD、Unicode 大小写折叠、重音去除、同形异义字符归一、
  grapheme cluster 归一；只覆盖全角 ASCII、ASCII 小写、有限 leet 与显式标点范围。
- 只覆盖 xato top-10k 的骨架及其首尾数字/标点剥离；不覆盖任意子串、长尾泄露、定向字典、
  其他语言、键盘布局变体（AZERTY/Dvorak）、未来新泄露。
- `passwordtest2026`、`purpletest42` 等“词根 + 普通词”不命中；靠强度提示 + Argon2id。
- 策略与黑名单只在 Dart 应用层执行；Rust/FFI 不强制新策略（旧库兼容需要）。拥有代码执行能力
  的本机攻击者可绕过；不是对抗 root/Frida 的安全边界。
- 通过策略 ≠ 不可猜；强度“强”只是长度/多样性启发式，不是安全证明或熵测量。
