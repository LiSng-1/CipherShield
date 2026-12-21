import 'dart:convert';

import 'package:cipher_shield/security/tamper_state_store.dart';
import 'package:crypto/crypto.dart';

/// host 测试用失败旁路状态签名器：HMAC-SHA256(key, canonical)，不依赖 Keystore。
/// 语义对齐 KeystoreTamperStateSigner（返回 `ks-hmac-sha256:v1:<base64 32B>`）。
class FakeFailGuardSigner implements TamperStateSigner {
  FakeFailGuardSigner({List<int>? key})
    : key = List<int>.from(
        key ?? List<int>.generate(32, (int i) => (i * 11 + 5) & 0xff),
      );

  List<int> key;
  bool present = true;
  int signCalls = 0;
  int verifyCalls = 0;

  String tagFor(String canonical) =>
      'ks-hmac-sha256:v1:${base64Encode(Hmac(sha256, key).convert(utf8.encode(canonical)).bytes)}';

  @override
  Future<bool?> hasKey() async => present;

  @override
  Future<String?> sign(String canonical) async {
    signCalls++;
    if (!present) return null;
    return tagFor(canonical);
  }

  @override
  Future<bool?> verify({required String canonical, required String tag}) async {
    verifyCalls++;
    if (!present) return null;
    return tagFor(canonical) == tag;
  }
}
