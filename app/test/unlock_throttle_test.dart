import 'package:cipher_shield/security/unlock_throttle.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('unlockRetryDelayMs（递增 v2，联动处置次数）', () {
    test('disabled when base delay is 0 or no failures', () {
      expect(unlockRetryDelayMs(baseDelayMs: 0, failCount: 3, threshold: 10), 0);
      expect(unlockRetryDelayMs(baseDelayMs: 500, failCount: 0, threshold: 10), 0);
      expect(unlockRetryDelayMs(baseDelayMs: -1, failCount: 2, threshold: 10), 0);
    });

    test('第 1–3 次等长（base），不立即递增', () {
      for (final int n in <int>[1, 2, 3]) {
        expect(
          unlockRetryDelayMs(baseDelayMs: 1000, failCount: n, threshold: 5),
          1000,
          reason: 'N=5 第 $n 次',
        );
        expect(
          unlockRetryDelayMs(baseDelayMs: 1000, failCount: n, threshold: 20),
          1000,
          reason: 'N=20 第 $n 次',
        );
      }
    });

    test('处置次数少则陡升、多则稀疏；两条曲线第 N 次都收敛 base×64', () {
      // N=5（快速锁定）：第 4 次即 8×base、第 5 次 64×base。
      expect(
        unlockRetryDelayMs(baseDelayMs: 1000, failCount: 4, threshold: 5),
        8000,
      );
      expect(
        unlockRetryDelayMs(baseDelayMs: 1000, failCount: 5, threshold: 5),
        64000,
      );
      // N=20（慢速锁定）：第 4 次仅约 1.27×base（2^(6/17)），第 20 次收敛 64×base。
      final int sparse = unlockRetryDelayMs(
        baseDelayMs: 1000,
        failCount: 4,
        threshold: 20,
      );
      expect(sparse, inInclusiveRange(1200, 1300));
      expect(
        unlockRetryDelayMs(baseDelayMs: 1000, failCount: 20, threshold: 20),
        64000,
      );
    });

    test('随失败次数单调不减', () {
      for (final int threshold in <int>[5, 10, 20]) {
        int prev = 0;
        for (int n = 1; n <= 30; n++) {
          final int d = unlockRetryDelayMs(
            baseDelayMs: 1000,
            failCount: n,
            threshold: threshold,
          );
          expect(d, greaterThanOrEqualTo(prev), reason: 'N=$threshold 第 $n 次');
          prev = d;
        }
      }
    });

    test('封顶联动处置次数：5→2 分钟 / 10→10 分钟 / 20→30 分钟', () {
      expect(maxUnlockRetryDelayMs(5), 120000);
      expect(maxUnlockRetryDelayMs(6), 120000);
      expect(maxUnlockRetryDelayMs(10), 600000);
      expect(maxUnlockRetryDelayMs(12), 600000);
      expect(maxUnlockRetryDelayMs(20), 1800000);
      // 长跑（仅延迟档 n 超过阈值）最终封到上限。
      expect(
        unlockRetryDelayMs(baseDelayMs: 60000, failCount: 100, threshold: 5),
        120000,
      );
      expect(
        unlockRetryDelayMs(baseDelayMs: 60000, failCount: 100, threshold: 20),
        1800000,
      );
    });

    test('阈值非法（≤3）时按 10 次档稀疏曲线兜底', () {
      final int a = unlockRetryDelayMs(
        baseDelayMs: 1000,
        failCount: 4,
        threshold: 0,
      );
      final int b = unlockRetryDelayMs(
        baseDelayMs: 1000,
        failCount: 4,
        threshold: 10,
      );
      expect(a, b);
    });
  });

  group('parseCustomUnlockFailDelayMs', () {
    test('accepts 0..60000 integer milliseconds', () {
      expect(parseCustomUnlockFailDelayMs('0'), 0);
      expect(parseCustomUnlockFailDelayMs(' 750 '), 750);
      expect(parseCustomUnlockFailDelayMs('60000'), 60000);
    });

    test('rejects empty, negative, decimal, non-numeric and out-of-range', () {
      for (final String raw in <String>[
        '',
        ' ',
        '-1',
        '+100',
        '1.5',
        '1e3',
        'abc',
        '60001',
        '999999',
        '１２３',
      ]) {
        expect(parseCustomUnlockFailDelayMs(raw), isNull, reason: raw);
      }
    });

    test('loading old or corrupted settings clamps safely', () {
      expect(clampUnlockFailDelayMs(-500), 0);
      expect(clampUnlockFailDelayMs(60001), 60000);
      expect(clampUnlockFailDelayMs(750), 750);
    });
  });
}
