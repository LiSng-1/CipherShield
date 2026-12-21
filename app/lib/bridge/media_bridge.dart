import 'dart:async';

import 'package:flutter/services.dart';

/// 通知栏媒体控制（原生 `MediaChannel.kt`，通道 `cbx/media`）。
/// 原生媒体会话/通知栏按钮回调经 [actions] 流回 Dart 执行。
class MediaAction {
  const MediaAction(this.action, {this.positionMs});

  /// play | pause | toggle | next | prev | seek | rewind | forward
  final String action;
  final int? positionMs;
}

class MediaBridge {
  MediaBridge._() {
    _channel.setMethodCallHandler(_handle);
  }

  static final MediaBridge instance = MediaBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/media');
  final StreamController<MediaAction> _actions =
      StreamController<MediaAction>.broadcast();

  /// 媒体控制动作流（通知栏 / 耳机 / 蓝牙 / 系统媒体控件）。
  Stream<MediaAction> get actions => _actions.stream;

  Future<void> _handle(MethodCall call) async {
    if (call.method != 'mediaAction') return;
    final dynamic args = call.arguments;
    if (args is! Map) return;
    final String action = (args['action'] ?? '').toString();
    final dynamic pos = args['positionMs'];
    _actions.add(
      MediaAction(action, positionMs: pos is num ? pos.toInt() : null),
    );
  }

  /// 同步当前播放状态到通知栏/媒体会话（标题使用通用文案，不泄露文件名）。
  Future<void> update({
    required String title,
    required bool playing,
    required int positionMs,
    required int durationMs,
    required bool hasNext,
    required bool hasPrev,
  }) async {
    try {
      await _channel.invokeMethod<bool>('update', <String, dynamic>{
        'title': title,
        'playing': playing,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'hasNext': hasNext,
        'hasPrev': hasPrev,
      });
    } on MissingPluginException {
      // 非 Android / 测试环境忽略
    } on PlatformException {
      // 忽略
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }
}
