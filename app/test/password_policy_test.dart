import 'package:cipher_shield/security/password_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// 当前策略实现下完整评估的拒绝原因（命中即失败）；仅测试用。
MasterPasswordIssue? _issueOf(String password, {String label = '主密码'}) =>
    evaluateNewMasterPassword(password, label: label).issue;

void _expectAccepted(String password) {
  final MasterPasswordPolicyResult r = evaluateNewMasterPassword(password);
  expect(
    r.accepted,
    isTrue,
    reason: '应通过策略: $password（实际 issue=${r.issue}, message=${r.message}）',
  );
  expect(r.issue, isNull);
  expect(r.message, isEmpty);
  expect(validateNewMasterPassword(password), isNull);
}

void _expectIssue(String password, MasterPasswordIssue issue) {
  final MasterPasswordPolicyResult r = evaluateNewMasterPassword(password);
  expect(
    r.issue,
    issue,
    reason: '期望 $issue，实际 ${r.issue}（message=${r.message}）: $password',
  );
  expect(r.accepted, isFalse);
  expect(validateNewMasterPassword(password), r.message);
}

void main() {
  group('长度、码点与 label 文案（§2.2 / §3.4）', () {
    test('空密码按 label 给出“请输入主密码/新密码”', () {
      final MasterPasswordPolicyResult r = evaluateNewMasterPassword('');
      expect(r.issue, MasterPasswordIssue.empty);
      expect(r.message, '请输入主密码');
      expect(r.accepted, isFalse);
      expect(evaluateNewMasterPassword('', label: '新密码').message, '请输入新密码');
      expect(validateNewMasterPassword(''), '请输入主密码');
    });

    test('11 位拒绝、12 位不再仅因长度放行；12 位边界文案保持兼容', () {
      expect(meetsMasterPasswordMinimum('a' * 11), isFalse);
      expect(meetsMasterPasswordMinimum('a' * 12), isTrue);
      expect(masterPasswordLength('密' * 12), 12);

      expect(evaluateNewMasterPassword('a' * 11).message, '主密码至少 12 位');
      expect(
        evaluateNewMasterPassword('a' * 11, label: '新密码').message,
        '新密码至少 12 位',
      );
      expect(validateNewMasterPassword('a' * 11), '主密码至少 12 位');
      // 旧测试把 'a'*12 当合法；现在按完整策略应因“全相同”拒绝，而非长度。
      expect(meetsMasterPasswordMinimum('a' * 12), isTrue);
      expect(_issueOf('a' * 12), MasterPasswordIssue.allSame);
      expect(validateNewMasterPassword('a' * 12), isNotNull);
    });

    test('12 个互不重复汉字通过；全同汉字拒绝；不 trim/不去空格计数', () {
      _expectAccepted('松风明月山海清泉石上流云');
      _expectIssue('密' * 12, MasterPasswordIssue.allSame);
      // 12 个空格：原始长度够 12，但有效内容为空 → tooFewEffective。
      _expectIssue(' ' * 12, MasterPasswordIssue.tooFewEffective);
      // 5 个空格 + 7 个字符：raw 仍按 12 计，不 trim。
      expect(masterPasswordLength('   abcdefg'), 10);
    });

    test('按 Unicode 码点计数：emoji 代理对计 1 个码点', () {
      const String emojis = '😀😁😂😃😄😅😆😇😈😉😊😋'; // 12 个不同 emoji
      expect(emojis.length, 24); // UTF-16 code units
      expect(masterPasswordLength(emojis), 12);
      expect(meetsMasterPasswordMinimum(emojis), isTrue);
      _expectAccepted(emojis);
      expect(emojis.runes.length, 12);
      // 全同 emoji：12 码点，全相同拒绝。
      _expectIssue('😀' * 12, MasterPasswordIssue.allSame);
    });
  });

  group('防填充与模式规则阈值（§2.4 P0–P3）', () {
    test('P0 有效紧凑长度 <6 拒绝，纯符号 12 位不误伤', () {
      _expectIssue('a           b', MasterPasswordIssue.tooFewEffective);
      _expectIssue('_-_-_-_-_-_-', MasterPasswordIssue.tooFewEffective);
      expect(
        evaluateNewMasterPassword('a           b').message,
        '密码中有效字符过少，请减少空格或分隔符',
      );
      // 12 个符号、无可剥离填充：compact 11 个符号，通过；且不因骨架 "145" 被黑名单误杀。
      _expectAccepted('!@#\$%^&*+-=?');
    });

    test('P1 全相同：英文/汉字/数字', () {
      _expectIssue('aaaaaaaaaaaa', MasterPasswordIssue.allSame);
      _expectIssue('密密密密密密密密密密密密', MasterPasswordIssue.allSame);
      _expectIssue('111111111111', MasterPasswordIssue.allSame);
      expect(
        evaluateNewMasterPassword('aaaaaaaaaaaa').message,
        '密码几乎只有一个字符，请使用更随机的组合',
      );
    });

    test('P2 单字符占比 ≥50%（含正好 50%）拒绝，41.7% 通过', () {
      _expectIssue(
        'aaaaaaabbbbb',
        MasterPasswordIssue.dominantCharacter,
      ); // 7/12
      _expectIssue(
        'aaaaaabbbbbb',
        MasterPasswordIssue.dominantCharacter,
      ); // 6/12
      _expectIssue(
        'abababababab',
        MasterPasswordIssue.dominantCharacter,
      ); // 6/12，先于周期
      expect(
        evaluateNewMasterPassword('aaaaaabbbbbb').message,
        '密码中同一字符占比过高，请使用更随机的组合',
      );
      _expectAccepted('aaaaabbbbbcc'); // 5/12 ≈ 41.7%
      _expectAccepted('aabbccddeeff'); // 2/12
    });

    test('P3 整串周期重复（块 3/4/7/8 等）拒绝，末位破周期通过', () {
      _expectIssue('abcabcabcabc', MasterPasswordIssue.repeatedPattern); // 3×4
      _expectIssue('123412341234', MasterPasswordIssue.repeatedPattern); // 4×3
      _expectIssue(
        'hunter2hunter2',
        MasterPasswordIssue.repeatedPattern,
      ); // 7×2
      _expectIssue(
        'passwordpassword',
        MasterPasswordIssue.repeatedPattern,
      ); // 8×2
      expect(
        evaluateNewMasterPassword('abcabcabcabc').message,
        '密码是重复的短片段，请使用更随机的组合',
      );
      // passpasspass 的 's' 占 6/12，按顺序先命中 P2；两类均拒绝，不锁死内部命中。
      expect(
        _issueOf('passpasspass'),
        anyOf(
          MasterPasswordIssue.dominantCharacter,
          MasterPasswordIssue.repeatedPattern,
        ),
      );
      _expectAccepted('abcabcabcabd'); // 最后一位破周期
      _expectAccepted('correcthorsebatterystaple');
    });
  });

  group('顺序、键盘走位、纯数字/纯字母（§2.4 P4–P7）', () {
    test('P4 整串循环升序/降序（允许回绕与分隔符）拒绝', () {
      _expectIssue('123456789012', MasterPasswordIssue.sequentialRun); // +1，9→0
      _expectIssue('987654321098', MasterPasswordIssue.sequentialRun); // -1，0→9
      _expectIssue('abcdefghijkl', MasterPasswordIssue.sequentialRun); // +1
      _expectIssue('zyxwvutsrqpo', MasterPasswordIssue.sequentialRun); // -1
      _expectIssue('AbCdEfGhIjKl', MasterPasswordIssue.sequentialRun); // 小写后 +1
      _expectIssue(
        '1-2-3-4-5-6-7-8-9-0-1-2',
        MasterPasswordIssue.sequentialRun,
      ); // 分隔符去除后 +1
      _expectIssue(
        '012345678901',
        MasterPasswordIssue.sequentialRun,
      ); // 0 起 +1 回绕
      expect(
        evaluateNewMasterPassword('abcdefghijkl').message,
        '密码是明显的连续升序或降序，请换一个更随机的密码',
      );
    });

    test('P4 反例：跨字符集/带其他字符/非连续/整体不成立 → 不因“顺序”拒绝', () {
      _expectAccepted('12345678901a');
      _expectAccepted('aaabbbcccddd');
      _expectAccepted('12ab34cd56ef'); // 数字/字母混合，非整体顺序
      // 设计稿 P4 反例 1234qwerasdfzxcv：不命中顺序规则，但黑名单弱核心命中 → 仍拒绝。
      _expectIssue('1234qwerasdfzxcv', MasterPasswordIssue.commonPassword);
    });

    test('P5 键盘走位（横排/竖列/数字列、逆序、回绕子串）拒绝', () {
      _expectIssue('qwertyuiopas', MasterPasswordIssue.keyboardWalk);
      _expectIssue('qwertyuiopasdf', MasterPasswordIssue.keyboardWalk);
      _expectIssue('qazwsxedcrfv', MasterPasswordIssue.keyboardWalk);
      _expectIssue('1qaz2wsx3edc', MasterPasswordIssue.keyboardWalk);
      _expectIssue('fdsapoiuytrewq', MasterPasswordIssue.keyboardWalk); // 逆序子串
      _expectIssue('mnbvcxzlkjhgf', MasterPasswordIssue.keyboardWalk); // 逆序模板
      // 允许回绕：模板接模板后的跨尾首子串。
      _expectIssue('zxcvbnmqwerty', MasterPasswordIssue.keyboardWalk);
      expect(
        evaluateNewMasterPassword('qwertyuiopas').message,
        '密码是常见的键盘走位序列，请换一个更随机的密码',
      );
    });

    test('P5 反例：非模板连续/带其他字符 → 通过（qwerty123456 由黑名单拒绝）', () {
      _expectAccepted('pqowieruxcvm'); // 12 位、非模板连续
      _expectAccepted('qwertyuiopasdf!'); // 带符号装饰：P5 不命中，黑名单也不命中
      _expectIssue(
        'qwerty123456',
        MasterPasswordIssue.commonPassword,
      ); // 黑名单精确命中
    });

    test('P6 纯数字 <16 拒绝（随机 12 位也拒），≥16 允许但强度封顶“一般”', () {
      _expectIssue('583920174625', MasterPasswordIssue.shortDigitsOnly);
      _expectIssue('735190284650', MasterPasswordIssue.shortDigitsOnly);
      _expectIssue(
        '583920174625839',
        MasterPasswordIssue.shortDigitsOnly,
      ); // 15 位
      expect(
        evaluateNewMasterPassword('583920174625').message,
        '纯数字密码太短，容易被猜中；请加入字母或使用生成器',
      );
      // 纯数字 16 位：允许但强度封顶 fair。
      _expectAccepted('5839201746258392');
      final MasterPasswordAssessment a = assessMasterPassword(
        '5839201746258392',
      );
      expect(a.accepted, isTrue);
      expect(a.band, PasswordStrengthBand.fair);
      expect(a.strengthLabel, '一般');
      expect(a.strength, closeTo(0.50, 1e-9));
      // 更长的纯数字也被封顶：20 位/22 位随机数字 score 不超过 0.64、标签仍“一般”。
      for (final String digits in <String>[
        '2026123456789012',
        '58392017462583920174',
        '2026123456789012345678',
      ]) {
        final MasterPasswordAssessment m = assessMasterPassword(digits);
        expect(m.accepted, isTrue, reason: '纯数字 $digits 应通过（≥16 位且非规律）');
        expect(m.band, PasswordStrengthBand.fair, reason: digits);
        expect(m.strengthLabel, '一般', reason: digits);
        expect(m.strength, lessThanOrEqualTo(0.64), reason: digits);
      }
      // 顺序数字即使 ≥16 位也先被顺序规则拒绝。
      _expectIssue('1234567890123456', MasterPasswordIssue.sequentialRun);
    });

    test('P7 纯字母不单独拒绝：随机小写/无分隔 passphrase 通过', () {
      _expectAccepted('xvqmtplkjhgf');
      _expectAccepted('correcthorsebatterystaple');
      _expectAccepted('violetottercandlemoon');
    });
  });

  group('黑名单：精确 + 弱核心首尾剥离 + 归一化（§2.3）', () {
    test('常见词根 + 尾部真实数字/leet 标点 → commonPassword', () {
      for (final String p in <String>[
        'password1234',
        'P@ssw0rd1234',
        'Password123!',
        'P@ssword!2026',
        'abc123456789',
        'iloveyou1234',
        'letmein12345',
        'letmein12345!',
        'welcome123456',
        'admin1234567',
        'dragon123456',
        'monkey123456',
        'sunshine1234',
        'football1234',
        '2026password',
        'password2026',
        'Qwerty!234567',
      ]) {
        _expectIssue(p, MasterPasswordIssue.commonPassword);
      }
      expect(
        evaluateNewMasterPassword('password1234').message,
        '密码过于常见（包括简单的变形），请换一个或使用生成器',
      );
    });

    test('表内精确命中：qwerty123456 / 1q2w3e4r5t6y', () {
      _expectIssue('qwerty123456', MasterPasswordIssue.commonPassword);
      _expectIssue('1q2w3e4r5t6y', MasterPasswordIssue.commonPassword);
    });

    test('归一化：大小写/全角/分隔符/leet 变体均命中', () {
      for (final String p in <String>[
        'Ｐ＠ｓｓｗ０ｒｄ１２３４', // 全角
        'p-a-s-s-w-o-r-d-1-2-3-4', // 分隔符
        'PASSWORD1234', // 大小写
        'password!!!!', // 尾部 leet 标点 !
        'PaSsWoRd!@#\$1234', // 混合大小写 + 标点装饰
      ]) {
        _expectIssue(p, MasterPasswordIssue.commonPassword);
      }
    });

    test('强 passphrase / 随机混合不误伤', () {
      for (final String p in <String>[
        'correct horse battery staple',
        'correcthorsebatterystaple',
        'violet-otter-candle-rain',
        'purple-otter-moon-42',
        'moon-river-candle-otter',
        'k9#mQ2!vX7@pL4',
        'Vx7!mQ2pL9#kR4',
        'initial-pass-123',
        'newpassword1',
        'anotherpw123',
      ]) {
        _expectAccepted(p);
      }
    });

    test('防误伤边界：纯符号/16 位随机数字/表内词根+普通词不命中', () {
      _expectAccepted('!@#\$%^&*+-=?'); // 骨架 "145" 恰在表内，但无字母数字 → 跳过
      _expectAccepted('5839201746258392'); // 无 ASCII 字母 → 不做弱核心剥离
      _expectAccepted('2026123456789012'); // 16 位纯数字：精确不在表，不剥离
      _expectAccepted('purpletest42'); // 尾部 42 剥离后 purpletest 不在表
      _expectAccepted('passwordtest2026'); // 只做整体/首尾剥离，不做任意子串扫描
      _expectAccepted('mypasswordbook2026'); // 不因“包含 password”就拒绝
    });

    test('已知边界：mississippi1 虽不触发单字符占比规则，但命中黑名单弱核心', () {
      // P2 判定 maxCount=4，4*2=8<12（不触发）；随后黑名单尾部剥离 '1' 后命中。
      _expectIssue('mississippi1', MasterPasswordIssue.commonPassword);
    });
  });

  group('强度：长度 + 多样性、策略感知、仅提示（§2.5）', () {
    test('拒绝时 strength=0 / rejected / 不符合要求', () {
      for (final String p in <String>['password1234', 'aaaaaaaaaaaa', '']) {
        final MasterPasswordAssessment a = assessMasterPassword(p);
        expect(a.accepted, isFalse, reason: p);
        expect(a.policy.issue, isNotNull, reason: p);
        expect(a.strength, 0, reason: p);
        expect(a.band, PasswordStrengthBand.rejected, reason: p);
        expect(a.strengthLabel, '不符合要求', reason: p);
      }
    });

    test('分档样例与分数（与设计评审 §2.5 表一致，含 label 新密码不变）', () {
      final Map<
        String,
        ({double score, PasswordStrengthBand band, String label})
      >
      expected =
          <String, ({double score, PasswordStrengthBand band, String label})>{
            'aabbccddeeff': (
              score: 0.28,
              band: PasswordStrengthBand.weak,
              label: '弱',
            ),
            'aaabbbcccddd': (
              score: 0.24,
              band: PasswordStrengthBand.weak,
              label: '弱',
            ),
            'newpassword1': (
              score: 0.36,
              band: PasswordStrengthBand.fair,
              label: '一般',
            ),
            'MySecretPass': (
              score: 0.34,
              band: PasswordStrengthBand.weak,
              label: '弱',
            ),
            'initial-pass-123': (
              score: 0.50,
              band: PasswordStrengthBand.fair,
              label: '一般',
            ),
            'Tr0ub4dor&3x': (
              score: 0.38,
              band: PasswordStrengthBand.fair,
              label: '一般',
            ),
            '5839201746258392': (
              score: 0.50,
              band: PasswordStrengthBand.fair,
              label: '一般',
            ),
            'purple-otter-moon-42': (
              score: 0.66,
              band: PasswordStrengthBand.strong,
              label: '强',
            ),
            'correct horse battery staple': (
              score: 0.96,
              band: PasswordStrengthBand.strong,
              label: '强',
            ),
            'Vx7!mQ2pR9@kR4aB3nZ&': (
              score: 0.68,
              band: PasswordStrengthBand.strong,
              label: '强',
            ),
          };
      expected.forEach((
        String p,
        ({double score, PasswordStrengthBand band, String label}) e,
      ) {
        final MasterPasswordAssessment a = assessMasterPassword(p);
        expect(a.accepted, isTrue, reason: p);
        expect(a.strength, closeTo(e.score, 1e-9), reason: p);
        expect(a.band, e.band, reason: p);
        expect(a.strengthLabel, e.label, reason: p);
        // 兼容入口与 assess 同口径。
        expect(masterPasswordStrength(p), closeTo(e.score, 1e-9), reason: p);
      });
    });

    test('强度仅提示：合法但“弱/一般”的口令仍通过并可被准入', () {
      for (final String p in <String>[
        'aabbccddeeff',
        'aaabbbcccddd',
        'MySecretPass',
        'newpassword1',
        'purpletest42',
      ]) {
        final MasterPasswordAssessment a = assessMasterPassword(p);
        expect(a.policy.accepted, isTrue, reason: p);
        expect(a.accepted, isTrue, reason: p);
        expect(a.strength, lessThan(0.65), reason: p);
        expect(a.band, isNot(PasswordStrengthBand.rejected), reason: p);
        expect(validateNewMasterPassword(p), isNull, reason: p);
      }
    });

    test('空字符串强度为 0（不符合要求），不会显示“弱”', () {
      final MasterPasswordAssessment a = assessMasterPassword('');
      expect(a.strength, 0);
      expect(a.band, PasswordStrengthBand.rejected);
      expect(a.strengthLabel, '不符合要求');
    });
  });

  group('错误文案表（§3.4）', () {
    test('每个 issue 对应固定文案；label 只影响 empty/tooShort', () {
      final Map<String, String> cases = <String, String>{
        'a           b': '密码中有效字符过少，请减少空格或分隔符',
        'aaaaaaaaaaaa': '密码几乎只有一个字符，请使用更随机的组合',
        'aaaaaaabbbbb': '密码中同一字符占比过高，请使用更随机的组合',
        'abcabcabcabc': '密码是重复的短片段，请使用更随机的组合',
        'abcdefghijkl': '密码是明显的连续升序或降序，请换一个更随机的密码',
        'qwertyuiopas': '密码是常见的键盘走位序列，请换一个更随机的密码',
        '583920174625': '纯数字密码太短，容易被猜中；请加入字母或使用生成器',
        'password1234': '密码过于常见（包括简单的变形），请换一个或使用生成器',
      };
      cases.forEach((String p, String msg) {
        expect(evaluateNewMasterPassword(p).message, msg, reason: p);
        // 非 empty/tooShort 文案不随 label 变化。
        expect(
          evaluateNewMasterPassword(p, label: '新密码').message,
          msg,
          reason: p,
        );
        expect(validateNewMasterPassword(p), msg, reason: p);
      });
    });

    test('所有 issue 枚举值均有非空文案（通过结果为 issue=null）', () {
      for (final MasterPasswordIssue issue in MasterPasswordIssue.values) {
        final String probe = switch (issue) {
          MasterPasswordIssue.empty => '',
          MasterPasswordIssue.tooShort => 'short',
          MasterPasswordIssue.tooFewEffective => 'a           b',
          MasterPasswordIssue.allSame => 'aaaaaaaaaaaa',
          MasterPasswordIssue.dominantCharacter => 'aaaaaaabbbbb',
          MasterPasswordIssue.repeatedPattern => 'abcabcabcabc',
          MasterPasswordIssue.sequentialRun => 'abcdefghijkl',
          MasterPasswordIssue.keyboardWalk => 'qwertyuiopas',
          MasterPasswordIssue.shortDigitsOnly => '583920174625',
          MasterPasswordIssue.commonPassword => 'password1234',
        };
        final MasterPasswordPolicyResult r = evaluateNewMasterPassword(probe);
        expect(r.issue, issue, reason: issue.name);
        expect(r.message, isNotEmpty, reason: issue.name);
      }
    });
  });
}
