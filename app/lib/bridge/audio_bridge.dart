import 'package:flutter/services.dart';

/// F11 响度增强桥（原生 `AudioChannel.kt`，通道 `cbx/audio`）。
/// [setLoudnessBoost] 返回实际生效的 dB（0 表示未生效/关闭）；失败静默降级，不影响播放。
class AudioBridge {
  AudioBridge._();

  static final AudioBridge instance = AudioBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/audio');

  /// loudnessBoostDb：0 关闭；1..15 dB 经 LoudnessEnhancer 应用。
  Future<double> setLoudnessBoost(double db) async {
    if (db <= 0.01) {
      await releaseLoudness();
      return 0;
    }
    try {
      final dynamic r = await _channel.invokeMethod<dynamic>(
        'setLoudnessBoost',
        <String, dynamic>{'db': db.clamp(0.0, 15.0)},
      );
      if (r is Map) {
        final dynamic a = r['applied'];
        if (a is num) return a.toDouble();
      }
      return 0;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }

  Future<void> releaseLoudness() async {
    try {
      await _channel.invokeMethod<void>('releaseLoudness');
    } on MissingPluginException {
      // 忽略
    } on PlatformException {
      // 忽略
    }
  }
}
