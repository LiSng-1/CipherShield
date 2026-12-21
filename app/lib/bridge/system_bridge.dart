import 'dart:async';

import 'package:flutter/services.dart';

/// 一条系统分享文件（Android `Intent.EXTRA_STREAM` 的 `content://` Uri 及其元数据）。
class SharedItem {
  const SharedItem({
    required this.uri,
    required this.name,
    required this.mime,
    required this.size,
  });

  /// 从原生 Map 安全解析：非 Map / 缺失 / 类型错误一律用空串或 0 兜底，不抛异常。
  factory SharedItem.fromMap(Object? raw) {
    if (raw is! Map) {
      return const SharedItem(uri: '', name: '', mime: '', size: 0);
    }
    return SharedItem(
      uri: _stringOrEmpty(raw['uri']),
      name: _stringOrEmpty(raw['name']),
      mime: _stringOrEmpty(raw['mime']),
      size: _nonNegativeInt(raw['size']),
    );
  }

  /// 原生侧给的内容 Uri（`content://...`）。
  final String uri;

  /// 展示名（`OpenableColumns.DISPLAY_NAME`；查询失败时是 Uri 末段兜底）。
  final String name;

  /// MIME 类型（`contentResolver.getType`；未知时空串）。
  final String mime;

  /// 字节数（`OpenableColumns.SIZE`；未知/异常时 0，不代表一定是空文件）。
  final int size;
}

/// 一次 [SystemBridge.takePending] 拉到的待处理系统事件。
class SystemPending {
  const SystemPending({
    this.lockRequested = false,
    this.sharedUris = const <SharedItem>[],
  });

  /// 空事件：非 Android / 通道缺失 / 平台异常时的默认返回值。
  static const SystemPending empty = SystemPending();

  /// 快捷设置磁贴请求「立即锁定」。
  final bool lockRequested;

  /// 系统分享进来的文件列表（ACTION_SEND 最多 1 条，ACTION_SEND_MULTIPLE 可多条）。
  final List<SharedItem> sharedUris;

  /// 没有任何待处理事件。
  bool get isEmpty => !lockRequested && sharedUris.isEmpty;

  /// 等价于 [normalizeSystemPending]。
  factory SystemPending.fromMap(Object? raw) => normalizeSystemPending(raw);
}

/// 把 `cbx/system.takePending` 的原始返回值规范化为 [SystemPending]。
///
/// 非 Map / 缺少 lockRequested / 非 true 的 lockRequested 按 false；sharedUris 非 List 按空列表；
/// sharedUris 中的非 Map 项、Uri 为空的项直接跳过；单项字段类型错误由 [SharedItem.fromMap]
/// 兜底成空串或 0。整个函数绝不抛异常，纯逻辑便于单测。
SystemPending normalizeSystemPending(Object? raw) {
  if (raw is! Map) return SystemPending.empty;
  final Object? rawItems = raw['sharedUris'];
  final List<SharedItem> items = <SharedItem>[];
  if (rawItems is List) {
    for (final Object? entry in rawItems) {
      if (entry is! Map) continue;
      final SharedItem item = SharedItem.fromMap(entry);
      if (item.uri.isEmpty) continue;
      items.add(item);
    }
  }
  return SystemPending(
    lockRequested: raw['lockRequested'] == true,
    sharedUris: List<SharedItem>.unmodifiable(items),
  );
}

/// 系统集成桥（MethodChannel `cbx/system`，原生侧 SystemChannel.kt / LockTileService.kt）。
///
/// - 快捷设置磁贴「立即锁定」：Intent extra `cbx_lock_requested` → [SystemPending.lockRequested]
/// - 系统分享接收：ACTION_SEND / ACTION_SEND_MULTIPLE 的 EXTRA_STREAM → [SystemPending.sharedUris]
///
/// [takePending] 取走即消费（原生侧随后清空），调用方负责处理；同一结果不要重复处理。
/// 非 Android / 通道缺失 / 平台异常一律返回 [SystemPending.empty]，不向调用方抛异常。
/// 不依赖 Riverpod。
class SystemBridge {
  SystemBridge._();

  static final SystemBridge instance = SystemBridge._();

  static const MethodChannel _channel = MethodChannel('cbx/system');

  final StreamController<void> _pendingSignals =
      StreamController<void>.broadcast();
  bool _pendingHandlerAttached = false;

  /// 原生 [SystemChannel.handleIntent] 入队新事件后发出的“有待处理事件”信号
  /// （不携带数据、不消费事件；收到后仍需主动调用 [takePending]）。
  ///
  /// 可选：App 已在前台时，磁贴点击/分享只会触发 Activity.onNewIntent（不一定有新的 resumed
  /// 生命周期事件）。主代理除启动/resumed 轮询外，订阅此流即可立即拉取；不订阅时无副作用。
  Stream<void> get pendingEvents {
    _attachPendingHandler();
    return _pendingSignals.stream;
  }

  void _attachPendingHandler() {
    if (_pendingHandlerAttached) return;
    try {
      _channel.setMethodCallHandler(_handleNativeCall);
      _pendingHandlerAttached = true;
    } catch (_) {
      // Flutter binding 尚未初始化：保持未附加，下次访问 pendingEvents 时重试。
      _pendingHandlerAttached = false;
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'pendingChanged' && !_pendingSignals.isClosed) {
      _pendingSignals.add(null);
    }
    return null;
  }

  /// 拉取并消费原生待处理事件（磁贴锁屏请求 + 分享 URI）。
  /// 通道缺失（非 Android）/ 平台异常 / 返回值畸形一律返回 [SystemPending.empty]，不抛。
  Future<SystemPending> takePending() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('takePending');
      return normalizeSystemPending(raw);
    } on MissingPluginException {
      return SystemPending.empty;
    } on PlatformException {
      return SystemPending.empty;
    } catch (_) {
      // binding 未初始化等其它平台侧异常：同样静默降级为空事件。
      return SystemPending.empty;
    }
  }
}

String _stringOrEmpty(Object? value) => value is String ? value : '';

int _nonNegativeInt(Object? value) {
  if (value is int) return value < 0 ? 0 : value;
  if (value is num && value.isFinite && value >= 0) return value.toInt();
  return 0;
}
