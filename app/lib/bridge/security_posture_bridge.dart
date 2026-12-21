import 'package:flutter/services.dart';

/// 设备安全姿态快照（cbx/security_posture 的只读数据；评分模型使用）。
class DevicePosture {
  const DevicePosture({
    this.sdkInt = 0,
    this.manufacturer = '',
    this.model = '',
    this.securityPatch = '',
    this.deviceSecure = false,
    this.storageEncrypted = false,
    this.encryptionStatus = -1,
    this.adbEnabled = false,
    this.developerOptionsEnabled = false,
    this.rootSuspected = false,
    this.available = false,
  });

  final int sdkInt;
  final String manufacturer;
  final String model;
  final String securityPatch;

  /// 是否设置了安全锁屏（PIN/图案/密码/生物识别）。
  final bool deviceSecure;
  final bool storageEncrypted;
  final int encryptionStatus;
  final bool adbEnabled;
  final bool developerOptionsEnabled;
  final bool rootSuspected;

  /// 原生通道是否可用（桌面/测试通道缺失时为 false，评分会明确标为不可读而不是当作安全）。
  final bool available;

  static const DevicePosture empty = DevicePosture();

  factory DevicePosture.fromMap(Object? raw) {
    if (raw is! Map) return DevicePosture.empty;
    int intOf(Object? v) => v is num ? v.toInt() : 0;
    bool boolOf(Object? v) => v is bool ? v : false;
    String strOf(Object? v) => v is String ? v : '';
    return DevicePosture(
      sdkInt: intOf(raw['sdkInt']),
      manufacturer: strOf(raw['manufacturer']),
      model: strOf(raw['model']),
      securityPatch: strOf(raw['securityPatch']),
      deviceSecure: boolOf(raw['deviceSecure']),
      storageEncrypted: boolOf(raw['storageEncrypted']),
      encryptionStatus: raw['encryptionStatus'] is num
          ? (raw['encryptionStatus'] as num).toInt()
          : -1,
      adbEnabled: boolOf(raw['adbEnabled']),
      developerOptionsEnabled: boolOf(raw['developerOptionsEnabled']),
      rootSuspected: boolOf(raw['rootSuspected']),
      available: true,
    );
  }
}

/// 只读设备安全姿态桥（非 Android/测试通道缺失时返回 unavailable，不抛异常）。
class SecurityPostureBridge {
  SecurityPostureBridge._();
  static final SecurityPostureBridge instance = SecurityPostureBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/security_posture');

  Future<DevicePosture> device() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('device');
      return DevicePosture.fromMap(raw);
    } on MissingPluginException {
      return DevicePosture.empty;
    } on PlatformException {
      return DevicePosture.empty;
    }
  }
}
