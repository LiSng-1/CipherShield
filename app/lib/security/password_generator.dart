/// 强口令生成器（Step 2，P0-2 修订）：`Random.secure()` + 64 字符无歧义字母表 +
/// 32 位拒绝采样 + 四类齐全 + 生成后过主密码策略。
///
/// 纯 Dart（不依赖 Flutter），可单独单测。安全边界：
/// - 只依赖平台 `Random.secure()`；不可用时直接抛出，**不回退**到可预测随机源。
/// - 默认 20 位、名义 120 bit；四类覆盖条件化后约 119.845 bit（见
///   [generatedPasswordEntropyBits]）；再经策略过滤的熵损失可忽略（几乎不发生）。
/// - 不展示明文；明文唯一出口由 UI 的显式“复制密码”按钮负责（见设计评审 §4.2）。
library;

import 'dart:math' as math;

import 'password_policy.dart';

/// 默认生成长度（20 位）。
const int kGeneratedPasswordLength = 20;

/// 允许的生成长度范围（UI 不暴露选择器；供单测/未来扩展）。
const int kMinGeneratedPasswordLength = 12;
const int kMaxGeneratedPasswordLength = 64;

/// 64 字符无歧义字母表：23 小写 + 23 大写 + 8 数字 + 10 符号。
/// 去掉 0/O/o、1/l/I/i 等易混字符，以及引号/空格/反斜杠/竖线/括号等易出错字符。
const String kGenLower = 'abcdefghjkmnpqrstuvwxyz'; // 23；去掉 i,l,o
const String kGenUpper = 'ABCDEFGHJKMNPQRSTUVWXYZ'; // 23；去掉 I,L,O
const String kGenDigits = '23456789'; // 8；去掉 0,1
const String kGenSymbols = r'!@#$%&*+-='; // 10
const String kGenAlphabet = '$kGenLower$kGenUpper$kGenDigits$kGenSymbols'; // 64

/// 单次 [PasswordGenerator.generate] 的最大尝试次数；耗尽抛 [StateError]，
/// 绝不返回不合规/不安全随机的值。
const int kGenPasswordMaxAttempts = 64;

/// 可注入的 32 位随机源（0..0xFFFFFFFF，含两端），便于确定性测试。
abstract interface class PasswordRandomSource {
  int nextUint32();
}

/// 生产随机源：`Random.secure()` 的两个独立 16 位采样拼成 32 位。
class SecurePasswordRandomSource implements PasswordRandomSource {
  SecurePasswordRandomSource() : _random = math.Random.secure();

  final math.Random _random;

  @override
  int nextUint32() =>
      (_random.nextInt(1 << 16) << 16) | _random.nextInt(1 << 16);
}

/// 强口令生成器。
class PasswordGenerator {
  PasswordGenerator({
    PasswordRandomSource? random,
    this.length = kGeneratedPasswordLength,
  }) : _random = random ?? SecurePasswordRandomSource() {
    if (length < kMinGeneratedPasswordLength ||
        length > kMaxGeneratedPasswordLength) {
      throw ArgumentError.value(
        length,
        'length',
        '生成长度必须在 $kMinGeneratedPasswordLength..$kMaxGeneratedPasswordLength 之间',
      );
    }
  }

  final PasswordRandomSource _random;
  final int length;

  /// 均匀采样 `0..bound-1`：32 位拒绝采样（不使用 `nextInt % bound` 的取模偏置）。
  /// `bound = 64` 时 `2^32 % 64 == 0`，无拒绝；实现本身对任意 bound 无偏。
  int _uniformIndex(int bound) {
    if (bound <= 0) {
      throw ArgumentError.value(bound, 'bound', '必须为正整数');
    }
    final int limit = 0x100000000 - (0x100000000 % bound);
    while (true) {
      final int v = _random.nextUint32();
      if (v < 0 || v > 0xFFFFFFFF) {
        throw StateError('PasswordRandomSource.nextUint32 必须返回 0..0xFFFFFFFF');
      }
      if (v < limit) return v % bound;
    }
  }

  String _sample() {
    final List<String> chars = List<String>.generate(
      length,
      (_) => kGenAlphabet[_uniformIndex(kGenAlphabet.length)],
      growable: false,
    );
    return chars.join();
  }

  /// 生成一个满足：长度 = [length]、字符全部来自 [kGenAlphabet]、四类齐全、
  /// 且通过 [evaluateNewMasterPassword] 的随机口令。最多尝试 [kGenPasswordMaxAttempts] 次；
  /// 全部失败（随机源异常/极低概率事件）抛 [StateError]，不返回不合规样本。
  String generate() {
    for (int attempt = 0; attempt < kGenPasswordMaxAttempts; attempt++) {
      final String candidate = _sample();
      if (!_coversAllFourClasses(candidate)) continue;
      if (!evaluateNewMasterPassword(candidate).accepted) continue;
      return candidate;
    }
    throw StateError('生成强密码失败：$kGenPasswordMaxAttempts 次尝试均未满足策略，请重试');
  }
}

bool _coversAllFourClasses(String candidate) {
  bool lower = false;
  bool upper = false;
  bool digit = false;
  bool symbol = false;
  for (final int cp in candidate.runes) {
    final String ch = String.fromCharCode(cp);
    if (kGenLower.contains(ch)) {
      lower = true;
    } else if (kGenUpper.contains(ch)) {
      upper = true;
    } else if (kGenDigits.contains(ch)) {
      digit = true;
    } else if (kGenSymbols.contains(ch)) {
      symbol = true;
    }
  }
  return lower && upper && digit && symbol;
}

/// 生成器“四类齐全”条件化后的熵（bit），默认 20 位 ≈ 119.84549 bit；
/// 接受率 ≈ 89.84%（约 0.8984377733）。名义熵 = `length × 6` bit。
///
/// 按容斥原理精确计数：`N_valid = 64^L − Σ缺一类 + Σ缺两类 − Σ缺三类`。
/// 这是“四类齐全”条件分布下的熵估计，未再扣除策略过滤（几乎不发生）；
/// 不构成对 RNG/OS 熵源的安全承诺。
double generatedPasswordEntropyBits([int length = kGeneratedPasswordLength]) {
  if (length < kMinGeneratedPasswordLength ||
      length > kMaxGeneratedPasswordLength) {
    throw ArgumentError.value(
      length,
      'length',
      '长度必须在 $kMinGeneratedPasswordLength..$kMaxGeneratedPasswordLength 之间',
    );
  }
  double p(int base) => math.pow(base.toDouble(), length).toDouble();
  // 缺一类：lower 23 / upper 23 / digits 8 / symbols 10
  // 缺两类：lower+upper 18 / lower+digits 33 / lower+symbols 31 /
  //         upper+digits 33 / upper+symbols 31 / digits+symbols 46
  // 缺三类：lower+upper+digits 10 / lower+upper+symbols 8 /
  //         lower+digits+symbols 23 / upper+digits+symbols 23
  final double valid =
      p(64) -
      (2 * p(41) + p(56) + p(54)) +
      (2 * p(18) + 2 * p(33) + 2 * p(31) + p(46)) -
      (2 * p(10) + 2 * p(8) + 2 * p(23));
  return math.log(valid) / math.ln2;
}
