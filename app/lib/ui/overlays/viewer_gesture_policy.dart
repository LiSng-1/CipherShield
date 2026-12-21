/// 图片查看器手势/系统返回冲突策略（纯函数，便于单测）。
///
/// Android 手势导航从屏幕左右边缘起手时由系统接管为「返回」；应用无法可靠地
/// 用 `setSystemGestureExclusionRects` 排除整条边（系统限制每侧 200dp、且从底部
/// 起算）。因此查看器约定：
/// - 屏幕边缘 guard 内起手的横滑不抢作翻页，交给系统返回（回到网格）；
/// - 画面内容区（左右各留 guard 之后）横滑翻页；
/// - chrome 隐藏时，点按左侧 28% → 上一张、右侧 28% → 下一张、中间 → 唤出 chrome；
/// - chrome 显示时另有明确的左右箭头按钮，第一张/最后一张对应方向禁用。
const double kViewerSystemEdgeGuard = 28.0;

/// 横滑起点是否在可翻页的内容区（避开系统返回手势热区）。
bool viewerAllowsHorizontalStart({
  required double x,
  required double width,
  double edgeGuard = kViewerSystemEdgeGuard,
}) {
  if (!width.isFinite || width <= 0) return false;
  final double guard = edgeGuard.clamp(0.0, width / 2);
  return x >= guard && x <= width - guard;
}

/// chrome 隐藏时，点按位置对应翻页方向：-1 上一张，+1 下一张，0 中间（切换 chrome）。
int viewerSideTapDirection({
  required double x,
  required double width,
  double edgeZoneFraction = 0.28,
}) {
  if (!width.isFinite || width <= 0) return 0;
  final double f = edgeZoneFraction.clamp(0.05, 0.45);
  if (x < width * f) return -1;
  if (x > width * (1 - f)) return 1;
  return 0;
}
