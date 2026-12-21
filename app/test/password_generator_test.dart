import 'dart:math' as math;

import 'package:cipher_shield/security/password_generator.dart';
import 'package:cipher_shield/security/password_policy.dart';
import 'package:flutter_test/flutter_test.dart';

class _SequenceRandom implements PasswordRandomSource {
  _SequenceRandom(List<int> words) : _words = List<int>.of(words);

  final List<int> _words;
  int _consumed = 0;

  int get consumed => _consumed;

  @override
  int nextUint32() {
    if (_consumed >= _words.length) {
      throw StateError('fake random sequence exhausted');
    }
    return _words[_consumed++];
  }
}

/// 把字符串（全部取自 [kGenAlphabet]）映射为 fake 随机源需要的字符索引序列。
List<int> _wordsFor(String s) {
  final List<int> words = <int>[];
  for (final int cp in s.runes) {
    final int index = kGenAlphabet.indexOf(String.fromCharCode(cp));
    if (index < 0) {
      throw ArgumentError('样例包含生成器字母表之外的字符: ${String.fromCharCode(cp)}');
    }
    words.add(index);
  }
  return words;
}

bool _hasAllFourClasses(String p) {
  return p.runes.any((int cp) => kGenLower.contains(String.fromCharCode(cp))) &&
      p.runes.any((int cp) => kGenUpper.contains(String.fromCharCode(cp))) &&
      p.runes.any((int cp) => kGenDigits.contains(String.fromCharCode(cp))) &&
      p.runes.any((int cp) => kGenSymbols.contains(String.fromCharCode(cp)));
}

void main() {
  // 生成器字母表内的 20 位合规样本（四类齐全、策略通过、强度“强”）。
  // 设计稿 UI 固定样例 `Vx7!mQ2pL9#kR4aB3nZ&` 含字母表外的 `L` 与 `#`；
  // 这里用字母表内合法变体 `Vx7!mQ2pR9@kR4aB3nZ&` 作为生成器/UI 测试夹具。
  const String sample = 'Vx7!mQ2pR9@kR4aB3nZ&';
  const String sample12 = 'Vx7!mQ2pR9@k';

  group('字母表与常量（§4.1）', () {
    test('默认 20 位；64 字符无歧义字母表，四类数量 23/23/8/10 且无重复', () {
      expect(kGeneratedPasswordLength, 20);
      expect(kGenLower.length, 23);
      expect(kGenUpper.length, 23);
      expect(kGenDigits.length, 8);
      expect(kGenSymbols.length, 10);
      expect(kGenAlphabet.length, 64);
      expect(kGenAlphabet.runes.toSet().length, 64);
      expect(kGenAlphabet, kGenLower + kGenUpper + kGenDigits + kGenSymbols);

      // 混淆字符与易出错字符不在字母表内。
      for (final String c in <String>['0', 'O', 'o', '1', 'l', 'I', 'i']) {
        expect(kGenAlphabet.contains(c), isFalse, reason: '不应含混淆字符 $c');
      }
      for (final String c in <String>[
        '"',
        "'",
        r'\',
        '|',
        ' ',
        '(',
        ')',
        '[',
        ']',
        '?',
        '~',
        '^',
        '_',
      ]) {
        expect(kGenAlphabet.contains(c), isFalse, reason: '不应含易出错字符 $c');
      }
      expect(kGenDigits, '23456789');
      expect(kGenSymbols, r'!@#$%&*+-=');
      expect(kGenSymbols.length, 10);
      // 四类互不相交，并集即字母表。
      final Set<int> union = <int>{
        ...kGenLower.runes,
        ...kGenUpper.runes,
        ...kGenDigits.runes,
        ...kGenSymbols.runes,
      };
      expect(union.length, 64);
      expect(union, kGenAlphabet.runes.toSet());
    });

    test('熵：20 位条件化后约 119.8455 bit；12/64 位边界可算；越界 ArgumentError', () {
      expect(generatedPasswordEntropyBits(), closeTo(119.8455, 0.001));
      expect(generatedPasswordEntropyBits(20), closeTo(119.84549049, 0.0001));
      expect(generatedPasswordEntropyBits(12), closeTo(71.4412, 0.001));
      expect(generatedPasswordEntropyBits(64), closeTo(383.9997, 0.001));
      // 名义熵 20×6=120 bit；条件化后略低但仍在 119 bit 量级。
      expect(
        generatedPasswordEntropyBits(),
        lessThan(20 * math.log(64) / math.ln2),
      );
      expect(generatedPasswordEntropyBits(), greaterThan(119.0));
      expect(() => generatedPasswordEntropyBits(11), throwsArgumentError);
      expect(() => generatedPasswordEntropyBits(65), throwsArgumentError);
      expect(() => generatedPasswordEntropyBits(0), throwsArgumentError);
    });
  });

  group('PasswordGenerator 生成约束（Random.secure 真实路径）', () {
    test('多次生成：长度 20、字符 ∈64 字符表、四类齐全、通过完整策略', () {
      final PasswordGenerator gen = PasswordGenerator();
      final Set<String> seen = <String>{};
      for (int i = 0; i < 40; i++) {
        final String p = gen.generate();
        seen.add(p);
        expect(p.runes.length, kGeneratedPasswordLength);
        expect(p.length, 20);
        for (final int cp in p.runes) {
          expect(
            kGenAlphabet.contains(String.fromCharCode(cp)),
            isTrue,
            reason: '出现字母表外字符: $p',
          );
        }
        expect(_hasAllFourClasses(p), isTrue, reason: '四类应齐全: $p');
        final MasterPasswordPolicyResult r = evaluateNewMasterPassword(p);
        expect(r.accepted, isTrue, reason: '生成结果应通过策略: $p (${r.message})');
        final MasterPasswordAssessment a = assessMasterPassword(p);
        expect(a.accepted, isTrue, reason: p);
        expect(a.strength, greaterThan(0), reason: p);
      }
      // 40 次 64^20 空间内全部相同概率可忽略；仅防“常量输出”式严重回归。
      expect(seen.length, greaterThan(1));
    });

    test('SecurePasswordRandomSource：nextUint32 恒在 0..0xFFFFFFFF', () {
      final SecurePasswordRandomSource src = SecurePasswordRandomSource();
      for (int i = 0; i < 500; i++) {
        final int v = src.nextUint32();
        expect(v, greaterThanOrEqualTo(0));
        expect(v, lessThanOrEqualTo(0xFFFFFFFF));
      }
    });
  });

  group('可注入随机源：确定性样本、拒绝重试与失败安全（§4.1 / §4.3）', () {
    test('fake 序列复现确定样本；消费恰好 20 个 32 位字', () {
      final _SequenceRandom random = _SequenceRandom(_wordsFor(sample));
      final PasswordGenerator gen = PasswordGenerator(random: random);
      expect(gen.generate(), sample);
      expect(random.consumed, 20);
    });

    test('先给 20 个仅小写索引（四类不齐）→ 第一次被拒，第二次返回；消费 40 字', () {
      final List<int> first = List<int>.generate(
        20,
        (int i) => i % kGenLower.length,
      );
      final _SequenceRandom random = _SequenceRandom(<int>[
        ...first,
        ..._wordsFor(sample),
      ]);
      final PasswordGenerator gen = PasswordGenerator(random: random);
      expect(gen.generate(), sample);
      expect(random.consumed, 40);
    });

    test('四类齐全但策略拒绝（周期重复）的候选被丢弃，重试返回合规样本；消费 24 字', () {
      const String periodic = 'Ab2!Ab2!Ab2!'; // 四类齐全，但整串周期重复 → repeatedPattern
      expect(_hasAllFourClasses(periodic), isTrue);
      expect(
        evaluateNewMasterPassword(periodic).issue,
        MasterPasswordIssue.repeatedPattern,
      );
      final _SequenceRandom random = _SequenceRandom(<int>[
        ..._wordsFor(periodic),
        ..._wordsFor(sample12),
      ]);
      final PasswordGenerator gen = PasswordGenerator(
        random: random,
        length: 12,
      );
      final String p = gen.generate();
      expect(p, sample12);
      expect(random.consumed, 24);
      expect(_hasAllFourClasses(p), isTrue);
      expect(evaluateNewMasterPassword(p).accepted, isTrue);
    });

    test('长度 12 与 64 边界可用（64 位用整个字母表顺序作为确定性样本）', () {
      final _SequenceRandom random12 = _SequenceRandom(_wordsFor(sample12));
      final PasswordGenerator gen12 = PasswordGenerator(
        random: random12,
        length: 12,
      );
      expect(gen12.generate(), sample12);
      expect(random12.consumed, 12);

      final _SequenceRandom random64 = _SequenceRandom(
        List<int>.generate(64, (int i) => i),
      );
      final PasswordGenerator gen64 = PasswordGenerator(
        random: random64,
        length: 64,
      );
      final String p64 = gen64.generate();
      expect(p64, kGenAlphabet);
      expect(p64.runes.length, 64);
      expect(_hasAllFourClasses(p64), isTrue);
      expect(evaluateNewMasterPassword(p64).accepted, isTrue);
      expect(random64.consumed, 64);
    });

    test('非法长度在构造时 ArgumentError（11/4/0/65/负值）', () {
      for (final int bad in <int>[-1, 0, 4, 11, 65, 100]) {
        expect(
          () => PasswordGenerator(length: bad),
          throwsArgumentError,
          reason: 'length=$bad',
        );
      }
      expect(() => PasswordGenerator(length: 12), returnsNormally);
      expect(() => PasswordGenerator(length: 64), returnsNormally);
    });

    test('64 次尝试全部四类不齐（随机源恒 0）→ StateError，不返回不合规样本', () {
      // 恒返回 0 → 每次 20 个字符全为 kGenLower[0]='a'，四类不齐 → 尝试 64 次后耗尽。
      final _SequenceRandom random = _SequenceRandom(
        List<int>.filled(20 * kGenPasswordMaxAttempts, 0),
      );
      final PasswordGenerator gen = PasswordGenerator(random: random);
      expect(gen.generate, throwsStateError);
      expect(random.consumed, 20 * kGenPasswordMaxAttempts);
    });

    test('64 次尝试全部被策略拒绝（周期候选循环）→ StateError，不降级返回', () {
      final List<int> words = <int>[];
      for (int i = 0; i < kGenPasswordMaxAttempts; i++) {
        words.addAll(_wordsFor('Ab2!Ab2!Ab2!'));
      }
      final _SequenceRandom random = _SequenceRandom(words);
      final PasswordGenerator gen = PasswordGenerator(
        random: random,
        length: 12,
      );
      expect(gen.generate, throwsStateError);
      expect(random.consumed, 12 * kGenPasswordMaxAttempts);
    });

    test('随机源耗尽/返回越界值 → 异常传播（不静默回退或返回坏值）', () {
      expect(
        PasswordGenerator(random: _SequenceRandom(<int>[])).generate,
        throwsStateError,
      );
      expect(
        PasswordGenerator(random: _SequenceRandom(<int>[0x100000000])).generate,
        throwsStateError,
      );
      expect(
        PasswordGenerator(random: _SequenceRandom(<int>[-1])).generate,
        throwsStateError,
      );
    });
  });

  group('样例自检（供 UI/策略测试共用）', () {
    test('固定样本 20 位/12 位：字母表内、四类齐全、策略通过、强度强/一般', () {
      for (final int cp in sample.runes) {
        expect(kGenAlphabet.contains(String.fromCharCode(cp)), isTrue);
      }
      expect(_hasAllFourClasses(sample), isTrue);
      final MasterPasswordAssessment a20 = assessMasterPassword(sample);
      expect(a20.accepted, isTrue);
      expect(a20.band, PasswordStrengthBand.strong);
      expect(a20.strengthLabel, '强');
      expect(a20.strength, closeTo(0.68, 1e-9));

      expect(_hasAllFourClasses(sample12), isTrue);
      final MasterPasswordAssessment a12 = assessMasterPassword(sample12);
      expect(a12.accepted, isTrue);
      expect(a12.band, PasswordStrengthBand.fair);
      expect(a12.strengthLabel, '一般');
    });
  });
}
