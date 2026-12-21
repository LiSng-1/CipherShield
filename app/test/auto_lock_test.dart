import 'package:cipher_shield/security/app_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(AppLockGuard.resetForTest);
  tearDown(AppLockGuard.resetForTest);

  group('autoLockDelaySeconds', () {
    test('returns configured seconds normally', () {
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: 30,
          instantLockOnBackground: false,
        ),
        30,
      );
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: 300,
          instantLockOnBackground: false,
        ),
        300,
      );
    });

    test('instant background lock yields 0', () {
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: 30,
          instantLockOnBackground: true,
        ),
        0,
      );
    });

    test('invalid values fall back to 30 and extreme values are capped', () {
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: 0,
          instantLockOnBackground: false,
        ),
        30,
      );
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: -5,
          instantLockOnBackground: false,
        ),
        30,
      );
      expect(
        autoLockDelaySeconds(
          autoLockSeconds: 99999999,
          instantLockOnBackground: false,
        ),
        86400,
      );
    });
  });

  group('AppLockGuard', () {
    test('counts begin/end in order', () {
      expect(AppLockGuard.inFlight, isFalse);
      AppLockGuard.begin();
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);
      AppLockGuard.begin();
      expect(AppLockGuard.depth, 2);
      AppLockGuard.end();
      AppLockGuard.end();
      expect(AppLockGuard.inFlight, isFalse);
    });

    test('extra end does not make the depth negative', () {
      AppLockGuard.end();
      expect(AppLockGuard.depth, 0);
    });

    test('protect releases the gate when the body throws', () {
      expect(
        () => AppLockGuard.protect<int>(() => throw StateError('boom')),
        throwsStateError,
      );
      expect(AppLockGuard.inFlight, isFalse);
    });

    test('protectAsync holds the gate until the future completes', () async {
      final Future<void> gate = AppLockGuard.protectAsync<void>(() async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect(AppLockGuard.inFlight, isTrue);
      await gate;
      expect(AppLockGuard.inFlight, isFalse);
    });

    test('protectAsync releases on failure', () async {
      await expectLater(
        AppLockGuard.protectAsync<void>(() async => throw StateError('boom')),
        throwsStateError,
      );
      expect(AppLockGuard.inFlight, isFalse);
    });
  });
}
