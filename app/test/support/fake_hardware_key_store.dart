import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cipher_shield/security/hardware_key_store.dart';

/// host 测试用 [HardwareKeyStore] 替身（真实 DLL + fake，不上 Android Keystore）。
///
/// 仅模拟“流程语义”：内存里的 `vaultId -> H`、`(vaultId, nonce, ct) -> H` 绑定、
/// 别名缺失/被重建/不可用故障。**不是**真实 AES-GCM，也不等价于不可导出 Keystore 密钥；
/// 真实 GCM 由 Rust 向量与 Kotlin 编译覆盖。
class FakeHardwareKeyStore implements HardwareKeyStore {
  @override
  bool get isSupported => true;

  /// 别名是否存在（`simulateKeyLost` 置 false；`simulateKeyReplaced` 保持 true）。
  bool present = false;

  /// 故障注入：createSecret / recreateSecret 抛 unavailable。
  bool failCreate = false;

  /// 故障注入：unwrap 抛 unavailable（Keystore 暂时不可用）。
  bool failUnwrapUnavailable = false;

  /// 故障注入：unwrap 抛 missing（覆盖“别名在但契约要求 missing”的路径）。
  bool failUnwrapMissing = false;

  /// 故障注入：recreateSecret 抛 unavailable。
  bool failRecreate = false;

  /// 故障注入：hasKey 抛 unavailable。
  bool failHasKey = false;

  int generation = 0;
  int createCalls = 0;
  int unwrapCalls = 0;
  int recreateCalls = 0;
  int hasKeyCalls = 0;

  /// 最近一次发给调用方的 H 副本引用：用于断言控制器用完后已清零。
  Uint8List? lastIssuedH;

  /// 最近一次 unwrap 返回给调用方的 H 副本引用：用于断言控制器用完后已清零。
  Uint8List? lastUnwrappedH;

  /// `vaultId|nonceHex|ctHex -> H`：同一别名可解多个历史/新 hardware_slot
  /// （真实 Keystore 别名不变时，旧密文仍解出旧 H；只有显式轮换别名才整体失效）。
  final Map<String, Uint8List> _slots = <String, Uint8List>{};

  static final Random _rng = Random.secure();

  static Uint8List _randomBytes(int n) =>
      Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

  static String _hex(List<int> bytes) {
    const String digits = '0123456789abcdef';
    final StringBuffer sb = StringBuffer();
    for (final int b in bytes) {
      sb.write(digits[(b >> 4) & 0x0f]);
      sb.write(digits[b & 0x0f]);
    }
    return sb.toString();
  }

  @override
  Future<bool> hasKey() async {
    hasKeyCalls++;
    if (failHasKey) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.unavailable,
        'fake hasKey unavailable',
      );
    }
    return present;
  }

  @override
  Future<HardwareSecret> createSecret(String vaultId) async {
    createCalls++;
    if (failCreate) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.unavailable,
        'fake create unavailable',
      );
    }
    return _issue(vaultId);
  }

  @override
  Future<HardwareSecret> recreateSecret(String vaultId) async {
    recreateCalls++;
    if (failRecreate || failCreate) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.unavailable,
        'fake recreate unavailable',
      );
    }
    _slots.removeWhere((String key, _) => key.startsWith('$vaultId|'));
    present = true;
    return _issue(vaultId);
  }

  HardwareSecret _issue(String vaultId) {
    present = true;
    generation++;
    final Uint8List h = _randomBytes(32);
    final Uint8List nonce = _randomBytes(12);
    final Uint8List ct = _randomBytes(48);
    final String nonceHex = _hex(nonce);
    final String ctHex = _hex(ct);
    _slots['$vaultId|$nonceHex|$ctHex'] = Uint8List.fromList(h);
    final Uint8List issued = Uint8List.fromList(h);
    lastIssuedH = issued;
    return HardwareSecret(
      h: issued,
      slotJson: jsonEncode(<String, Object?>{
        'v': 1,
        'nonce': nonceHex,
        'ct': ctHex,
      }),
      backing: 'fake',
    );
  }

  @override
  Future<Uint8List> unwrap(
    String vaultId, {
    required String nonceHex,
    required String ctHex,
  }) async {
    unwrapCalls++;
    if (failUnwrapUnavailable) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.unavailable,
        'fake unwrap unavailable',
      );
    }
    if (failUnwrapMissing || !present) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.missing,
        'fake alias missing',
      );
    }
    final String token = '$vaultId|$nonceHex|$ctHex';
    final Uint8List? stored = _slots[token];
    if (stored == null) {
      throw HardwareKeyException(
        HardwareKeyErrorKind.invalid,
        'fake binding invalid',
      );
    }
    final Uint8List issued = Uint8List.fromList(stored);
    lastUnwrappedH = issued;
    return issued;
  }

  /// 换机/卸载重装/清应用数据/别名被删：别名与记录全部消失。
  void simulateKeyLost() {
    _slots.clear();
    present = false;
  }

  /// 别名被重建但存在：记录清空、present 保持 true → unwrap 得 invalid。
  void simulateKeyReplaced() {
    _slots.clear();
    present = true;
  }

  /// 硬件槽密文/记录被改：别名仍在但绑定记录不匹配 → unwrap 得 invalid。
  void simulateTamperSlot() {
    _slots.clear();
  }
}
