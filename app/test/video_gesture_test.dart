import 'package:cipher_shield/ui/widgets/video_gesture_layer.dart';
import 'package:flutter_test/flutter_test.dart';

/// F4 手势状态机纯逻辑测试（不依赖 Widget/平台）。
void main() {
  // 视口 1600×900；16:9 视频的 contain 底恰为 1600×900（cover = 1）
  const double vw = 1600, vh = 900, cw = 1600, ch = 900;

  VideoGestureState fresh() =>
      VideoGestureState()..beginGesture(fx: 800, fy: 450);

  group('捏合缩放（F4 焦点缩放 1–5x）', () {
    test('缩放钳制在 1–5x', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 99,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.scale, 5.0);
      s.pinchBy(
        factor: 0.001,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.scale, 1.0);
    });

    test('焦点缩放：捏合焦点下的内容点保持不动', () {
      final VideoGestureState s = VideoGestureState();
      s.beginGesture(fx: 400, fy: 225);
      s.pinchBy(
        factor: 2,
        fx: 400,
        fy: 225,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.scale, 2.0);
      // t' = f - c - k*(f0 - c - t0) = (400-800) - 2*(400-800) = 400
      expect(s.tx, 400.0);
      expect(s.ty, 225.0);
      // 复算焦点映射：c + t + scale*(f0-c-t0)/s0 应仍落在焦点
      const double cx = 800, cy = 450;
      final double px = (400 - cx) / 1;
      final double py = (225 - cy) / 1;
      expect(cx + s.tx + s.scale * px, closeTo(400, 0.001));
      expect(cy + s.ty + s.scale * py, closeTo(225, 0.001));
    });

    test('倍率 1 的焦点拖移随动：平移量 = 焦点位移', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 2,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.tx, 0.0);
      s.pinchBy(
        factor: 1,
        fx: 820,
        fy: 460,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.tx, 20.0);
      expect(s.ty, 10.0);
    });

    test('平移钳制：不露出内容边界', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 2,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      // 内容 3200×1800 → 边界 maxX=800 / maxY=450
      expect(
        s.singleDragBy(
          5000,
          5000,
          fx: 800,
          fy: 450,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.pan,
      );
      expect(s.tx, 800.0);
      expect(s.ty, 450.0);
      s.singleDragBy(
        -9999,
        -9999,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.tx, -800.0);
      expect(s.ty, -450.0);
    });

    test('捏合回 1x 后平移锁 0（适应态无平移），isZoomed 复位', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 2,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      s.singleDragBy(
        300,
        0,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.tx, 300.0);
      s.pinchBy(
        factor: 0.5,
        fx: 1100,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.scale, 1.0);
      expect(s.tx, 0.0);
      expect(s.ty, 0.0);
      expect(s.isZoomed, isFalse);
    });
  });

  group('单指主轴判定（一次拖动只判一次）', () {
    test('1x 态横滑 → seek，段内不因大幅竖移改判', () {
      final VideoGestureState s = fresh();
      expect(
        s.singleDragBy(
          3,
          0,
          fx: 3,
          fy: 0,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.none,
      );
      expect(
        s.singleDragBy(
          10,
          2,
          fx: 13,
          fy: 2,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.seek,
      );
      expect(
        s.singleDragBy(
          0,
          300,
          fx: 13,
          fy: 302,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.seek,
      );
    });

    test('竖向累计先过阈值 → hud（F5/F6 预留）', () {
      final VideoGestureState s = fresh();
      expect(
        s.singleDragBy(
          5,
          5,
          fx: 5,
          fy: 5,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.none,
      );
      expect(
        s.singleDragBy(
          0,
          3,
          fx: 5,
          fy: 8,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.hud,
      );
    });

    test('等量斜向 → 判横（seek 优先）', () {
      final VideoGestureState s = fresh();
      expect(
        s.singleDragBy(
          10,
          10,
          fx: 10,
          fy: 10,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.seek,
      );
    });

    test('endGesture 后下一段重新判轴', () {
      final VideoGestureState s = fresh();
      expect(
        s.singleDragBy(
          10,
          0,
          fx: 10,
          fy: 0,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.seek,
      );
      s.endGesture();
      s.beginGesture();
      expect(
        s.singleDragBy(
          0,
          10,
          fx: 0,
          fy: 10,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.hud,
      );
    });
  });

  group('放大态平移优先', () {
    test('放大态单指（含横向主导）→ pan', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 1.5,
        fx: 800,
        fy: 450,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(
        s.singleDragBy(
          50,
          0,
          fx: 850,
          fy: 450,
          viewportW: vw,
          viewportH: vh,
          contentW: cw,
          contentH: ch,
        ),
        VideoDragConsume.pan,
      );
      expect(s.tx, 50.0);
      expect(s.ty, 0.0);
    });

    test('铺满底（cover>1，等效放大态）单指 → pan', () {
      // 9:16 视频在 16:9 视口：cover ≈ 3.16 > 1 → 铺满底即放大态
      final VideoGestureState s = VideoGestureState();
      s.setBase(coverScale(9 / 16, vw, vh));
      expect(s.isZoomed, isTrue);
      s.beginGesture();
      expect(
        s.singleDragBy(
          40,
          -5,
          fx: 40,
          fy: -5,
          viewportW: vw,
          viewportH: vh,
          contentW: 506.25,
          contentH: 900,
        ),
        VideoDragConsume.pan,
      );
    });
  });

  group('复位与 base（适应⇄铺满持久化语义）', () {
    test('reset 回 1x 适应并清除 touched', () {
      final VideoGestureState s = fresh();
      s.pinchBy(
        factor: 3,
        fx: 100,
        fy: 100,
        viewportW: vw,
        viewportH: vh,
        contentW: cw,
        contentH: ch,
      );
      expect(s.touched, isTrue);
      s.reset();
      expect(s.scale, 1.0);
      expect(s.tx, 0.0);
      expect(s.ty, 0.0);
      expect(s.touched, isFalse);
      expect(s.isZoomed, isFalse);
    });

    test('setBase 钳制 1–5x 并清除 touched（铺满 = cover 底）', () {
      final VideoGestureState s = VideoGestureState();
      s.setBase(1.7778);
      expect(s.scale, 1.7778);
      expect(s.touched, isFalse);
      expect(s.isZoomed, isTrue);
      s.setBase(99);
      expect(s.scale, 5.0);
      s.setBase(0.2);
      expect(s.scale, 1.0);
    });
  });

  group('几何（contain/cover）', () {
    test('16:9 视频在 16:9 视口：contain=视口、cover=1', () {
      final ({double width, double height}) fit = containSize(16 / 9, vw, vh);
      expect(fit.width, 1600);
      expect(fit.height, 900);
      expect(coverScale(16 / 9, vw, vh), 1.0);
    });

    test('9:16 视频在 16:9 视口：contain 限高、cover≈3.16', () {
      final ({double width, double height}) fit = containSize(9 / 16, vw, vh);
      expect(fit.width, closeTo(506.25, 0.001));
      expect(fit.height, 900);
      expect(coverScale(9 / 16, vw, vh), closeTo(1600 / 506.25, 0.001));
    });

    test('16:9 视频在 9:16 视口：contain 限宽、cover 同为对称值', () {
      final ({double width, double height}) fit = containSize(
        16 / 9,
        900,
        1600,
      );
      expect(fit.width, 900);
      expect(fit.height, closeTo(506.25, 0.001));
      expect(coverScale(16 / 9, 900, 1600), closeTo(1600 / 506.25, 0.001));
    });

    test('非法 ratio 回退 16:9', () {
      final ({double width, double height}) fit = containSize(0, vw, vh);
      expect(fit.width, 1600);
      expect(fit.height, 900);
    });
  });
}
