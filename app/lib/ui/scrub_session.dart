// V1a「松手才跳 + 拖动时暂停」的纯逻辑层（与 Widget 解耦，便于单测）。
//
// 组成：
// - [ScrubSession]：拖动/暂停状态机——拖动开始记录「原来在播」并要求暂停；
//   松手只提交一次 seek 目标（拖动结束与松手事件重复触发只提交一次）；
//   seek 完成后按拖动前状态决定是否恢复播放。
// - [SeekMerger]：seek 串行/合并（latest-wins）——同一时刻只有一个在途 seek；
//   在途期间只记录最新目标，完成后再补发最新；失败不中断队列。
//
// 拖动期间只允许调用 [ScrubSession.update]（绝不发 seekTo），因此
// 「一次拖动 0 次 seekTo、松手恰 1 次」由结构保证，而不是靠调用方自觉。

/// 拖动/暂停状态机（进度条拖动、全屏横滑 seek 共用）。
///
/// 典型用法：
/// ```dart
/// if (session.begin(isPlaying: v.isPlaying)) await c.pause();
/// session.update(previewMs); // 拖动中只更新预览，不发 seek
/// final int? target = session.commit(finalMs); // 松手：只提交一次
/// if (target != null) {
///   await seek(target);
///   if (session.resumeAfterSeek()) await c.play();
/// }
/// ```
class ScrubSession {
  bool _dragging = false;
  bool _wasPlaying = false;
  bool _consumed = false;
  int _previewMs = 0;

  /// 是否有进行中的拖动手势。
  bool get isDragging => _dragging;

  /// 拖动开始时是否正在播放（决定松手后要不要恢复播放）。
  bool get wasPlaying => _wasPlaying;

  /// 本手势的提交/放弃已被消费（防重复提交）。
  bool get isConsumed => _consumed;

  /// 当前拖动预览位置（ms）。
  int get previewMs => _previewMs;

  /// 开始拖动：记录「原来是否在播」。
  /// 返回 `true` 表示应立即暂停（拖动前正在播放）；
  /// 同一手势内重复 begin 不重置状态、不要求重复暂停。
  bool begin({required bool isPlaying}) {
    if (_dragging) return false;
    _dragging = true;
    _consumed = false;
    _wasPlaying = isPlaying;
    return isPlaying;
  }

  /// 拖动中更新预览位置。绝不触发 seek（V1a：拖动只预览时间/进度条）。
  void update(int ms) {
    if (!_dragging || _consumed) return;
    _previewMs = ms;
  }

  /// 松手提交：返回本手势唯一一次 seek 目标（ms）。
  /// 拖动结束事件与松手事件重复触发时只有第一次返回目标，其后返回 `null`。
  int? commit([int? ms]) {
    if (!_dragging || _consumed) return null;
    _dragging = false;
    _consumed = true;
    if (ms != null) _previewMs = ms;
    return _previewMs;
  }

  /// 放弃本次拖动（不提交，如多指分段结束但非最后一根手指）。
  /// 返回 `true` 表示应恢复播放（拖动前在播）。
  bool abort() {
    if (!_dragging) return false;
    _dragging = false;
    _consumed = true;
    final bool resume = _wasPlaying;
    _wasPlaying = false;
    return resume;
  }

  /// seek 定位完成后调用：返回 `true` 表示应恢复播放（拖动前在播）。
  /// 只在本手势已提交且尚未消费恢复时返回一次 `true`；
  /// 拖动前就是暂停的返回 `false`（保持暂停、只更新位置）。
  bool resumeAfterSeek() {
    if (!_consumed) return false;
    final bool resume = _wasPlaying;
    _wasPlaying = false;
    return resume;
  }

  /// 切集/页面释放：清空全部状态（挂起中的恢复不再生效）。
  void reset() {
    _dragging = false;
    _wasPlaying = false;
    _consumed = false;
    _previewMs = 0;
  }
}

/// seek 串行/合并器（latest-wins）。
///
/// 规则（§2.2 第 3 点防重/合并）：
/// - 同一时刻只有一个在途 [execute]；
/// - 在途期间的新目标只记录最新（后面的覆盖前面的），当前完成后再补发最新；
/// - 单次 [execute] 失败不中断队列（页面层负责回退真实位置）；
/// - [reset] 丢弃未下发目标（切集后不向新控制器补发旧目标）。
class SeekMerger {
  SeekMerger({required this.execute});

  /// 真正下发一次 seek（页面层接 `controller.seekTo` + 计时/回退）。
  final Future<void> Function(int targetMs) execute;

  bool _draining = false;
  int? _pending;
  Future<void>? _drainFuture;
  int _dispatchedCount = 0;

  /// 是否有在途 seek。
  bool get isBusy => _draining;

  /// 在途期间记录的最新目标（尚未下发）。
  int? get pendingTarget => _pending;

  /// 已真正下发（进 [execute]）的次数——拖动期间应为 0，松手后 +1。
  int get dispatchedCount => _dispatchedCount;

  /// 提交 seek 目标。返回的 Future 在队列清空（含补发）后完成。
  Future<void> request(int targetMs) {
    _pending = targetMs;
    final Future<void>? running = _drainFuture;
    if (running != null) return running;
    final Future<void> drain = _drain();
    _drainFuture = drain;
    return drain;
  }

  Future<void> _drain() async {
    _draining = true;
    try {
      while (_pending != null) {
        final int target = _pending!;
        _pending = null;
        _dispatchedCount++;
        try {
          await execute(target);
        } catch (_) {
          // 单次失败不中断合并队列；真实位置回退由调用方处理。
        }
      }
    } finally {
      _draining = false;
      _drainFuture = null;
    }
  }

  /// 丢弃未下发目标（在途 seek 完成后不再补发）。
  void reset() {
    _pending = null;
  }
}
