// F9 精细拖动进度条（V1a：拖动只预览、松手才提交一次 seek）：
// 普通拖动按位置绝对映射只回调预览值，页面在松手时一次性提交最终位置（拖动期间
// 不发 seekTo、不打断播放画面）；长按 500ms 进入「精细拖动」模式（1/4 灵敏度相对
// 拖动），同样松手才提交。拖动/暂停状态机与 seek 合并规则见 ../scrub_session.dart。
//
// 纯函数（scrubMsFromFraction / scrubFineMs / scrubFraction）可直接单测；
// shouldScrubSeek 为 V2「拖动实时预览」预留的 100ms 节流判定（V1a 不使用）。

import 'package:material_ui/material_ui.dart';

/// 普通拖动：手指位置占进度条宽度比例 → 目标毫秒（钳制 0..duration）。
int scrubMsFromFraction(double fraction, int durationMs) {
  if (durationMs <= 0) return 0;
  final double f = fraction.isNaN ? 0.0 : fraction.clamp(0.0, 1.0);
  return (f * durationMs).round().clamp(0, durationMs);
}

/// 精细拖动：长按后按相对位移（像素）以 1/4 灵敏度映射毫秒增量。
/// 例：宽度 300px、时长 120s 时，滑过整条宽度只移动 30s（4 倍精度）。
int scrubFineMs({
  required int baseMs,
  required double dx,
  required double width,
  required int durationMs,
  double sensitivity = 0.25,
}) {
  if (durationMs <= 0 || width <= 0) {
    return baseMs.clamp(0, durationMs < 0 ? 0 : durationMs);
  }
  final double delta = (dx / width) * durationMs * sensitivity;
  return (baseMs + delta).round().clamp(0, durationMs);
}

/// 拖动中 seek 节流判定（V2「拖动实时预览」预留；V1a 松手才提交，不使用本函数）：
/// 距上次提交不足 [intervalMs]（默认 100ms）则跳过。
bool shouldScrubSeek({
  required int? lastSeekAtMs,
  required int nowMs,
  int intervalMs = 100,
}) {
  if (lastSeekAtMs == null) return true;
  return nowMs - lastSeekAtMs >= intervalMs;
}

/// 进度值 0..1（位置或拖动预览）→ 显示比例。
double scrubFraction(int ms, int durationMs) {
  if (durationMs <= 0) return 0.0;
  return (ms / durationMs).clamp(0.0, 1.0);
}

class PrecisionScrubBar extends StatefulWidget {
  const PrecisionScrubBar({
    super.key,
    required this.fraction,
    required this.bufferedFraction,
    required this.durationMs,
    required this.basePositionMs,
    required this.enabled,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  /// 当前显示进度 0..1（拖动时由页面传入预览值）。
  final double fraction;
  final double bufferedFraction;
  final int durationMs;
  final int basePositionMs;
  final bool enabled;
  final VoidCallback onScrubStart;
  final void Function(int ms, bool fine) onScrubUpdate;
  final ValueChanged<int> onScrubEnd;

  @override
  State<PrecisionScrubBar> createState() => _PrecisionScrubBarState();
}

class _PrecisionScrubBarState extends State<PrecisionScrubBar> {
  double _width = 0;
  bool _scrubbing = false;
  bool _fine = false;
  int _fineBaseMs = 0;
  int _lastMs = 0;

  void _start() {
    if (!widget.enabled) return;
    _scrubbing = true;
    widget.onScrubStart();
  }

  void _update(int ms, {required bool fine}) {
    if (!_scrubbing) return;
    _lastMs = ms;
    widget.onScrubUpdate(ms, fine);
  }

  void _end() {
    if (!_scrubbing) return;
    _scrubbing = false;
    final int ms = _lastMs;
    _fine = false;
    widget.onScrubEnd(ms);
  }

  void _cancel() {
    if (!_scrubbing) return;
    _scrubbing = false;
    _fine = false;
    widget.onScrubEnd(_lastMs);
  }

  int _msAt(double localX) {
    final double f = _width <= 0 ? 0 : (localX / _width).clamp(0.0, 1.0);
    return scrubMsFromFraction(f, widget.durationMs);
  }

  @override
  Widget build(BuildContext context) {
    final double frac = widget.fraction.clamp(0.0, 1.0);
    final double buf = widget.bufferedFraction.clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints box) {
        _width = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: widget.enabled
              ? (TapUpDetails d) {
                  final int ms = _msAt(d.localPosition.dx);
                  widget.onScrubStart();
                  _scrubbing = true;
                  _lastMs = ms;
                  widget.onScrubUpdate(ms, false);
                  widget.onScrubEnd(ms);
                  _scrubbing = false;
                }
              : null,
          onHorizontalDragStart: widget.enabled
              ? (DragStartDetails d) {
                  _fine = false;
                  _start();
                  _update(_msAt(d.localPosition.dx), fine: false);
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (DragUpdateDetails d) {
                  _update(_msAt(d.localPosition.dx), fine: false);
                }
              : null,
          onHorizontalDragEnd: widget.enabled ? (_) => _end() : null,
          onHorizontalDragCancel: widget.enabled ? _cancel : null,
          onLongPressStart: widget.enabled
              ? (LongPressStartDetails d) {
                  _fine = true;
                  _fineBaseMs = widget.basePositionMs;
                  _lastMs = _fineBaseMs;
                  _start();
                  widget.onScrubUpdate(_fineBaseMs, true);
                }
              : null,
          onLongPressMoveUpdate: widget.enabled
              ? (LongPressMoveUpdateDetails d) {
                  if (!_fine) return;
                  final int ms = scrubFineMs(
                    baseMs: _fineBaseMs,
                    dx: d.offsetFromOrigin.dx,
                    width: _width,
                    durationMs: widget.durationMs,
                  );
                  _update(ms, fine: true);
                }
              : null,
          onLongPressEnd: widget.enabled ? (_) => _end() : null,
          onLongPressCancel: widget.enabled ? _cancel : null,
          child: SizedBox(
            height: 32,
            child: Center(
              child: SizedBox(
                height: 16,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: buf,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white38,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: frac,
                      child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                          color: _fine ? Colors.white : const Color(0xFF007AFF),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Align(
                      alignment: Alignment((frac * 2) - 1, 0),
                      child: Container(
                        width: _scrubbing ? (_fine ? 14 : 12) : 10,
                        height: _scrubbing ? (_fine ? 14 : 12) : 10,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: _fine
                              ? Border.all(
                                  color: const Color(0xFF007AFF),
                                  width: 3,
                                )
                              : null,
                          boxShadow: const [
                            BoxShadow(color: Colors.black45, blurRadius: 3),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
