import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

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
    ImageFilterPreset.original => '原图',
    ImageFilterPreset.mono => '黑白',
    ImageFilterPreset.warm => '暖阳',
    ImageFilterPreset.cool => '冷调',
    ImageFilterPreset.film => '胶片',
    ImageFilterPreset.vivid => '鲜明',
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

img.Image _decodeAndOrient(Uint8List bytes) {
  final img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('无法解码这张图片');
  img.Image oriented = img.bakeOrientation(decoded);
  if (oriented.numChannels != 4) {
    oriented = oriented.convert(numChannels: 4);
  }
  return oriented;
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

/// 预览/增量的同步渲染：解码 [inputBytes]，按长边上限缩小，再执行 [ops]。
/// 只输出 PNG（不含全局调色；调色由预览层的 ColorFiltered 实时完成，保证 60fps 拖动）。
RenderedImage renderEditorPreviewSync(
  Uint8List inputBytes, {
  List<ImageEditOp> ops = const <ImageEditOp>[],
  int maxDimension = 1600,
}) {
  img.Image image = _decodeAndOrient(inputBytes);
  final int longest = math.max(image.width, image.height);
  if (longest > maxDimension) {
    final double scale = maxDimension / longest;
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

/// 最终全分辨率渲染：原始明文 → 逐项操作 → 全局调色/滤镜 → JPEG 或 PNG。
RenderedImage renderEditedImageSync(
  Uint8List originalBytes, {
  required List<ImageEditOp> ops,
  required ImageAdjustments adjustments,
  required ImageFilterPreset filter,
  required bool encodeJpeg,
}) {
  img.Image image = _applyOps(_decodeAndOrient(originalBytes), ops);
  _applyColorMatrix(image, buildEditorColorMatrix(adjustments, filter));
  final Uint8List bytes = encodeJpeg
      ? img.encodeJpg(image, quality: 94)
      : img.encodePng(image, level: 6);
  return RenderedImage(bytes: bytes, width: image.width, height: image.height);
}

/// 后台 isolate 版本：由顶层函数创建闭包，避免把调用方 State / 测试 Zone 带入消息。
Future<RenderedImage> renderEditorPreviewInBackground(
  Uint8List inputBytes, {
  List<ImageEditOp> ops = const <ImageEditOp>[],
  int maxDimension = 1600,
}) {
  return Isolate.run(
    () => renderEditorPreviewSync(
      inputBytes,
      ops: ops,
      maxDimension: maxDimension,
    ),
  );
}

/// 最终全分辨率渲染的后台 isolate 版本。
Future<RenderedImage> renderEditedImageInBackground(
  Uint8List originalBytes, {
  required List<ImageEditOp> ops,
  required ImageAdjustments adjustments,
  required ImageFilterPreset filter,
  required bool encodeJpeg,
}) {
  return Isolate.run(
    () => renderEditedImageSync(
      originalBytes,
      ops: ops,
      adjustments: adjustments,
      filter: filter,
      encodeJpeg: encodeJpeg,
    ),
  );
}
