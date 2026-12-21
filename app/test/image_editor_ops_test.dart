import 'dart:typed_data';

import 'package:cipher_shield/data/image_editor_ops.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _png(img.Image image) => Uint8List.fromList(img.encodePng(image));

Uint8List _splitColorImage() {
  final img.Image im = img.Image(width: 80, height: 40);
  for (int y = 0; y < 40; y++) {
    for (int x = 0; x < 80; x++) {
      if (x < 40) {
        im.setPixelRgba(x, y, 230, 30, 30, 255);
      } else {
        im.setPixelRgba(x, y, 25, 40, 220, 255);
      }
    }
  }
  return _png(im);
}

void main() {
  test('旋转 90° 为顺时针、反方向为逆时针，翻转与裁剪尺寸/方向正确', () {
    final Uint8List original = _splitColorImage();

    final RenderedImage cw = renderEditorPreviewSync(
      original,
      ops: const <ImageEditOp>[ImageEditOp.rotate(1)],
    );
    expect(cw.width, 40);
    expect(cw.height, 80);
    final img.Image cwImage = img.decodePng(cw.bytes)!;
    final img.Pixel cwTopLeft = cwImage.getPixel(0, 0);
    final img.Pixel cwBottomRight = cwImage.getPixel(39, 79);
    expect(cwTopLeft.r, greaterThan(200)); // 源图左下角红色 → 旋转后左上角
    expect(cwTopLeft.b, lessThan(60));
    expect(cwBottomRight.b, greaterThan(180)); // 源图右上角蓝色 → 旋转后右下角

    final RenderedImage ccw = renderEditorPreviewSync(
      original,
      ops: const <ImageEditOp>[ImageEditOp.rotate(3)],
    );
    final img.Image ccwImage = img.decodePng(ccw.bytes)!;
    expect(ccwImage.getPixel(0, 0).b, greaterThan(180)); // 源图右上角 → 左上角

    final RenderedImage flipped = renderEditorPreviewSync(
      original,
      ops: const <ImageEditOp>[ImageEditOp.flip(horizontal: true)],
    );
    final img.Image flipImage = img.decodePng(flipped.bytes)!;
    expect(flipImage.getPixel(0, 0).b, greaterThan(180));
    expect(flipImage.getPixel(79, 0).r, greaterThan(200));

    final RenderedImage cropped = renderEditorPreviewSync(
      original,
      ops: const <ImageEditOp>[
        ImageEditOp.crop(EditRect(0.5, 0.25, 1.0, 0.75)),
      ],
    );
    expect(cropped.width, 40);
    expect(cropped.height, 20);
    final img.Pixel cropPixel = img.decodePng(cropped.bytes)!.getPixel(20, 10);
    expect(cropPixel.b, greaterThan(180));
  });

  test('逐项增量预览与从原图一次执行全部操作结果一致', () {
    final Uint8List original = _splitColorImage();
    const List<ImageEditOp> ops = <ImageEditOp>[
      ImageEditOp.rotate(1),
      ImageEditOp.crop(EditRect(0.0, 0.1, 0.6, 0.9)),
      ImageEditOp.flip(horizontal: true),
      ImageEditOp.stroke(
        points: <EditPoint>[EditPoint(0.2, 0.2), EditPoint(0.8, 0.8)],
        colorArgb: 0xFFFF453A,
        strokeWidth: 0.12,
      ),
    ];
    final RenderedImage initial = renderEditorPreviewSync(original);
    RenderedImage incremental = initial;
    for (final ImageEditOp op in ops) {
      incremental = renderEditorPreviewSync(
        incremental.bytes,
        ops: <ImageEditOp>[op],
      );
    }
    final RenderedImage oneShot = renderEditorPreviewSync(original, ops: ops);
    expect(incremental.width, oneShot.width);
    expect(incremental.height, oneShot.height);
    final img.Image a = img.decodePng(incremental.bytes)!;
    final img.Image b = img.decodePng(oneShot.bytes)!;
    for (int y = 0; y < a.height; y += 3) {
      for (int x = 0; x < a.width; x += 3) {
        final img.Pixel pa = a.getPixel(x, y);
        final img.Pixel pb = b.getPixel(x, y);
        expect(
          <int>[pa.r.toInt(), pa.g.toInt(), pa.b.toInt(), pa.a.toInt()],
          <int>[pb.r.toInt(), pb.g.toInt(), pb.b.toInt(), pb.a.toInt()],
        );
      }
    }
  });

  test('涂鸦落在指定位置且不污染未绘制区域', () {
    final img.Image white = img.Image(width: 100, height: 100);
    img.fill(white, color: img.ColorRgba8(240, 240, 240, 255));
    final RenderedImage out = renderEditedImageSync(
      _png(white),
      ops: const <ImageEditOp>[
        ImageEditOp.stroke(
          points: <EditPoint>[EditPoint(0.25, 0.5), EditPoint(0.75, 0.5)],
          colorArgb: 0xFFFF453A,
          strokeWidth: 0.1,
        ),
      ],
      adjustments: const ImageAdjustments(),
      filter: ImageFilterPreset.original,
      encodeJpeg: false,
    );
    final img.Image result = img.decodePng(out.bytes)!;
    final img.Pixel center = result.getPixel(50, 50);
    expect(center.r, greaterThan(220));
    expect(center.g, lessThan(120));
    expect(center.b, lessThan(110));
    final img.Pixel corner = result.getPixel(5, 5);
    expect(corner.r, greaterThan(220));
    expect(corner.g, greaterThan(220));
    expect(corner.b, greaterThan(220));
  });

  test('亮度/黑白/合成矩阵最终渲染生效，JPEG 按需编码且全分辨率输出', () {
    final img.Image base = img.Image(width: 64, height: 32);
    img.fill(base, color: img.ColorRgba8(100, 100, 100, 255));
    final Uint8List source = _png(base);
    final RenderedImage bright = renderEditedImageSync(
      source,
      ops: const <ImageEditOp>[],
      adjustments: const ImageAdjustments(brightness: 100),
      filter: ImageFilterPreset.original,
      encodeJpeg: false,
    );
    final img.Pixel bp = img.decodePng(bright.bytes)!.getPixel(10, 10);
    expect(bp.r.toInt(), 180);
    expect(bp.g.toInt(), 180);
    expect(bp.b.toInt(), 180);

    final img.Image colored = img.Image(width: 16, height: 16);
    img.fill(colored, color: img.ColorRgba8(220, 80, 40, 255));
    final RenderedImage mono = renderEditedImageSync(
      _png(colored),
      ops: const <ImageEditOp>[],
      adjustments: const ImageAdjustments(saturation: 30),
      filter: ImageFilterPreset.mono,
      encodeJpeg: false,
    );
    final img.Pixel mp = img.decodePng(mono.bytes)!.getPixel(5, 5);
    expect((mp.r - mp.g).abs(), lessThanOrEqualTo(1));
    expect((mp.g - mp.b).abs(), lessThanOrEqualTo(1));

    final img.Image wide = img.Image(width: 240, height: 120);
    img.fill(wide, color: img.ColorRgba8(90, 150, 210, 255));
    final Uint8List wideBytes = _png(wide);
    final RenderedImage preview = renderEditorPreviewSync(
      wideBytes,
      maxDimension: 100,
    );
    expect(<int>[preview.width, preview.height], <int>[100, 50]);
    final img.Image decodedPreview = img.decodePng(preview.bytes)!;
    expect(<int>[decodedPreview.width, decodedPreview.height], <int>[100, 50]);

    final RenderedImage jpg = renderEditedImageSync(
      source,
      ops: const <ImageEditOp>[],
      adjustments: const ImageAdjustments(),
      filter: ImageFilterPreset.original,
      encodeJpeg: true,
    );
    expect(img.decodeJpg(jpg.bytes), isNotNull);
    expect(<int>[jpg.width, jpg.height], <int>[64, 32]);
  });

  test('颜色矩阵：原图/调色为 identity 路径，滤镜组合保持 4x5 长度', () {
    expect(
      buildEditorColorMatrix(
        const ImageAdjustments(),
        ImageFilterPreset.original,
      ),
      <double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0],
    );
    for (final ImageFilterPreset f in ImageFilterPreset.values) {
      final List<double> m = buildEditorColorMatrix(
        const ImageAdjustments(
          brightness: 30,
          contrast: -20,
          saturation: 40,
          warmth: -10,
        ),
        f,
      );
      expect(m, hasLength(20));
      expect(m.every((double v) => v.isFinite), isTrue);
      expect(m[18], closeTo(1, 1e-9));
      expect(m[19], closeTo(0, 1e-9));
    }
  });
}
