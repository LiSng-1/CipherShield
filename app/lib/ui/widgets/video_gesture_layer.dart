/// 视频播放器 F4 手势状态机（纯 Dart，无 Flutter 依赖，可直接单测）。
///
/// 缩放模型（对齐旧 App「适应 = 1 / 铺满 = cover」语义，见 docs/reference/17 §画面几何）：
/// - 画面永远按 contain（适应）尺寸铺底；
/// - [VideoGestureState.scale] 是相对 contain 底的绝对缩放，钳制 1–5x；
/// - 「铺满」= scale 置为 coverScale（≤5），由设置项 `videoFillScreen` 持久化；
/// - [VideoGestureState.tx]/[VideoGestureState.ty] 为视口坐标系平移，按内容边界钳制
///   （内容小于视口的轴锁 0，不产生黑边位移）。
///
/// 手势竞争（对齐 Flutter ScaleGestureRecognizer 的分段语义：指头数变化会
/// 拆段并各派发 onEnd/onStart，`details.scale` 每段从 1.0 起）：
/// - 每段独立「一次单指拖动只判一次主轴」；
/// - 1x 态单指：主轴锁 horizontal → F7 横滑 seek；vertical → F5/F6 竖滑（亮度/音量）；
/// - 放大态（scale > 1，含「铺满」cover 底）单指：平移优先（双轴），seek 让位。
///
/// 降级点（本文件不含、任务明确不做，标注备查）：
/// - PIP（Q1 首版降级）、加密字幕（Q2 属 M4）、响度增强、F9 精细拖动/LoadControl、
///   F11 片头片尾跳过、通知栏媒体控制（无插件降级）。
///
/// F5/F6 映射（纯函数 [hudValueFromDrag] / [hudIsBrightness]）与本状态机同文件，
/// 便于直接单测；消费方为 video_player_page 的 HUD。
library;

import 'dart:math' as math;

/// 单指拖动的主轴判定结果（每个手势只判一次）。
enum VideoDragAxis { horizontal, vertical }

/// 单指拖动增量的消费方式。
enum VideoDragConsume {
  /// 尚未越过主轴判定阈值，暂不消费。
  none,

  /// 1x 态横滑：调用方做 F7 seek 预览。
  seek,

  /// 1x 态竖滑：F5/F6 亮度/音量（调用方经 [hudValueFromDrag] 映射消费）。
  hud,

  /// 放大态：已被本状态机转成平移。
  pan,
}

/// F4 画面变换状态机：缩放（焦点）+ 平移 + 主轴判定。
class VideoGestureState {
  VideoGestureState();

  /// 缩放下限（1x 适应）。
  static const double minScale = 1.0;

  /// 缩放上限（5x）。
  static const double maxScale = 5.0;

  /// 单指拖动主轴判定阈值（px）。
  static const double axisSlop = 8.0;

  /// 判定「放大态」的容差。
  static const double zoomEps = 0.001;

  /// 当前绝对缩放（相对 contain 底）。
  double scale = minScale;

  /// 视口坐标系平移。
  double tx = 0.0;
  double ty = 0.0;

  /// 用户是否已改动过变换（未改动时随布局变化重算 base）。
  bool touched = false;

  /// 本段累计横向位移（px，主轴判定用）。
  double get totalDx => _totalDx;

  /// 本段累计纵向位移（px，F5/F6 增量映射基线用）。
  double get totalDy => _totalDy;

  VideoDragAxis? _axis;
  double _totalDx = 0.0;
  double _totalDy = 0.0;
  double _prevFx = 0.0;
  double _prevFy = 0.0;

  /// 是否放大态（平移优先、双击复位的触发条件）。
  bool get isZoomed => scale > minScale + zoomEps;

  /// 手势段开始：清空主轴/累计位移，并记录初始焦点。
  void beginGesture({double fx = 0, double fy = 0}) {
    _axis = null;
    _totalDx = 0.0;
    _totalDy = 0.0;
    _prevFx = fx;
    _prevFy = fy;
  }

  /// 手势段结束：清空瞬态（变换本身保留）。
  void endGesture() {
    _axis = null;
    _totalDx = 0.0;
    _totalDy = 0.0;
  }

  /// 双指捏合：[factor] 为相对上次捏合事件的增量倍率，(fx, fy) 为当前焦点（视口坐标）。
  ///
  /// 焦点缩放：捏合前后焦点下的内容点保持不动：
  /// `t' = f1 - c - k * (f0 - c - t)`，其中 c 为视口中心、k 为钳制后的实际倍率、
  /// f0 为上一事件焦点（内部由事件流推算，含焦点拖移分量）。
  void pinchBy({
    required double factor,
    required double fx,
    required double fy,
    required double viewportW,
    required double viewportH,
    required double contentW,
    required double contentH,
  }) {
    final double target = _clampScale(scale * factor);
    final double k = scale == 0.0 ? 1.0 : target / scale;
    final double cx = viewportW / 2;
    final double cy = viewportH / 2;
    final double f0x = _prevFx;
    final double f0y = _prevFy;
    tx = fx - cx - k * (f0x - cx - tx);
    ty = fy - cy - k * (f0y - cy - ty);
    scale = target;
    touched = true;
    _prevFx = fx;
    _prevFy = fy;
    _clampPan(viewportW, viewportH, contentW, contentH);
  }

  /// 单指移动增量（视口像素）。
  ///
  /// 1x 态：累计越过 [axisSlop] 后锁定主轴（每段一次），horizontal → [VideoDragConsume.seek]，
  /// vertical → [VideoDragConsume.hud]；放大态：直接平移 → [VideoDragConsume.pan]。
  VideoDragConsume singleDragBy(
    double dx,
    double dy, {
    required double fx,
    required double fy,
    required double viewportW,
    required double viewportH,
    required double contentW,
    required double contentH,
  }) {
    _prevFx = fx;
    _prevFy = fy;
    if (isZoomed) {
      tx += dx;
      ty += dy;
      touched = true;
      _clampPan(viewportW, viewportH, contentW, contentH);
      return VideoDragConsume.pan;
    }
    _totalDx += dx;
    _totalDy += dy;
    if (_axis == null) {
      if (_totalDx.abs() < axisSlop && _totalDy.abs() < axisSlop) {
        return VideoDragConsume.none;
      }
      _axis = _totalDx.abs() >= _totalDy.abs()
          ? VideoDragAxis.horizontal
          : VideoDragAxis.vertical;
    }
    return _axis == VideoDragAxis.horizontal
        ? VideoDragConsume.seek
        : VideoDragConsume.hud;
  }

  /// 复位：回 1x 适应模式（平移清零、用户改动标记清除）。
  void reset() {
    scale = minScale;
    tx = 0.0;
    ty = 0.0;
    touched = false;
    _axis = null;
    _totalDx = 0.0;
    _totalDy = 0.0;
  }

  /// 直接置底（适应 = 1 / 铺满 = coverScale），平移清零。
  void setBase(double baseScale) {
    scale = _clampScale(baseScale);
    tx = 0.0;
    ty = 0.0;
    touched = false;
    _axis = null;
    _totalDx = 0.0;
    _totalDy = 0.0;
  }

  double _clampScale(double s) => math.min(math.max(s, minScale), maxScale);

  /// 平移钳制：内容缩放后小于视口的轴锁 0；否则不露出内容边界。
  void _clampPan(
    double viewportW,
    double viewportH,
    double contentW,
    double contentH,
  ) {
    final double maxX = math.max(0.0, contentW * scale / 2 - viewportW / 2);
    final double maxY = math.max(0.0, contentH * scale / 2 - viewportH / 2);
    tx = math.min(math.max(tx, -maxX), maxX);
    ty = math.min(math.max(ty, -maxY), maxY);
  }
}

/// contain（适应）尺寸：视频按 [videoRatio] 完整放入 (viewportW, viewportH) 的最大尺寸。
({double width, double height}) containSize(
  double videoRatio,
  double viewportW,
  double viewportH,
) {
  final double ratio = videoRatio <= 0 ? 16 / 9 : videoRatio;
  double w = viewportW;
  double h = viewportW / ratio;
  if (h > viewportH) {
    h = viewportH;
    w = viewportH * ratio;
  }
  return (width: w, height: h);
}

/// cover（铺满）倍数：相对 contain 底的缩放，使画面铺满视口（超出部分由平移/裁剪吸收）。
double coverScale(double videoRatio, double viewportW, double viewportH) {
  final ({double width, double height}) fit = containSize(
    videoRatio,
    viewportW,
    viewportH,
  );
  return math.max(viewportW / fit.width, viewportH / fit.height);
}

// ---------------------------------------------------------------------------
// F5/F6 竖滑 → 亮度/音量映射（纯函数，可直接单测）
// ---------------------------------------------------------------------------

/// F5/F6 竖滑增量映射：以手势起点值 [current] 为基线，按本段累计纵向拖动 [dragDy]
/// （px，上拖为负、下拖为正）做「拖动距离/屏高」1:1 线性映射——
/// 上拖增大、下拖减小，全程拖动走完 0..1，钳制 0..1。
/// 返回生效值与是否到顶/到底（边界反馈用）。
({double value, bool atMin, bool atMax}) hudValueFromDrag({
  required double current,
  required double dragDy,
  required double viewportH,
}) {
  final double base = current.clamp(0.0, 1.0);
  if (viewportH <= 0) return (value: base, atMin: false, atMax: false);
  final double raw = base - dragDy / viewportH;
  return (value: raw.clamp(0.0, 1.0), atMin: raw <= 0.0, atMax: raw >= 1.0);
}

/// F5/F6 分侧判定：触点（按下点）在左半屏 → 亮度（F5）；否则 → 音量（F6）。
bool hudIsBrightness(double touchX, double viewportW) => touchX < viewportW / 2;
