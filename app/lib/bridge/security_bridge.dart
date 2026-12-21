import 'dart:async';

import 'package:flutter/services.dart';

/// 默认（未伪装）入口 id，对应 AndroidManifest.xml 的 `.DisguiseDefault`。
const String kDefaultDisguiseId = 'default';

/// 默认入口在桌面显示的名称。
const String kDefaultDisguiseLabel = '密盾';

/// `environment()` 报告固定包含的五个键；缺项按 false 处理。
const List<String> kEnvironmentKeys = <String>[
  'root',
  'frida',
  'xposed',
  'emulator',
  'debugger',
];

/// 一个伪装壳预设，与 AndroidManifest.xml 的一个 activity-alias 一一对应。
class DisguiseShell {
  const DisguiseShell({
    required this.id,
    required this.label,
    required this.alias,
  });

  /// 传给 [SecurityBridge.setDisguise] 的稳定 id。
  final String id;

  /// 桌面图标下方显示的中文伪装名。
  final String label;

  /// AndroidManifest.xml 中 activity-alias 的组件类名（相对包名）。
  final String alias;
}

/// 10 个伪装壳（顺序即建议的 UI 展示顺序）；默认入口用 [kDefaultDisguiseId] 单独表示。
const List<DisguiseShell> kDisguiseShells = <DisguiseShell>[
  DisguiseShell(id: 'browser', label: '浏览器', alias: '.DisguiseBrowser'),
  DisguiseShell(id: 'calendar', label: '日历', alias: '.DisguiseCalendar'),
  DisguiseShell(id: 'camera', label: '相机', alias: '.DisguiseCamera'),
  DisguiseShell(id: 'clock', label: '时钟', alias: '.DisguiseClock'),
  DisguiseShell(id: 'files', label: '文件', alias: '.DisguiseFiles'),
  DisguiseShell(id: 'mail', label: '邮件', alias: '.DisguiseMail'),
  DisguiseShell(id: 'music', label: '音乐', alias: '.DisguiseMusic'),
  DisguiseShell(id: 'weather', label: '天气', alias: '.DisguiseWeather'),
  DisguiseShell(id: 'calc', label: '计算器', alias: '.DisguiseCalc'),
  DisguiseShell(id: 'notes', label: '笔记', alias: '.DisguiseNotes'),
];

/// 把 `cbx/security.environment` 的原始返回规范化为固定五键的 bool 映射。
/// 缺失、非 Map、非 bool 值一律按 false，绝不抛异常（单元测试可直接测此纯函数）。
Map<String, bool> normalizeEnvironmentReport(Object? raw) {
  final Map<String, bool> report = <String, bool>{
    for (final String key in kEnvironmentKeys) key: false,
  };
  if (raw is Map) {
    for (final String key in kEnvironmentKeys) {
      report[key] = raw[key] == true;
    }
  }
  return report;
}

/// 安全桥（MethodChannel `cbx/security`，原生侧 SecurityChannel.kt）。
///
/// - FLAG_SECURE：setSecure(bool) / isSecure()
/// - 伪装壳：getDisguise() / setDisguise(id)，可选 id 见 [kDisguiseShells] 与
///   [kDefaultDisguiseId]
/// - 接近感应：attachProximityListener() 后监听 [proximity]，用 startProximity()/
///   stopProximity() 启停原生传感器
/// - 被动环境检测：environment()
/// - 解锁页窗口保护：setSensitiveWindow(enabled)（隐藏悬浮窗 + 过滤遮挡触摸）
/// - vault.meta 完整性：hasMetaIntegrityKey / signMetaTag / verifyMetaTag
///   （Keystore HMAC 仅防篡改/回滚，完全不参与解锁）
/// - 篡改/自毁状态完整性：hasTamperStateKey / signTamperState / verifyTamperState
///   （独立 Keystore 别名 `ciphershield.tamper.state.v1`、稳定密钥不轮换；
///   与 vault.meta 的 meta-tag 别名无关，仅防状态文件被离线伪造/改写，不参与解锁）
///
/// 非 Android / 桌面 / 测试 / 通道缺失 / 平台异常时全部静默降级：bool 返回 false，
/// 可空值返回 null，不向调用方抛异常。不依赖 Riverpod。
class SecurityBridge {
  SecurityBridge._();

  static final SecurityBridge instance = SecurityBridge._();

  static const MethodChannel _channel = MethodChannel('cbx/security');

  final StreamController<bool> _proximityEvents =
      StreamController<bool>.broadcast();
  bool _listenerAttached = false;

  /// 接近传感器事件流（广播）：true = 贴近（near），false = 远离。
  /// 可多个监听者；未调用 [startProximity] 或原生无传感器时不会产生事件。
  Stream<bool> get proximity => _proximityEvents.stream;

  /// 注册原生 -> Dart 的 `proximity` 回调处理器（幂等）。只挂 handler，不启动传感器；
  /// [startProximity] 会自动调用它。测试仍可安全地只订阅 [proximity]。
  Future<void> attachProximityListener() async {
    if (_listenerAttached) return;
    try {
      _channel.setMethodCallHandler(_handleNativeCall);
      _listenerAttached = true;
    } catch (_) {
      // Binding 尚未初始化等：保持未附加，下次调用可重试。
      _listenerAttached = false;
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'proximity' && !_proximityEvents.isClosed) {
      // 原生只会发 bool；非 true 一律视为 far，避免脏数据破坏调用方状态。
      _proximityEvents.add(call.arguments == true);
    }
    return null;
  }

  /// 设置/清除窗口 FLAG_SECURE（防截屏 + 最近任务预览黑屏）。
  /// 成功返回 true；通道缺失或平台异常返回 false。
  Future<bool> setSecure(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>('setSecure', <String, dynamic>{
            'enabled': enabled,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 当前窗口是否带 FLAG_SECURE；通道缺失或异常返回 null。
  Future<bool?> isSecure() async {
    try {
      return await _channel.invokeMethod<bool>('isSecure');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 设置“敏感窗口”保护：API 31+ 请求 `setHideOverlayWindows`，API 26+ 给
  /// decorView 设置 `filterTouchesWhenObscured`。由 app.dart 仅在锁屏/创建/
  /// 恢复等非业务壳阶段开启，进入已解锁主壳后关闭；不改变 FLAG_SECURE。
  /// 返回是否成功下发（API<31 仅触摸过滤也算成功）。通道缺失返回 false。
  Future<bool> setSensitiveWindow(bool enabled) async {
    try {
      return await _channel.invokeMethod<bool>(
            'setSensitiveWindow',
            <String, dynamic>{'enabled': enabled},
          ) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Keystore 是否已有 vault.meta 完整性密钥别名；null=通道缺失/平台异常。
  Future<bool?> hasMetaIntegrityKey() async {
    try {
      return await _channel.invokeMethod<bool>('hasMetaTagKey');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 请求原生轮换 HMAC 密钥并签名 canonical UTF-8；失败返回 null。
  /// 只在解锁/创建/改密等元数据低频路径调用，不得进入媒体/滚动热路径。
  Future<String?> signMetaTag(String canonical) async {
    try {
      final String? tag = await _channel.invokeMethod<String>(
        'signMetaTag',
        <String, String>{'canonical': canonical},
      );
      return (tag == null || tag.isEmpty) ? null : tag;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 校验既有 HMAC 标记：true/false；null=通道缺失/Keystore 异常（不可判定）。
  Future<bool?> verifyMetaTag({
    required String canonical,
    required String tag,
  }) async {
    try {
      return await _channel.invokeMethod<bool>(
        'verifyMetaTag',
        <String, String>{'canonical': canonical, 'tag': tag},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 防篡改状态 Keystore 别名 `ciphershield.tamper.state.v1` 是否存在；
  /// null=通道缺失/平台异常（不误报 false）。不生成密钥。
  Future<bool?> hasTamperStateKey() async {
    try {
      return await _channel.invokeMethod<bool>('hasTamperStateKey');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 对 tamper 状态 canonical 做 HMAC（仅首次签名且别名不存在时创建密钥，之后稳定不轮换）；
  /// 失败/空 tag/通道缺失/平台异常返回 null。
  Future<String?> signTamperState(String canonical) async {
    try {
      final String? tag = await _channel.invokeMethod<String>(
        'signTamperState',
        <String, String>{'canonical': canonical},
      );
      return (tag == null || tag.isEmpty) ? null : tag;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 校验 tamper 状态 tag：true/false；null=通道缺失/Keystore 异常（不可判定）。
  /// 空 tag 直接返回 null（不调用原生）；**不把 false 变 null**。
  Future<bool?> verifyTamperState({
    required String canonical,
    required String tag,
  }) async {
    if (tag.isEmpty) return null;
    try {
      return await _channel.invokeMethod<bool>(
        'verifyTamperState',
        <String, String>{'canonical': canonical, 'tag': tag},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 当前生效的伪装壳 id（原生默认返回 `default`，不会为 null）；通道缺失/异常返回 null。
  Future<String?> getDisguise() async {
    try {
      return await _channel.invokeMethod<String>('getDisguise');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 切换桌面图标/名称到指定伪装壳；成功返回 true。
  /// 未知 id（原生 error）、通道缺失、平台异常均返回 false。
  Future<bool> setDisguise(String id) async {
    try {
      return await _channel.invokeMethod<bool>('setDisguise', <String, dynamic>{
            'id': id,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 启动接近感应监听；成功返回 true。无传感器/通道缺失/平台异常返回 false，不抛。
  /// 会自动确保 [attachProximityListener] 已挂上事件处理器。
  Future<bool> startProximity() async {
    await attachProximityListener();
    try {
      return await _channel.invokeMethod<bool>('startProximity') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 停止接近感应监听并释放原生传感器；成功（含本就没启动）返回 true，异常返回 false。
  Future<bool> stopProximity() async {
    try {
      return await _channel.invokeMethod<bool>('stopProximity') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 只读被动环境检测：{root, frida, xposed, emulator, debugger}。
  /// 通道缺失/异常/字段缺失时返回固定五键、全部 false 的映射，不抛异常。
  Future<Map<String, bool>> environment() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('environment');
      return normalizeEnvironmentReport(raw);
    } on MissingPluginException {
      return normalizeEnvironmentReport(null);
    } on PlatformException {
      return normalizeEnvironmentReport(null);
    }
  }
}
