import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../theme/ds_tokens.dart';
import 'preview_veil.dart';
import 'veiled_image.dart';

/// 异步缩略图：首帧只读内存缓存命中；未命中时展示占位，后台异步读密文文件 +
/// 解密后局部 setState（不重建整片网格）。所有网格/胶片条统一走这条路径。
///
/// 状态保持：同一 Entry id 滚动复用/重建时不会重复发起；缓存淘汰后若 widget
/// 仍保留旧字节，图片仍可显示（字节有效），直到该 tile 被回收。
///
/// 遮挡渲染统一委托 [PreviewVeiledImage]：零成本档（马赛克/软边/色块）走解码端
/// 降采样，涂抹/油画/半色调走一次性后处理，blur 走小纹理 + 高斯模糊。
class CbxThumb extends ConsumerStatefulWidget {
  const CbxThumb({
    super.key,
    required this.entry,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.veil = PreviewVeilMode.off,
    this.blur = false,
    this.blurSigma = 8,
    this.placeholder,
  });

  final Entry entry;
  final double? width;
  final double? height;
  final BoxFit fit;

  /// 物理解码宽度；避免把 512/1024 的缩略图原尺寸整幅解码进内存。
  final int? cacheWidth;

  /// 预览遮挡档位（C11），语义见 [PreviewVeilMode]。
  final PreviewVeilMode veil;

  /// 旧「一键模糊预览」兼容参数（legacy `blurPreviews`）：仅当 [veil] 未显式
  /// 指定（off）时 `blur: true` 映射到 blur 档，既有调用编译与语义不破坏。
  final bool blur;
  final double blurSigma;
  final Widget? placeholder;

  @override
  ConsumerState<CbxThumb> createState() => _CbxThumbState();
}

class _CbxThumbState extends ConsumerState<CbxThumb> {
  Uint8List? _bytes;
  int _request = 0;

  /// veil 显式优先；否则旧 `blur: true` 映射到 blur 档（兼容 legacy 调用点）。
  PreviewVeilMode get _effectiveVeil => widget.veil != PreviewVeilMode.off
      ? widget.veil
      : (widget.blur ? PreviewVeilMode.blur : PreviewVeilMode.off);

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant CbxThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id ||
        oldWidget.entry.thumbRef != widget.entry.thumbRef) {
      _bytes = null;
      _resolve();
    }
  }

  void _resolve() {
    // 无条件开启新一代请求：命中缓存的分支也必须让旧条目的在途请求失效，
    // 否则旧条目延迟返回时仍能通过 request 校验，把旧字节写到新条目上。
    final int request = ++_request;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final Uint8List? hit = lib.peekThumb(widget.entry);
    if (hit != null) {
      _bytes = hit;
      return;
    }
    _bytes = null;
    lib.loadThumb(widget.entry).then((Uint8List? value) {
      // 仅接受仍属当前条目/当前请求的结果；旧请求与 dispose 后回调一律丢弃。
      if (!mounted || request != _request) return;
      if (identical(value, _bytes)) return;
      setState(() => _bytes = value);
    });
  }

  @override
  void dispose() {
    _request++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    if (bytes == null) {
      return widget.placeholder ??
          Icon(
            widget.entry.kind == EntryKind.video
                ? Icons.movie_outlined
                : Icons.image_outlined,
            color: DsColors.textTertiary,
            size: 30,
          );
    }
    return PreviewVeiledImage(
      bytes: bytes,
      veil: _effectiveVeil,
      cacheWidth: widget.cacheWidth,
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      blurSigma: widget.blurSigma,
      cacheKey: widget.entry.id,
    );
  }
}
