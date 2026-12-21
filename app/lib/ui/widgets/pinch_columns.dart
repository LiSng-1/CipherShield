/// C6 捏合调列数的纯逻辑（不依赖 Flutter，方便单元测试）。
library;

/// 双指间距相对上一次列数变化（或手势开始）的倍率阈值。
/// 张开 ≥ 阈值 → 缩略图放大 → 列数减一；
/// 捏合 ≤ 1/阈值 → 缩略图缩小 → 列数加一。
const double pinchColumnsThreshold = 1.2;

/// 网格允许的列数范围。
const int minGridColumns = 2;
const int maxGridColumns = 4;

/// 根据当前列数与双指间距倍率 [scale] 计算下一档列数（钳制在 2..4）。
/// 处于阈值死区内原样返回 [columns]，因此滑动/轻触不会误改列数。
int pinchColumnsAfter({required int columns, required double scale}) {
  if (scale.isNaN || scale <= 0) return columns;
  final int current = columns.clamp(minGridColumns, maxGridColumns);
  if (scale >= pinchColumnsThreshold) {
    return (current - 1).clamp(minGridColumns, maxGridColumns);
  }
  if (scale <= 1 / pinchColumnsThreshold) {
    return (current + 1).clamp(minGridColumns, maxGridColumns);
  }
  return current;
}
