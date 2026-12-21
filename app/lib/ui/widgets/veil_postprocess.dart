import 'dart:math' as math;
import 'dart:typed_data';

import 'preview_veil.dart';

/// 预览遮挡后处理：在「已降采样的极小图」（≤64px）RGBA 上一次性逐像素处理，
/// 产出涂抹/油画/半色调等丰富遮挡观感。O(N·k)、N≈2300 像素、微秒级，
/// 且结果可缓存（见 `veil_cache.dart`），滚动/重建不重复处理——无持续开销。
///
/// 输入 [rgba] 为 RGBA8888 紧凑缓冲（长度 = width*height*4），就地修改。
void applyVeilEffect(
  Uint8List rgba,
  int width,
  int height,
  PreviewVeilMode mode,
) {
  switch (mode) {
    case PreviewVeilMode.smear:
      _smear(rgba, width, height);
      break;
    case PreviewVeilMode.oil:
      _oil(rgba, width, height);
      break;
    case PreviewVeilMode.halftone:
      _halftone(rgba, width, height);
      break;
    default:
      // 其余档位不走后处理路径。
      break;
  }
}

int _clamp8(int v) => v < 0 ? 0 : (v > 255 ? 255 : v);

int _lum(int r, int g, int b) => (r * 299 + g * 587 + b * 114) ~/ 1000;

/// 涂抹：从图像中心向外的径向拖尾（内侧加权混合到外侧），模拟手指抹花的
/// 流动拉丝。每个像素沿径向向内取 k 点指数加权平均。
void _smear(Uint8List rgba, int w, int h) {
  final Uint8List src = Uint8List.fromList(rgba);
  final double cx = w / 2, cy = h / 2;
  const int k = 6; // 采样步数
  const double step = 1.2; // 每步像素跨度
  const double decay = 2.2; // 权重衰减
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      double dx = x - cx, dy = y - cy;
      final double len = math.sqrt(dx * dx + dy * dy);
      if (len > 1e-3) {
        dx /= len;
        dy /= len;
      } else {
        dx = 0;
        dy = 0;
      }
      double r = 0, g = 0, b = 0, a = 0, wsum = 0;
      for (int s = 0; s < k; s++) {
        final double t = s * step;
        final int sx = (x - dx * t).round().clamp(0, w - 1);
        final int sy = (y - dy * t).round().clamp(0, h - 1);
        final double wt = math.exp(-s / decay);
        final int i = (sy * w + sx) * 4;
        r += src[i] * wt;
        g += src[i + 1] * wt;
        b += src[i + 2] * wt;
        a += src[i + 3] * wt;
        wsum += wt;
      }
      final int o = (y * w + x) * 4;
      rgba[o] = _clamp8((r / wsum).round());
      rgba[o + 1] = _clamp8((g / wsum).round());
      rgba[o + 2] = _clamp8((b / wsum).round());
      rgba[o + 3] = _clamp8((a / wsum).round());
    }
  }
}

/// 油画化：邻域按亮度分桶，每像素取「主导桶」的均色，形成油画色块。
void _oil(Uint8List rgba, int w, int h) {
  final Uint8List src = Uint8List.fromList(rgba);
  const int radius = 2;
  const int levels = 6;
  final List<int> cnt = List<int>.filled(levels, 0);
  final List<int> sr = List<int>.filled(levels, 0);
  final List<int> sg = List<int>.filled(levels, 0);
  final List<int> sb = List<int>.filled(levels, 0);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      for (int i = 0; i < levels; i++) {
        cnt[i] = 0;
        sr[i] = 0;
        sg[i] = 0;
        sb[i] = 0;
      }
      for (int ny = -radius; ny <= radius; ny++) {
        final int yy = (y + ny).clamp(0, h - 1);
        for (int nx = -radius; nx <= radius; nx++) {
          final int xx = (x + nx).clamp(0, w - 1);
          final int i = (yy * w + xx) * 4;
          final int lv =
              (_lum(src[i], src[i + 1], src[i + 2]) * levels ~/ 256).clamp(
                0,
                levels - 1,
              );
          cnt[lv]++;
          sr[lv] += src[i];
          sg[lv] += src[i + 1];
          sb[lv] += src[i + 2];
        }
      }
      int best = 0;
      for (int i = 1; i < levels; i++) {
        if (cnt[i] > cnt[best]) best = i;
      }
      final int n = cnt[best] == 0 ? 1 : cnt[best];
      final int o = (y * w + x) * 4;
      rgba[o] = _clamp8(sr[best] ~/ n);
      rgba[o + 1] = _clamp8(sg[best] ~/ n);
      rgba[o + 2] = _clamp8(sb[best] ~/ n);
      // alpha 保留原值。
    }
  }
}

/// 半色调网点：白底 + 每 cell 画一个「均色圆点」，点径随暗度增大，
/// 彩色网点保留色彩氛围同时打乱细节。
void _halftone(Uint8List rgba, int w, int h) {
  final Uint8List src = Uint8List.fromList(rgba);
  const int cell = 4;
  // 先铺白底（保留原 alpha）。
  for (int i = 0; i < rgba.length; i += 4) {
    rgba[i] = 255;
    rgba[i + 1] = 255;
    rgba[i + 2] = 255;
    rgba[i + 3] = src[i + 3];
  }
  for (int cy = 0; cy < h; cy += cell) {
    for (int cx = 0; cx < w; cx += cell) {
      final int x1 = math.min(cx + cell, w);
      final int y1 = math.min(cy + cell, h);
      int r = 0, g = 0, b = 0, a = 0, n = 0;
      for (int y = cy; y < y1; y++) {
        for (int x = cx; x < x1; x++) {
          final int i = (y * w + x) * 4;
          r += src[i];
          g += src[i + 1];
          b += src[i + 2];
          a += src[i + 3];
          n++;
        }
      }
      if (n == 0) continue;
      r ~/= n;
      g ~/= n;
      b ~/= n;
      a ~/= n;
      final double radius =
          (cell / 2) * (1 - _lum(r, g, b) / 255) * 1.4;
      final double ccx = cx + cell / 2, ccy = cy + cell / 2;
      final double rr = radius * radius;
      for (int y = cy; y < y1; y++) {
        for (int x = cx; x < x1; x++) {
          final double dx = x + 0.5 - ccx, dy = y + 0.5 - ccy;
          if (dx * dx + dy * dy <= rr) {
            final int i = (y * w + x) * 4;
            rgba[i] = r;
            rgba[i + 1] = g;
            rgba[i + 2] = b;
            rgba[i + 3] = a;
          }
        }
      }
    }
  }
}
