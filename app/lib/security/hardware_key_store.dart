/// 主密钥硬件绑定（vault v2）的硬件秘密宿主抽象。
///
/// - Android：`AndroidHardwareKeyStore` → MethodChannel `cbx/vault-hw`
///   （原生 `VaultKeyProtectionChannel.kt`，Keystore AES-256-GCM 包裹 32B 随机 H）。
/// - 桌面/既有测试：默认 [UnsupportedHardwareKeyStore]（`isSupported=false`），
///   `VaultController` 因此继续走原 v1 路径，既有测试语义不变。
/// - host 新测试：注入 `FakeHardwareKeyStore`（`app/test/support/`）。
///
/// 本文件只负责通道/异常映射；H 明文只在内存中短暂存在，调用方负责 `wipe()`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 硬件密钥失败类别（与 Kotlin `result.error(code)` 一一映射，另含通道缺失）。
enum HardwareKeyErrorKind {
  /// 本机硬件密钥不存在（换机/卸载重装/清应用数据/别名被删）。
  missing,

  /// 本机硬件密钥与保险箱不匹配（GCM 失败/别名被重建）。
  invalid,

  /// Keystore/StrongBox/TEE 暂时不可用，或未知平台错误。
  unavailable,

  /// 非 Android/通道缺失（生产 Android 不应出现；不静默回退 v1）。
  channelUnavailable,

  /// 元数据/调用参数损坏（vaultId/hex 形状/响应形状）。
  invalidArgument,
}

class HardwareKeyException implements Exception {
  HardwareKeyException(this.kind, [this.detail]);

  final HardwareKeyErrorKind kind;
  final String? detail;

  @override
  String toString() =>
      'HardwareKeyException(${kind.name}${detail == null ? '' : ': $detail'})';
}

/// 硬件秘密 `H`（32B）+ 对应的 `hardware_slot` JSON（非秘密）。
class HardwareSecret {
  HardwareSecret({
    required this.h,
    required this.slotJson,
    this.backing = 'unknown',
  });

  /// 32B 明文 H：不落盘、不写日志；用完必须 [wipe]。
  final Uint8List h;

  /// `{"v":1,"nonce":"<24 hex>","ct":"<96 hex>"}`。
  final String slotJson;

  /// 仅展示/日志：`strongbox` / `tee_or_software` / `existing` / fake 自定义。
  final String backing;

  /// best-effort 清零（Dart 堆副本/GC 前残留不可控，见设计 §11）。
  void wipe() => h.fillRange(0, h.length, 0);
}

/// 主密钥硬件绑定的硬件秘密宿主。默认实现仅桌面/测试使用。
abstract interface class HardwareKeyStore {
  /// 当前平台是否启用硬件绑定。Android 生产恒为 true（即使运行时失败也不静默退回 v1）。
  bool get isSupported;

  /// 查询本机 Keystore 别名是否存在；不生成密钥。
  Future<bool> hasKey();

  /// 生成/复用别名并新建 H + 硬件槽（新库、迁移、恢复重置）。
  Future<HardwareSecret> createSecret(String vaultId);

  /// 用现有别名解包 H；**绝不创建/轮换/删除别名**。
  Future<Uint8List> unwrap(
    String vaultId, {
    required String nonceHex,
    required String ctHex,
  });

  /// 显式轮换（删旧别名重建）；仅恢复兜底/测试使用，首版不暴露 UI。
  Future<HardwareSecret> recreateSecret(String vaultId);
}

const String _hexDigits = '0123456789abcdef';

String _toHex(List<int> bytes) {
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    sb.write(_hexDigits[(b >> 4) & 0x0f]);
    sb.write(_hexDigits[b & 0x0f]);
  }
  return sb.toString();
}

int _hexValue(int codeUnit) {
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return codeUnit - 0x30; // 0-9
  if (codeUnit >= 0x61 && codeUnit <= 0x66) return codeUnit - 0x61 + 10; // a-f
  if (codeUnit >= 0x41 && codeUnit <= 0x46) return codeUnit - 0x41 + 10; // A-F
  return -1;
}

/// 严格解析定长 hex；形状不符返回 null（由调用方映射 invalidArgument）。
Uint8List? _fromHex(String hex, int expectedBytes) {
  if (hex.length != expectedBytes * 2) return null;
  final Uint8List out = Uint8List(expectedBytes);
  for (int i = 0; i < expectedBytes; i++) {
    final int hi = _hexValue(hex.codeUnitAt(i * 2));
    final int lo = _hexValue(hex.codeUnitAt(i * 2 + 1));
    if (hi < 0 || lo < 0) return null;
    out[i] = (hi << 4) | lo;
  }
  return out;
}

Uint8List? _asBytes(Object? raw) {
  if (raw is Uint8List) return Uint8List.fromList(raw);
  if (raw is List) {
    final Uint8List out = Uint8List(raw.length);
    for (int i = 0; i < raw.length; i++) {
      final Object? v = raw[i];
      if (v is! int || v < 0 || v > 255) return null;
      out[i] = v;
    }
    return out;
  }
  return null;
}

/// Android 实现：MethodChannel `cbx/vault-hw`（原生 `VaultKeyProtectionChannel.kt`）。
class AndroidHardwareKeyStore implements HardwareKeyStore {
  AndroidHardwareKeyStore({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('cbx/vault-hw');

  static const String channelName = 'cbx/vault-hw';

  final MethodChannel _channel;

  /// 生产 Android 恒 true：运行时失败必须报错，不能静默退回 v1（D2 fail-closed）。
  @override
  bool get isSupported => Platform.isAndroid;

  @override
  Future<bool> hasKey() async {
    try {
      final bool? present = await _channel.invokeMethod<bool>('hasHardwareKey');
      if (present == null) {
        throw HardwareKeyException(
          HardwareKeyErrorKind.unavailable,
          'hasHardwareKey returned null',
        );
      }
      return present;
    } on MissingPluginException {
      throw HardwareKeyException(
        HardwareKeyErrorKind.channelUnavailable,
        'cbx/vault-hw missing',
      );
    } on PlatformException catch (e) {
      throw _mapPlatformException(e);
    }
  }

  @override
  Future<HardwareSecret> createSecret(String vaultId) =>
      _createSecret(vaultId, 'createHardwareSecret');

  @override
  Future<HardwareSecret> recreateSecret(String vaultId) =>
      _createSecret(vaultId, 'recreateHardwareSecret');

  Future<HardwareSecret> _createSecret(String vaultId, String method) async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        method,
        <String, Object?>{'vaultId': vaultId},
      );
      return _parseSecret(raw);
    } on MissingPluginException {
      throw HardwareKeyException(
        HardwareKeyErrorKind.channelUnavailable,
        'cbx/vault-hw missing',
      );
    } on PlatformException catch (e) {
      throw _mapPlatformException(e);
    }
  }

  @override
  Future<Uint8List> unwrap(
    String vaultId, {
    required String nonceHex,
    required String ctHex,
  }) async {
    final Uint8List? nonce = _fromHex(nonceHex, 12);
    final Uint8List? ct = _fromHex(ctHex, 48);
    if (nonce == null || ct == null) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.invalidArgument,
        'malformed hardware_slot hex',
      );
    }
    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'unwrapHardwareSecret',
        <String, Object?>{'vaultId': vaultId, 'nonce': nonce, 'ct': ct},
      );
      final Object? rawH = raw is Map ? raw['h'] : null;
      final Uint8List? h = _asBytes(rawH);
      if (h == null || h.length != 32) {
        throw HardwareKeyException(
          HardwareKeyErrorKind.invalid,
          'malformed hardware secret response',
        );
      }
      return h;
    } on MissingPluginException {
      throw HardwareKeyException(
        HardwareKeyErrorKind.channelUnavailable,
        'cbx/vault-hw missing',
      );
    } on PlatformException catch (e) {
      throw _mapPlatformException(e);
    }
  }

  HardwareSecret _parseSecret(Object? raw) {
    if (raw is! Map) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.invalidArgument,
        'malformed hardware secret response',
      );
    }
    final Uint8List? h = _asBytes(raw['h']);
    final Uint8List? nonce = _asBytes(raw['nonce']);
    final Uint8List? ct = _asBytes(raw['ct']);
    final Object? backing = raw['backing'];
    if (h == null ||
        h.length != 32 ||
        nonce == null ||
        nonce.length != 12 ||
        ct == null ||
        ct.length != 48) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.invalidArgument,
        'malformed hardware secret response',
      );
    }
    return HardwareSecret(
      h: h,
      slotJson: jsonEncode(<String, Object?>{
        'v': 1,
        'nonce': _toHex(nonce),
        'ct': _toHex(ct),
      }),
      backing: backing is String && backing.isNotEmpty ? backing : 'unknown',
    );
  }

  static HardwareKeyException _mapPlatformException(PlatformException e) {
    final HardwareKeyErrorKind kind = switch (e.code) {
      'hardware_key_missing' => HardwareKeyErrorKind.missing,
      'hardware_binding_invalid' => HardwareKeyErrorKind.invalid,
      'hardware_unavailable' => HardwareKeyErrorKind.unavailable,
      'invalid_argument' => HardwareKeyErrorKind.invalidArgument,
      _ => HardwareKeyErrorKind.unavailable,
    };
    return HardwareKeyException(kind, e.code);
  }
}

/// 桌面/测试宿主默认实现：不支持硬件绑定 → `VaultController` 走原 v1 路径。
class UnsupportedHardwareKeyStore implements HardwareKeyStore {
  const UnsupportedHardwareKeyStore();

  @override
  bool get isSupported => false;

  HardwareKeyException _unsupported() => HardwareKeyException(
    HardwareKeyErrorKind.channelUnavailable,
    'hardware keystore unsupported on this platform',
  );

  @override
  Future<bool> hasKey() async => throw _unsupported();

  @override
  Future<HardwareSecret> createSecret(String vaultId) async =>
      throw _unsupported();

  @override
  Future<Uint8List> unwrap(
    String vaultId, {
    required String nonceHex,
    required String ctHex,
  }) async => throw _unsupported();

  @override
  Future<HardwareSecret> recreateSecret(String vaultId) async =>
      throw _unsupported();
}

/// 生产 Android → Android 实现；桌面/测试 → Unsupported（既有测试不改即走 v1）。
final Provider<HardwareKeyStore> hardwareKeyStoreProvider =
    Provider<HardwareKeyStore>((ref) {
      return Platform.isAndroid
          ? AndroidHardwareKeyStore()
          : const UnsupportedHardwareKeyStore();
    });
