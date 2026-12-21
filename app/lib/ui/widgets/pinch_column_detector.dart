import 'package:material_ui/material_ui.dart';

import 'pinch_columns.dart';

/// C6：在网格区域监听原始指针事件，仅当两指间距相对上一次变化超过阈值时
/// 才回调新的列数。使用 [Listener] 而不参与手势竞技场，因此单指滚动、
/// 点按、长按/拖动刷选都不受影响；列数只由回调方写回设置。
class PinchColumnDetector extends StatefulWidget {
  const PinchColumnDetector({
    super.key,
    required this.columns,
    required this.onColumnsChanged,
    this.onPointerCountChanged,
    required this.child,
  });

  final int columns;

  /// 列数变化时回调（同一手势可持续触发多档，每个档位间隔一个阈值）。
  final ValueChanged<int> onColumnsChanged;

  /// 手指数量变化时回调，供外部在手势变为双指时中止刷选。
  final ValueChanged<int>? onPointerCountChanged;

  final Widget child;

  @override
  State<PinchColumnDetector> createState() => _PinchColumnDetectorState();
}

class _PinchColumnDetectorState extends State<PinchColumnDetector> {
  final Map<int, Offset> _pointers = <int, Offset>{};
  double? _startDistance;
  int? _startColumns;

  void _resetPinch() {
    _startDistance = null;
    _startColumns = null;
  }

  void _notifyCount() {
    widget.onPointerCountChanged?.call(_pointers.length);
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointers[event.pointer] = event.position;
    if (_pointers.length == 2) {
      final List<Offset> pts = _pointers.values.toList(growable: false);
      _startDistance = (pts[0] - pts[1]).distance;
      _startColumns = widget.columns;
    } else if (_pointers.length > 2) {
      _resetPinch();
    }
    _notifyCount();
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pointers.containsKey(event.pointer)) return;
    _pointers[event.pointer] = event.position;
    if (_pointers.length != 2) return;
    final double start = _startDistance ?? 0;
    if (start <= 0) return;
    final int startColumns = _startColumns ?? widget.columns;
    final List<Offset> pts = _pointers.values.toList(growable: false);
    final double distance = (pts[0] - pts[1]).distance;
    final int next = pinchColumnsAfter(
      columns: startColumns,
      scale: distance / start,
    );
    if (next == startColumns) return;
    // 重新起算，同一手势继续张开/捏合可再切一档；到达边界时返回同值，不会卡死方向。
    _startDistance = distance;
    _startColumns = next;
    widget.onColumnsChanged(next);
  }

  void _onPointerEnd(PointerEvent event) {
    if (_pointers.remove(event.pointer) == null) return;
    if (_pointers.length < 2) _resetPinch();
    _notifyCount();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerEnd,
      onPointerCancel: _onPointerEnd,
      child: widget.child,
    );
  }
}
