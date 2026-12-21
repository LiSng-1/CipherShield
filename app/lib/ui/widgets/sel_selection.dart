/// C7 多选批量的纯逻辑（不依赖 Flutter，方便单元测试）。
library;

import '../../data/models.dart';

/// 只保留当前可见条目的选中项；返回新集合，不修改 [selected]。
Set<String> pruneSelectionIds(Set<String> selected, Set<String> visibleIds) {
  if (selected.isEmpty) return <String>{};
  return selected.where(visibleIds.contains).toSet();
}

/// 点按切换单个条目的选中态；返回新集合，不修改 [selected]。
Set<String> toggleSelectionId(Set<String> selected, String id) {
  final Set<String> next = <String>{...selected};
  if (!next.remove(id)) next.add(id);
  return next;
}

/// 刷选：把 [hitIds] 命中的条目统一设为 [select]，其余选中保持不变。
Set<String> applyBrushSelection(
  Set<String> selected,
  Iterable<String> hitIds, {
  required bool select,
}) {
  final Set<String> next = <String>{...selected};
  if (select) {
    next.addAll(hitIds);
  } else {
    next.removeAll(hitIds);
  }
  return next;
}

/// 两个选中集合内容是否一致。
bool sameSelection(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

/// 底部批量操作条的按钮可用态（无选中或提交中一律禁用）。
class SelectionCapabilities {
  const SelectionCapabilities({
    required this.count,
    required this.canFavorite,
    required this.canUnfavorite,
    required this.canAddToAlbum,
    required this.canRecycle,
  });

  final int count;
  final bool canFavorite;
  final bool canUnfavorite;
  final bool canAddToAlbum;
  final bool canRecycle;
}

/// 按实际可产生的状态变更启用按钮：
/// 全部已收藏 →「收藏」禁用；没有收藏 →「取消收藏」禁用；混合 → 两者可用。
SelectionCapabilities selectionCapabilitiesFor(
  Iterable<Entry> selected, {
  bool busy = false,
}) {
  final List<Entry> entries = selected.toList(growable: false);
  final bool active = entries.isNotEmpty && !busy;
  return SelectionCapabilities(
    count: entries.length,
    canFavorite: active && entries.any((e) => !e.favorite),
    canUnfavorite: active && entries.any((e) => e.favorite),
    canAddToAlbum: active,
    canRecycle: active,
  );
}

/// 刷选自动滚动速度：指针进入滚动视口上/下边缘 [edge] 像素内时，
/// 返回本帧应滚动的带符号像素（负 = 向上滚，正 = 向下滚）；否则返回 0。
/// 越贴近边缘越快，最大为 [maxStep]。
double browseAutoScrollStep({
  required double pointerY,
  required double viewportTop,
  required double viewportBottom,
  double edge = 72,
  double maxStep = 12,
}) {
  if (edge <= 0 || maxStep <= 0 || viewportBottom <= viewportTop) return 0;
  final double topZoneEnd = viewportTop + edge;
  if (pointerY < topZoneEnd) {
    final double depth = ((topZoneEnd - pointerY) / edge).clamp(0.0, 1.0);
    return -maxStep * depth;
  }
  final double bottomZoneStart = viewportBottom - edge;
  if (pointerY > bottomZoneStart) {
    final double depth = ((pointerY - bottomZoneStart) / edge).clamp(0.0, 1.0);
    return maxStep * depth;
  }
  return 0;
}
