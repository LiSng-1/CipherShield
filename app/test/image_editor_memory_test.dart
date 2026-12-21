import 'dart:typed_data';

import 'package:cipher_shield/data/image_editor_ops.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _png(img.Image image) => Uint8List.fromList(img.encodePng(image));

img.Image _solid(
  int width,
  int height, {
  int r = 40,
  int g = 120,
  int b = 200,
}) {
  final img.Image im = img.Image(width: width, height: height);
  img.fill(im, color: img.ColorRgba8(r, g, b, 255));
  return im;
}

void main() {
  group('编辑器内存保护（纯函数/阈值）', () {
    test('预览解码目标尺寸：长边受限、保持宽高比、不放大', () {
      expect(editorPreviewDecodeSize(8000, 6000, maxDimension: 1600), (
        width: 1600,
        height: 1200,
      ));
      expect(editorPreviewDecodeSize(1080, 24000, maxDimension: 1600), (
        width: 72,
        height: 1600,
      ));
      expect(editorPreviewDecodeSize(1600, 900, maxDimension: 1600), (
        width: 1600,
        height: 900,
      ));
      expect(editorPreviewDecodeSize(320, 200, maxDimension: 1600), (
        width: 320,
        height: 200,
      ));
      // 非法宽高兜底，不抛错。
      expect(editorPreviewDecodeSize(0, 0, maxDimension: 800), (
        width: 1,
        height: 1,
      ));
    });

    test('JPEG 采样倍数：48MP 照片按 1/4~1/8 采样解码；小图不采样', () {
      // 8000×6000：longest/maxDimension = 5 → 最大可用 1/4（采样后 2000 ≥ 1600）。
      expect(editorJpegPreviewScale(8000, 6000, maxDimension: 1600), 4);
      // 24000 长截图：longest/maxDimension = 15 → 采样 1/8（采样后 3000 ≥ 1600）。
      expect(editorJpegPreviewScale(1080, 24000, maxDimension: 1600), 8);
      // 8000/1600 = 5 → 1/4；不选 1/8（否则采样后 1000 < 1600 会放大预览）。
      expect(editorJpegPreviewScale(1600, 1200, maxDimension: 1600), 1);
      expect(editorJpegPreviewScale(3200, 2400, maxDimension: 1600), 2);
      expect(editorJpegPreviewScale(240, 120, maxDimension: 100), 2);
      expect(editorJpegPreviewScale(0, 0), 1);
    });

    test('保存像素上限：24MP 以内放行，48MP 拒绝并返回可展示文案', () {
      expect(kEditorMaxSavePixels, 24000000);
      expect(editorPixelLimitError(4000, 3000), isNull); // 12MP
      expect(editorPixelLimitError(6000, 4000), isNull); // 恰好 24MP
      final String? error = editorPixelLimitError(8000, 6000); // 48MP
      expect(error, isNotNull);
      expect(error, contains('图片过大'));
      expect(error, contains('8000×6000'));
      expect(error, contains('48.0 MP'));
      expect(error, contains('24 MP'));
      expect(error, contains('缩小'));
      // 非法尺寸交给解码阶段报“无法解码”，不误报超限。
      expect(editorPixelLimitError(0, 0), isNull);
    });

    test('只读文件头即可拿到像素尺寸并完成保存上限预检', () {
      final Uint8List png = _png(_solid(64, 32));
      expect(readEditorImageSize(png), (width: 64, height: 32));
      expect(editorSaveLimitError(png), isNull);
      expect(editorSaveLimitError(png, maxPixels: 2047), isNotNull);
      expect(editorSaveLimitError(png, maxPixels: 2048), isNull);
      // 非图片字节不抛错，交给后续解码失败路径。
      expect(readEditorImageSize(Uint8List.fromList(<int>[1, 2, 3])), isNull);
      expect(editorSaveLimitError(Uint8List.fromList(<int>[1, 2, 3])), isNull);
    });
  });

  group('编辑器渲染往返', () {
    test('小图同步预览/保存正常往返，旋转方向正确', () {
      final img.Image src = _solid(80, 40);
      for (int x = 0; x < 40; x++) {
        for (int y = 0; y < 40; y++) {
          src.setPixelRgba(x, y, 230, 30, 30, 255);
        }
      }
      final Uint8List bytes = _png(src);

      final RenderedImage preview = renderEditorPreviewSync(
        bytes,
        ops: const <ImageEditOp>[ImageEditOp.rotate(1)],
      );
      expect(<int>[preview.width, preview.height], <int>[40, 80]);
      final img.Image decodedPreview = img.decodePng(preview.bytes)!;
      expect(<int>[decodedPreview.width, decodedPreview.height], <int>[40, 80]);
      // 源图左下角红色 → 顺时针旋转后左上角。
      expect(decodedPreview.getPixel(0, 0).r, greaterThan(200));

      final RenderedImage saved = renderEditedImageSync(
        bytes,
        ops: const <ImageEditOp>[ImageEditOp.rotate(1)],
        adjustments: const ImageAdjustments(),
        filter: ImageFilterPreset.original,
        encodeJpeg: false,
      );
      expect(<int>[saved.width, saved.height], <int>[40, 80]);
      final img.Image decodedSaved = img.decodePng(saved.bytes)!;
      expect(<int>[decodedSaved.width, decodedSaved.height], <int>[40, 80]);
      expect(decodedSaved.getPixel(0, 0).r, greaterThan(200));
    });

    test('同步预览：JPEG 走采样解码，输出不超过目标尺寸', () {
      // 2000×1000（2MP）：maxDimension 500 → 采样 1/4 → 500×250，不再 copyResize。
      final Uint8List jpeg = Uint8List.fromList(
        img.encodeJpg(_solid(2000, 1000), quality: 80),
      );
      expect(editorJpegPreviewScale(2000, 1000, maxDimension: 500), 4);
      final RenderedImage preview = renderEditorPreviewSync(
        jpeg,
        maxDimension: 500,
      );
      expect(<int>[preview.width, preview.height], <int>[500, 250]);
      final img.Image decoded = img.decodePng(preview.bytes)!;
      expect(<int>[decoded.width, decoded.height], <int>[500, 250]);
    });

    test('EXIF 方向只在解码时校正一次：同步预览/引擎预览/保存均不重复旋转', () async {
      final img.Image src = _solid(80, 40);
      src.exif.imageIfd.orientation = 6; // 顺时针 90°
      final Uint8List orientedJpeg = Uint8List.fromList(img.encodeJpg(src));
      expect(img.decodeJpgExif(orientedJpeg)?.imageIfd.orientation, 6);

      final RenderedImage syncPreview = renderEditorPreviewSync(orientedJpeg);
      expect(<int>[syncPreview.width, syncPreview.height], <int>[40, 80]);

      final RenderedImage enginePreview = await renderEditorPreviewInBackground(
        orientedJpeg,
      );
      expect(<int>[enginePreview.width, enginePreview.height], <int>[40, 80]);

      final RenderedImage saved = renderEditedImageSync(
        orientedJpeg,
        ops: const <ImageEditOp>[],
        adjustments: const ImageAdjustments(),
        filter: ImageFilterPreset.original,
        encodeJpeg: true,
      );
      expect(<int>[saved.width, saved.height], <int>[40, 80]);
    });

    test('引擎后台预览：小图按目标尺寸解码、保持颜色、旋转生效', () async {
      final Uint8List bytes = _png(_solid(240, 120));
      final RenderedImage bounded = await renderEditorPreviewInBackground(
        bytes,
        maxDimension: 100,
      );
      expect(<int>[bounded.width, bounded.height], <int>[100, 50]);
      final img.Image decoded = img.decodePng(bounded.bytes)!;
      expect(<int>[decoded.width, decoded.height], <int>[100, 50]);
      final img.Pixel p = decoded.getPixel(50, 25);
      expect(p.r.toInt(), closeTo(40, 2));
      expect(p.g.toInt(), closeTo(120, 2));
      expect(p.b.toInt(), closeTo(200, 2));

      final RenderedImage rotated = await renderEditorPreviewInBackground(
        bytes,
        ops: const <ImageEditOp>[ImageEditOp.rotate(1)],
      );
      expect(<int>[rotated.width, rotated.height], <int>[120, 240]);
    });

    test('引擎后台保存：小图全分辨率往返正常', () async {
      final Uint8List bytes = _png(_solid(64, 32));
      final RenderedImage saved = await renderEditedImageInBackground(
        bytes,
        ops: const <ImageEditOp>[ImageEditOp.flip(horizontal: true)],
        adjustments: const ImageAdjustments(brightness: 10),
        filter: ImageFilterPreset.original,
        encodeJpeg: false,
      );
      expect(<int>[saved.width, saved.height], <int>[64, 32]);
      expect(img.decodePng(saved.bytes), isNotNull);
    });

    test('保存超限：同步/后台都在整幅解码前明确拒绝（用小阈值模拟，不分配大图）', () async {
      final Uint8List bytes = _png(_solid(64, 32)); // 2048 px
      expect(
        () => renderEditedImageSync(
          bytes,
          ops: const <ImageEditOp>[],
          adjustments: const ImageAdjustments(),
          filter: ImageFilterPreset.original,
          encodeJpeg: false,
          maxPixels: 1000,
        ),
        throwsA(
          isA<ImageTooLargeException>()
              .having((ImageTooLargeException e) => e.width, 'width', 64)
              .having((ImageTooLargeException e) => e.height, 'height', 32)
              .having((ImageTooLargeException e) => e.maxPixels, 'max', 1000)
              .having(
                (ImageTooLargeException e) => e.toString(),
                'message',
                contains('图片过大'),
              ),
        ),
      );
      await expectLater(
        renderEditedImageInBackground(
          bytes,
          ops: const <ImageEditOp>[],
          adjustments: const ImageAdjustments(),
          filter: ImageFilterPreset.original,
          encodeJpeg: false,
          maxPixels: 1000,
        ),
        throwsA(isA<ImageTooLargeException>()),
      );
      // 未被上限拦截时同样能正常返回。
      final RenderedImage ok = await renderEditedImageInBackground(
        bytes,
        ops: const <ImageEditOp>[],
        adjustments: const ImageAdjustments(),
        filter: ImageFilterPreset.original,
        encodeJpeg: false,
        maxPixels: 2048,
      );
      expect(<int>[ok.width, ok.height], <int>[64, 32]);
    });
  });
}
