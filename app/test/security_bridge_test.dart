import 'package:cipher_shield/bridge/security_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('kDisguiseShells', () {
    test('10 个伪装壳：id/label/alias 非空且各自无重复', () {
      expect(kDisguiseShells, hasLength(10));
      expect(
        kDisguiseShells.map((DisguiseShell s) => s.id).toSet(),
        hasLength(10),
      );
      expect(
        kDisguiseShells.map((DisguiseShell s) => s.alias).toSet(),
        hasLength(10),
      );
      expect(
        kDisguiseShells.map((DisguiseShell s) => s.label).toSet(),
        hasLength(10),
      );
      for (final DisguiseShell shell in kDisguiseShells) {
        expect(shell.id, isNotEmpty);
        expect(shell.label, isNotEmpty);
        expect(shell.alias, startsWith('.Disguise'));
        expect(shell.id, isNot(kDefaultDisguiseId));
      }
    });

    test('id -> alias 与 AndroidManifest 的 alias 映射一致', () {
      const Map<String, String> expectedAliases = <String, String>{
        'browser': '.DisguiseBrowser',
        'calendar': '.DisguiseCalendar',
        'camera': '.DisguiseCamera',
        'clock': '.DisguiseClock',
        'files': '.DisguiseFiles',
        'mail': '.DisguiseMail',
        'music': '.DisguiseMusic',
        'weather': '.DisguiseWeather',
        'calc': '.DisguiseCalc',
        'notes': '.DisguiseNotes',
      };
      final Map<String, String> actualAliases = <String, String>{
        for (final DisguiseShell shell in kDisguiseShells)
          shell.id: shell.alias,
      };
      expect(actualAliases, expectedAliases);
      expect(
        kDisguiseShells.map((DisguiseShell s) => s.alias).toSet(),
        isNot(contains('.DisguiseDefault')),
      );
    });

    test('默认入口常量独立于 10 个伪装壳', () {
      expect(kDefaultDisguiseId, 'default');
      expect(kDefaultDisguiseLabel, '密盾');
      expect(
        kDisguiseShells.any((DisguiseShell s) => s.id == kDefaultDisguiseId),
        isFalse,
      );
    });
  });

  group('normalizeEnvironmentReport', () {
    test('null / 非 Map：固定五键全 false', () {
      for (final Object? raw in <Object?>[null, 'x', 1, <Object?>[]]) {
        final Map<String, bool> report = normalizeEnvironmentReport(raw);
        expect(report.keys.toSet(), kEnvironmentKeys.toSet());
        expect(report.length, kEnvironmentKeys.length);
        expect(report.values, everyElement(isFalse));
      }
    });

    test('保留 true；非 bool 真值（"true"/1）、缺项与多余字段均被规范化', () {
      final Map<String, bool> report = normalizeEnvironmentReport(
        <Object?, Object?>{
          'root': true,
          'frida': true,
          'xposed': 'true',
          'emulator': 1,
          'debugger': false,
          'extra': true,
        },
      );
      expect(report, <String, bool>{
        'root': true,
        'frida': true,
        'xposed': false,
        'emulator': false,
        'debugger': false,
      });
    });

    test('String 键的 Map 也可解析（原生 StandardMessageCodec 返回形态）', () {
      final Map<String, bool> report = normalizeEnvironmentReport(
        <String, bool>{'debugger': true},
      );
      expect(report['debugger'], isTrue);
      expect(report['root'], isFalse);
      expect(report.length, kEnvironmentKeys.length);
    });
  });
}
