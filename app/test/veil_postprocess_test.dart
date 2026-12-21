import 'dart:typed_data';

import 'package:cipher_shield/ui/widgets/preview_veil.dart';
import 'package:cipher_shield/ui/widgets/veil_postprocess.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _gradient(int w, int h) {
  final Uint8List rgba = Uint8List(w * h * 4);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      final int i = (y * w + x) * 4;
      rgba[i] = x * 255 ~/ (w - 1);
      rgba[i + 1] = y * 255 ~/ (h - 1);
      rgba[i + 2] = 128;
      rgba[i + 3] = 255;
    }
  }
  return rgba;
}

bool _differs(Uint8List a, Uint8List b) {
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return true;
  }
  return false;
}

void main() {
  group('applyVeilEffect 低分辨率后处理', () {
    for (final PreviewVeilMode mode in <PreviewVeilMode>[
      PreviewVeilMode.smear,
      PreviewVeilMode.oil,
      PreviewVeilMode.halftone,
    ]) {
      test('${mode.name}：改变像素且缓冲长度不变', () {
        const int w = 24, h = 16;
        final Uint8List src = _gradient(w, h);
        final Uint8List copy = Uint8List.fromList(src);
        final int lenBefore = src.length;
        applyVeilEffect(src, w, h, mode);
        expect(src.length, lenBefore);
        expect(_differs(src, copy), isTrue, reason: '${mode.name} 应改变像素');
      });
    }

    test('非后处理档（mosaic/blur/off）为 no-op', () {
      const int w = 8, h = 8;
      final Uint8List src = _gradient(w, h);
      final Uint8List copy = Uint8List.fromList(src);
      applyVeilEffect(src, w, h, PreviewVeilMode.mosaic);
      applyVeilEffect(src, w, h, PreviewVeilMode.mosaicSoft);
      applyVeilEffect(src, w, h, PreviewVeilMode.block);
      applyVeilEffect(src, w, h, PreviewVeilMode.blur);
      applyVeilEffect(src, w, h, PreviewVeilMode.off);
      expect(_differs(src, copy), isFalse);
    });

    test('涂抹后 alpha 保持、RGB 值域合法', () {
      const int w = 16, h = 16;
      final Uint8List src = _gradient(w, h);
      applyVeilEffect(src, w, h, PreviewVeilMode.smear);
      for (int i = 0; i < src.length; i++) {
        final int v = src[i];
        expect(v, inInclusiveRange(0, 255));
      }
      for (int i = 3; i < src.length; i += 4) {
        expect(src[i], 255, reason: 'alpha 应保留');
      }
    });

    test('半色调产出网点（部分像素接近白底）', () {
      const int w = 16, h = 16;
      final Uint8List src = _gradient(w, h);
      applyVeilEffect(src, w, h, PreviewVeilMode.halftone);
      int white = 0;
      for (int i = 0; i < src.length; i += 4) {
        if (src[i] == 255 && src[i + 1] == 255 && src[i + 2] == 255) white++;
      }
      expect(white, greaterThan(0), reason: '半色调应留白底网点');
    });
  });
}
