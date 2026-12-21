import 'package:cipher_shield/ui/widgets/video_gesture_layer.dart';
import 'package:flutter_test/flutter_test.dart';

/// F5/F6 竖滑 → 亮度/音量映射纯函数测试（不依赖 Widget/平台）。
void main() {
  group('hudValueFromDrag（线性映射与钳制）', () {
    test('上拖增大：增量 = 拖动距离/屏高', () {
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.5,
        dragDy: -200,
        viewportH: 800,
      );
      expect(r.value, closeTo(0.75, 1e-9));
      expect(r.atMin, isFalse);
      expect(r.atMax, isFalse);
    });

    test('下拖减小', () {
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.5,
        dragDy: 200,
        viewportH: 800,
      );
      expect(r.value, closeTo(0.25, 1e-9));
    });

    test('全程映射：整屏拖动走完 0..1 全程', () {
      expect(
        hudValueFromDrag(current: 0, dragDy: -800, viewportH: 800).value,
        1.0,
      );
      expect(
        hudValueFromDrag(current: 1, dragDy: 800, viewportH: 800).value,
        0.0,
      );
    });

    test('钳制到顶并给出边界反馈', () {
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.9,
        dragDy: -400,
        viewportH: 800,
      );
      expect(r.value, 1.0);
      expect(r.atMax, isTrue);
      expect(r.atMin, isFalse);
    });

    test('钳制到底并给出边界反馈', () {
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.1,
        dragDy: 400,
        viewportH: 800,
      );
      expect(r.value, 0.0);
      expect(r.atMin, isTrue);
      expect(r.atMax, isFalse);
    });

    test('中段不到界', () {
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.5,
        dragDy: -100,
        viewportH: 800,
      );
      expect(r.atMin, isFalse);
      expect(r.atMax, isFalse);
    });

    test('起点值自身钳制到 0..1；屏高非法时安全返回', () {
      expect(
        hudValueFromDrag(current: 2, dragDy: 0, viewportH: 800).value,
        1.0,
      );
      expect(
        hudValueFromDrag(current: -1, dragDy: 0, viewportH: 800).value,
        0.0,
      );
      final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
        current: 0.5,
        dragDy: -100,
        viewportH: 0,
      );
      expect(r.value, 0.5);
      expect(r.atMin, isFalse);
      expect(r.atMax, isFalse);
    });

    test('增量可叠加（分段累计与一次累计等价）', () {
      final double one = hudValueFromDrag(
        current: 0.5,
        dragDy: -300,
        viewportH: 800,
      ).value;
      final double step1 = hudValueFromDrag(
        current: 0.5,
        dragDy: -100,
        viewportH: 800,
      ).value;
      final double step2 = hudValueFromDrag(
        current: step1,
        dragDy: -200,
        viewportH: 800,
      ).value;
      expect(step2, closeTo(one, 1e-9));
    });
  });

  group('hudIsBrightness（左右半屏判定）', () {
    test('左半屏 → 亮度（F5）', () {
      expect(hudIsBrightness(0, 1000), isTrue);
      expect(hudIsBrightness(499.9, 1000), isTrue);
    });

    test('右半屏（含中线）→ 音量（F6）', () {
      expect(hudIsBrightness(500, 1000), isFalse);
      expect(hudIsBrightness(999, 1000), isFalse);
    });

    test('零宽视口安全', () {
      expect(hudIsBrightness(0, 0), isFalse);
    });
  });

  group('VideoGestureState 累计位移暴露（F5/F6 增量基线）', () {
    test('totalDy 随单指竖滑累计，endGesture 清零', () {
      final VideoGestureState s = VideoGestureState()
        ..beginGesture(fx: 100, fy: 100);
      s.singleDragBy(
        0,
        -20,
        fx: 100,
        fy: 80,
        viewportW: 1000,
        viewportH: 800,
        contentW: 1000,
        contentH: 800,
      );
      s.singleDragBy(
        0,
        -30,
        fx: 100,
        fy: 50,
        viewportW: 1000,
        viewportH: 800,
        contentW: 1000,
        contentH: 800,
      );
      expect(s.totalDy, -50);
      expect(s.totalDx, 0);
      s.endGesture();
      expect(s.totalDy, 0);
    });
  });
}
