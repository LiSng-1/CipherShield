/// C2 时间轴分组：只在 C5 排序后的列表上按连续段插入「年 → 日」分组，
/// 绝不重新排序。纯 Dart 逻辑，方便单元测试。
library;

import '../../l10n/l10n.dart';

/// 一个日期分组：覆盖 [start, end) 的原始（已排序）下标区间。
class TimelineDaySection {
  const TimelineDaySection({
    required this.label,
    required this.start,
    required this.end,
    required this.dayStamp,
  });

  /// 「今天」「昨天」或「M月d日」。
  final String label;

  /// 闭开区间 [start, end)，指向传入的已排序下标。
  final int start;
  final int end;

  /// 本地日历日的整数戳（year * 10000 + month * 100 + day）。
  final int dayStamp;

  int get count => end - start;
}

/// 一个年份分组：包含若干按原列表顺序出现的日期分组。
class TimelineYearSection {
  const TimelineYearSection({required this.year, required this.days});

  final int year;
  final List<TimelineDaySection> days;

  int get count =>
      days.fold(0, (int sum, TimelineDaySection d) => sum + d.count);
}

/// 日级标题：今天 / 昨天 / M月d日。按本地日历日比较（避免夏令时小时差）。
String timelineDayLabel(int takenAtMs, {DateTime? now}) {
  final DateTime ref = now ?? DateTime.now();
  final DateTime local = DateTime.fromMillisecondsSinceEpoch(takenAtMs);
  final int dayDiff = DateTime.utc(
    ref.year,
    ref.month,
    ref.day,
  ).difference(DateTime.utc(local.year, local.month, local.day)).inDays;
  // 无 BuildContext 的纯函数：走 gL10n 模式（未同步时回退模板中文，
  // 兜底原文与 arb 中文值逐字一致；单测不构建 App，恒走兜底）。
  if (dayDiff == 0) return gL10n?.home_timeline_today ?? '今天';
  if (dayDiff == 1) return gL10n?.home_timeline_yesterday ?? '昨天';
  return gL10n?.timeline_date(local.day, local.month) ??
      '${local.month}月${local.day}日';
}

/// 按「年 → 日」切分 [takenAtMs]（必须已是 C5 排序后的顺序）。
///
/// 只合并相邻且处于同一年的同一天条目；一旦日期变化就开新的日期分组，
/// 年份变化就开新的年份分组。因此所有分组依次拼起来严格等于原下标顺序
/// `0..n-1`（不会为了聚合相同日期而重排）。[now] 仅用于注入测试时间。
List<TimelineYearSection> buildTimelineYears(
  List<int> takenAtMs, {
  DateTime? now,
}) {
  final DateTime ref = now ?? DateTime.now();
  final List<TimelineYearSection> result = <TimelineYearSection>[];
  List<TimelineDaySection> days = <TimelineDaySection>[];

  int? year;
  int? dayStamp;
  int start = 0;
  String label = '';

  void flushDay(int end) {
    final int? stamp = dayStamp;
    if (stamp == null) return;
    days.add(
      TimelineDaySection(label: label, start: start, end: end, dayStamp: stamp),
    );
    dayStamp = null;
  }

  void flushYear() {
    final int? y = year;
    if (y == null) return;
    result.add(TimelineYearSection(year: y, days: days));
    days = <TimelineDaySection>[];
    year = null;
  }

  for (int i = 0; i < takenAtMs.length; i++) {
    final DateTime local = DateTime.fromMillisecondsSinceEpoch(takenAtMs[i]);
    final int stamp = local.year * 10000 + local.month * 100 + local.day;
    if (stamp == dayStamp) continue;
    flushDay(i);
    if (local.year != year) {
      flushYear();
      year = local.year;
    }
    dayStamp = stamp;
    start = i;
    label = timelineDayLabel(takenAtMs[i], now: ref);
  }
  flushDay(takenAtMs.length);
  flushYear();
  return result;
}
