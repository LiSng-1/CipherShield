import 'package:flutter/services.dart';

/// 权限中心状态快照（纯数据，便于从原生 Map 归一化与单测）。
class PermissionStatusSnapshot {
  const PermissionStatusSnapshot({
    this.sdkInt = 0,
    this.notificationsRuntime = false,
    this.notificationsGranted = false,
    this.legacyStorageApplicable = false,
    this.legacyStorageGranted = true,
    this.mediaVolumeControlGranted = false,
  });

  final int sdkInt;

  /// Android 13+：通知权限可运行时主动申请。低版本只能去系统通知设置。
  final bool notificationsRuntime;
  final bool notificationsGranted;

  /// Android 10 及以下：旧版存储写权限仍适用；Android 11+ 无需也不应申请。
  final bool legacyStorageApplicable;
  final bool legacyStorageGranted;

  /// MODIFY_AUDIO_SETTINGS（普通权限，安装时授予）：视频手势调媒体音量。
  final bool mediaVolumeControlGranted;

  factory PermissionStatusSnapshot.fromMap(Object? raw) {
    if (raw is! Map) return const PermissionStatusSnapshot();
    int intOf(Object? v) => v is num ? v.toInt() : 0;
    bool boolOf(Object? v, {bool fallback = false}) => v is bool ? v : fallback;
    final int sdk = intOf(raw['sdkInt']);
    return PermissionStatusSnapshot(
      sdkInt: sdk,
      notificationsRuntime: boolOf(raw['notificationsRuntime']),
      notificationsGranted: boolOf(raw['notificationsGranted']),
      legacyStorageApplicable: boolOf(raw['legacyStorageApplicable']),
      legacyStorageGranted: boolOf(raw['legacyStorageGranted'], fallback: true),
      mediaVolumeControlGranted: boolOf(raw['mediaVolumeControlGranted']),
    );
  }
}

/// 主动权限中心桥（`cbx/permissions`，原生 PermissionChannel.kt）。
/// 只提供状态查询与“用户点击后才请求”的方法；不读文件、不做业务判断。
/// 非 Android/测试通道缺失时静默返回不可用状态与 false，不向 UI 抛异常。
class PermissionBridge {
  PermissionBridge._();
  static final PermissionBridge instance = PermissionBridge._();
  static const MethodChannel _channel = MethodChannel('cbx/permissions');

  Future<PermissionStatusSnapshot> status() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('status');
      return PermissionStatusSnapshot.fromMap(raw);
    } on MissingPluginException {
      return const PermissionStatusSnapshot();
    } on PlatformException {
      return const PermissionStatusSnapshot();
    }
  }

  /// Android 13+ 弹系统通知权限请求；返回是否已允许。
  Future<bool> requestNotifications() async {
    try {
      return await _channel.invokeMethod<bool>('requestNotifications') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Android 10 及以下请求旧版存储读/写权限；高版本直接返回 true（无需）。
  Future<bool> requestLegacyStorage() async {
    try {
      return await _channel.invokeMethod<bool>('requestLegacyStorage') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 打开本应用的系统通知设置页（用于权限被永久拒绝/低版本）。
  Future<bool> openNotificationSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openNotificationSettings') ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 打开本应用的系统“应用信息”页（所有权限的总入口）。
  Future<bool> openAppDetails() async {
    try {
      return await _channel.invokeMethod<bool>('openAppDetails') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 打开系统/小米「应用权限管理」页（MIUI 其他权限入口；非小米回退应用信息页）。
  Future<bool> openAppPermissionSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openAppPermissionSettings') ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
