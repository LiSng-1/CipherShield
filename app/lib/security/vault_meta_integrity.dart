/// vault.meta 的原生 Keystore HMAC 完整性层。
///
/// 仅负责发现明文元数据的篡改/旧标记剥离/回滚，不是解锁因子：
/// Rust 解密不读取 `meta_tag`，不存在任何 Keystore/生物识别解锁路径。
/// 原生实现在 Android `VaultMetaIntegrity.kt`，桌面/测试环境缺通道时静默降级。
library;

import 'dart:convert';

import '../bridge/security_bridge.dart';

enum VaultMetaIntegrity {
  /// 当前 Keystore 密钥验证通过。
  valid,

  /// 旧库：没有 meta_tag，且本机尚无保证完整性用的 Keystore 别名。
  /// 成功解锁后应补签，不视为篡改。
  absent,

  /// 有 tag 校验失败；或无 tag 但别名已存在（标记被剥离）；或格式异常。
  mismatch,

  /// 通道缺失、Keystore 暂时错误：无法判断，不误报、不阻断密码解锁。
  unavailable,
}

/// 纯函数规范化 + 原生签验。无状态，可在测试中直接构造。
class VaultMetaIntegrityService {
  const VaultMetaIntegrityService();

  static const String domain = 'ciphershield/vault-meta/v1';
  static const String tagPrefix = 'ks-hmac-sha256:v1:';

  static Map<String, Object?> _map(Object? value, String name) {
    if (value is! Map) {
      throw FormatException('meta 字段 $name 不是对象');
    }
    return <String, Object?>{
      for (final MapEntry<Object?, Object?> e in value.entries)
        e.key.toString(): e.value,
    };
  }

  static Object? _slotPair(Object? value, String name) {
    if (value == null) return null;
    final Map<String, Object?> slot = _map(value, name);
    return <Object?>[slot['nonce'], slot['ct']];
  }

  static Object? _duressPair(Object? value) {
    if (value == null) return null;
    final Map<String, Object?> duress = _map(value, 'duress');
    return <Object?>[duress['argon_salt'], duress['hash']];
  }

  /// 固定顺序、长度无歧义的 canonical JSON；只含公开密文/盐/计数，不含密码或 VMK。
  static String canonicalPayload(String metaJson) {
    final Object? decoded = jsonDecode(metaJson);
    final Map<String, Object?> meta = _map(decoded, 'root');
    final Map<String, Object?> kdf = _map(meta['kdf'], 'kdf');
    final List<Object?> payload = <Object?>[
      domain,
      meta['schema'],
      meta['vault_id'],
      <Object?>[kdf['m_kib'], kdf['t'], kdf['p']],
      meta['argon_salt'],
      _slotPair(meta['password_slot'], 'password_slot'),
      _slotPair(meta['recovery_slot'], 'recovery_slot'),
      meta['recovery_salt'],
      _duressPair(meta['duress']),
      meta['fail_count'],
    ];
    // 只有存在 delete 字段时才追加：旧库（无 delete）的 canonical 保持不变，
    // 不会让既有 meta_tag 在升级后一次性全部失效。
    if (meta['delete'] != null) {
      payload.add(_duressPair(meta['delete']));
    }
    // v2：hardware_slot 非空时追加带版本标签的三元组（位于 delete 之后，顺序固定）。
    // 旧 v1 meta（无 hardware_slot）的 canonical 逐字符不变 → 既有 meta_tag 不失效。
    if (meta['hardware_slot'] != null) {
      final Map<String, Object?> hw = _map(
        meta['hardware_slot'],
        'hardware_slot',
      );
      payload.add('hardware-slot/v1');
      payload.add(<Object?>[hw['v'], hw['nonce'], hw['ct']]);
    }
    // 失败处置锁定标记（fail-locked/v1，仅当存在时追加）：`fail_locked=true`
    // 表示连续失败处置（锁定档）已锁定账户。旧 meta（无该字段）的 canonical
    // 逐字符不变 → 既有 meta_tag 不失效；剥离/篡改该字段会被验签发现。
    if (meta['fail_locked'] != null) {
      payload.add('fail-locked/v1');
      payload.add(meta['fail_locked']);
    }
    return jsonEncode(payload);
  }

  static String? readTag(String metaJson) {
    final Map<String, Object?> meta = _map(jsonDecode(metaJson), 'root');
    final Object? raw = meta['meta_tag'];
    if (raw is String && raw.isNotEmpty) return raw;
    return null;
  }

  /// 设置或移除 `meta_tag`；保留其它字段与顺序。不修改入参。
  static String withTag(String metaJson, String? tag) {
    final Map<String, dynamic> meta = Map<String, dynamic>.from(
      jsonDecode(metaJson) as Map,
    );
    if (tag == null || tag.isEmpty) {
      meta.remove('meta_tag');
    } else {
      meta['meta_tag'] = tag;
    }
    return jsonEncode(meta);
  }

  /// 判定当前 meta 标记状态。绝不因标记异常而抛出到解锁主流程。
  Future<VaultMetaIntegrity> verify(String metaJson) async {
    final String canonical;
    final String? tag;
    try {
      canonical = canonicalPayload(metaJson);
      tag = readTag(metaJson);
    } on Object {
      // JSON/字段结构损坏可能正是被篡改的结果；Rust 稍后仍会做实际结构校验与解密。
      return VaultMetaIntegrity.mismatch;
    }
    if (tag == null) {
      // 区分“旧库从未标记”与“密钥已生成但 tag 被删掉”。
      final bool? hasKey = await SecurityBridge.instance.hasMetaIntegrityKey();
      if (hasKey == null) return VaultMetaIntegrity.unavailable;
      return hasKey ? VaultMetaIntegrity.mismatch : VaultMetaIntegrity.absent;
    }
    if (!tag.startsWith(tagPrefix) || tag.length <= tagPrefix.length) {
      return VaultMetaIntegrity.mismatch;
    }
    final bool? ok = await SecurityBridge.instance.verifyMetaTag(
      canonical: canonical,
      tag: tag,
    );
    if (ok == null) return VaultMetaIntegrity.unavailable;
    return ok ? VaultMetaIntegrity.valid : VaultMetaIntegrity.mismatch;
  }

  /// 请求原生轮换密钥并签名，返回带最新 tag 的 JSON。签名不可用时移除旧 tag：
  /// 调用方即将写入的 meta 可能已变更，绝不能保留已失效的旧 tag 充当“有效”。
  Future<String> seal(String metaJson) async {
    String? tag;
    try {
      tag = await SecurityBridge.instance.signMetaTag(
        canonicalPayload(metaJson),
      );
    } on Object {
      tag = null;
    }
    if (tag == null ||
        !tag.startsWith(tagPrefix) ||
        tag.length <= tagPrefix.length) {
      tag = null;
    }
    return withTag(metaJson, tag);
  }
}
