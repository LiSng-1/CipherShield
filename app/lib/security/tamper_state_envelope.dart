/// 篡改/自毁状态的签名封装 v1（纯逻辑，无 IO / Flutter 依赖）。
///
/// 文件封装（`tamper/tamper.json`，UTF-8，无缩进，字段顺序固定）：
/// ```json
/// {"v":1,"state":{"lastEnvSignature":"env:root","envStrikes":1,"destroyed":false},"tag":"ks-hmac-sha256:v1:<base64 32B>"}
/// ```
///
/// HMAC-SHA256 的 canonical 输入（固定顺序 JSON 数组，不含 tag）：
/// ```text
/// ["ciphershield/tamper-state/v1",1,"env:root",1,false]
/// ["ciphershield/tamper-state/v1",1,null,0,false]
/// ```
/// 这样文件缩进/键重排不影响验签（语义 canonical），但结构校验仍然严格。
///
/// 任何结构/取值不符都抛 [FormatException]，其 `message` 即机器可读原因码
/// （`empty-file`/`oversize-file` 由 `FileTamperStore` 在读取阶段判定）。
/// 旧版明文三字段 `{lastEnvSignature,envStrikes,destroyed}` 识别为 `legacy-unsigned`，
/// **绝不**当作有效或干净状态。
library;

import 'dart:convert';

import 'tamper_strike.dart';

/// 解析后的封装：状态 + 原始 tag。
class TamperEnvelopeData {
  const TamperEnvelopeData({required this.state, required this.tag});

  final TamperState state;
  final String tag;

  /// 参与 HMAC 的 canonical 字符串（由 [state] 重新计算，不信任文件字节顺序）。
  String get canonical => TamperStateEnvelope.canonical(state);
}

class TamperStateEnvelope {
  TamperStateEnvelope._();

  /// 独立 domain：与 vault-meta 的 `ciphershield/vault-meta/v1` 隔离，防跨协议混用。
  static const String domain = 'ciphershield/tamper-state/v1';
  static const int version = 1;
  static const String tagPrefix = 'ks-hmac-sha256:v1:';
  static const int tagBytes = 32;
  static const int maxFileBytes = 4096;
  static const int maxSignatureLength = 256;

  static const Set<String> _topKeys = <String>{'v', 'state', 'tag'};
  static const Set<String> _stateKeys = <String>{
    'lastEnvSignature',
    'envStrikes',
    'destroyed',
  };
  static const Set<String> _legacyKeys = <String>{
    'lastEnvSignature',
    'envStrikes',
    'destroyed',
  };

  /// HMAC 输入：`["<domain>",<version>,<lastEnvSignature>,<envStrikes>,<destroyed>]`。
  ///
  /// 调用前校验状态不变量；非法状态抛 `FormatException('bad-state')`。
  static String canonical(TamperState state) {
    validateState(state);
    return jsonEncode(<Object?>[
      domain,
      version,
      state.lastEnvSignature,
      state.envStrikes,
      state.destroyed,
    ]);
  }

  /// 生成封装 JSON（字段顺序固定：`v,state,tag`）。state 或 tag 非法时抛
  /// `FormatException('bad-state')` / `FormatException('bad-tag-format')`，
  /// 防止实现 bug 写出自身无法解析的封装。
  static String encode(TamperState state, String tag) {
    validateState(state);
    if (!isWellFormedTag(tag)) {
      throw const FormatException('bad-tag-format');
    }
    return jsonEncode(<String, Object?>{
      'v': version,
      'state': <String, Object?>{
        'lastEnvSignature': state.lastEnvSignature,
        'envStrikes': state.envStrikes,
        'destroyed': state.destroyed,
      },
      'tag': tag,
    });
  }

  /// 严格解析并校验封装。失败抛 `FormatException(<原因码>)`：
  /// `bad-json` / `legacy-unsigned` / `bad-format` / `bad-version` / `bad-state` /
  /// `bad-tag-format`。**不做签名验签**（由 `FileTamperStore` 通过 signer 完成）。
  static TamperEnvelopeData parse(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('bad-json');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('bad-format');
    }
    final Set<String> keys = decoded.keys.toSet();
    // 旧版明文状态：恰为三字段、且没有 v/tag。不信任、不迁移、不当作 clean。
    if (!keys.contains('v') &&
        !keys.contains('tag') &&
        keys.length == _legacyKeys.length &&
        keys.containsAll(_legacyKeys)) {
      throw const FormatException('legacy-unsigned');
    }
    if (keys.length != _topKeys.length || !keys.containsAll(_topKeys)) {
      throw const FormatException('bad-format');
    }
    final Object? v = decoded['v'];
    if (v is! int || v != version) {
      throw const FormatException('bad-version');
    }
    final Object? rawState = decoded['state'];
    if (rawState is! Map<String, dynamic>) {
      throw const FormatException('bad-state');
    }
    final Set<String> stateKeys = rawState.keys.toSet();
    if (stateKeys.length != _stateKeys.length ||
        !stateKeys.containsAll(_stateKeys)) {
      throw const FormatException('bad-state');
    }
    final Object? sig = rawState['lastEnvSignature'];
    final Object? strikes = rawState['envStrikes'];
    final Object? destroyed = rawState['destroyed'];
    if (sig != null &&
        (sig is! String || sig.isEmpty || sig.length > maxSignatureLength)) {
      throw const FormatException('bad-state');
    }
    if (strikes is! int || strikes < 0 || strikes > 2) {
      throw const FormatException('bad-state');
    }
    if (destroyed is! bool) {
      throw const FormatException('bad-state');
    }
    // 合法可达状态不变量：strikes 与签名必须同时存在/同时为空。
    // envStrikes 只用于环境提示分级（0/1/2，2 表示多次）；destroyed 只可来自确凿类命中，
    // 两者相互独立（环境命中只告警，不再因两次命中置 destroyed）。
    if (strikes == 0 && sig != null) {
      throw const FormatException('bad-state');
    }
    if (strikes > 0 && sig == null) {
      throw const FormatException('bad-state');
    }
    final Object? tag = decoded['tag'];
    if (tag is! String || !isWellFormedTag(tag)) {
      throw const FormatException('bad-tag-format');
    }
    return TamperEnvelopeData(
      state: TamperState(
        lastEnvSignature: sig as String?,
        envStrikes: strikes,
        destroyed: destroyed,
      ),
      tag: tag,
    );
  }

  /// tag 是否形如 `ks-hmac-sha256:v1:<Base64(NO_WRAP) 32 字节>`。
  ///
  /// 32 字节标准 Base64 固定 44 字符（含 1 个 `=` 填充），先卡长度避免超大 base64 解码。
  static bool isWellFormedTag(String tag) {
    if (!tag.startsWith(tagPrefix)) return false;
    final String body = tag.substring(tagPrefix.length);
    if (body.length != 44) return false;
    try {
      return base64.decode(body).length == tagBytes;
    } on FormatException {
      return false;
    }
  }

  /// 校验 [TamperState] 是否满足可写入/可签名的不变量；失败抛
  /// `FormatException('bad-state')`。
  static void validateState(TamperState state) {
    final String? sig = state.lastEnvSignature;
    final int strikes = state.envStrikes;
    if (sig != null && (sig.isEmpty || sig.length > maxSignatureLength)) {
      throw const FormatException('bad-state');
    }
    if (strikes < 0 || strikes > 2) {
      throw const FormatException('bad-state');
    }
    if (strikes == 0 && sig != null) {
      throw const FormatException('bad-state');
    }
    if (strikes > 0 && sig == null) {
      throw const FormatException('bad-state');
    }
  }
}
