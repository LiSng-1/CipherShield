import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'blur_wrap.dart';

/// 预览遮挡档位（C11）：仅做「防瞥见」的视觉遮挡（缩略图/查看器缩略内容）；
/// 截图防泄由截屏保护（FLAG_SECURE）独立负责，二者互不替代。
///
/// 性能主线：遮挡尽量在「解码端降采样」完成，渲染端零 GPU pass。
/// - 零成本档（mosaic / mosaicSoft / block）：只调 cacheWidth + 插值，成本≈0；
/// - 一次性后处理档（smear / oil / halftone）：在 ≤64px 小图上做一次像素处理
///   并缓存，无持续开销（详见 `veil_postprocess.dart` / `veil_cache.dart`）；
/// - blur：小纹理 + ImageFilter 高斯模糊，是三类里最贵的一档。
enum PreviewVeilMode {
  /// 关闭遮挡。
  off,

  /// 硬边马赛克：解码端降采样 + nearest 放大的经典像素块。
  mosaic,

  /// 软边马赛克：同上但以双线性（low）放大，边缘柔和朦胧。
  mosaicSoft,

  /// 色块化：更小降采样 + nearest，近纯色块拼贴，遮挡更彻底、解码更省。
  block,

  /// 涂抹：低分辨率后处理，径向拖尾抹花，一次性 + 缓存。
  smear,

  /// 油画化：低分辨率后处理，邻域主导色色块，一次性 + 缓存。
  oil,

  /// 半色调网点：低分辨率后处理，彩色网点，一次性 + 缓存。
  halftone,

  /// 高斯模糊：小纹理 + ImageFilter.blur。
  blur;

  /// 是否走「低分辨率一次性后处理」路径（涂抹/油画/半色调）。
  bool get isPostProcess =>
      this == PreviewVeilMode.smear ||
      this == PreviewVeilMode.oil ||
      this == PreviewVeilMode.halftone;

  /// 是否为高斯模糊档。
  bool get isBlur => this == PreviewVeilMode.blur;

  /// 是否为「解码端零成本」档（不包 ImageFilter、不逐像素）。
  bool get isDecodeVeil =>
      this == PreviewVeilMode.mosaic ||
      this == PreviewVeilMode.mosaicSoft ||
      this == PreviewVeilMode.block;

  /// 网格/缩略图场景的基准解码宽度（物理像素）。
  int get thumbBaseWidth => switch (this) {
    PreviewVeilMode.off => 0,
    PreviewVeilMode.mosaic || PreviewVeilMode.mosaicSoft => 16,
    PreviewVeilMode.block => 10,
    PreviewVeilMode.smear ||
    PreviewVeilMode.oil ||
    PreviewVeilMode.halftone => 48,
    PreviewVeilMode.blur => 128,
  };

  /// 查看器场景的基准解码宽度（物理像素）。
  int get viewerBaseWidth => switch (this) {
    PreviewVeilMode.off => 0,
    PreviewVeilMode.mosaic || PreviewVeilMode.mosaicSoft => 24,
    PreviewVeilMode.block => 16,
    PreviewVeilMode.smear ||
    PreviewVeilMode.oil ||
    PreviewVeilMode.halftone => 64,
    PreviewVeilMode.blur => 256,
  };

  /// 各档解码宽度（不超过调用点显式 [requested]）；off 时保持 [requested] 现状。
  int? decodeWidth({required int? requested, required bool viewer}) {
    if (this == PreviewVeilMode.off) return requested;
    final int base = viewer ? viewerBaseWidth : thumbBaseWidth;
    return requested == null ? base : math.min(requested, base);
  }

  /// 放大插值：硬边像素块/后处理纹理用 nearest 保留硬边；软边与模糊用 low。
  FilterQuality get filterQuality => switch (this) {
    PreviewVeilMode.mosaicSoft ||
    PreviewVeilMode.blur ||
    PreviewVeilMode.off => FilterQuality.low,
    _ => FilterQuality.none,
  };
}

/// 兼容解析：优先取 [s]（合法值见 [previewVeilModeToJson]，非法值→off）；
/// [s] 为 null 时回退 legacy `blurPreviews`（true→blur，false→off）。
PreviewVeilMode previewVeilModeFrom(String? s, bool legacyBlurPreviews) {
  if (s == null) {
    return legacyBlurPreviews ? PreviewVeilMode.blur : PreviewVeilMode.off;
  }
  return switch (s.trim().toLowerCase()) {
    'mosaic' => PreviewVeilMode.mosaic,
    'mosaicsoft' || 'soft' || 'softmosaic' => PreviewVeilMode.mosaicSoft,
    'block' || 'blocks' || 'colorblock' => PreviewVeilMode.block,
    'smear' || 'smudge' => PreviewVeilMode.smear,
    'oil' || 'oilpaint' => PreviewVeilMode.oil,
    'halftone' || 'halftones' => PreviewVeilMode.halftone,
    'blur' => PreviewVeilMode.blur,
    _ => PreviewVeilMode.off,
  };
}

/// 存储串：与 [previewVeilModeFrom] 的合法值一一对应（roundtrip 稳定）。
String previewVeilModeToJson(PreviewVeilMode m) => m.name;

/// 预览遮挡包裹层：按档位对任意 child 施加遮挡，替代旧 `BlurWrap` 二态模糊。
///
/// 仅承载「零成本档 + blur」的通用 child 遮挡；对非图片 child，涂抹/油画/
/// 半色调等逐像素效果无法施加，统一退化为块状缩放遮挡（安全兜底）。
/// 图片路径请走 `PreviewVeiledImage`（提供真正的涂抹等后处理）。
class PreviewVeil extends StatelessWidget {
  const PreviewVeil({
    super.key,
    required this.mode,
    required this.child,
    this.mosaicSize = 16,
    this.blurSigma = 8,
  });

  final PreviewVeilMode mode;
  final Widget child;

  /// 马赛克块边长（逻辑像素），越大遮挡越强。
  final double mosaicSize;

  /// 高斯模糊 sigma；小纹理模糊即可，旧实现 σ8–18 的大核是帧率大头。
  final double blurSigma;

  @override
  Widget build(BuildContext context) {
    switch (mode) {
      case PreviewVeilMode.off:
        return child;
      case PreviewVeilMode.blur:
        return BlurWrap(enabled: true, sigma: blurSigma, child: child);
      case PreviewVeilMode.mosaic:
      case PreviewVeilMode.mosaicSoft:
      case PreviewVeilMode.block:
      case PreviewVeilMode.smear:
      case PreviewVeilMode.oil:
      case PreviewVeilMode.halftone:
        // 经典小纹理放大：RepaintBoundary 离屏隔离 + 内层放大绘制、
        // 外层以缩小还原，得到硬边像素块（软边档以 low 插值柔化）。
        // 两层 Transform 均以中心为原点，复合后几何位置不变。
        final double block = mosaicSize < 1 ? 1 : mosaicSize;
        final FilterQuality fq = mode == PreviewVeilMode.mosaicSoft
            ? FilterQuality.low
            : FilterQuality.none;
        return RepaintBoundary(
          child: Transform.scale(
            scale: 1 / block,
            filterQuality: fq,
            child: Transform.scale(
              scale: block,
              filterQuality: fq,
              child: child,
            ),
          ),
        );
    }
  }
}
