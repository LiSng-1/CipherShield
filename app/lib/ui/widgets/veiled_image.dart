import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../data/veil_cache.dart';
import 'blur_wrap.dart';
import 'preview_veil.dart';
import 'veil_postprocess.dart';

/// 把 [src] 解码成 [width] 宽的小图，施加 [mode] 后处理，返回 PNG 字节。
/// 一次性流水线：解码小图 → rawRgba → 像素处理 → 重建 → PNG。失败返回 null。
Future<Uint8List?> renderVeiledPng(
  Uint8List src,
  PreviewVeilMode mode,
  int width,
) async {
  try {
    final ui.Codec codec = await ui.instantiateImageCodec(
      src,
      targetWidth: width,
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    final ui.Image image = frame.image;
    final int w = image.width, h = image.height;
    final ByteData? bd = await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    image.dispose();
    codec.dispose();
    if (bd == null) return null;
    final Uint8List rgba = Uint8List.view(
      bd.buffer,
      bd.offsetInBytes,
      bd.lengthInBytes,
    );
    applyVeilEffect(rgba, w, h, mode);
    final Completer<ui.Image> done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      w,
      h,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    final ui.Image out = await done.future;
    final ByteData? png = await out.toByteData(format: ui.ImageByteFormat.png);
    out.dispose();
    if (png == null) return null;
    return Uint8List.view(png.buffer, png.offsetInBytes, png.lengthInBytes);
  } catch (_) {
    return null;
  }
}

/// 预览遮挡图片渲染：统一承载 off / 解码端零成本档 / blur / 一次性后处理档。
///
/// - 零成本档、blur、off：直接 `Image.memory` 解码端渲染（无持续开销）；
/// - 后处理档（涂抹/油画/半色调）：就绪前以降采样遮挡占位（安全、不闪清晰图），
///   就绪后切换为处理后的 PNG（nearest 放大）。结果经 [VeilCache] 复用。
class PreviewVeiledImage extends StatefulWidget {
  const PreviewVeiledImage({
    super.key,
    required this.bytes,
    required this.veil,
    this.cacheWidth,
    this.viewer = false,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.blurSigma = 8,
    this.cacheKey,
  });

  /// 就绪的原始图字节（解密后）。
  final Uint8List bytes;

  /// 遮挡档位。
  final PreviewVeilMode veil;

  /// 调用点显式解码宽度（off/各档均不超过它）。
  final int? cacheWidth;

  /// 是否为查看器场景（用更宽的解码基准）。
  final bool viewer;

  final BoxFit fit;
  final double? width;
  final double? height;

  /// 高斯模糊 sigma（blur 档）。
  final double blurSigma;

  /// 后处理结果缓存键（建议传 entry id）；null 则只在 State 内复用、不写全局缓存。
  final String? cacheKey;

  @override
  State<PreviewVeiledImage> createState() => _PreviewVeiledImageState();
}

class _PreviewVeiledImageState extends State<PreviewVeiledImage> {
  Uint8List? _veiled;
  bool _inflight = false;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _maybeProcess();
  }

  @override
  void didUpdateWidget(covariant PreviewVeiledImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.bytes != widget.bytes ||
        oldWidget.veil != widget.veil ||
        oldWidget.viewer != widget.viewer) {
      _veiled = null;
      _maybeProcess();
    }
  }

  String? get _cacheKey {
    final String? base = widget.cacheKey;
    if (base == null) return null;
    final int w = widget.veil
        .decodeWidth(requested: null, viewer: widget.viewer)!;
    return '$base|${widget.veil.name}|$w';
  }

  void _maybeProcess() {
    if (!widget.veil.isPostProcess) return;
    final String? key = _cacheKey;
    if (key != null) {
      final Uint8List? hit = veilCache.peek(key);
      if (hit != null) {
        _veiled = hit;
        return;
      }
    }
    if (_inflight) return;
    _inflight = true;
    final int token = ++_token;
    _render().then((Uint8List? png) {
      if (!mounted || token != _token) return;
      _inflight = false;
      if (png != null) {
        if (key != null) veilCache.put(key, png);
        setState(() => _veiled = png);
      }
    });
  }

  Future<Uint8List?> _render() {
    final int w = widget.veil
        .decodeWidth(requested: null, viewer: widget.viewer)!;
    return renderVeiledPng(widget.bytes, widget.veil, w);
  }

  @override
  Widget build(BuildContext context) {
    final PreviewVeilMode veil = widget.veil;
    // 后处理档就绪后：显示处理结果（nearest 放大保留涂抹/网点纹理）。
    if (veil.isPostProcess && _veiled != null) {
      return Image.memory(
        _veiled!,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        gaplessPlayback: true,
        filterQuality: FilterQuality.none,
      );
    }
    // off / 零成本档 / blur / 后处理未就绪占位：解码端渲染。
    final int? cw = veil.decodeWidth(
      requested: widget.cacheWidth,
      viewer: widget.viewer,
    );
    final Widget image = Image.memory(
      widget.bytes,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      gaplessPlayback: true,
      cacheWidth: cw,
      filterQuality: veil.filterQuality,
    );
    if (veil.isBlur) {
      return BlurWrap(enabled: true, sigma: widget.blurSigma, child: image);
    }
    return image;
  }
}
