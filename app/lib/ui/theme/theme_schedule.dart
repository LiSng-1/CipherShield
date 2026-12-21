/// 深色时间表（外观设置）：在 [darkFromHour, darkToHour) 内强制深色，支持跨午夜。
/// 区间外仍按用户选择的 themeMode（light/system/dark）。
library;

bool isWithinDarkSchedule({
  required int hour,
  required int fromHour,
  required int toHour,
}) {
  final int h = hour % 24;
  final int from = fromHour.clamp(0, 23);
  final int to = toHour.clamp(0, 23);
  if (from == to) return false;
  if (from < to) return h >= from && h < to;
  // 跨午夜，例如 22 → 6：22..23 或 0..5
  return h >= from || h < to;
}

String effectiveThemeMode({
  required String mode,
  required bool darkScheduleEnabled,
  required int darkFromHour,
  required int darkToHour,
  required DateTime now,
}) {
  final String normalized = switch (mode.trim().toLowerCase()) {
    'dark' => 'dark',
    'system' => 'system',
    _ => 'light',
  };
  if (!darkScheduleEnabled) return normalized;
  if (isWithinDarkSchedule(
    hour: now.hour,
    fromHour: darkFromHour,
    toHour: darkToHour,
  )) {
    return 'dark';
  }
  return normalized;
}
