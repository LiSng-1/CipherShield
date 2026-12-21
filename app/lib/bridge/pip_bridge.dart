import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 系统媒体控制动作的语义类型（小窗 RemoteAction、通知栏、耳机/蓝牙/锁屏媒体键共用）。
/// 字符串协议与原生 `PipChannel.kt` / `MediaChannel.kt` 的 action 一一对应。
enum PlaybackCommand {
  play,
  pause,
  toggle,
  prev,
  next,
  rewind,
  forward,
  seek,
  unknown,
}

/// 把原生 action 字符串归一化为 [PlaybackCommand]；未知/空值返回 [PlaybackCommand.unknown]。
PlaybackCommand playbackCommandOf(String action) {
  switch (action.trim().toLowerCase()) {
    case 'play':
      return PlaybackCommand.play;
    case 'pause':
      return PlaybackCommand.pause;
    case 'toggle':
      return PlaybackCommand.toggle;
    case 'prev':
      return PlaybackCommand.prev;
    case 'next':
      return PlaybackCommand.next;
    case 'rewind':
      return PlaybackCommand.rewind;
    case 'forward':
      return PlaybackCommand.forward;
    case 'seek':
      return PlaybackCommand.seek;
    default:
      return PlaybackCommand.unknown;
  }
}

/// 执行 [command] 后应达到的播放态：play→true、pause→false、toggle 取反；
/// 其余动作不直接改变播放态（返回 null），调用方应忽略返回值。
bool? playbackTargetOf(PlaybackCommand command, {required bool isPlaying}) {
  switch (command) {
    case PlaybackCommand.play:
      return true;
    case PlaybackCommand.pause:
      return false;
    case PlaybackCommand.toggle:
      return !isPlaying;
    case PlaybackCommand.prev:
    case PlaybackCommand.next:
    case PlaybackCommand.rewind:
    case PlaybackCommand.forward:
    case PlaybackCommand.seek:
    case PlaybackCommand.unknown:
      return null;
  }
}

/// PiP RemoteAction 的图标键（原生按白名单映射到系统 drawable，不接受任意资源名）。
enum PipActionIcon { prev, rewind, play, pause, forward, next }

/// 小窗按钮的纯数据描述：动作、可访问性文案与图标键都由这里按真实播放状态生成。
@immutable
class PipActionSpec {
  const PipActionSpec({
    required this.action,
    required this.label,
    required this.icon,
  });

  final PlaybackCommand action;
  final String label;
  final PipActionIcon icon;

  /// 传给原生 `setActions` 的序列化形式（action/icon 使用枚举名）。
  Map<String, Object?> toMap() => <String, Object?>{
    'action': action.name,
    'label': label,
    'icon': icon.name,
  };
}

/// 生成 PiP 按钮列表（Dart 侧唯一的状态→图标映射，原生只负责渲染与派发）。
///
/// - 中间播放/暂停键图标随真实播放态切换：播放中 = 暂停图标 + `pause` 动作；
///   暂停中 = 播放图标 + `play` 动作；文案与 contentDescription 同步切换。
/// - 快退/快进文案使用 `stepMs` 换算出的秒数（不足 1 秒按 1 秒，与原生一致）。
/// - 有上一集/下一集时额外给出 `prev`/`next`（最多 5 个，顺序：上一集/快退/播放暂停/快进/下一集）。
///   原生会按 `Activity.getMaxNumPictureInPictureActions()` 判断设备是否放得下全部按钮；
///   放不下时只保留核心三键（快退/播放暂停/快进），避免被系统截断丢掉必需按钮。
List<PipActionSpec> buildPipActionSpecs({
  required bool playing,
  required int stepMs,
  bool hasPrev = false,
  bool hasNext = false,
}) {
  final int seconds = (stepMs ~/ 1000).clamp(1, 300).toInt();
  final PipActionSpec rewind = PipActionSpec(
    action: PlaybackCommand.rewind,
    label: '快退 $seconds 秒',
    icon: PipActionIcon.rewind,
  );
  final PipActionSpec forward = PipActionSpec(
    action: PlaybackCommand.forward,
    label: '快进 $seconds 秒',
    icon: PipActionIcon.forward,
  );
  final PipActionSpec toggle = playing
      ? const PipActionSpec(
          action: PlaybackCommand.pause,
          label: '暂停',
          icon: PipActionIcon.pause,
        )
      : const PipActionSpec(
          action: PlaybackCommand.play,
          label: '播放',
          icon: PipActionIcon.play,
        );
  return <PipActionSpec>[
    if (hasPrev)
      const PipActionSpec(
        action: PlaybackCommand.prev,
        label: '上一集',
        icon: PipActionIcon.prev,
      ),
    rewind,
    toggle,
    forward,
    if (hasNext)
      const PipActionSpec(
        action: PlaybackCommand.next,
        label: '下一集',
        icon: PipActionIcon.next,
      ),
  ];
}

/// F10/F13 画中画桥（原生 `PipChannel.kt`，通道 `cbx/pip`）。
/// 非 Android / 测试环境全部静默降级（返回 false / ignore）。
class PipBridge {
  PipBridge._() {
    _channel.setMethodCallHandler(_handle);
  }

  static final PipBridge instance = PipBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/pip');

  /// 当前是否处于 PIP 小窗（原生 `pipChanged` 回调驱动）。
  final ValueNotifier<bool> inPip = ValueNotifier<bool>(false);

  final StreamController<String> _actions =
      StreamController<String>.broadcast();

  /// 小窗自定义操作按钮（RemoteAction）：`play` / `pause` / `rewind` / `forward`
  /// （设备允许 5 个 RemoteAction 时另有 `prev` / `next`）。
  Stream<String> get actions => _actions.stream;

  Future<void> _handle(MethodCall call) async {
    if (call.method == 'pipChanged') {
      final dynamic args = call.arguments;
      if (args is Map) inPip.value = args['inPip'] == true;
    } else if (call.method == 'pipAction') {
      final dynamic args = call.arguments;
      if (args is Map) {
        final PlaybackCommand cmd = playbackCommandOf(
          (args['action'] ?? '').toString(),
        );
        // 小窗动作不带 seek 位置，这里只转发能独立完成的动作；未知动作直接丢弃。
        if (cmd != PlaybackCommand.unknown && cmd != PlaybackCommand.seek) {
          _actions.add(cmd.name);
        }
      }
    }
  }

  Future<bool> isSupported() async {
    try {
      final bool? v = await _channel.invokeMethod<bool>('isSupported');
      return v ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> isInPip() async {
    try {
      final bool? v = await _channel.invokeMethod<bool>('isInPip');
      return v ?? inPip.value;
    } on MissingPluginException {
      return inPip.value;
    } on PlatformException {
      return inPip.value;
    }
  }

  /// autoPipEnabled：按 Home 离开时是否自动进入小窗（仅 playing 时由视频页置 true）。
  Future<void> setAutoPip({
    required bool enabled,
    required int width,
    required int height,
  }) async {
    try {
      await _channel.invokeMethod<void>('setAutoPip', <String, dynamic>{
        'enabled': enabled,
        'width': width,
        'height': height,
      });
    } on MissingPluginException {
      // 非 Android 环境忽略
    } on PlatformException {
      // 忽略
    }
  }

  /// 主动进入小窗（控制条小窗按钮）。
  Future<bool> enterPip({required int width, required int height}) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(
        'enterPip',
        <String, dynamic>{'width': width, 'height': height},
      );
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 同步小窗 RemoteAction：[enabled]=false 时移除按钮；否则按真实播放态 [playing]
  /// 生成「快退 / 播放·暂停 / 快进」核心三键（有相邻集且设备上限允许时再带上一集/下一集）。
  /// [stepMs] 沿用 seekStepSeconds 行为；图标随 [playing] 切换（播放中=暂停，暂停=播放）。
  Future<void> setActions({
    required bool enabled,
    required int stepMs,
    required bool playing,
    bool hasPrev = false,
    bool hasNext = false,
  }) async {
    final List<Map<String, Object?>> actions = enabled
        ? buildPipActionSpecs(
            playing: playing,
            stepMs: stepMs,
            hasPrev: hasPrev,
            hasNext: hasNext,
          ).map((PipActionSpec s) => s.toMap()).toList(growable: false)
        : const <Map<String, Object?>>[];
    try {
      await _channel.invokeMethod<void>('setActions', <String, dynamic>{
        'enabled': enabled,
        'stepMs': stepMs,
        'playing': playing,
        'actions': actions,
      });
    } on MissingPluginException {
      // 非 Android 环境忽略
    } on PlatformException {
      // 忽略
    }
  }
}
