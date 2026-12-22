import 'dart:convert' show utf8;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_svg/flutter_svg.dart';

import '../bridge/image_thumb_bridge.dart';

/// 特殊图片格式：Dart 侧 `dart:ui` 的图片解码器无法直接解码，
/// 必须先在内存里转换成位图（PNG/JPEG）再交给引擎显示。
enum SpecialImageFormat {
  /// 矢量图：`flutter_svg` 解析后用 `Picture.toImage` 预渲染成位图。
  svg,

  /// iPhone 照片：交给 Android `BitmapFactory`（原生支持 HEIF）解码。
  heic,
}

/// SVG 预渲染位图的长边硬上限（像素）。超过的 viewBox 等比缩小到该值，
/// 避免超大矢量图一次性栅格化占满内存（2048² × 4B ≈ 16 MB）。
const int kSvgMaxPx = 2048;

/// HEIC 兜底解码的包围盒上限（调用方未给目标尺寸时使用）。
const int kHeicMaxPx = 2048;

/// 特殊格式解码得到的位图：编码字节（PNG/JPEG）+ 位图像素尺寸 + 原始内容尺寸。
///
/// [pixelWidth]/[pixelHeight] 是 [bytes] 解码后的真实像素；
/// [contentWidth]/[contentHeight] 是内容的原始尺寸（SVG 取 viewBox、
/// HEIC 取方向校正后的完整原图），供查看器宽高比与信息展示使用。
class SpecialImageBitmap {
  const SpecialImageBitmap({
    required this.bytes,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.contentWidth,
    required this.contentHeight,
    required this.format,
  });

  final Uint8List bytes;
  final int pixelWidth;
  final int pixelHeight;
  final int contentWidth;
  final int contentHeight;
  final SpecialImageFormat format;
}

/// HEIF/HEIC 的 brands：主 brand 直接命中即判定；`mif1`/`msf1` 是通用
/// HEIF 容器 brand，需继续在 compatible brands 里找（AVIF 同样用 `mif1`）。
const List<String> _heicPrimaryBrands = <String>[
  'heic',
  'heix',
  'hevc',
  'hevx',
  'heim',
  'heis',
  'hevm',
  'hevs',
  'heif',
];
const List<String> _heicCompatibleBrands = <String>[
  'heic',
  'heix',
  'hevc',
  'hevx',
  'heim',
  'heis',
  'hevm',
  'hevs',
];

String? _ascii(Uint8List bytes, int offset, int length) {
  if (offset < 0 || offset + length > bytes.length) return null;
  final StringBuffer sb = StringBuffer();
  for (int i = offset; i < offset + length; i++) {
    final int c = bytes[i];
    if (c < 0x20 || c > 0x7E) return null;
    sb.writeCharCode(c);
  }
  return sb.toString();
}

/// 嗅探 HEIF 容器：`[4..8] == 'ftyp'`，主 brand 为 HEIC 系列，或主 brand 为
/// `mif1`/`msf1` 且 compatible brands 含 HEIC 系列（据此排除 AVIF）。
bool _isHeifContainer(Uint8List bytes) {
  if (bytes.length < 16) return false;
  if (_ascii(bytes, 4, 4) != 'ftyp') return false;
  final String? brand = _ascii(bytes, 8, 4);
  if (brand == null) return false;
  if (_heicPrimaryBrands.contains(brand)) return true;
  if (brand != 'mif1' && brand != 'msf1') return false;
  // ftyp box 大小（含头 8 字节）决定 compatible brands 的扫描范围。
  final int boxSize =
      (bytes[0] << 24) | (bytes[1] << 16) | (bytes[2] << 8) | bytes[3];
  final int end = boxSize > 0 && boxSize <= bytes.length ? boxSize : bytes.length;
  for (int off = 16; off + 4 <= end; off += 4) {
    final String? compat = _ascii(bytes, off, 4);
    if (compat != null && _heicCompatibleBrands.contains(compat)) return true;
  }
  return false;
}

/// SVG 文本头嗅探：跳过 BOM、空白、XML 声明、注释与 DOCTYPE 后必须出现 `<svg`。
bool _looksLikeSvg(Uint8List bytes) {
  if (bytes.length < 5) return false;
  int start = 0;
  // UTF-8 BOM
  if (bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) start = 3;
  final int take = math.min(bytes.length, start + 4096);
  final String head = utf8.decode(
    Uint8List.sublistView(bytes, start, take),
    allowMalformed: true,
  );
  final RegExp re = RegExp(
    r'^\s*(?:<\?xml[\s\S]*?\?>\s*)?(?:<!--[\s\S]*?-->\s*)*'
    r'(?:<!DOCTYPE[^>]*>\s*)?<svg[\s/>]',
    multiLine: false,
  );
  return re.hasMatch(head);
}

/// 嗅探字节所属的特殊格式；普通格式（jpg/png/gif/webp/bmp…）返回 null，
/// 调用方保持既有解码路径不变。
SpecialImageFormat? sniffSpecialImageFormat(Uint8List bytes) {
  if (bytes.isEmpty) return null;
  if (_looksLikeSvg(bytes)) return SpecialImageFormat.svg;
  if (_isHeifContainer(bytes)) return SpecialImageFormat.heic;
  return null;
}

/// 计算 SVG 预渲染尺寸：按 viewBox 比例，长边不超过 [kSvgMaxPx]，
/// 且不超出目标包围盒 [maxWidth]×[maxHeight]（矢量图允许放大，无损）。
({int width, int height}) svgRenderSize(
  ui.Size viewBox, {
  int? maxWidth,
  int? maxHeight,
}) {
  double w = viewBox.width;
  double h = viewBox.height;
  if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
    // 无有效 viewBox：按正方形兜底，由 2048 上限决定尺寸。
    w = kSvgMaxPx.toDouble();
    h = kSvgMaxPx.toDouble();
  }
  final int capW = (maxWidth != null && maxWidth > 0) ? maxWidth : kSvgMaxPx;
  final int capH = (maxHeight != null && maxHeight > 0) ? maxHeight : kSvgMaxPx;
  // 矢量图可无损放大：取「缩进包围盒」与「2048 长边上限」两个比例的较小值。
  final double boxScale = math.min(capW / w, capH / h);
  final double capScale = kSvgMaxPx / math.max(w, h);
  final double scale = math.max(
    1e-6,
    math.min(boxScale, math.min(capScale, double.infinity)),
  );
  return (
    width: math.max(1, (w * scale).round()),
    height: math.max(1, (h * scale).round()),
  );
}

/// `flutter_svg` 解析 SVG 字节并栅格化为 PNG 位图（内存内完成，不落盘）。
///
/// [background] 为 true 时先铺白底再绘制（缩略图用，避免透明区域透出网格背景）。
/// 解析失败 / 非 SVG 返回 null。
Future<SpecialImageBitmap?> prerenderSvg(
  Uint8List bytes, {
  int? maxWidth,
  int? maxHeight,
  bool background = false,
}) async {
  if (bytes.isEmpty) return null;
  try {
    final SvgBytesLoader loader = SvgBytesLoader(bytes);
    final PictureInfo info = await vg.loadPicture(loader, null);
    final ui.Size viewBox = info.size;
    final ({int width, int height}) size = svgRenderSize(
      viewBox,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder);
    if (background) {
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, size.width.toDouble(), size.height.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
    }
    canvas.drawPicture(info.picture);
    final ui.Image image = await recorder
        .endRecording()
        .toImage(size.width, size.height);
    final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    info.picture.dispose();
    if (png == null) return null;
    // viewBox 无效时回退到渲染尺寸，保证宽高比信息可用。
    final int contentW = viewBox.width.isFinite && viewBox.width > 0
        ? viewBox.width.round()
        : size.width;
    final int contentH = viewBox.height.isFinite && viewBox.height > 0
        ? viewBox.height.round()
        : size.height;
    return SpecialImageBitmap(
      bytes: png.buffer.asUint8List(),
      pixelWidth: size.width,
      pixelHeight: size.height,
      contentWidth: contentW,
      contentHeight: contentH,
      format: SpecialImageFormat.svg,
    );
  } catch (_) {
    return null;
  }
}

/// HEIC/HEIF 经原生通道 `decodeFull` 解码为可显示的 JPEG 位图。
/// 通道缺失（非 Android / 测试未 mock）或解码失败返回 null。
Future<SpecialImageBitmap?> decodeHeic(
  Uint8List bytes, {
  int? maxWidth,
  int? maxHeight,
}) async {
  if (bytes.isEmpty) return null;
  final int w = (maxWidth != null && maxWidth > 0) ? maxWidth : kHeicMaxPx;
  final int h = (maxHeight != null && maxHeight > 0) ? maxHeight : kHeicMaxPx;
  final ImageThumbResult? r = await ImageThumbBridge.instance.decodeFull(
    bytes,
    maxWidth: w,
    maxHeight: h,
  );
  final Uint8List? jpeg = r?.jpeg;
  if (r == null || jpeg == null || jpeg.isEmpty) return null;
  return SpecialImageBitmap(
    bytes: jpeg,
    pixelWidth: w,
    pixelHeight: h,
    contentWidth: r.width,
    contentHeight: r.height,
    format: SpecialImageFormat.heic,
  );
}

/// 统一入口：把 SVG / HEIC 字节解码成位图；普通格式返回 null（调用方
/// 保持既有 `MemoryImage`/`ResizeImage` 路径）。
///
/// [maxWidth]/[maxHeight] 是目标包围盒：SVG 按它栅格化（允许无损放大），
/// HEIC 交给原生按它等比缩放（不放大）。[background] 仅对 SVG 生效。
Future<SpecialImageBitmap?> decodeSpecialImage(
  Uint8List bytes, {
  int? maxWidth,
  int? maxHeight,
  bool background = false,
}) async {
  switch (sniffSpecialImageFormat(bytes)) {
    case SpecialImageFormat.svg:
      return prerenderSvg(
        bytes,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
        background: background,
      );
    case SpecialImageFormat.heic:
      return decodeHeic(bytes, maxWidth: maxWidth, maxHeight: maxHeight);
    case null:
      return null;
  }
}
