import 'dart:convert';

import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// host 测试用 `cbx/security` 的 meta_tag mock：稳定 HMAC 密钥 + 真 HMAC-SHA256。
///
/// 语义对齐 `VaultMetaIntegrity.kt`（sign 返回 `ks-hmac-sha256:v1:<base64>`；verify 常量时间
/// 比较等价语义），用于让 `VaultController` 的 `_sealAndWriteMeta` / `_checkIntegrity`
/// 得到确定的 valid / absent / mismatch；**不是**真 Keystore（密钥在内存、非硬件保护）。
class FakeMetaTagHmac {
  static final List<int> key = List<int>.generate(
    32,
    (int i) => (i * 7 + 3) & 0xff,
  );

  int signCalls = 0;
  int verifyCalls = 0;

  static String tagFor(String canonical) =>
      'ks-hmac-sha256:v1:${base64Encode(Hmac(sha256, key).convert(utf8.encode(canonical)).bytes)}';

  Future<Object?> handle(MethodCall call) async {
    final Map<Object?, Object?> args =
        (call.arguments as Map?)?.cast<Object?, Object?>() ??
        <Object?, Object?>{};
    switch (call.method) {
      case 'hasMetaTagKey':
        return true;
      case 'signMetaTag':
        signCalls++;
        return tagFor(args['canonical'] as String);
      case 'verifyMetaTag':
        verifyCalls++;
        return args['tag'] == tagFor(args['canonical'] as String);
      case 'setSecure':
      case 'setSensitiveWindow':
        return true;
      default:
        throw MissingPluginException();
    }
  }
}

/// 用 [FakeMetaTagHmac] 的稳定密钥给 meta 补上有效 `meta_tag`。
String tagVaultMeta(String metaJson) {
  final String canonical = VaultMetaIntegrityService.canonicalPayload(metaJson);
  return VaultMetaIntegrityService.withTag(
    metaJson,
    FakeMetaTagHmac.tagFor(canonical),
  );
}
