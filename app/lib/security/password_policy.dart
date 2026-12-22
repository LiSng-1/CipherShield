/// 主密码准入策略（Step 2，P0-2 修订）。
///
/// 只约束“新建 / 修改主密码”；解锁既有保险箱、恢复密钥、胁迫/删除密码均不调用
/// 本文件的新策略，旧库 8–11 位（乃至黑名单旧值）仍可解锁。真正的离线猜解成本由
/// Argon2id 参数与口令熵决定，本策略只提高“新设口令”的下限。
///
/// 层次：
/// - 硬策略（拒绝）：[evaluateNewMasterPassword] 是唯一入口；顺序与文案见设计评审 §2.1/§3.4。
/// - 强度（仅提示）：[assessMasterPassword] 的 `strength/band/label`，不参与任何放行判定。
/// - 归一化只用于判定，绝不改写真实密码（传给 Rust 的字节始终是用户原始输入）。
///
/// 文案经 `gL10n` 取本地化（docs/20 §5 数据层模式）：无 context，未同步
/// （启动首帧前/纯单测）时回退中文原文，与 arb 模板值逐字一致。
library;

import '../l10n/l10n.dart';
import 'password_blacklist.g.dart';

/// 主密码最低长度（Unicode 码点，中文等非 ASCII 字符也按 1 个码点计）。
const int kMinMasterPasswordLength = 12;

/// 胁迫密码最低长度。它要便于被胁迫时快速输入，但过短容易被离线猜出
/// "这是胁迫密码"，因此不再允许 4 位这种明显低于主密码安全等级的设置。
/// 主密码的新策略不外溢到胁迫/删除密码。
const int kMinDuressPasswordLength = 8;

/// 纯数字口令的放行阈值：`compact` 全为 ASCII 数字且长度 <16 拒绝；≥16 允许但强度封顶“一般”。
const int kMinLongDigitsOnlyLength = 16;

/// 有效紧凑内容下限：去掉空白/分隔符后不足 6 个码点视为“填充凑长度”。
const int kMinEffectivePatternLength = 6;

int masterPasswordLength(String password) => password.runes.length;

/// 仅长度谓词（保留给旧测试/诊断）。**不再是完整准入门槛**，新代码不得只调用它放行。
bool meetsMasterPasswordMinimum(String password) =>
    masterPasswordLength(password) >= kMinMasterPasswordLength;

/// 硬策略拒绝原因。`null` 表示通过。
enum MasterPasswordIssue {
  empty,
  tooShort,
  tooFewEffective,
  allSame,
  dominantCharacter,
  repeatedPattern,
  sequentialRun,
  keyboardWalk,
  shortDigitsOnly,
  commonPassword,
}

/// 硬策略结果：`issue == null` 即通过（此时 [message] 为空串）。
class MasterPasswordPolicyResult {
  const MasterPasswordPolicyResult({this.issue, required this.message});

  final MasterPasswordIssue? issue;
  final String message;

  bool get accepted => issue == null;
}

/// 强度档位。仅为展示提示，不参与 gating。
enum PasswordStrengthBand { rejected, weak, fair, strong }

/// 策略 + 强度统一评估结果（Setup 与 ChangePassword 两页共用同一口径）。
class MasterPasswordAssessment {
  const MasterPasswordAssessment({
    required this.policy,
    required this.strength,
    required this.band,
    required this.strengthLabel,
  });

  final MasterPasswordPolicyResult policy;

  /// 0..1；策略拒绝时为 0。
  final double strength;
  final PasswordStrengthBand band;

  /// '不符合要求' / '弱' / '一般' / '强'。
  final String strengthLabel;

  bool get accepted => policy.accepted;
}

// ---------------------------------------------------------------------------
// 归一化辅助
// ---------------------------------------------------------------------------

/// 全角 ASCII（U+FF01–U+FF5E）折叠为半角；U+3000 折叠为空格。其余码点不动。
String _foldWidth(String text) {
  final StringBuffer sb = StringBuffer();
  for (final int cp in text.runes) {
    if (cp >= 0xFF01 && cp <= 0xFF5E) {
      sb.writeCharCode(cp - 0xFEE0);
    } else if (cp == 0x3000) {
      sb.writeCharCode(0x20);
    } else {
      sb.writeCharCode(cp);
    }
  }
  return sb.toString();
}

/// 先宽窄折叠、再小写（与设计 §2.3.4 / §2.4 一致）。
String _foldedLower(String password) => _foldWidth(password).toLowerCase();

bool _isAsciiDigit(int cp) => cp >= 0x30 && cp <= 0x39;

bool _isAsciiLetter(int cp) =>
    (cp >= 0x41 && cp <= 0x5A) || (cp >= 0x61 && cp <= 0x7A);

/// 分隔符/标点/空白（丢弃，不进弱口令骨架）。
/// 范围：U+0000–U+0020、U+007F、U+0021–U+002F、U+003A–U+0040、
/// U+005B–U+0060、U+007B–U+007E、U+2000–U+206F、U+3000–U+303F。
/// 入口映射（leet 符号/数字/字母）在调用前优先处理，因此 @ $ ! | 不会被这里丢弃。
bool _isDroppedSymbol(int cp) =>
    cp <= 0x20 ||
    cp == 0x7F ||
    (cp >= 0x21 && cp <= 0x2F) ||
    (cp >= 0x3A && cp <= 0x40) ||
    (cp >= 0x5B && cp <= 0x60) ||
    (cp >= 0x7B && cp <= 0x7E) ||
    (cp >= 0x2000 && cp <= 0x206F) ||
    (cp >= 0x3000 && cp <= 0x303F);

/// `patternCompact` 额外删除的显式分隔符（宽窄折叠后处理；其他符号保留）。
bool _isPatternSeparator(int cp) {
  switch (cp) {
    case 0x2D: // -
    case 0x5F: // _
    case 0x2E: // .
    case 0x2C: // ,
    case 0x3B: // ;
    case 0x3A: // :
    case 0x2F: // /
    case 0x5C: // \
    case 0x7C: // |
    case 0x27: // '
    case 0x22: // "
    case 0x60: // `
    case 0x7E: // ~
      return true;
  }
  // 其余空白按 Unicode White_Space 处理（含 U+00A0、制表符、换行等）。
  return String.fromCharCode(cp).trim().isEmpty;
}

/// 仅用于模式判定的紧凑串：宽窄折叠 → 小写 → 删除空白与分隔符；不做 leet 映射。
String _patternCompact(String password) {
  final String folded = _foldedLower(password);
  final StringBuffer sb = StringBuffer();
  for (final int cp in folded.runes) {
    if (_isPatternSeparator(cp)) continue;
    sb.writeCharCode(cp);
  }
  return sb.toString();
}

// 弱口令骨架映射（仅用于黑名单匹配；绝不作为实际密码/派生输入/持久化内容）。
const Map<String, String> _leetToDigit = <String, String>{
  '@': '4',
  r'$': '5',
  '!': '1',
  '|': '1',
};
const Map<String, String> _letterToDigit = <String, String>{
  'a': '4',
  'b': '8',
  'e': '3',
  'g': '9',
  'i': '1',
  'l': '1',
  'o': '0',
  's': '5',
  't': '7',
  'z': '2',
};

class _WeakSkeleton {
  const _WeakSkeleton(this.value, this.strippable);

  /// 归一化后的骨架串。
  final String value;

  /// 与 [value] 的码点一一对应：true 表示真实数字或 leet 标点派生数字，可被首尾剥离。
  final List<bool> strippable;
}

/// 弱口令骨架（weak-skeleton-v1）：全角折叠 → 小写 → 逐码点映射/丢弃。
/// 与 `tools/gen_password_blacklist.py` 的 `weak_skeleton` 必须保持一致。
_WeakSkeleton _weakSkeleton(String password) {
  final String folded = _foldedLower(password);
  final StringBuffer sb = StringBuffer();
  final List<bool> strippable = <bool>[];
  for (final int cp in folded.runes) {
    final String ch = String.fromCharCode(cp);
    final String? leet = _leetToDigit[ch];
    if (leet != null) {
      sb.write(leet);
      strippable.add(true);
      continue;
    }
    final String? mapped = _letterToDigit[ch];
    if (mapped != null) {
      sb.write(mapped);
      strippable.add(false);
      continue;
    }
    if (_isAsciiDigit(cp)) {
      sb.writeCharCode(cp);
      strippable.add(true);
      continue;
    }
    if (_isDroppedSymbol(cp)) continue;
    // 其余非 ASCII 码点（汉字/emoji 等）保留，不可剥离。
    sb.writeCharCode(cp);
    strippable.add(false);
  }
  return _WeakSkeleton(sb.toString(), strippable);
}

/// 排序常量表同步二分查找（String.compareTo 对 ASCII 与码点序一致）。
bool _isCommonSkeleton(String skeleton) {
  int lo = 0;
  int hi = kCommonPasswordSkeletons.length - 1;
  while (lo <= hi) {
    final int mid = (lo + hi) >> 1;
    final int cmp = kCommonPasswordSkeletons[mid].compareTo(skeleton);
    if (cmp == 0) return true;
    if (cmp < 0) {
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return false;
}

/// 黑名单匹配：精确命中，或（含 ASCII 字母时）剥离首/尾可剥离数字后剩余长度 ≥3 的弱核心命中。
///
/// 防误伤：
/// - 宽窄折叠后 ASCII 字母/数字 <4 → 跳过（纯符号串骨架可能恰为数字表项，如
///   `!@#$%^&*+-=?` → `145`；全角弱口令折叠后正常计入，故仍会命中）。
/// - 弱核心剥离仅对含 ASCII 字母的候选启用，纯数字（如 16 位随机数）只做精确匹配。
/// - 只做首/尾整体剥离，不做任意子串扫描；遇到不可剥离字符即停止。
bool _matchesCommonPassword(String password) {
  final String folded = _foldedLower(password);
  int asciiAlnum = 0;
  bool hasAsciiLetter = false;
  for (final int cp in folded.runes) {
    if (_isAsciiDigit(cp)) {
      asciiAlnum++;
    } else if (_isAsciiLetter(cp)) {
      asciiAlnum++;
      hasAsciiLetter = true;
    }
  }
  if (asciiAlnum < 4) return false;

  final _WeakSkeleton sk = _weakSkeleton(password);
  final String skeleton = sk.value;
  final List<int> runes = skeleton.runes.toList(growable: false);
  final int n = runes.length;
  if (_isCommonSkeleton(skeleton)) return true;
  if (!hasAsciiLetter) return false;

  int lead = 0;
  while (lead < n && sk.strippable[lead]) {
    lead++;
  }
  int trail = 0;
  while (trail < n - lead && sk.strippable[n - 1 - trail]) {
    trail++;
  }
  // 可先剥开头一段、再剥结尾一段；i/j 覆盖所有可能剥离量（含 0）。
  for (int i = 0; i <= lead; i++) {
    for (int j = 0; j <= trail; j++) {
      if (n - i - j < 3) continue;
      final String rest = String.fromCharCodes(runes.sublist(i, n - j));
      if (_isCommonSkeleton(rest)) return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// 模式规则（P1–P6）
// ---------------------------------------------------------------------------

bool _allSame(List<int> runes) {
  for (int i = 1; i < runes.length; i++) {
    if (runes[i] != runes[0]) return false;
  }
  return true;
}

/// 单字符占比 ≥50%（`maxCount * 2 >= n`，含等号）。
bool _dominantCharacter(List<int> runes) {
  final Map<int, int> counts = <int, int>{};
  int maxCount = 0;
  for (final int cp in runes) {
    final int c = (counts[cp] ?? 0) + 1;
    counts[cp] = c;
    if (c > maxCount) maxCount = c;
  }
  return maxCount * 2 >= runes.length;
}

/// 整串是某个短块（1 ≤ p ≤ n/2 且 n % p == 0）重复 ≥2 次。
bool _isRepeatedPattern(List<int> runes) {
  final int n = runes.length;
  for (int p = 1; p * 2 <= n; p++) {
    if (n % p != 0) continue;
    bool ok = true;
    for (int i = p; i < n; i++) {
      if (runes[i] != runes[i % p]) {
        ok = false;
        break;
      }
    }
    if (ok) return true;
  }
  return false;
}

/// 整串只含 ASCII 数字或只含 ASCII 小写字母，相邻码点在字母表上循环 +1 或 -1。
/// 允许 9→0、z→a 回绕；混合字符集/中途变向不算。
bool _isSequentialRun(List<int> runes) {
  final int n = runes.length;
  if (n < 3) return false;
  bool digits = true;
  bool lower = true;
  for (final int cp in runes) {
    if (!_isAsciiDigit(cp)) digits = false;
    if (cp < 0x61 || cp > 0x7A) lower = false;
  }
  if (!digits && !lower) return false;
  final int mod = digits ? 10 : 26;
  final int step = (runes[1] - runes[0]) % mod; // Dart 的 % 结果非负
  if (step != 1 && step != mod - 1) return false;
  for (int i = 2; i < n; i++) {
    if ((runes[i] - runes[i - 1]) % mod != step) return false;
  }
  return true;
}

/// QWERTY 键盘走位模板（显式常量，不依赖系统键盘布局；字母已小写）。
const List<String> _keyboardTemplates = <String>[
  'qwertyuiopasdfghjklzxcvbnm', // 横排行
  'qazwsxedcrfvtgbyhnujmikolp', // 竖列
  '1qaz2wsx3edc4rfv5tgb6yhn7ujm8ik9ol0p', // 数字+竖列
];

/// 整体是模板或其逆序的连续子串（模板重复一遍以允许回绕）。
bool _isKeyboardWalk(List<int> runes) {
  if (runes.length < 3) return false;
  final String compact = String.fromCharCodes(runes);
  for (final String template in _keyboardTemplates) {
    if ((template + template).contains(compact)) return true;
    final String reversed = String.fromCharCodes(
      template.runes.toList(growable: false).reversed,
    );
    if ((reversed + reversed).contains(compact)) return true;
  }
  return false;
}

bool _allDigits(List<int> runes) {
  if (runes.isEmpty) return false;
  for (final int cp in runes) {
    if (!_isAsciiDigit(cp)) return false;
  }
  return true;
}

// ---------------------------------------------------------------------------
// 公开 API
// ---------------------------------------------------------------------------

/// 把调用方传入的中文 label（'主密码' / '新密码'）映射为当前语言的显示词。
/// 调用方在 scope 外保持中文入参；本函数只在 gL10n 可用时替换为本地化词。
String _localizedLabel(String label) {
  final AppLocalizations? l = gL10n;
  if (l == null) return label;
  if (label == '新密码') return l.security_label_new_password;
  if (label == '主密码') return l.security_label_master_password;
  return label;
}

String _messageFor(MasterPasswordIssue issue, String label) {
  final AppLocalizations? l = gL10n;
  final String name = _localizedLabel(label);
  switch (issue) {
    case MasterPasswordIssue.empty:
      return l?.security_policy_empty(name) ?? '请输入$label';
    case MasterPasswordIssue.tooShort:
      return l?.security_policy_too_short(name, kMinMasterPasswordLength) ??
          '$label至少 $kMinMasterPasswordLength 位';
    case MasterPasswordIssue.tooFewEffective:
      return l?.security_policy_too_few_effective ??
          '密码中有效字符过少，请减少空格或分隔符';
    case MasterPasswordIssue.allSame:
      return l?.security_policy_all_same ??
          '密码几乎只有一个字符，请使用更随机的组合';
    case MasterPasswordIssue.dominantCharacter:
      return l?.security_policy_dominant_character ??
          '密码中同一字符占比过高，请使用更随机的组合';
    case MasterPasswordIssue.repeatedPattern:
      return l?.security_policy_repeated_pattern ??
          '密码是重复的短片段，请使用更随机的组合';
    case MasterPasswordIssue.sequentialRun:
      return l?.security_policy_sequential_run ??
          '密码是明显的连续升序或降序，请换一个更随机的密码';
    case MasterPasswordIssue.keyboardWalk:
      return l?.security_policy_keyboard_walk ??
          '密码是常见的键盘走位序列，请换一个更随机的密码';
    case MasterPasswordIssue.shortDigitsOnly:
      return l?.security_policy_short_digits_only ??
          '纯数字密码太短，容易被猜中；请加入字母或使用生成器';
    case MasterPasswordIssue.commonPassword:
      return l?.security_policy_common_password ??
          '密码过于常见（包括简单的变形），请换一个或使用生成器';
  }
}

MasterPasswordPolicyResult _reject(MasterPasswordIssue issue, String label) =>
    MasterPasswordPolicyResult(
      issue: issue,
      message: _messageFor(issue, label),
    );

/// 新主密码的唯一硬策略入口。通过返回 `issue == null`、`message == ''`。
///
/// [label] 仅影响 `empty` / `tooShort` 文案（'主密码' / '新密码'），其余文案固定。
/// 判定顺序（设计评审 §2.1）：
/// 空 → 原始码点 <12 → 紧凑长度 <6 → 全同 → 单字符 ≥50% → 周期重复 →
/// 循环升降序 → 键盘走位 → 纯数字 <16 → 黑名单（精确 + 弱核心首尾剥离）→ 通过。
MasterPasswordPolicyResult evaluateNewMasterPassword(
  String password, {
  String label = '主密码',
}) {
  if (password.isEmpty) return _reject(MasterPasswordIssue.empty, label);
  if (password.runes.length < kMinMasterPasswordLength) {
    return _reject(MasterPasswordIssue.tooShort, label);
  }

  final String compact = _patternCompact(password);
  final List<int> runes = compact.runes.toList(growable: false);
  if (runes.length < kMinEffectivePatternLength) {
    return _reject(MasterPasswordIssue.tooFewEffective, label);
  }
  if (_allSame(runes)) return _reject(MasterPasswordIssue.allSame, label);
  if (_dominantCharacter(runes)) {
    return _reject(MasterPasswordIssue.dominantCharacter, label);
  }
  if (_isRepeatedPattern(runes)) {
    return _reject(MasterPasswordIssue.repeatedPattern, label);
  }
  if (_isSequentialRun(runes)) {
    return _reject(MasterPasswordIssue.sequentialRun, label);
  }
  if (_isKeyboardWalk(runes)) {
    return _reject(MasterPasswordIssue.keyboardWalk, label);
  }
  if (_allDigits(runes) && runes.length < kMinLongDigitsOnlyLength) {
    return _reject(MasterPasswordIssue.shortDigitsOnly, label);
  }
  if (_matchesCommonPassword(password)) {
    return _reject(MasterPasswordIssue.commonPassword, label);
  }
  return const MasterPasswordPolicyResult(message: '');
}

/// 兼容入口：返回错误文案；`null` 表示通过（语义已升级为完整硬策略）。
String? validateNewMasterPassword(String password) {
  final MasterPasswordPolicyResult result = evaluateNewMasterPassword(password);
  return result.accepted ? null : result.message;
}

/// 策略 + 强度统一评估。强度仅为提示，不参与 gating；拒绝时 strength=0、band=rejected。
///
/// 通过时（设计评审 §2.5）：
/// `score = clamp(0.16 + 0.035 * clamp(n-12, 0, 20) + 0.02 * clamp(d, 0, 12), 0, 1)`，
/// 其中 `n = 原始码点长度`、`d = patternCompact 的不同字符数`（小写后）。
/// `<0.35` 弱 / `<0.65` 一般 / 否则强；合法纯数字（只可能 ≥16 位）封顶 `fair` 且 score ≤0.64。
MasterPasswordAssessment assessMasterPassword(
  String password, {
  String label = '主密码',
}) {
  final MasterPasswordPolicyResult policy = evaluateNewMasterPassword(
    password,
    label: label,
  );
  if (!policy.accepted) {
    return MasterPasswordAssessment(
      policy: policy,
      strength: 0,
      band: PasswordStrengthBand.rejected,
      strengthLabel: gL10n?.security_strength_rejected ?? '不符合要求',
    );
  }

  final int n = password.runes.length;
  final String compact = _patternCompact(password);
  final int d = compact.runes.toSet().length;
  final int lengthUnits = (n - kMinMasterPasswordLength).clamp(0, 20);
  final int diversityUnits = d.clamp(0, 12);
  double score = (0.16 + 0.035 * lengthUnits + 0.02 * diversityUnits).clamp(
    0.0,
    1.0,
  );

  PasswordStrengthBand band;
  if (score < 0.35) {
    band = PasswordStrengthBand.weak;
  } else if (score < 0.65) {
    band = PasswordStrengthBand.fair;
  } else {
    band = PasswordStrengthBand.strong;
  }
  // 合法纯数字（≥16 位）：强度封顶“一般”，score 不超过 0.64，标签最多“一般”。
  if (_allDigits(compact.runes.toList(growable: false))) {
    if (score > 0.64) score = 0.64;
    band = PasswordStrengthBand.fair;
  }

  final String strengthLabel = switch (band) {
    PasswordStrengthBand.rejected =>
      gL10n?.security_strength_rejected ?? '不符合要求',
    PasswordStrengthBand.weak => gL10n?.security_strength_weak ?? '弱',
    PasswordStrengthBand.fair => gL10n?.security_strength_fair ?? '一般',
    PasswordStrengthBand.strong => gL10n?.security_strength_strong ?? '强',
  };
  return MasterPasswordAssessment(
    policy: policy,
    strength: score,
    band: band,
    strengthLabel: strengthLabel,
  );
}

/// 兼容入口：仅返回强度分数（0..1；策略拒绝时 0）。不参与 gating。
double masterPasswordStrength(String password) =>
    assessMasterPassword(password).strength;
