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

/// 后处理渲染实现签名：原始图字节 + 档位 + 解码宽度 → 处理后 PNG（失败返回 null）。
/// 默认使用 [renderVeiledPng]；测试可注入可控实现以覆盖在途/乱序完成等竞态。
typedef VeilPngRenderer =
    Future<Uint8List?> Function(Uint8List src, PreviewVeilMode mode, int width);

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
    this.renderer = renderVeiledPng,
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

  /// 后处理渲染实现；默认 [renderVeiledPng]（仅测试注入可控实现）。
  final VeilPngRenderer renderer;

  @override
  State<PreviewVeiledImage> createState() => _PreviewVeiledImageState();
}

/// 一次后处理请求的身份快照：发起时的输入、缓存键与渲染实现。
class _VeilJob {
  const _VeilJob({
    required this.token,
    required this.bytes,
    required this.veil,
    required this.viewer,
    required this.key,
    required this.width,
    required this.renderer,
    required this.cacheEpoch,
  });

  final int token;
  final Uint8List bytes;
  final PreviewVeilMode veil;
  final bool viewer;
  final String? key;
  final int width;
  final VeilPngRenderer renderer;
  final int cacheEpoch;
}

class _PreviewVeiledImageState extends State<PreviewVeiledImage> {
  Uint8List? _veiled;
  bool _inflight = false;
  int _token = 0;
  int? _bytesTag;

  @override
  void initState() {
    super.initState();
    _maybeProcess();
  }

  @override
  void didUpdateWidget(covariant PreviewVeiledImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool changed =
        !identical(oldWidget.bytes, widget.bytes) ||
        oldWidget.veil != widget.veil ||
        oldWidget.viewer != widget.viewer ||
        oldWidget.cacheKey != widget.cacheKey ||
        !identical(oldWidget.renderer, widget.renderer);
    if (!changed) return;
    if (!identical(oldWidget.bytes, widget.bytes)) {
      _bytesTag = null; // 惰性重算：仅后处理档需要时扫描字节。
    }
    // 输入变化：旧请求立即失效并复位在途标记，再按新输入重新发起。
    // 不能因旧请求仍 in-flight 就直接 return——否则旧结果回来时旧 token 仍等于
    // _token，会把旧输入/旧档位的 PNG 写入 _veiled 并留在旧缓存项里。
    _token++;
    _inflight = false;
    _veiled = null;
    _maybeProcess();
  }

  /// 输入字节内容指纹（FNV-1a 32 位，仅作缓存身份，不作安全用途）：
  /// 同一 cacheKey（如 entry id）下字节内容变化（编辑/重建缩略图）后，
  /// 不能命中旧内容的后处理结果。
  static int _fingerprint(Uint8List bytes) {
    int h = 0x811c9dc5;
    for (final int b in bytes) {
      h = ((h ^ b) * 0x01000193) & 0xffffffff;
    }
    return h;
  }

  String? get _cacheKey {
    final String? base = widget.cacheKey;
    if (base == null || !widget.veil.isPostProcess) return null;
    final int? w = widget.veil.decodeWidth(
      requested: null,
      viewer: widget.viewer,
    );
    final int tag = _bytesTag ??= _fingerprint(widget.bytes);
    return '$base|${widget.veil.name}|$w|${widget.bytes.length}|$tag';
  }

  void _maybeProcess() {
    final PreviewVeilMode veil = widget.veil;
    if (!veil.isPostProcess) return;
    final String? key = _cacheKey;
    if (key != null) {
      final Uint8List? hit = veilCache.peek(key);
      if (hit != null) {
        // 命中缓存：显示缓存结果，任何旧在途请求一并作废。
        _token++;
        _inflight = false;
        _veiled = hit;
        return;
      }
    }
    if (_inflight) return; // 当前输入已在渲染；输入变化时上方已复位。
    _inflight = true;
    final _VeilJob job = _VeilJob(
      token: ++_token,
      bytes: widget.bytes,
      veil: veil,
      viewer: widget.viewer,
      key: key,
      width: veil.decodeWidth(requested: null, viewer: widget.viewer)!,
      renderer: widget.renderer,
      cacheEpoch: veilCache.epoch,
    );
    unawaited(_run(job));
  }

  /// 完成回调的请求身份校验：token 与当前输入、缓存键、渲染实现必须全部匹配。
  bool _isCurrent(_VeilJob job) =>
      job.token == _token &&
      identical(job.bytes, widget.bytes) &&
      job.veil == widget.veil &&
      job.viewer == widget.viewer &&
      job.key == _cacheKey &&
      identical(job.renderer, widget.renderer);

  Future<void> _run(_VeilJob job) async {
    Uint8List? png;
    try {
      png = await job.renderer(job.bytes, job.veil, job.width);
    } catch (_) {
      png = null; // 注入实现抛错也按失败处理，保证 inflight 能复位。
    }
    // 旧请求（已被新输入作废）：直接丢弃——不改 _veiled、不复位新请求的
    // _inflight，也不写缓存（避免旧内容污染当前输入对应/新的缓存项）。
    if (!mounted || !_isCurrent(job)) return;
    _inflight = false;
    if (png == null) return; // 失败：保持安全占位，输入再次变化时可重新发起。
    final String? key = job.key;
    // 发起后缓存被 clear（锁定/切库/登出）：不得把已解出的明文后处理结果回填。
    if (key != null && job.cacheEpoch == veilCache.epoch) {
      veilCache.put(key, png);
    }
    setState(() => _veiled = png);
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
