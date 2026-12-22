import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import '../l10n/l10n.dart';

/// 图片编辑器归一化坐标点（0..1，相对操作执行时的当前图像）。
class EditPoint {
  const EditPoint(this.x, this.y);
  final double x;
  final double y;
}

/// 裁剪框（0..1 归一化，left/top < right/bottom）。
class EditRect {
  const EditRect(this.left, this.top, this.right, this.bottom);
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  EditRect copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
  }) => EditRect(
    left ?? this.left,
    top ?? this.top,
    right ?? this.right,
    bottom ?? this.bottom,
  );
}

enum ImageEditOpType { rotate, flip, crop, stroke }

/// 非破坏式编辑操作：按加入顺序逐项作用到原始明文图像。
class ImageEditOp {
  const ImageEditOp.rotate(this.quarterTurns)
    : type = ImageEditOpType.rotate,
      horizontal = true,
      rect = null,
      points = const <EditPoint>[],
      colorArgb = 0xFFFFFFFF,
      strokeWidth = 0;

  const ImageEditOp.flip({required this.horizontal})
    : type = ImageEditOpType.flip,
      quarterTurns = 0,
      rect = null,
      points = const <EditPoint>[],
      colorArgb = 0xFFFFFFFF,
      strokeWidth = 0;

  const ImageEditOp.crop(EditRect this.rect)
    : type = ImageEditOpType.crop,
      quarterTurns = 0,
      horizontal = true,
      points = const <EditPoint>[],
      colorArgb = 0xFFFFFFFF,
      strokeWidth = 0;

  const ImageEditOp.stroke({
    required this.points,
    required this.colorArgb,
    required this.strokeWidth,
  }) : type = ImageEditOpType.stroke,
       quarterTurns = 0,
       horizontal = true,
       rect = null;

  final ImageEditOpType type;

  /// rotate：1 = 顺时针 90°，3 = 逆时针 90°。
  final int quarterTurns;

  /// flip：true = 水平翻转，false = 垂直翻转。
  final bool horizontal;
  final EditRect? rect;
  final List<EditPoint> points;

  /// 0xAARRGGBB。
  final int colorArgb;

  /// 笔宽相对当前图像短边的比例。
  final double strokeWidth;
}

class ImageAdjustments {
  const ImageAdjustments({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warmth = 0,
  });

  /// 四项范围均为 -100..100，0 为原值。
  final double brightness;
  final double contrast;
  final double saturation;
  final double warmth;

  bool get isNeutral =>
      brightness == 0 && contrast == 0 && saturation == 0 && warmth == 0;

  ImageAdjustments copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
    double? warmth,
  }) => ImageAdjustments(
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    warmth: warmth ?? this.warmth,
  );
}

enum ImageFilterPreset { original, mono, warm, cool, film, vivid }

extension ImageFilterPresetLabel on ImageFilterPreset {
  String get label => switch (this) {
    ImageFilterPreset.original =>
      gL10n?.data_editor_filter_original ?? '原图',
    ImageFilterPreset.mono => gL10n?.data_editor_filter_mono ?? '黑白',
    ImageFilterPreset.warm => gL10n?.data_editor_filter_warm ?? '暖阳',
    ImageFilterPreset.cool => gL10n?.data_editor_filter_cool ?? '冷调',
    ImageFilterPreset.film => gL10n?.data_editor_filter_film ?? '胶片',
    ImageFilterPreset.vivid => gL10n?.data_editor_filter_vivid ?? '鲜明',
  };
}

/// 一次渲染输出（可跨 isolate 返回）。
class RenderedImage {
  const RenderedImage({
    required this.bytes,
    required this.width,
    required this.height,
  });
  final Uint8List bytes;
  final int width;
  final int height;
}

/// 预览长边默认上限。
const int kEditorPreviewMaxDimension = 1600;

/// 全分辨率保存允许的最大像素数（宽 × 高，约 24 MP，RGBA 解码约 96 MB）。
const int kEditorMaxSavePixels = 24 * 1000 * 1000;

/// 纯 Dart 回退预览（引擎解码不可用时）对非 JPEG 格式整幅解码的像素上限。
const int kEditorMaxPreviewFallbackPixels = 24 * 1000 * 1000;

/// 图片像素数超过编辑器上限时抛出；[toString] 可直接展示给用户。
class ImageTooLargeException implements Exception {
  const ImageTooLargeException({
    required this.width,
    required this.height,
    required this.maxPixels,
    this.action = '保存',
  });

  final int width;
  final int height;
  final int maxPixels;

  /// 被限制的操作（如“保存”“预览”），用于文案。
  final String action;

  int get pixels => width * height;

  @override
  String toString() {
    final String actual = (pixels / 1000000).toStringAsFixed(1);
    final String limit = (maxPixels / 1000000).toStringAsFixed(
      maxPixels % 1000000 == 0 ? 0 : 1,
    );
    // action 是调用方传入的操作名（默认「保存」，预览路径传「预览」）；
    // 两个已知值映射到本地化 key，未知值原样嵌入。
    final String actionLabel = switch (action) {
      '保存' => gL10n?.data_editor_action_save ?? '保存',
      '预览' => gL10n?.data_editor_action_preview ?? '预览',
      _ => action,
    };
    return gL10n?.data_editor_image_too_large(
          actionLabel,
          height,
          limit,
          actual,
          width,
        ) ??
        '图片过大（$width×$height，约 $actual MP），'
            '超过编辑器$action上限 $limit MP，请先缩小图片后再编辑';
  }
}

/// 读取图片头部的像素尺寸（只解析文件头，不解码像素）；无法识别时返回 null。
({int width, int height})? readEditorImageSize(Uint8List bytes) {
  try {
    final img.Decoder? decoder = img.findDecoderForData(bytes);
    if (decoder == null) return null;
    final img.DecodeInfo? info = decoder.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) return null;
    return (width: info.width, height: info.height);
  } catch (_) {
    return null;
  }
}

/// 纯函数：宽高像素总数超过 [maxPixels] 时返回可展示的错误文案，否则返回 null。
String? editorPixelLimitError(
  int width,
  int height, {
  int maxPixels = kEditorMaxSavePixels,
  String action = '保存',
}) {
  if (width <= 0 || height <= 0) return null;
  if (width * height <= maxPixels) return null;
  return ImageTooLargeException(
    width: width,
    height: height,
    maxPixels: maxPixels,
    action: action,
  ).toString();
}

/// 保存前的像素上限校验：只读文件头，返回可展示错误文案；null 表示允许继续。
String? editorSaveLimitError(
  Uint8List bytes, {
  int maxPixels = kEditorMaxSavePixels,
}) {
  final ({int width, int height})? size = readEditorImageSize(bytes);
  if (size == null) return null;
  return editorPixelLimitError(size.width, size.height, maxPixels: maxPixels);
}

/// 预览解码目标尺寸：长边不超过 [maxDimension]，保持宽高比，不放大。
({int width, int height}) editorPreviewDecodeSize(
  int width,
  int height, {
  int maxDimension = kEditorPreviewMaxDimension,
}) {
  final int limit = math.max(1, maxDimension);
  if (width <= 0 || height <= 0) return (width: 1, height: 1);
  final int longest = math.max(width, height);
  if (longest <= limit) return (width: width, height: height);
  final double scale = limit / longest;
  return (
    width: math.max(1, (width * scale).round()),
    height: math.max(1, (height * scale).round()),
  );
}

/// JPEG 预览采样倍数（1/2/4/8）：取“采样后长边仍 >= maxDimension”的最大倍数，
/// 剩余的缩小交给一次 `copyResize`，避免整幅解码 48MP 照片。
int editorJpegPreviewScale(
  int width,
  int height, {
  int maxDimension = kEditorPreviewMaxDimension,
}) {
  if (width <= 0 || height <= 0) return 1;
  final int limit = math.max(1, maxDimension);
  final int longest = math.max(width, height);
  int scale = 1;
  while (scale < 8 && (longest / (scale * 2)).ceil() >= limit) {
    scale *= 2;
  }
  return scale;
}

const List<double> _identity = <double>[
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
  0,
  0,
  0,
  0,
  1,
  0,
];

List<double> _saturation(double s) {
  // Rec.709 亮度权重；s=0 灰度，s=1 原值。
  const double lr = 0.2126, lg = 0.7152, lb = 0.0722;
  return <double>[
    lr + (1 - lr) * s,
    lg * (1 - s),
    lb * (1 - s),
    0,
    0,
    lr * (1 - s),
    lg + (1 - lg) * s,
    lb * (1 - s),
    0,
    0,
    lr * (1 - s),
    lg * (1 - s),
    lb + (1 - lb) * s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];
}

List<double> _contrast(double c) {
  final double o = 128 * (1 - c);
  return <double>[c, 0, 0, 0, o, 0, c, 0, 0, o, 0, 0, c, 0, o, 0, 0, 0, 1, 0];
}

/// 先应用 [b]，再应用 [a]（均为 4x5 仿射颜色矩阵）。
List<double> _compose(List<double> a, List<double> b) {
  final List<double> out = List<double>.filled(20, 0);
  for (int r = 0; r < 4; r++) {
    for (int c = 0; c < 5; c++) {
      double v = 0;
      for (int k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      if (c == 4) v += a[r * 5 + 4];
      out[r * 5 + c] = v;
    }
  }
  return out;
}

List<double> adjustmentsMatrix(ImageAdjustments a) {
  final double b = a.brightness.clamp(-100.0, 100.0) * 0.8;
  final double c = 1 + a.contrast.clamp(-100.0, 100.0) / 100 * 0.8;
  final double s = 1 + a.saturation.clamp(-100.0, 100.0) / 100;
  final double w = a.warmth.clamp(-100.0, 100.0) * 0.35;
  List<double> m = _saturation(s);
  m = _compose(_contrast(c), m);
  // 色温：正值加暖（红↑蓝↓），负值加冷（红↓蓝↑）。
  m = _compose(<double>[
    1,
    0,
    0,
    0,
    w,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    -w,
    0,
    0,
    0,
    1,
    0,
  ], m);
  // 亮度：最终偏移叠加到 RGB 三通道。
  m = _compose(<double>[
    1,
    0,
    0,
    0,
    b,
    0,
    1,
    0,
    0,
    b,
    0,
    0,
    1,
    0,
    b,
    0,
    0,
    0,
    1,
    0,
  ], m);
  return m;
}

List<double> filterMatrix(ImageFilterPreset filter) {
  return switch (filter) {
    ImageFilterPreset.original => _identity,
    ImageFilterPreset.mono => _compose(_contrast(1.05), _saturation(0)),
    ImageFilterPreset.warm => <double>[
      1.08,
      0,
      0,
      0,
      8,
      0,
      1.03,
      0,
      0,
      2,
      0,
      0,
      0.88,
      0,
      -4,
      0,
      0,
      0,
      1,
      0,
    ],
    ImageFilterPreset.cool => <double>[
      0.92,
      0,
      0,
      0,
      -2,
      0,
      1.0,
      0,
      0,
      1,
      0,
      0,
      1.10,
      0,
      8,
      0,
      0,
      0,
      1,
      0,
    ],
    ImageFilterPreset.film => <double>[
      0.58,
      0.52,
      0.13,
      0,
      6,
      0.24,
      0.78,
      0.12,
      0,
      7,
      0.19,
      0.36,
      0.42,
      0,
      12,
      0,
      0,
      0,
      1,
      0,
    ],
    ImageFilterPreset.vivid => _compose(_contrast(1.10), _saturation(1.35)),
  };
}

/// 供 Flutter `ColorFilter.matrix` 与最终像素处理共用的 4x5 矩阵。
List<double> buildEditorColorMatrix(
  ImageAdjustments adjustments,
  ImageFilterPreset filter,
) => _compose(filterMatrix(filter), adjustmentsMatrix(adjustments));

bool _isIdentity(List<double> m) {
  for (int i = 0; i < 20; i++) {
    if ((m[i] - _identity[i]).abs() > 1e-6) return false;
  }
  return true;
}

/// 只有 EXIF 方向存在且 != 1 时才烘焙方向：orientation==1 时
/// `bakeOrientation` 内部也会 `Image.from` 克隆整幅像素，必须跳过。
img.Image _bakeOrientationIfNeeded(img.Image decoded) {
  final int? orientation = decoded.exif.imageIfd.orientation;
  if (orientation == null || orientation <= 1 || orientation > 8) {
    return decoded;
  }
  return img.bakeOrientation(decoded);
}

/// 确保 4 通道（RGBA）；已经是 4 通道时直接复用，避免多余复制。
img.Image _ensureRgba(img.Image image) =>
    image.numChannels == 4 ? image : image.convert(numChannels: 4);

img.Image _decodeAndOrient(Uint8List bytes) {
  final img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
  }
  return _ensureRgba(_bakeOrientationIfNeeded(decoded));
}

/// 在分配整幅像素前校验保存上限（只读文件头）；超限抛出 [ImageTooLargeException]。
void _ensureSavePixelLimit(Uint8List bytes, {required int maxPixels}) {
  final ({int width, int height})? size = readEditorImageSize(bytes);
  if (size == null) return; // 无法识别的字节交给解码阶段抛 FormatException。
  if (size.width * size.height > maxPixels) {
    throw ImageTooLargeException(
      width: size.width,
      height: size.height,
      maxPixels: maxPixels,
    );
  }
}

img.Image _applyOps(img.Image source, List<ImageEditOp> ops) {
  img.Image current = source;
  for (final ImageEditOp op in ops) {
    switch (op.type) {
      case ImageEditOpType.rotate:
        current = img.copyRotate(
          current,
          angle: 90.0 * op.quarterTurns,
          interpolation: img.Interpolation.nearest,
        );
      case ImageEditOpType.flip:
        current = op.horizontal
            ? img.flipHorizontal(current)
            : img.flipVertical(current);
      case ImageEditOpType.crop:
        final EditRect r = op.rect!;
        final int w = current.width;
        final int h = current.height;
        int x = (r.left * w).round().clamp(0, w - 1);
        int y = (r.top * h).round().clamp(0, h - 1);
        int right = (r.right * w).round().clamp(x + 1, w);
        int bottom = (r.bottom * h).round().clamp(y + 1, h);
        current = img.copyCrop(
          current,
          x: x,
          y: y,
          width: right - x,
          height: bottom - y,
        );
      case ImageEditOpType.stroke:
        _drawStroke(current, op);
    }
  }
  return current;
}

void _drawStroke(img.Image image, ImageEditOp op) {
  if (op.points.isEmpty) return;
  final int w = image.width;
  final int h = image.height;
  final int a = (op.colorArgb >> 24) & 0xFF;
  final int r = (op.colorArgb >> 16) & 0xFF;
  final int g = (op.colorArgb >> 8) & 0xFF;
  final int b = op.colorArgb & 0xFF;
  final img.Color color = img.ColorRgba8(r, g, b, a);
  final double thickness = math.max(1.0, op.strokeWidth * math.min(w, h));
  final int radius = math.max(1, (thickness / 2).round());
  final List<(int, int)> pts = <(int, int)>[
    for (final EditPoint p in op.points)
      (
        (p.x * (w - 1)).round().clamp(0, w - 1),
        (p.y * (h - 1)).round().clamp(0, h - 1),
      ),
  ];
  for (int i = 0; i < pts.length; i++) {
    final (int x, int y) = pts[i];
    if (i > 0) {
      final (int px, int py) = pts[i - 1];
      img.drawLine(
        image,
        x1: px,
        y1: py,
        x2: x,
        y2: y,
        color: color,
        thickness: thickness,
        antialias: true,
      );
    }
    // 圆头 + 圆角连接，避免折线拐点出现缺口。
    img.fillCircle(
      image,
      x: x,
      y: y,
      radius: radius,
      color: color,
      antialias: true,
    );
  }
}

void _applyColorMatrix(img.Image image, List<double> m) {
  if (_isIdentity(m)) return;
  for (final img.Pixel p in image) {
    final double r = p.r.toDouble();
    final double g = p.g.toDouble();
    final double b = p.b.toDouble();
    final double a = p.a.toDouble();
    p.r = (m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4])
        .clamp(0, 255)
        .round();
    p.g = (m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9])
        .clamp(0, 255)
        .round();
    p.b = (m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14])
        .clamp(0, 255)
        .round();
    if (m[18] != 1 || m[19] != 0) {
      p.a = (m[15] * r + m[16] * g + m[17] * b + m[18] * a + m[19])
          .clamp(0, 255)
          .round();
    }
  }
}

/// 解码预览源图：JPEG 先读头选 1/2、1/4、1/8 采样再解码，避免 48MP 整幅解码；
/// 其它格式（引擎解码不可用时的纯 Dart 回退）仍受像素上限保护，超限明确抛错而非 OOM。
img.Image _decodePreviewImage(Uint8List bytes, {required int maxDimension}) {
  final img.Decoder? decoder = img.findDecoderForData(bytes);
  if (decoder == null) {
    throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
  }
  img.Image? decoded;
  if (decoder is img.JpegDecoder) {
    final img.DecodeInfo? info = img.JpegDecoder().startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) {
      throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
    }
    // 选“采样后长边仍 >= maxDimension”的最大采样倍数（1/2/4/8），
    // 剩余的缩小交给后面一次 copyResize（linear）。
    final int scale = editorJpegPreviewScale(
      info.width,
      info.height,
      maxDimension: maxDimension,
    );
    final img.JpegDecoder jpeg = img.JpegDecoder(scale: scale);
    if (jpeg.startDecode(bytes) == null) {
      throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
    }
    decoded = jpeg.decodeFrame(0);
  } else {
    final img.DecodeInfo? info = decoder.startDecode(bytes);
    if (info == null || info.width <= 0 || info.height <= 0) {
      throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
    }
    if (info.width * info.height > kEditorMaxPreviewFallbackPixels) {
      throw ImageTooLargeException(
        width: info.width,
        height: info.height,
        maxPixels: kEditorMaxPreviewFallbackPixels,
        action: '预览',
      );
    }
    decoded = decoder.decodeFrame(0);
  }
  if (decoded == null) {
    throw FormatException(gL10n?.data_editor_decode_failed ?? '无法解码这张图片');
  }
  return _ensureRgba(_bakeOrientationIfNeeded(decoded));
}

/// 预览/增量的同步渲染：按目标尺寸解码 [inputBytes]（JPEG 走采样解码），
/// 长边超过 [maxDimension] 时等比缩小，再执行 [ops]。
/// 只输出 PNG（不含全局调色；调色由预览层的 ColorFiltered 实时完成，保证 60fps 拖动）。
RenderedImage renderEditorPreviewSync(
  Uint8List inputBytes, {
  List<ImageEditOp> ops = const <ImageEditOp>[],
  int maxDimension = kEditorPreviewMaxDimension,
}) {
  final int limit = math.max(1, maxDimension);
  img.Image image = _decodePreviewImage(inputBytes, maxDimension: limit);
  final int longest = math.max(image.width, image.height);
  if (longest > limit) {
    final double scale = limit / longest;
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  image = _applyOps(image, ops);
  return RenderedImage(
    bytes: img.encodePng(image, level: 3),
    width: image.width,
    height: image.height,
  );
}

class _BoundedRgba {
  const _BoundedRgba(this.rgba, this.width, this.height);
  final Uint8List rgba;
  final int width;
  final int height;
}

/// 用 Flutter 引擎按目标尺寸解码（不依赖 Dart 堆里的整幅原图）：
/// `instantiateImageCodecWithSize` 让系统编解码器按 targetWidth/targetHeight 采样解码，
/// 对 JPEG/PNG/WebP 等统一生效；引擎解码结果已按 EXIF 方向校正。
Future<_BoundedRgba?> _decodePreviewWithEngine(
  Uint8List inputBytes, {
  required int maxDimension,
}) async {
  ui.Codec? codec;
  ui.Image? image;
  try {
    final ui.ImmutableBuffer buffer = await ui.ImmutableBuffer.fromUint8List(
      inputBytes,
    );
    // instantiateImageCodecWithSize 内部会 dispose buffer，这里不重复释放。
    codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (int intrinsicWidth, int intrinsicHeight) {
        final ({int width, int height}) target = editorPreviewDecodeSize(
          intrinsicWidth,
          intrinsicHeight,
          maxDimension: maxDimension,
        );
        return ui.TargetImageSize(width: target.width, height: target.height);
      },
    );
    final ui.FrameInfo frame = await codec.getNextFrame();
    image = frame.image;
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) return null;
    return _BoundedRgba(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      image.width,
      image.height,
    );
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
  }
}

/// 在（后台）isolate 中对引擎解码出的 RGBA 位图执行编辑操作并编码 PNG 预览。
RenderedImage _renderPreviewFromRgba(
  Uint8List rgba, {
  required int width,
  required int height,
  required List<ImageEditOp> ops,
  required int maxDimension,
}) {
  img.Image image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgba.buffer,
    bytesOffset: rgba.offsetInBytes,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  image = _applyOps(image, ops);
  final int limit = math.max(1, maxDimension);
  final int longest = math.max(image.width, image.height);
  if (longest > limit) {
    final double scale = limit / longest;
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * scale).round()),
      height: math.max(1, (image.height * scale).round()),
      interpolation: img.Interpolation.linear,
    );
  }
  return RenderedImage(
    bytes: img.encodePng(image, level: 3),
    width: image.width,
    height: image.height,
  );
}

/// 最终全分辨率渲染：原始明文 → 逐项操作 → 全局调色/滤镜 → JPEG 或 PNG。
/// 解码前先按文件头像素总数校验 [maxPixels]，超限抛 [ImageTooLargeException]。
RenderedImage renderEditedImageSync(
  Uint8List originalBytes, {
  required List<ImageEditOp> ops,
  required ImageAdjustments adjustments,
  required ImageFilterPreset filter,
  required bool encodeJpeg,
  int maxPixels = kEditorMaxSavePixels,
}) {
  _ensureSavePixelLimit(originalBytes, maxPixels: maxPixels);
  img.Image image = _applyOps(_decodeAndOrient(originalBytes), ops);
  _applyColorMatrix(image, buildEditorColorMatrix(adjustments, filter));
  final Uint8List bytes = encodeJpeg
      ? img.encodeJpg(image, quality: 94)
      : img.encodePng(image, level: 6);
  return RenderedImage(bytes: bytes, width: image.width, height: image.height);
}

/// 后台版本：首选引擎按目标尺寸解码（所有格式不整幅解码原图），再在 isolate 中
/// 执行操作/编码；引擎不可用时回退 [renderEditorPreviewSync]（JPEG 采样解码）。
Future<RenderedImage> renderEditorPreviewInBackground(
  Uint8List inputBytes, {
  List<ImageEditOp> ops = const <ImageEditOp>[],
  int maxDimension = kEditorPreviewMaxDimension,
}) async {
  final int limit = math.max(1, maxDimension);
  final _BoundedRgba? bounded = await _decodePreviewWithEngine(
    inputBytes,
    maxDimension: limit,
  );
  if (bounded != null) {
    final Uint8List rgba = bounded.rgba;
    final int width = bounded.width;
    final int height = bounded.height;
    return Isolate.run(
      () => _renderPreviewFromRgba(
        rgba,
        width: width,
        height: height,
        ops: ops,
        maxDimension: limit,
      ),
    );
  }
  return Isolate.run(
    () => renderEditorPreviewSync(inputBytes, ops: ops, maxDimension: limit),
  );
}

/// 最终全分辨率渲染的后台 isolate 版本；在当前 isolate 先做像素上限校验，
/// 超限立即抛 [ImageTooLargeException]（不会启动 isolate 或整幅解码）。
Future<RenderedImage> renderEditedImageInBackground(
  Uint8List originalBytes, {
  required List<ImageEditOp> ops,
  required ImageAdjustments adjustments,
  required ImageFilterPreset filter,
  required bool encodeJpeg,
  int maxPixels = kEditorMaxSavePixels,
}) async {
  _ensureSavePixelLimit(originalBytes, maxPixels: maxPixels);
  return Isolate.run(
    () => renderEditedImageSync(
      originalBytes,
      ops: ops,
      adjustments: adjustments,
      filter: filter,
      encodeJpeg: encodeJpeg,
      maxPixels: maxPixels,
    ),
  );
}
