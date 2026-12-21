import 'package:flutter/services.dart';

/// 生物识别会话内二次确认桥（原生 `BiometricChannel.kt`，通道 `cbx/biometric`）。
/// 仅用于导出 / 永久删除 / 清空回收站前的一次系统 BiometricPrompt；
/// 设备不支持或测试环境无插件时返回 true（不阻断正常操作，密码仍是唯一解密根）。
class BiometricBridge {
  BiometricBridge._();

  static final BiometricBridge instance = BiometricBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/biometric');

  Future<bool> canAuthenticate() async {
    try {
      final bool? v = await _channel.invokeMethod<bool>('canAuthenticate');
      return v ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 返回 true 表示允许继续（通过 / 设备不支持 / 通道异常）；false 表示用户取消或验证失败。
  Future<bool> confirm(String reason) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(
        'authenticate',
        <String, dynamic>{'reason': reason},
      );
      return ok ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// 高敏感操作入口：先询问能力，可验证时弹系统生物识别；通过才执行 [action]。
  /// 返回操作是否执行（用户取消时为 false）。
  Future<bool> confirmSensitive(String reason) async {
    if (!await canAuthenticate()) return true;
    if (!await confirm(reason)) return false;
    return true;
  }
}
