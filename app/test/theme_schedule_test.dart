import 'package:cipher_shield/ui/theme/theme_schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isWithinDarkSchedule', () {
    test('same-day range', () {
      expect(isWithinDarkSchedule(hour: 8, fromHour: 8, toHour: 18), isTrue);
      expect(isWithinDarkSchedule(hour: 17, fromHour: 8, toHour: 18), isTrue);
      expect(isWithinDarkSchedule(hour: 18, fromHour: 8, toHour: 18), isFalse);
      expect(isWithinDarkSchedule(hour: 7, fromHour: 8, toHour: 18), isFalse);
    });

    test('cross-midnight range', () {
      expect(isWithinDarkSchedule(hour: 22, fromHour: 22, toHour: 6), isTrue);
      expect(isWithinDarkSchedule(hour: 0, fromHour: 22, toHour: 6), isTrue);
      expect(isWithinDarkSchedule(hour: 5, fromHour: 22, toHour: 6), isTrue);
      expect(isWithinDarkSchedule(hour: 6, fromHour: 22, toHour: 6), isFalse);
      expect(isWithinDarkSchedule(hour: 12, fromHour: 22, toHour: 6), isFalse);
    });

    test('empty range never matches', () {
      expect(isWithinDarkSchedule(hour: 12, fromHour: 6, toHour: 6), isFalse);
    });
  });

  group('effectiveThemeMode', () {
    final DateTime noon = DateTime(2026, 1, 1, 12);
    final DateTime night = DateTime(2026, 1, 1, 23);
    test('disabled keeps requested mode', () {
      expect(
        effectiveThemeMode(
          mode: 'light',
          darkScheduleEnabled: false,
          darkFromHour: 22,
          darkToHour: 6,
          now: night,
        ),
        'light',
      );
    });
    test('enabled returns dark inside range and requested mode outside', () {
      expect(
        effectiveThemeMode(
          mode: 'light',
          darkScheduleEnabled: true,
          darkFromHour: 22,
          darkToHour: 6,
          now: night,
        ),
        'dark',
      );
      expect(
        effectiveThemeMode(
          mode: 'light',
          darkScheduleEnabled: true,
          darkFromHour: 22,
          darkToHour: 6,
          now: noon,
        ),
        'light',
      );
    });
  });
}
