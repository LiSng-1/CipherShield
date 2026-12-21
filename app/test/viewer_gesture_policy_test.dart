import 'package:cipher_shield/ui/overlays/viewer_gesture_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('查看器与系统返回手势分区', () {
    test('左右系统返回热区内的横滑起点不归查看器翻页', () {
      expect(viewerAllowsHorizontalStart(x: 0, width: 400), isFalse);
      expect(viewerAllowsHorizontalStart(x: 27.9, width: 400), isFalse);
      expect(viewerAllowsHorizontalStart(x: 372.1, width: 400), isFalse);
      expect(viewerAllowsHorizontalStart(x: 400, width: 400), isFalse);
    });

    test('内容区横滑起点允许翻页', () {
      expect(viewerAllowsHorizontalStart(x: 28, width: 400), isTrue);
      expect(viewerAllowsHorizontalStart(x: 200, width: 400), isTrue);
      expect(viewerAllowsHorizontalStart(x: 372, width: 400), isTrue);
    });

    test('chrome 隐藏时左右 28% 点按翻页、中间切 chrome', () {
      expect(viewerSideTapDirection(x: 20, width: 400), -1);
      expect(viewerSideTapDirection(x: 200, width: 400), 0);
      expect(viewerSideTapDirection(x: 380, width: 400), 1);
    });
  });
}
