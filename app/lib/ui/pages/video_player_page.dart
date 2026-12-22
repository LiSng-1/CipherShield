import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../bridge/audio_bridge.dart';
import '../../bridge/cbx_core.dart';
import '../../bridge/display_bridge.dart';
import '../../bridge/media_bridge.dart';
import '../../bridge/pip_bridge.dart';
import '../../data/app_settings.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/playback_resume.dart';
import '../../data/settings_provider.dart';
import '../../data/video_playback_options.dart';
import '../../l10n/l10n.dart';
import '../../security/privacy_signal.dart';
import '../ds/ds_misc.dart';
import '../scrub_session.dart';
import '../theme/ds_tokens.dart';
import '../video_diag.dart';
import '../widgets/album_sheets.dart';
import '../widgets/export_sheet.dart';
import '../widgets/precision_scrub_bar.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/video_gesture_layer.dart';

/// 播放器控制条快退/快进图标：随「按钮/双击步长」[stepSeconds] 动态切换，避免固定 10 秒图标误导。
/// Material Icons 仅提供 5/10/30 秒的专用图标（没有 15 秒），其余步长回退到通用
/// replay/forward 图标；实际步长另由 tooltip「快退/快进 N 秒」与通知/小窗文案说明。
IconData seekStepIcon(int stepSeconds, {required bool forward}) {
  if (forward) {
    switch (stepSeconds) {
      case 5:
        return Icons.forward_5_rounded;
      case 10:
        return Icons.forward_10_rounded;
      case 30:
        return Icons.forward_30_rounded;
      default:
        return Icons.forward_rounded;
    }
  }
  switch (stepSeconds) {
    case 5:
      return Icons.replay_5_rounded;
    case 10:
      return Icons.replay_10_rounded;
    case 30:
      return Icons.replay_30_rounded;
    default:
      return Icons.replay_rounded;
  }
}

/// 视频播放器：通过 Rust loopback 代理（127.0.0.1 + token）流式解密播放，明文不落盘。
/// F1 单击显隐控制条、F2 双击两侧 ±步长快进退、F3 双击中间播放/暂停（放大态双击复位）、
/// F4 双指捏合 1–5x 焦点缩放 / 放大态单指平移 / 适应⇄铺满切换（videoFillScreen 持久化）、
/// F5 左半屏竖滑亮度（HUD，`rememberBrightness` 记忆）/ F6 右半屏竖滑音量（HUD）、
/// F7 横滑快进快退（1x 态）、F8 长按倍速、F9 进度条（V1a「松手才跳 + 拖动时暂停」：
/// 拖动只更新时间/进度/缓冲条预览、不发 seekTo；松手只提交一次 seek、定位完成后按
/// 拖动前状态恢复播放；长按精细拖动 1/4 灵敏度；缓冲区间绘制）、
/// F10 控制条（上一/⟲/播放/⟳/下一/单集循环/画中画）、
/// F11 默认倍速/自动连播/静音启动/后台播放/片头片尾跳过/响度增强（loudnessBoostDb）、
/// F12 单集循环记忆（loopEntryIds 持久化）、F13 音频混播（不申请音频焦点：不打断其他 App，
/// 也不被其他 App 的焦点变化暂停；后台/小窗由本页生命周期策略接管）+
/// PIP 小窗（autoPipEnabled 自动进入 + 控制条手动进入）；小窗 RemoteAction 提供
/// 快退/播放·暂停/快进（设备允许 5 个时附加上一集/下一集），播放暂停图标随真实播放态同步切换。
/// F14 相簿（对齐图片查看器）：顶部显示当前条目相簿归属状态（未加入/相簿名），
/// 「移入相簿」按钮打开与图片侧共用的 showMoveToAlbumSheet（albumIds 数据层通用）。
///
/// 通知栏媒体控制：MediaSession + MediaStyle 通知（标题为通用文案，不泄露文件名），
/// 通知栏/耳机/蓝牙的播放暂停、上一集下一集、seek 经 MediaBridge 回传本页执行。
///
/// 手势竞争（对齐 Flutter Scale 分段语义，详见 video_gesture_layer.dart）：
/// 单入口 onScale* —— 双指 = 捏合；单指每段只判一次主轴，1x 态横滑 seek、竖滑 F5/F6、
/// 放大态平移；与 Slider scrub 的竞争由手势竞技场处理（scrub 已消费则本层退出）。
/// seek 预览在真抬手（ScaleEndDetails.pointerCount == 0）提交，被捏合吞并则撤销；
/// 与进度条拖动共用 ScrubSession（拖动暂停、松手一次提交、按原状态恢复）。
class VideoPlayerPage extends ConsumerStatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.entries,
    required this.initialIndex,
    this.controllerFactory,
  });
  final List<Entry> entries;
  final int initialIndex;

  /// Widget 测试注入：替换真实平台播放器（生产不传，走 ExoPlayer + loopback）。
  /// [url] 为 loopback 代理地址；fake 覆写 initialize/seekTo/play/pause 等并保持
  /// playerId 未初始化，即可让 VideoPlayer 渲染占位、不触碰平台视图。
  @visibleForTesting
  final VideoPlayerController Function(Uri url)? controllerFactory;

  @override
  ConsumerState<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends ConsumerState<VideoPlayerPage>
    with WidgetsBindingObserver {
  late int _index = widget.initialIndex;
  VideoPlayerController? _c;
  int? _port;
  int _openToken = 0;
  bool _chrome = true;
  Timer? _chromeTimer;
  bool _videoMuted = false;
  String? _error;
  double _dragSeekMs = 0;
  bool _seeking = false;
  bool _fineScrub = false;

  // V1a「松手才跳 + 拖动时暂停」：拖动/暂停状态机 + seek 串行合并（纯逻辑见 scrub_session.dart）。
  final ScrubSession _scrub = ScrubSession();
  late final SeekMerger _seekMerger = SeekMerger(execute: _executeSeek);
  int _scrubCommitCount = 0; // 诊断：拖动提交次数

  // 缓冲/定位指示（§2.2 第 5 点）：首次打开仍显示 loading（!inited 分支）；
  // 拖动中不显示；松手定位超 300ms 才显示小号「定位中…」；isBuffering 去抖 300ms 防闪圈。
  bool _bufferHint = false;
  bool _locateHint = false;
  Timer? _bufferHintTimer;
  Timer? _locateHintTimer;

  // _onTick 降频：整页 setState 仅在影响整页的状态签名变化时；
  // 拖动 UI（时间/进度/缓冲条）走 [_scrubUi] 局部刷新，不再整页重建。
  String _tickSig = '';
  final ValueNotifier<ScrubUiModel> _scrubUi = ValueNotifier<ScrubUiModel>(
    ScrubUiModel.initial,
  );

  // 诊断：seek 定位完成时若仍在缓冲，跟踪到缓冲结束的耗时（§2.4 第 1 点）。
  Stopwatch? _seekBufferWatch;

  // F10/F13 PIP、通知栏媒体控制、响度增强
  final PipBridge _pip = PipBridge.instance;
  final MediaBridge _media = MediaBridge.instance;
  final AudioBridge _audio = AudioBridge.instance;
  bool _pipSupported = false;
  bool _inPip = false;
  bool _mediaKeepAliveOn = false;
  // 切集/重开进行中：旧控制器已临时释放、新播放状态尚未确定。期间保留已有的
  // 媒体保活（不因 _syncPipState 的临时 playing=false 清掉），待新状态确定后收尾。
  bool _openPending = false;
  double _appliedLoudnessDb = -1;
  String _mediaSig = '';
  String _pipSig = '';
  StreamSubscription<MediaAction>? _mediaSub;
  StreamSubscription<String>? _pipSub;

  // F4 画面变换状态机 + 捏合增量基线（details.scale 每段从 1.0 起，段内取增量倍率）
  final VideoGestureState _gs = VideoGestureState();
  bool _gestureActive = false;
  bool _seekPhase = false;
  double _phaseScaleBase = 1.0;

  // 后台播放容错恢复：最近一次已知播放位置（ms）
  int _lastPosMs = 0;

  // 「记忆播放位置」：上次已落盘的续播点（ms）与本页内的落盘队列。
  int _lastSavedPosMs = 0;
  bool _wasPlaying = false;
  Future<void>? _positionSave;

  // F5/F6 亮度/音量 HUD（竖滑，按下点左右半屏分侧；映射纯函数见 video_gesture_layer.dart）
  final DisplayBridge _display = DisplayBridge.instance;
  double _brightness = 0.5; // 当前亮度 0..1（本地跟踪）
  double _volume = 0.5; // 当前音量 0..1（本地跟踪）
  bool _hudActive = false; // 本手势段是否产生了竖滑 HUD 调节
  bool _hudBrightnessSide = true; // true=F5 亮度（左半屏）；false=F6 音量（右半屏）
  double _hudStartValue = 0.5; // 手势起点值（增量映射基线）
  double _hudValue = 0.5; // HUD 显示值
  bool _hudAtBoundary = false; // 到顶/到底反馈
  bool _hudVisible = false;
  double _lastAppliedHud = -1; // 0.5% 量化，避免每帧调原生通道
  Timer? _hudFadeTimer;

  Entry get _entry => widget.entries[_index];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    privacySignal.addListener(_onPrivacySignal);
    _pip.inPip.addListener(_onPipChanged);
    _mediaSub = _media.actions.listen(_onMediaAction);
    _pipSub = _pip.actions.listen(_onPipAction);
    Future<void>.microtask(() => _open(_index));
    Future<void>.microtask(_initDisplay);
    Future<void>.microtask(_initPlatformMedia);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    privacySignal.removeListener(_onPrivacySignal);
    _pip.inPip.removeListener(_onPipChanged);
    _mediaSub?.cancel();
    _pipSub?.cancel();
    _hudFadeTimer?.cancel();
    _chromeTimer?.cancel();
    _bufferHintTimer?.cancel();
    _locateHintTimer?.cancel();
    _seekBufferWatch = null;
    _scrubUi.dispose();
    try {
      _savePlaybackPosition(force: true);
    } catch (_) {
      // 页面正在销毁时进度写入失败不应影响退出/后续页面。
    }
    _openPending = false;
    _release();
    unawaited(_pip.setAutoPip(enabled: false, width: 16, height: 9));
    unawaited(
      _pip.setActions(
        enabled: false,
        stepMs: 10_000,
        playing: false,
        hasPrev: false,
        hasNext: false,
      ),
    );
    super.dispose();
  }

  Future<void> _initPlatformMedia() async {
    final bool ok = await _pip.isSupported();
    final bool inPip = await _pip.isInPip();
    if (!mounted) return;
    setState(() => _pipSupported = ok);
    if (inPip) _onPipChanged();
  }

  /// 释放当前播放器与相关资源。
  /// [keepMediaKeepAlive] 仅用于切集/重开的临时释放：保留已有的 `mediaKeepAlive`
  /// 直到 [_open] 成功或失败后由 [_syncPipState] 按真实状态收尾；页面销毁
  /// （dispose）必须用默认的 false，确保真正退出时立即清掉保活。
  void _release({bool keepMediaKeepAlive = false}) {
    // 任何挂起中的 _open 在恢复后都会因 token 不一致/未挂载而立即退出并清理自己创建的控制器。
    _openToken++;
    final VideoPlayerController? old = _c;
    _c = null;
    old?.removeListener(_onTick);
    if (old != null) {
      // dispose 返回的 Future 可能因插件通道已释放而报错；吞掉避免未处理异常导致进程异常。
      unawaited(old.dispose().catchError((Object _) {}));
    }
    final int? p = _port;
    if (p != null) {
      try {
        CbxCore.instance().loopbackStop(p);
      } catch (_) {}
      _port = null;
    }
    _mediaSig = '';
    _pipSig = '';
    _chromeTimer?.cancel();
    _chromeTimer = null;
    _seeking = false;
    _fineScrub = false;
    // V1a：清空拖动/seek 合并状态（挂起中的补发/恢复不再生效）。
    _scrub.reset();
    _seekMerger.reset();
    _bufferHintTimer?.cancel();
    _bufferHintTimer = null;
    _locateHintTimer?.cancel();
    _locateHintTimer = null;
    _bufferHint = false;
    _locateHint = false;
    _seekBufferWatch = null;
    unawaited(_media.stop());
    unawaited(_audio.releaseLoudness());
    if (!keepMediaKeepAlive && _mediaKeepAliveOn) {
      _mediaKeepAliveOn = false;
      mediaKeepAlive.value = false;
    }
  }

  /// PIP 状态变化（进入/退出小窗）：进入时隐藏控制条并确保继续播放；退出时恢复控制条与媒体同步。
  void _onPipChanged() {
    final bool now = _pip.inPip.value;
    if (now == _inPip) return;
    _inPip = now;
    if (now) {
      _chromeTimer?.cancel();
      _chromeTimer = null;
      _chrome = false;
      if (_pausedForBackground) {
        _pausedForBackground = false;
        unawaited(_c?.play());
      }
    } else {
      _chrome = true;
      _restartChromeTimer();
      _syncMedia(force: true);
    }
    _syncPipState();
    if (mounted) setState(() {});
  }

  /// 控制条自动隐藏：播放中且未在做手势/拖动时，4 秒无操作淡出（直接隐藏避免遮挡）；
  /// 暂停、在 PiP、拖动进度、缩放/长按等交互期间保持可见。任何交互后调用即可续期。
  void _restartChromeTimer() {
    _chromeTimer?.cancel();
    _chromeTimer = null;
    final VideoPlayerValue? v = _c?.value;
    if (!_chrome ||
        _inPip ||
        _seeking ||
        _gestureActive ||
        v == null ||
        !v.isInitialized ||
        !v.isPlaying) {
      return;
    }
    _chromeTimer = Timer(const Duration(seconds: 4), () {
      _chromeTimer = null;
      if (!mounted ||
          !_chrome ||
          _inPip ||
          _seeking ||
          _gestureActive ||
          !(_c?.value.isPlaying ?? false)) {
        return;
      }
      setState(() => _chrome = false);
    });
  }

  void _toggleChrome() {
    final bool next = !_chrome;
    setState(() => _chrome = next);
    if (next) {
      _restartChromeTimer();
    } else {
      _chromeTimer?.cancel();
      _chromeTimer = null;
    }
  }

  Future<void> _toggleMute() async {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final bool next = !_videoMuted;
    _videoMuted = next;
    await c.setVolume(next ? 0 : 1);
    if (!mounted) return;
    _restartChromeTimer();
    setState(() {});
  }

  void _togglePlayPause() {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      c.pause();
      _chromeTimer?.cancel();
      _chromeTimer = null;
    } else {
      c.play();
      _restartChromeTimer();
    }
    if (mounted) setState(() {});
  }

  Future<void> _setPlaybackSpeed(double speed) async {
    await ref
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.defaultPlaybackSpeed = speed);
    final VideoPlayerController? c = _c;
    if (c != null && c.value.isInitialized) {
      await c.setPlaybackSpeed(speed);
    }
    if (!mounted) return;
    _restartChromeTimer();
    setState(() {});
  }

  Future<void> _showSpeedSheet() async {
    _chromeTimer?.cancel();
    _chromeTimer = null;
    final double current = ref.read(settingsProvider).defaultPlaybackSpeed;
    await showSettingOptionsSheet(
      context: context,
      title: l10n(context).video_speed_title,
      description: l10n(context).video_speed_description,
      current: current.toString(),
      options: <SettingOption>[
        SettingOption('0.5', '0.5x', subtitle: l10n(context).video_speed_slow),
        const SettingOption('0.75', '0.75x'),
        SettingOption('1.0', '1.0x', subtitle: l10n(context).video_speed_normal),
        const SettingOption('1.25', '1.25x'),
        const SettingOption('1.5', '1.5x'),
        const SettingOption('2.0', '2.0x'),
        SettingOption('3.0', '3.0x', subtitle: l10n(context).video_speed_browse),
      ],
      onSelected: (String v) => unawaited(_setPlaybackSpeed(double.parse(v))),
    );
    if (!mounted) return;
    _restartChromeTimer();
  }

  /// F14 相簿入口：与图片查看器「添加到相簿…」共用 showMoveToAlbumSheet
  /// （albumIds 为通用多对多关联，不区分图片/视频）。打开弹层期间暂停
  /// 控制条自动隐藏，关闭后恢复，避免弹层还在时控制条已淡出。
  Future<void> _showMoveToAlbum() async {
    _chromeTimer?.cancel();
    _chromeTimer = null;
    await showMoveToAlbumSheet(context, ref, <Entry>[_entry]);
    if (!mounted) return;
    _restartChromeTimer();
  }

  /// 通知栏/耳机/蓝牙/锁屏媒体控制动作 → 播放器执行。
  void _onMediaAction(MediaAction a) =>
      _applySystemPlaybackAction(a.action, positionMs: a.positionMs);

  /// 小窗 RemoteAction 动作 → 播放器执行（与媒体键共用同一映射，状态完全互通）。
  void _onPipAction(String action) => _applySystemPlaybackAction(action);

  /// 系统媒体控制统一入口：小窗 RemoteAction、通知栏按钮、耳机/蓝牙/锁屏媒体键都走这里。
  /// 动作语义由 [playbackCommandOf] 归一，执行后立即同步 MediaSession 与小窗按钮图标，
  /// 避免「小窗点了暂停但通知栏/图标仍是播放态」这类状态滞后。
  void _applySystemPlaybackAction(String action, {int? positionMs}) {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final PlaybackCommand cmd = playbackCommandOf(action);
    switch (cmd) {
      case PlaybackCommand.play:
      case PlaybackCommand.pause:
      case PlaybackCommand.toggle:
        // video_player 的 play()/pause() 会先同步更新 value.isPlaying 再发平台消息，
        // 因此紧跟其后的同步拿到的就是真实目标播放态。
        final bool? target = playbackTargetOf(
          cmd,
          isPlaying: c.value.isPlaying,
        );
        if (target == null) return;
        unawaited(target ? c.play() : c.pause());
        _syncMedia(force: true);
        _syncPipState();
        if (mounted) setState(() {});
        return;
      case PlaybackCommand.next:
        _nextOrPrev(1);
        // 切集加载期间先去掉旧按钮（_open 完成后会按新状态重新启用），避免点了无反应。
        _syncPipState();
        return;
      case PlaybackCommand.prev:
        _nextOrPrev(-1);
        _syncPipState();
        return;
      case PlaybackCommand.seek:
        if (positionMs != null) unawaited(_seekMs(positionMs));
        return;
      case PlaybackCommand.rewind:
        unawaited(_seekByStep(-1));
        return;
      case PlaybackCommand.forward:
        unawaited(_seekByStep(1));
        return;
      case PlaybackCommand.unknown:
        return;
    }
  }

  /// 小窗 RemoteAction / 媒体会话快退快进：按当前「双击步长」设置执行 ±N 秒。
  Future<void> _seekByStep(int direction) async {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final int stepMs = ref.read(settingsProvider).seekStepSeconds * 1000;
    await _seekMs(c.value.position.inMilliseconds + direction * stepMs);
    // 暂停时播放位置不会触发 tick：主动刷新 MediaSession，避免锁屏/通知进度停留在 seek 之前。
    _syncMedia(force: true);
  }

  /// 同步播放状态到通知栏/MediaSession（标题通用文案，不泄露文件名；按状态签名去重避免刷 IPC）。
  void _syncMedia({bool force = false}) {
    final VideoPlayerValue? v = _c?.value;
    if (v == null || !v.isInitialized) return;
    final int pos = v.position.inMilliseconds;
    final int dur = v.duration.inMilliseconds;
    final int step = v.isPlaying ? pos ~/ 1000 : -1;
    final String sig =
        '${_entry.id}|${v.isPlaying}|$step|$dur|$_index|${widget.entries.length}';
    if (!force && sig == _mediaSig) return;
    _mediaSig = sig;
    unawaited(
      _media.update(
        title: l10n(context).video_media_title,
        playing: v.isPlaying,
        positionMs: pos,
        durationMs: dur,
        hasNext: _index + 1 < widget.entries.length,
        hasPrev: _index > 0,
      ),
    );
  }

  /// PIP 自动进入开关与媒体保活状态同步（仅状态变化时发原生调用）。
  void _syncPipState() {
    final VideoPlayerValue? v = _c?.value;
    final bool inited = v != null && v.isInitialized;
    final bool playing = inited && v.isPlaying;
    final AppSettings st = ref.read(settingsProvider);
    final bool auto = _pipSupported && st.autoPipEnabled && playing;
    final int w = inited ? (v.aspectRatio * 100).round().clamp(50, 239) : 160;
    final bool hasPrev = _index > 0;
    final bool hasNext = _index + 1 < widget.entries.length;
    // playing 必须进入签名：它同时决定小窗中间按钮的「暂停/播放」图标与 play/pause 动作。
    final String sig =
        '$auto|$w|${st.backgroundPlay}|$_inPip|$playing|${st.seekStepSeconds}'
        '|$inited|$_index|${widget.entries.length}';
    if (sig != _pipSig) {
      _pipSig = sig;
      unawaited(_pip.setAutoPip(enabled: auto, width: w, height: 100));
      // 小窗按钮（系统 RemoteAction）：快退 / 播放·暂停 / 快进（设备允许 5 个时再加 上一集/下一集）。
      // 图标与 play/pause 动作随真实播放态即时更新；步长随 seekStepSeconds 设置即时更新。
      unawaited(
        _pip.setActions(
          enabled: inited,
          stepMs: st.seekStepSeconds * 1000,
          playing: playing,
          hasPrev: hasPrev,
          hasNext: hasNext,
        ),
      );
    }
    // 切集期间（_openPending）保留之前已生效的保活：此时新控制器尚未播放，
    // playing=false 只是过渡态，不能据此打断后台播放/PiP 的保活；若之前本就
    // 没有保活则维持 false（不在加载期间乐观置 true，加载失败也不会卡在 true）。
    // 例外：退出 PiP 或关闭后台播放后不再满足保活条件，立即按真实设置清掉。
    final bool keep =
        _inPip ||
        (playing && st.backgroundPlay) ||
        (_openPending && _mediaKeepAliveOn && st.backgroundPlay);
    if (keep != _mediaKeepAliveOn) {
      _mediaKeepAliveOn = keep;
      mediaKeepAlive.value = keep;
    }
  }

  /// F11 响度增强：loudnessBoostDb > 0 时经原生 LoudnessEnhancer 应用；失败静默降级（不虚报）。
  void _applyLoudness(double db) {
    if (db == _appliedLoudnessDb) return;
    _appliedLoudnessDb = db;
    unawaited(() async {
      if (db <= 0.01) {
        await _audio.releaseLoudness();
        return;
      }
      await _audio.setLoudnessBoost(db);
    }());
  }

  /// 已缓冲区间终点占比（F9 缓冲条绘制）。
  double _bufferedFraction(VideoPlayerValue? v, int durMs) {
    if (v == null || durMs <= 0) return 0;
    int end = 0;
    for (final DurationRange r in v.buffered) {
      if (r.end.inMilliseconds > end) end = r.end.inMilliseconds;
    }
    return (end / durMs).clamp(0.0, 1.0);
  }

  /// F10 控制条小窗按钮：手动进入 PIP。
  Future<void> _enterPip() async {
    final VideoPlayerValue? v = _c?.value;
    if (v == null || !v.isInitialized) return;
    final int w = (v.aspectRatio * 100).round().clamp(50, 239);
    await _pip.enterPip(width: w, height: 100);
  }

  bool _endHandled = false;

  void _onTick() {
    if (!mounted || _c == null) return;
    final VideoPlayerValue? v = _c?.value;
    if (v != null && v.isInitialized && v.position.inMilliseconds > 0) {
      _lastPosMs = v.position.inMilliseconds;
    }
    // 诊断（§2.4 第 1 点）：seek 定位完成时若仍在缓冲，跟踪到缓冲结束的耗时。
    if (_seekBufferWatch != null &&
        v != null &&
        v.isInitialized &&
        !v.isBuffering) {
      videoDiag('seek → buffer end ${_seekBufferWatch!.elapsedMilliseconds}ms');
      _seekBufferWatch = null;
    }
    // 缓冲指示去抖（§2.2 第 5 点）：isBuffering 持续 300ms 才显示转圈（防每秒闪圈），
    // 缓冲结束/拖动中立即熄灭。
    final bool buffering = v?.isBuffering ?? false;
    if (!buffering || _seeking) {
      _bufferHintTimer?.cancel();
      _bufferHintTimer = null;
      _setBufferHint(false);
    } else if (_bufferHintTimer == null && !_bufferHint) {
      _bufferHintTimer = Timer(const Duration(milliseconds: 300), () {
        _bufferHintTimer = null;
        if (mounted && !_seeking) _setBufferHint(true);
      });
    }
    final bool playingNow = v?.isPlaying ?? false;
    final bool playbackChanged = playingNow != _wasPlaying;
    if (v != null && v.isInitialized) {
      // 暂停/播完时立即落盘；播放中由进度差（5s）节流，避免频繁写加密索引。
      if (_wasPlaying && !playingNow) {
        _savePlaybackPosition(force: true);
      } else if (playingNow) {
        _savePlaybackPosition();
      }
    }
    _wasPlaying = playingNow;
    if (playbackChanged) {
      if (playingNow) {
        _restartChromeTimer();
      } else {
        // 暂停时控制条保持可见，不自动隐藏。
        _chromeTimer?.cancel();
        _chromeTimer = null;
      }
    }
    if (v != null && v.isInitialized && !_endHandled) {
      final AppSettings st = ref.read(settingsProvider);
      if (!st.loopEntryIds.contains(_entry.id)) {
        final int durMs = v.duration.inMilliseconds;
        final int posMs = v.position.inMilliseconds;
        final int endSkipMs = st.endSkipSeconds * 1000;
        final bool nearEnd =
            endSkipMs > 0 &&
            durMs > 0 &&
            posMs < durMs &&
            durMs - posMs <= endSkipMs &&
            v.isPlaying;
        if (v.isCompleted || nearEnd) {
          _endHandled = true;
          if (st.autoPlayNext && _index + 1 < widget.entries.length) {
            _open(_index + 1);
            return;
          }
        }
      }
    }
    _syncMedia();
    _syncPipState();
    // _onTick 降频：时间/进度/缓冲条走局部刷新（拖动 UI 只依赖 position/buffering/isPlaying），
    // 整页 setState 仅在影响整页的状态（播放态/就绪/错误/时长等）变化时触发；
    // _bufferHint/_locateHint 的变化由各自 setter 显式 setState（不进签名，防错位）。
    _syncScrubUi(v);
    final String sig =
        '${v?.isInitialized}|${v?.isPlaying}|${v?.isCompleted}|${v?.hasError}'
        '|${v?.duration}|${v?.aspectRatio}|$_videoMuted';
    if (sig != _tickSig) {
      _tickSig = sig;
      if (mounted) setState(() {});
    }
  }

  /// 缓冲转圈显示状态（显式 setState，避免与 [_tickSig] 签名错位漏刷新）。
  void _setBufferHint(bool show) {
    if (_bufferHint == show) return;
    _bufferHint = show;
    if (mounted) setState(() {});
  }

  /// 进后台被暂停标记（backgroundPlay 关闭时置位，回前台自动续播）。
  bool _pausedForBackground = false;

  /// 接近感应/防窥遮罩触发时的暂停标记。
  bool _pausedForPrivacy = false;

  void _onPrivacySignal() {
    final bool hidden = privacySignal.value;
    if (hidden) {
      if (_c?.value.isPlaying ?? false) {
        _pausedForPrivacy = true;
        _c?.pause();
      }
    } else if (_pausedForPrivacy) {
      _pausedForPrivacy = false;
      _c?.play();
    }
  }

  /// 后台播放（F11）：`backgroundPlay` 开启时进后台不暂停播放器（ExoPlayer 在后台继续出声）；
  /// 关闭时进后台暂停、回前台自动续播。回前台恢复控制条 UI 态（刷新位置/播放态显示）并做容错恢复。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (_pausedForBackground) {
          _pausedForBackground = false;
          _c?.play();
        }
        _recoverIfBroken();
        if (mounted) setState(() {});
        break;
      case AppLifecycleState.inactive:
        // 短暂遮挡（弹窗/通知栏）不停播，仅记录位置
        _lastPosMs = _c?.value.position.inMilliseconds ?? _lastPosMs;
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _lastPosMs = _c?.value.position.inMilliseconds ?? _lastPosMs;
        _savePlaybackPosition(force: true);
        // PIP 小窗中：Activity 处于 paused 但视频仍在用户眼前播放，不按后台处理（不暂停/不遮罩）。
        if (_inPip) break;
        // backgroundPlay 开启：后台继续播放；关闭：进后台暂停（回前台自动续播）
        if (!ref.read(settingsProvider).backgroundPlay &&
            (_c?.value.isPlaying ?? false)) {
          _pausedForBackground = true;
          _c?.pause();
        }
        break;
    }
  }

  /// 「记忆播放位置」：把当前进度写入加密索引。
  /// 播放中按 5s 进度差节流；暂停、切集、退出、切后台时强制落盘。
  /// 距结尾不足 1s 的进度记为 0，下次从头播放。写盘失败静默（不影响播放）。
  void _savePlaybackPosition({bool force = false}) {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final AppSettings st = ref.read(settingsProvider);
    if (!st.rememberPosition) return;
    final VideoPlayerValue v = c.value;
    final int toSave = playbackPositionToSave(
      v.position.inMilliseconds,
      v.duration.inMilliseconds,
    );
    if (!force && (toSave - _lastSavedPosMs).abs() < 5000) return;
    if (toSave == _lastSavedPosMs) return;
    _lastSavedPosMs = toSave;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final String id = _entry.id;
    _positionSave = (_positionSave ?? Future<void>.value()).then((_) async {
      try {
        await lib.savePlaybackPosition(id, toSave);
      } catch (_) {}
    });
  }

  /// 前后台切换容错：播放器报错时按记忆位置重开当前条目。
  /// F13 音频策略：ExoPlayer 不申请/不处理音频焦点（mixWithOthers=true），
  /// 其他 App 的播放不会暂停本 App，本 App 也不会打断其他 App。
  Future<void> _recoverIfBroken() async {
    final VideoPlayerController? c = _c;
    if (c == null) {
      if (_error != null) await _open(_index);
      return;
    }
    if (!c.value.hasError) return;
    final int pos = _lastPosMs;
    await _open(_index);
    if (pos > 0) await _seekMs(pos);
  }

  Future<void> _open(int i) async {
    final Stopwatch openSw = Stopwatch()..start();
    _savePlaybackPosition(force: true);
    _openPending = true;
    _release(keepMediaKeepAlive: true);
    final int token = _openToken;
    if (!mounted) {
      _openPending = false;
      return;
    }
    setState(() {
      _index = i;
      _error = null;
      _chrome = true;
    });
    _gs.reset(); // 切集画面变换回 1x 适应底（铺满底由 build 依 videoFillScreen 重算）
    _lastPosMs = 0;
    _lastSavedPosMs = 0;
    _wasPlaying = false;
    _videoMuted = false;
    _endHandled = false;
    _seeking = false;
    _fineScrub = false;
    _scrub.reset();
    _seekMerger.reset();
    _appliedLoudnessDb = -1;
    _gestureActive = false;
    _seekPhase = false;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final int? handle = lib.currentHandle;
    final String? dir = lib.vaultDir;
    if (handle == null || dir == null) {
      // 新状态已确定（无可播控制器）：按真实状态收尾切集期间保留的保活。
      _openPending = false;
      setState(() => _error = l10n(context).video_error_vault_locked);
      _syncPipState();
      return;
    }
    VideoPlayerController? pending;
    try {
      final Entry e = widget.entries[i];
      final ({int port, String token}) lb = CbxCore.instance().loopbackStart(
        handle,
        '$dir/objects/${e.id}.cbox',
        mime: 'video/mp4',
      );
      _port = lb.port;
      videoDiag(
        'open → loopbackStart ${openSw.elapsedMilliseconds}ms (port ${lb.port})',
      );
      final AppSettings st = ref.read(settingsProvider);
      final Uri url = Uri.parse('http://127.0.0.1:${lb.port}/${lb.token}');
      final VideoPlayerController c =
          widget.controllerFactory?.call(url) ??
          VideoPlayerController.networkUrl(
            url,
            // F13 音频混播 + 生命周期：不申请音频焦点（handleAudioFocus=false），不打断其他 App、
            // 也不被其他 App 的焦点变化暂停；关闭 video_player 自带的生命周期暂停，
            // 由本页统一决定 PiP / backgroundPlay 继续、普通后台暂停。详见 video_playback_options.dart。
            videoPlayerOptions: buildVideoPlayerOptions(),
          );
      pending = c;
      _c = c;
      final Stopwatch initSw = Stopwatch()..start();
      await c.initialize();
      videoDiag(
        'initialize ${initSw.elapsedMilliseconds}ms (first frame ready)',
      );
      if (!_isOpenCurrent(token, c)) return;
      // 「记忆播放位置」优先；没有合法续播点时按原规则跳过片头。
      final int startMs = resumeStartPositionMs(
        savedMs: st.rememberPosition ? e.playbackPositionMs : 0,
        durationMs: c.value.duration.inMilliseconds,
        introSkipMs: st.introSkipSeconds * 1000,
      );
      // §2.4 第 4 点：已处于合法起始位置（差 ≤300ms）或目标为 0 时不 seek，
      // 减少打开时一次不必要的解码器 flush/取数。
      if (shouldSeekToStart(c.value.position.inMilliseconds, startMs)) {
        final Stopwatch seekSw = Stopwatch()..start();
        await c.seekTo(Duration(milliseconds: startMs));
        videoDiag('open → start seek $startMs ${seekSw.elapsedMilliseconds}ms');
      }
      if (!_isOpenCurrent(token, c)) return;
      _lastPosMs = startMs;
      _lastSavedPosMs = startMs;
      _videoMuted = st.videoMuteStart;
      // §2.4 第 4 点：循环/音量/倍速并行设置（一次并行往返、单项失败静默不阻塞 play
      // 关键路径），不再逐个串行 await。音量在 play 前生效，静音启动不漏声。
      await Future.wait<void>(<Future<void>>[
        _quietSet(c.setLooping(st.loopEntryIds.contains(e.id)), 'looping'),
        _quietSet(c.setVolume(st.videoMuteStart ? 0 : 1), 'volume'),
        _quietSet(c.setPlaybackSpeed(st.defaultPlaybackSpeed), 'speed'),
      ]);
      if (!_isOpenCurrent(token, c)) return;
      c.addListener(_onTick);
      final Stopwatch playSw = Stopwatch()..start();
      await c.play();
      videoDiag(
        'play ${playSw.elapsedMilliseconds}ms '
        '(open → play ${openSw.elapsedMilliseconds}ms)',
      );
      if (!_isOpenCurrent(token, c)) return;
      _applyLoudness(st.loudnessBoostDb);
      _openPending = false;
      _syncMedia(force: true);
      _syncPipState();
      _restartChromeTimer();
      if (mounted) setState(() {});
    } catch (err) {
      // 只有仍属于当前页面且未被新的 _open 取代时才报告错误并清理；
      // 页面已经 dispose / 被下一次打开取代时静默退出，不让挂起的异步操作碰已销毁状态。
      final bool current =
          mounted &&
          token == _openToken &&
          (pending == null || identical(_c, pending));
      if (current) {
        _openPending = false;
        _release();
        if (mounted) {
          setState(() => _error = l10n(context).video_error_playback(err));
        }
        // 播放器初始化失败时 _c 已为空：立即禁用小窗/媒体按钮，避免残留可点但无反应的按钮。
        _syncPipState();
      }
    }
  }

  bool _isOpenCurrent(int token, VideoPlayerController c) =>
      mounted && token == _openToken && identical(_c, c);

  void _toggleLoop() {
    final String id = _entry.id;
    final bool now = !ref.read(settingsProvider).loopEntryIds.contains(id);
    ref.read(settingsProvider.notifier).set((s) {
      s.loopEntryIds = <String>[
        ...s.loopEntryIds.where((x) => x != id),
        if (now) id,
      ];
    });
    _c?.setLooping(now);
    setState(() {});
  }

  /// V1a 防重/合并：所有 seek 经 [SeekMerger] 串行下发——同一时刻只有一个在途，
  /// 在途期间只记最新目标、完成后再补发最新；拖动期间 0 次、松手恰 1 次。
  Future<void> _seekMs(int ms) => _seekMerger.request(ms);

  /// 真正下发一次 seek：计时诊断（seek 调用→位置稳定/缓冲结束）；
  /// 失败回退真实 v.position，不显示假位置。
  Future<void> _executeSeek(int ms) async {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final int dur = c.value.duration.inMilliseconds;
    final int target = ms.clamp(0, dur);
    final Stopwatch sw = Stopwatch()..start();
    try {
      await c.seekTo(Duration(milliseconds: target));
      videoDiag(
        'seek → position settled ${sw.elapsedMilliseconds}ms ($target ms)',
      );
      // 定位完成时仍在缓冲：继续跟踪到缓冲结束（§2.4 第 1 点计时）。
      _seekBufferWatch = (c.value.isBuffering ? (Stopwatch()..start()) : null);
    } catch (err) {
      videoDiag(
        'seek $target ms failed after ${sw.elapsedMilliseconds}ms: $err',
      );
      // 失败回退真实位置（拖动预览不残留假位置）。
      if (mounted && identical(_c, c)) {
        setState(
          () => _dragSeekMs = c.value.position.inMilliseconds.toDouble(),
        );
      }
    }
  }

  /// 初始化设置单项失败静默（只记诊断日志），不阻塞 play 关键路径。
  Future<void> _quietSet(Future<void> setting, String what) async {
    try {
      await setting;
    } catch (err) {
      videoDiag('set $what failed: $err');
    }
  }

  /// 拖动 UI 局部刷新（时间/进度/缓冲条/定位提示）：只更新 [ValueNotifier]，
  /// 不触发整页 setState（配合 _onTick 降频）。
  void _syncScrubUi(VideoPlayerValue? v) {
    if (!mounted) return;
    final bool inited = v?.isInitialized ?? false;
    final int posMs = v?.position.inMilliseconds ?? 0;
    final int durMs = inited ? v!.duration.inMilliseconds : 0;
    _scrubUi.value = ScrubUiModel(
      positionMs: posMs,
      previewMs: _seeking ? _dragSeekMs.round() : posMs,
      basePositionMs: posMs,
      durationMs: durMs,
      bufferedFraction: inited ? _bufferedFraction(v, durMs) : 0.0,
      scrubbing: _seeking,
      fine: _fineScrub,
      locateHint: _locateHint,
      enabled: inited,
    );
  }

  /// 松手定位超过 300ms 才显示小号「定位中…」（§2.2 第 5 点，避免闪现）。
  void _startLocateHint() {
    _locateHintTimer?.cancel();
    _locateHintTimer = Timer(const Duration(milliseconds: 300), () {
      _locateHintTimer = null;
      if (mounted) {
        _locateHint = true;
        _syncScrubUi(_c?.value);
        setState(() {});
      }
    });
  }

  void _stopLocateHint() {
    _locateHintTimer?.cancel();
    _locateHintTimer = null;
    if (_locateHint) {
      _locateHint = false;
      _syncScrubUi(_c?.value);
      if (mounted) setState(() {});
    }
  }

  /// F9 进度条拖动开始（V1a）：若正在播放则记住「原来在播」并暂停；
  /// 拖动期间只更新预览，绝不发 seekTo。
  void _onScrubStart() {
    final VideoPlayerController? c = _c;
    _chromeTimer?.cancel();
    _fineScrub = false;
    _stopLocateHint();
    if (_scrub.begin(isPlaying: c?.value.isPlaying ?? false)) {
      videoDiag('drag begin → pause (was playing)');
      unawaited(c?.pause());
    }
    _seeking = true;
    _syncScrubUi(_c?.value);
    if (mounted) setState(() {});
  }

  /// 拖动中：只更新 _dragSeekMs/时间文本/进度条/缓冲条（V1a 核心：不发 seekTo、不闪转圈）。
  void _onScrubUpdate(int ms, bool fine) {
    _seeking = true;
    _fineScrub = fine;
    _dragSeekMs = ms.toDouble();
    _scrub.update(ms);
    _syncScrubUi(_c?.value);
  }

  void _onScrubEnd(int ms) => _endScrub(ms);

  /// 拖动结束/松手统一提交入口（进度条拖动、点按、全屏横滑共用）：
  /// ScrubSession 去重（拖动结束与松手事件重复触发只提交一次）→ 一次最终 seekTo →
  /// 定位完成后按拖动前状态恢复播放（原本暂停则保持暂停、只更新位置）。
  void _endScrub(int ms) {
    final int? target = _scrub.commit(ms);
    _seeking = false;
    _fineScrub = false;
    _syncScrubUi(_c?.value);
    if (target == null) return; // 重复结束/松手事件：只提交一次
    _scrubCommitCount += 1;
    videoDiag('scrub commit #$_scrubCommitCount → $target ms');
    _startLocateHint();
    unawaited(() async {
      await _seekMs(target);
      _stopLocateHint();
      final VideoPlayerController? c = _c;
      if (c == null || !c.value.isInitialized) return;
      if (_scrub.resumeAfterSeek()) {
        await c.play();
        videoDiag('scrub → resume play');
      }
      _syncMedia(force: true);
      _restartChromeTimer();
      if (mounted) setState(() {});
    }());
  }

  /// F5/F6 初始化：读取当前亮度/音量供 HUD 显示；
  /// `rememberBrightness` 开启时回放记忆亮度（savedBrightness）。
  Future<void> _initDisplay() async {
    final AppSettings st = ref.read(settingsProvider);
    if (st.rememberBrightness) {
      final double? applied = await _display.setBrightness(st.savedBrightness);
      if (applied != null && mounted) setState(() => _brightness = applied);
    } else {
      final double? b = await _display.getBrightness();
      if (b != null && mounted) setState(() => _brightness = b);
    }
    final ({double value, double max})? v = await _display.getVolume();
    if (v != null && mounted) setState(() => _volume = v.value);
  }

  /// F5/F6 竖滑消费：增量 = 本段累计拖动/屏高（1:1 线性，钳制 0..1），实时生效 + HUD 跟随。
  void _onHudDrag(double viewportH) {
    final ({double value, bool atMin, bool atMax}) r = hudValueFromDrag(
      current: _hudStartValue,
      dragDy: _gs.totalDy,
      viewportH: viewportH,
    );
    _hudActive = true;
    _hudVisible = true;
    _hudValue = r.value;
    _hudAtBoundary = r.atMin || r.atMax;
    _hudFadeTimer?.cancel();
    _applyHudValue(r.value);
  }

  /// 应用 HUD 值（0.5% 量化防每帧调通道；收尾 [_finishHud] 精确提交）。
  void _applyHudValue(double value) {
    if ((value - _lastAppliedHud).abs() < 0.005) return;
    _lastAppliedHud = value;
    _setHudValue(value);
  }

  void _setHudValue(double value) {
    if (_hudBrightnessSide) {
      _display.setBrightness(value);
      _brightness = value;
    } else {
      _display.setVolume(value);
      _volume = value;
    }
  }

  /// HUD 手势收尾：精确提交最终值；亮度且 `rememberBrightness` 开启时写记忆；
  /// 松手约 800ms 后 HUD 淡出。
  void _finishHud() {
    if (!_hudActive) return;
    _hudActive = false;
    _setHudValue(_hudValue);
    if (_hudBrightnessSide && ref.read(settingsProvider).rememberBrightness) {
      ref
          .read(settingsProvider.notifier)
          .set((s) => s.savedBrightness = _hudValue);
    }
    _hudFadeTimer?.cancel();
    _hudFadeTimer = Timer(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _hudVisible = false);
    });
  }

  /// scale 段结束（Flutter 分段语义：指头数变化也派发 onEnd）。
  /// [last] = ScaleEndDetails.pointerCount == 0（最后一根手指抬起）。
  void _endScaleGesture({required bool last}) {
    final bool ours = _seekPhase;
    _seekPhase = false;
    _gs.endGesture();
    _gestureActive = false;
    _finishHud(); // F5/F6：提交最终值 +（可选）记忆亮度 + 800ms 后淡出
    if (!ours) return; // 本段未产生 seek 预览（或 Slider scrub 持有 _seeking）：不动
    if (last) {
      // 真抬手：松手才提交一次最终 seek（内部去重、失败回退真实位置、按原状态恢复）。
      _endScrub(_dragSeekMs.round());
      _syncMedia(force: true);
    } else {
      // 非最后一根手指（分段结束）：放弃本次 seek 预览，恢复拖动前播放状态。
      _seeking = false;
      if (_scrub.abort()) {
        videoDiag('gesture seek abort → resume play');
        unawaited(_c?.play());
      }
      _syncScrubUi(_c?.value);
      if (mounted) setState(() {});
    }
  }

  void _nextOrPrev(int delta) {
    final int n = _index + delta;
    if (n < 0 || n >= widget.entries.length) return;
    _open(n);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings st = ref.watch(settingsProvider);
    // 相簿归属：加入/移出相簿后库状态变化触发重建，顶部状态行随之刷新。
    final LibraryState lib = ref.watch(libraryProvider);
    final VideoPlayerController? c = _c;
    final VideoPlayerValue? v = c?.value;
    final bool inited = v?.isInitialized ?? false;
    final int stepMs = st.seekStepSeconds * 1000;
    final bool looped = st.loopEntryIds.contains(_entry.id);
    // 相簿状态文案（与图片查看器信息面板「未加入相簿/相簿名」语义一致）。
    final List<Album> albumsOfEntry = lib.albums
        .where((Album a) => _entry.albumIds.contains(a.id))
        .toList(growable: false);
    // 相簿名列表分隔符随 locale 选择（zh 顿号 / en 逗号+空格）；整份列表作为一个
    // 参数传入 video_album_names，不在文案里拼接（docs/20 §4.2 拼接禁止）。
    final String albumSep =
        Localizations.localeOf(context).languageCode == 'zh' ? '、' : ', ';
    final String albumStatus = albumsOfEntry.isEmpty
        ? l10n(context).video_album_none
        : l10n(context).video_album_names(
            albumsOfEntry.map((Album a) => a.name).join(albumSep),
          );
    // F11：播放中切换响度增强/设置项时即时生效（不改当前播放进度）。
    ref.listen<AppSettings>(settingsProvider, (
      AppSettings? prev,
      AppSettings next,
    ) {
      if (prev?.loudnessBoostDb != next.loudnessBoostDb) {
        _applyLoudness(next.loudnessBoostDb);
      }
      if (prev?.autoPipEnabled != next.autoPipEnabled ||
          prev?.backgroundPlay != next.backgroundPlay ||
          prev?.seekStepSeconds != next.seekStepSeconds) {
        _syncPipState();
      }
    });

    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, box) {
          final double w = box.maxWidth;
          final double h = box.maxHeight;
          final double ratio =
              v != null && v.isInitialized && v.aspectRatio != 0
              ? v.aspectRatio
              : 16 / 9;
          final ({double width, double height}) cs = containSize(ratio, w, h);
          // 适应⇄铺满：未手动缩放且无进行中的手势段时，按模式重算底倍率（铺满 = cover）
          if (!_gs.touched && !_gestureActive) {
            _gs.setBase(st.videoFillScreen ? coverScale(ratio, w, h) : 1.0);
          }
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggleChrome,
            onDoubleTapDown: (d) {
              if (_gs.touched && _gs.isZoomed) {
                // F3 补充语义：放大态（用户捏合/平移过）双击复位 —— 回到当前显示模式的底
                // （适应=1x / 铺满=cover），只复位手势变换，不改动持久化的显示模式设置
                _gs.setBase(st.videoFillScreen ? coverScale(ratio, w, h) : 1.0);
                setState(() {});
                _restartChromeTimer();
                return;
              }
              final double x = d.localPosition.dx;
              if (x < w * 0.32) {
                _seekMs((v?.position.inMilliseconds ?? 0) - stepMs);
              } else if (x > w * 0.68) {
                _seekMs((v?.position.inMilliseconds ?? 0) + stepMs);
              } else {
                if (v?.isPlaying ?? false) {
                  c?.pause();
                } else {
                  c?.play();
                }
              }
              _restartChromeTimer();
            },
            onDoubleTap: () {},
            onLongPressStart: (_) {
              _chromeTimer?.cancel();
              final double cfg = ref.read(settingsProvider).longPressSpeed;
              c?.setPlaybackSpeed(cfg > 0 ? cfg : 3.0);
              if (mounted) setState(() {});
            },
            onLongPressEnd: (_) {
              c?.setPlaybackSpeed(st.defaultPlaybackSpeed);
              _restartChromeTimer();
              if (mounted) setState(() {});
            },
            // F4 + F7 单入口 scale 手势（tap/双击/长按经手势竞技场互不干扰，
            // 简单点按由 sweep「先注册者胜」规则归 Tap）。双指 = 捏合缩放；
            // 单指每段只判一次主轴：1x 横滑 seek、竖滑 hud（F5/F6 预留）、放大态平移。
            onScaleStart: (d) {
              _chromeTimer?.cancel();
              _gs.beginGesture(
                fx: d.localFocalPoint.dx,
                fy: d.localFocalPoint.dy,
              );
              _gestureActive = true;
              _seekPhase = false;
              _phaseScaleBase =
                  1.0; // details.scale 每段从 1.0 起（SDK _reconfigure 重定基线）
              _dragSeekMs = (v?.position.inMilliseconds ?? 0).toDouble();
              _seeking = false;
              // F5/F6：按下点定侧（左亮度/右音量），起点值作增量映射基线
              _hudBrightnessSide = hudIsBrightness(d.localFocalPoint.dx, w);
              _hudStartValue = _hudBrightnessSide ? _brightness : _volume;
              _hudActive = false;
              _lastAppliedHud = -1;
            },
            onScaleUpdate: (d) {
              if (!inited) return;
              if (d.pointerCount >= 2) {
                // 捏合：取段内增量倍率（d.scale 为段内累计值）
                final double factor = _phaseScaleBase == 0
                    ? 1.0
                    : d.scale / _phaseScaleBase;
                _phaseScaleBase = d.scale;
                _gs.pinchBy(
                  factor: factor,
                  fx: d.localFocalPoint.dx,
                  fy: d.localFocalPoint.dy,
                  viewportW: w,
                  viewportH: h,
                  contentW: cs.width,
                  contentH: cs.height,
                );
              } else {
                final VideoDragConsume cons = _gs.singleDragBy(
                  d.focalPointDelta.dx,
                  d.focalPointDelta.dy,
                  fx: d.localFocalPoint.dx,
                  fy: d.localFocalPoint.dy,
                  viewportW: w,
                  viewportH: h,
                  contentW: cs.width,
                  contentH: cs.height,
                );
                if (cons == VideoDragConsume.seek) {
                  if (!_seekPhase) {
                    // V1a 与进度条交互对齐：横滑拖动开始时暂停、松手只提交一次、
                    // 定位完成后按拖动前状态恢复（拖动中只预览 _dragSeekMs）。
                    _seekPhase = true;
                    _stopLocateHint();
                    if (_scrub.begin(isPlaying: v?.isPlaying ?? false)) {
                      videoDiag('gesture seek → pause (was playing)');
                      unawaited(c?.pause());
                    }
                  }
                  _seeking = true;
                  _dragSeekMs += d.focalPointDelta.dx * 180;
                  _scrub.update(_dragSeekMs.round());
                } else if (cons == VideoDragConsume.hud) {
                  _onHudDrag(h); // F5/F6 竖滑：亮度/音量实时生效 + HUD 跟随
                }
              }
              setState(() {});
            },
            onScaleEnd: (d) {
              _endScaleGesture(last: d.pointerCount == 0);
              _restartChromeTimer();
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: _error != null
                      ? Padding(
                          padding: const EdgeInsets.all(DsSpace.xl),
                          child: Text(
                            _error!,
                            style: const TextStyle(color: Colors.white70),
                          ),
                        )
                      : !inited
                      ? const CircularProgressIndicator(color: Colors.white70)
                      : Transform(
                          // F4：矩阵 = 平移(tx,ty) ∘ 缩放(scale)，绕画面中心（contain 底）
                          transform: Matrix4.identity()
                            ..setEntry(0, 0, _gs.scale)
                            ..setEntry(1, 1, _gs.scale)
                            ..setEntry(0, 3, _gs.tx)
                            ..setEntry(1, 3, _gs.ty),
                          alignment: Alignment.center,
                          child: SizedBox(
                            width: cs.width,
                            height: cs.height,
                            child: VideoPlayer(c!),
                          ),
                        ),
                ),
                // §2.2 第 5 点：缓冲转圈——拖动中/「定位中」期间不显示；isBuffering
                // 去抖 300ms 才显示（_bufferHint），避免每秒闪圈；首次打开 loading
                // 走上面 !inited 分支。
                if (_bufferHint && !_seeking && !_locateHint)
                  const Center(
                    child: CircularProgressIndicator(color: Colors.white70),
                  ),
                if (_chrome) ...[
                  // 顶部
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: DsSpace.sm,
                          vertical: DsSpace.xs,
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                color: Colors.white,
                              ),
                            ),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '${_index + 1}/${widget.entries.length} · ${_entry.fileName}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  // 相簿归属状态：未加入 / 已加入的相簿名（点右侧相簿按钮移入）。
                                  Text(
                                    albumStatus,
                                    key: const ValueKey('video.albumStatus'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // F14 相簿入口：与图片查看器「添加到相簿…」共用同一弹层；
                            // 不依赖播放就绪（相簿归类与播放状态无关）。
                            IconButton(
                              key: const ValueKey('video.moveToAlbum'),
                              tooltip: l10n(context).video_tooltip_move_to_album,
                              onPressed: _showMoveToAlbum,
                              icon: const Icon(
                                Icons.photo_album_outlined,
                                color: Colors.white,
                              ),
                            ),
                            // F4：显示模式 适应⇄铺满（videoFillScreen 持久化；铺满 = cover 底倍率）
                            IconButton(
                              tooltip: l10n(context).video_tooltip_export,
                              onPressed: inited
                                  ? () =>
                                        exportEntryWithUi(context, ref, _entry)
                                  : null,
                              icon: Icon(
                                Icons.file_download_outlined,
                                color: inited ? Colors.white : Colors.white24,
                              ),
                            ),
                            IconButton(
                              onPressed: () {
                                final bool fill = !ref
                                    .read(settingsProvider)
                                    .videoFillScreen;
                                ref
                                    .read(settingsProvider.notifier)
                                    .set((s) => s.videoFillScreen = fill);
                                _gs.reset();
                                setState(() {});
                              },
                              tooltip: st.videoFillScreen
                                  ? l10n(context).video_tooltip_fill
                                  : l10n(context).video_tooltip_fit,
                              icon: Icon(
                                st.videoFillScreen
                                    ? Icons.fullscreen_rounded
                                    : Icons.fit_screen_rounded,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 底部控制
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xCC000000), Color(0x00000000)],
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            DsSpace.md,
                            DsSpace.xl,
                            DsSpace.md,
                            DsSpace.md,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // F9（V1a「松手才跳 + 拖动时暂停」）：拖动只更新时间/进度/
                              // 缓冲条预览（不发 seekTo、不闪转圈），松手才提交一次 seek；
                              // 拖动期间走 ValueListenableBuilder 局部刷新，不整页重建。
                              _ScrubControls(
                                listenable: _scrubUi,
                                onScrubStart: _onScrubStart,
                                onScrubUpdate: _onScrubUpdate,
                                onScrubEnd: _onScrubEnd,
                              ),
                              // 第一行只放「上一集 / 快退 / 播放暂停 / 快进 / 下一集」五个主控，
                              // 其余低频工具收进第二行紧凑胶囊，避免 7 个 48dp 按钮在窄屏上挤压/溢出。
                              Row(
                                children: <Widget>[
                                  IconButton(
                                    tooltip: l10n(context).video_tooltip_previous,
                                    onPressed: _index > 0
                                        ? () => _nextOrPrev(-1)
                                        : null,
                                    icon: Icon(
                                      Icons.skip_previous_rounded,
                                      color: _index > 0
                                          ? Colors.white
                                          : Colors.white24,
                                    ),
                                  ),
                                  Expanded(
                                    child: Center(
                                      child: IconButton(
                                        tooltip: l10n(context).video_tooltip_rewind(st.seekStepSeconds),
                                        onPressed: inited
                                            ? () => _seekMs(
                                                (v!.position.inMilliseconds) -
                                                    stepMs,
                                              )
                                            : null,
                                        icon: Icon(
                                          seekStepIcon(
                                            st.seekStepSeconds,
                                            forward: false,
                                          ),
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                        tooltip: (v?.isPlaying ?? false)
                                            ? l10n(context).video_tooltip_pause
                                            : l10n(context).video_tooltip_play,
                                    iconSize: 46,
                                    padding: const EdgeInsets.all(6),
                                    constraints: const BoxConstraints(
                                      minWidth: 58,
                                      minHeight: 58,
                                    ),
                                    onPressed: inited ? _togglePlayPause : null,
                                    icon: Icon(
                                      (v?.isPlaying ?? false)
                                          ? Icons.pause_circle_filled_rounded
                                          : Icons.play_circle_fill_rounded,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Expanded(
                                    child: Center(
                                      child: IconButton(
                                        tooltip: l10n(context).video_tooltip_forward(st.seekStepSeconds),
                                        onPressed: inited
                                            ? () => _seekMs(
                                                (v!.position.inMilliseconds) +
                                                    stepMs,
                                              )
                                            : null,
                                        icon: Icon(
                                          seekStepIcon(
                                            st.seekStepSeconds,
                                            forward: true,
                                          ),
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: l10n(context).video_tooltip_next,
                                    onPressed:
                                        _index < widget.entries.length - 1
                                        ? () => _nextOrPrev(1)
                                        : null,
                                    icon: Icon(
                                      Icons.skip_next_rounded,
                                      color: _index < widget.entries.length - 1
                                          ? Colors.white
                                          : Colors.white24,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: DsSpace.xs),
                              // 第二行：倍速 / 静音 / 单集循环 / 画中画（设备支持时）。
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  TextButton.icon(
                                    key: const ValueKey('video.speed'),
                                    onPressed: _showSpeedSheet,
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      backgroundColor: Colors.white.withValues(
                                        alpha: 0.12,
                                      ),
                                      minimumSize: const Size(0, 34),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                      ),
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(17),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.speed_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      '${st.defaultPlaybackSpeed}x',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    tooltip: _videoMuted
                                        ? l10n(context).video_tooltip_unmute
                                        : l10n(context).video_tooltip_mute,
                                    onPressed: inited ? _toggleMute : null,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 40,
                                      height: 36,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      _videoMuted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      size: 20,
                                      color: _videoMuted
                                          ? Colors.white54
                                          : Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  IconButton(
                                    tooltip: looped
                                        ? l10n(context).video_tooltip_loop_on
                                        : l10n(context).video_tooltip_loop_off,
                                    onPressed: _toggleLoop,
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints.tightFor(
                                      width: 40,
                                      height: 36,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                      Icons.repeat_one_rounded,
                                      size: 21,
                                      color: looped
                                          ? DsColors.primary
                                          : Colors.white70,
                                    ),
                                  ),
                                  // F10：手动进入画中画小窗（设备支持时显示）
                                  if (_pipSupported) ...<Widget>[
                                    const SizedBox(width: 4),
                                    IconButton(
                                      tooltip: l10n(context).video_tooltip_pip,
                                      onPressed: inited ? _enterPip : null,
                                      padding: EdgeInsets.zero,
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 40,
                                            height: 36,
                                          ),
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(
                                        Icons.picture_in_picture_alt_rounded,
                                        size: 21,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                // F5/F6 HUD：亮度（左）/音量（右）跟随竖滑实时显示，抬手 800ms 淡出；不抢手势
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _hudVisible ? 1.0 : 0.0,
                      duration: DsMotion.fast,
                      child: Align(
                        alignment: _hudBrightnessSide
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: DsSpace.lg,
                          ),
                          child: _VideoHud(
                            brightness: _hudBrightnessSide,
                            value: _hudValue,
                            atBoundary: _hudAtBoundary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 毫秒 → `mm:ss`（时间文本）。
String fmtVideoMs(int ms) {
  final int total = ms ~/ 1000;
  final String m = (total ~/ 60).toString().padLeft(2, '0');
  final String s = (total % 60).toString().padLeft(2, '0');
  return '$m:$s';
}

/// 拖动 UI（时间文本 + 进度条 + 缓冲条 + 定位提示）的局部刷新模型：
/// 拖动 UI 只依赖 position/buffering/isPlaying 等少量状态，经 [ValueNotifier]
/// 局部重建，拖动/播放期间不再整页 setState（_onTick 降频）。
@immutable
class ScrubUiModel {
  const ScrubUiModel({
    required this.positionMs,
    required this.previewMs,
    required this.basePositionMs,
    required this.durationMs,
    required this.bufferedFraction,
    required this.scrubbing,
    required this.fine,
    required this.locateHint,
    required this.enabled,
  });

  static const ScrubUiModel initial = ScrubUiModel(
    positionMs: 0,
    previewMs: 0,
    basePositionMs: 0,
    durationMs: 0,
    bufferedFraction: 0,
    scrubbing: false,
    fine: false,
    locateHint: false,
    enabled: false,
  );

  /// 真实播放位置（拖动中显示 [previewMs]）。
  final int positionMs;

  /// 拖动预览位置。
  final int previewMs;

  /// 精细拖动基线（拖动开始时的真实位置）。
  final int basePositionMs;
  final int durationMs;
  final double bufferedFraction;

  /// 是否正在拖动（显示预览位置、放大滑块）。
  final bool scrubbing;

  /// 精细拖动（长按 1/4 灵敏度）。
  final bool fine;

  /// 松手定位超 300ms 显示小号「定位中…」。
  final bool locateHint;

  /// 控制器已就绪（可拖动/显示真实进度）。
  final bool enabled;

  @override
  bool operator ==(Object other) =>
      other is ScrubUiModel &&
      other.positionMs == positionMs &&
      other.previewMs == previewMs &&
      other.basePositionMs == basePositionMs &&
      other.durationMs == durationMs &&
      other.bufferedFraction == bufferedFraction &&
      other.scrubbing == scrubbing &&
      other.fine == fine &&
      other.locateHint == locateHint &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(
    positionMs,
    previewMs,
    basePositionMs,
    durationMs,
    bufferedFraction,
    scrubbing,
    fine,
    locateHint,
    enabled,
  );
}

/// F9 拖动控制行（时间文本 + 精细/定位提示 + 进度条 + 时长文本）：
/// 由 [ValueListenableBuilder] 局部刷新，拖动期间不重建整页。
class _ScrubControls extends StatelessWidget {
  const _ScrubControls({
    required this.listenable,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
  });

  final ValueListenable<ScrubUiModel> listenable;
  final VoidCallback onScrubStart;
  final void Function(int ms, bool fine) onScrubUpdate;
  final ValueChanged<int> onScrubEnd;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ScrubUiModel>(
      valueListenable: listenable,
      builder: (BuildContext context, ScrubUiModel m, _) {
        final int shownMs = m.scrubbing ? m.previewMs : m.positionMs;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 松手定位超 300ms 的轻量提示（固定高度，出现/消失不引起布局跳动）。
            SizedBox(
              height: 15,
              child: m.locateHint
                  ? Center(
                      child: Text(
                        l10n(context).video_locating,
                        key: const ValueKey('video.locating'),
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    )
                  : null,
            ),
            Row(
              children: [
                Text(
                  m.fine
                      ? l10n(context).video_time_fine(fmtVideoMs(shownMs))
                      : fmtVideoMs(shownMs),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                Expanded(
                  // V1a：拖动只回调预览值（不发 seekTo），松手才一次性提交最终位置；
                  // 长按 500ms 进入精细拖动（1/4 灵敏度）；底层绘制缓冲区间。
                  child: PrecisionScrubBar(
                    fraction: m.enabled
                        ? scrubFraction(shownMs, m.durationMs)
                        : 0.0,
                    bufferedFraction: m.enabled ? m.bufferedFraction : 0.0,
                    durationMs: m.durationMs,
                    basePositionMs: m.basePositionMs,
                    enabled: m.enabled,
                    onScrubStart: onScrubStart,
                    onScrubUpdate: onScrubUpdate,
                    onScrubEnd: onScrubEnd,
                  ),
                ),
                Text(
                  fmtVideoMs(m.durationMs),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// F5/F6 亮度/音量 HUD（DsGlass 玻璃胶囊：图标 + 进度条 + 数值/边界提示）。
class _VideoHud extends StatelessWidget {
  const _VideoHud({
    required this.brightness,
    required this.value,
    required this.atBoundary,
  });

  /// true=F5 亮度（☀）；false=F6 音量（🔊）。
  final bool brightness;
  final double value;
  final bool atBoundary;

  @override
  Widget build(BuildContext context) {
    final String label = atBoundary
        ? (value >= 1
            ? l10n(context).video_hud_max
            : l10n(context).video_hud_min)
        : '${(value * 100).round()}%';
    return DsGlass(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpace.md,
        vertical: DsSpace.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            brightness
                ? Icons.wb_sunny_rounded
                : (value <= 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded),
            size: 22,
            color: DsColors.text,
          ),
          const SizedBox(height: DsSpace.xs),
          SizedBox(
            width: 84,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(DsRadius.pill),
              child: LinearProgressIndicator(
                value: value.clamp(0.0, 1.0),
                minHeight: 6,
                color: DsColors.primary,
                backgroundColor: DsColors.surfaceAlt,
              ),
            ),
          ),
          const SizedBox(height: DsSpace.xs),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: atBoundary ? DsColors.primary : DsColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
