import 'package:flutter/services.dart';

/// F5/F6 亮度/音量桥（MethodChannel 'cbx/display'，原生侧 DisplayChannel.kt）。
/// 亮度为窗口级 screenBrightness（0..1），音量为 STREAM_MUSIC 折算（0..1）。
/// 非 Android / 测试环境优雅降级：MissingPluginException/PlatformException → 返回 null，不抛。
class DisplayBridge {
  static const MethodChannel _ch = MethodChannel('cbx/display');
  static final DisplayBridge instance = DisplayBridge._();
  DisplayBridge._();

  /// 设置窗口亮度（0..1），返回生效值；不支持的环境返回 null。
  Future<double?> setBrightness(double value) async {
    try {
      final num? v = await _ch.invokeMethod<num>(
        'setBrightness',
        <String, dynamic>{'value': value},
      );
      return v?.toDouble();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 当前亮度（0..1）；不支持的环境返回 null。
  Future<double?> getBrightness() async {
    try {
      final num? v = await _ch.invokeMethod<num>('getBrightness');
      return v?.toDouble();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 设置媒体音量（0..1），返回生效值；不支持的环境返回 null。
  Future<double?> setVolume(double value) async {
    try {
      final num? v = await _ch.invokeMethod<num>('setVolume', <String, dynamic>{
        'value': value,
      });
      return v?.toDouble();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 当前媒体音量与级数（value 0..1 / max 级数）；不支持的环境返回 null。
  Future<({double value, double max})?> getVolume() async {
    try {
      final dynamic m = await _ch.invokeMethod<dynamic>('getVolume');
      if (m is Map) {
        return (
          value: (m['value'] as num?)?.toDouble() ?? 0.0,
          max: (m['max'] as num?)?.toDouble() ?? 1.0,
        );
      }
      return null;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
