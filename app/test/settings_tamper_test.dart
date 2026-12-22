import 'package:flutter_test/flutter_test.dart';

import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/security/tamper_strike.dart';

void main() {
  group('AppSettings', () {
    test('field list matches toJson keys and defaults', () {
      final AppSettings s = AppSettings();
      final Map<String, dynamic> j = s.toJson();
      expect(AppSettings.allKeys.toSet(), j.keys.toSet()..remove('schema'));
      expect(AppSettings.allKeys.length, 67);
      expect(s.themeMode, 'light');
      expect(s.glassStyle, 'lite');
      expect(s.gridColumns, 3);
      expect(s.gridCorner, 16.0);
      expect(s.thumbQualityPx, 512);
      expect(s.autoLockSeconds, 30);
      expect(s.screenshotProtection, true);
      expect(s.blurPreviews, false);
      expect(s.selfDestructEnabled, true);
      expect(s.selfDestructThreshold, 5);
      expect(s.stripExifOnExport, true);
      expect(s.recycleRetentionDays, 30);
      expect(s.defaultPlaybackSpeed, 1.0);
      expect(s.doubleTapZoom, 2.5);
      expect(s.seekStepSeconds, 10);
      expect(s.longPressSpeed, 0.0);
      expect(s.introSkipSeconds, 0);
      expect(s.subtitlesEnabled, true);
      expect(s.importMoveEnabled, true);
      expect(s.ruleLargeMb, 10);
      expect(s.sortField, 'date');
      expect(s.sortDir, 'desc');
    });

    test('json roundtrip preserves all fields', () {
      final AppSettings a = AppSettings(
        themeMode: 'dark',
        glassStyle: 'full',
        gridColumns: 4,
        gridCorner: 24,
        thumbQualityPx: 1024,
        autoLockSeconds: 60,
        blurPreviews: true,
        longPressSpeed: 2.0,
        loopEntryIds: <String>['ent-1', 'ent-2'],
        lastBackupAt: 1700000000,
        autoPipEnabled: false,
        loudnessBoostDb: 6.0,
      );
      final AppSettings b = AppSettings.fromJson(a.toJson());
      expect(b.toJson(), a.toJson());
      expect(b.loopEntryIds, <String>['ent-1', 'ent-2']);
    });

    test('unknown keys ignored and missing keys keep defaults', () {
      final AppSettings s = AppSettings.fromJson(<String, dynamic>{
        'themeMode': 'dark',
        'futureField': 123,
        'gridCorner': 20, // int -> double coercion
      });
      expect(s.themeMode, 'dark');
      expect(s.gridCorner, 20.0);
      expect(s.gridColumns, 3);
    });

    test('persisting lastSeenVersionCode survives roundtrip', () {
      final AppSettings s = AppSettings.fromJson(<String, dynamic>{
        'lastSeenVersionCode': 42,
      });
      expect(s.lastSeenVersionCode, 42);
      expect(AppSettings.fromJson(s.toJson()).lastSeenVersionCode, 42);
    });
  });

  group('TamperStrike', () {
    const TamperHit root = TamperHit(TamperClass.environmental, 'root');
    const TamperHit frida = TamperHit(TamperClass.environmental, 'frida');
    const TamperHit badSig = TamperHit(
      TamperClass.conclusive,
      'signature-mismatch',
    );

    test('conclusive hit destroys on first strike', () async {
      final TamperStrike ts = TamperStrike(InMemoryTamperStore());
      final d = await ts.evaluate(<TamperHit>[badSig]);
      expect(d.action, TamperAction.destroy);
      expect((await ts.evaluate(<TamperHit>[])).action, TamperAction.destroy);
    });

    test('environmental hit: first cold start warns, no destroy', () async {
      final TamperStrike ts = TamperStrike(InMemoryTamperStore());
      final d = await ts.evaluate(<TamperHit>[root]);
      expect(d.action, TamperAction.warn);
      expect(d.strikes, 1);
    });

    test(
      'same environmental signature twice in a row still warns (never destroys)',
      () async {
        final store = InMemoryTamperStore();
        final TamperStrike ts = TamperStrike(store);
        expect(
          (await ts.evaluate(<TamperHit>[root])).action,
          TamperAction.warn,
        );
        final d2 = await ts.evaluate(<TamperHit>[root]);
        // 方案 06：环境类仅告警，连续命中绝不销毁、不写 destroyed 闩锁。
        expect(d2.action, TamperAction.warn);
        expect(d2.strikes, 2);
        expect((await store.load()).state.destroyed, isFalse);
      },
    );

    test('clean cold start clears previous environmental record', () async {
      final store = InMemoryTamperStore();
      final TamperStrike ts = TamperStrike(store);
      expect((await ts.evaluate(<TamperHit>[root])).action, TamperAction.warn);
      expect((await ts.evaluate(<TamperHit>[])).action, TamperAction.none);
      expect((await store.load()).state.lastEnvSignature, isNull);
      // next hit behaves like the first again
      expect((await ts.evaluate(<TamperHit>[root])).action, TamperAction.warn);
    });

    test('different environmental signature resets strikes to 1', () async {
      final TamperStrike ts = TamperStrike(InMemoryTamperStore());
      expect((await ts.evaluate(<TamperHit>[root])).action, TamperAction.warn);
      final d = await ts.evaluate(<TamperHit>[frida]);
      expect(d.action, TamperAction.warn);
      expect(d.strikes, 1);
    });

    test('combined signature order does not matter', () async {
      final store = InMemoryTamperStore();
      final TamperStrike ts = TamperStrike(store);
      expect(
        (await ts.evaluate(<TamperHit>[root, frida])).action,
        TamperAction.warn,
      );
      final d = await ts.evaluate(<TamperHit>[frida, root, root]);
      expect(d.action, TamperAction.warn);
      expect((await store.load()).state.destroyed, isFalse);
    });

    test('warn state persists in store across instances', () async {
      final store = InMemoryTamperStore();
      await TamperStrike(store).evaluate(<TamperHit>[root]);
      final d = await TamperStrike(store).evaluate(<TamperHit>[root]);
      expect(d.action, TamperAction.warn);
      expect((await store.load()).state.destroyed, isFalse);
    });
  });
}
