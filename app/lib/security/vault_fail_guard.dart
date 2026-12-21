/// 失败计数/失败锁定的旁路签名状态（防篡改 vault.meta 绕过失败锁定）。
///
/// 背景：`vault.meta` 里的 `fail_count` / `fail_locked` 由 meta_tag 覆盖，但
/// [VaultMetaIntegrity.mismatch] 时既有实现拒绝再次签名（防签名预言机），
/// 于是攻击者只要改一下 `fail_count` 或剥离 `meta_tag`，失败计数就失效。
/// 本文件提供一个独立的、由 Keystore HMAC 保护的小状态文件：
///
/// - 生产（Android）：`<appSupport>/vault_guard/fail_guard.json`，HMAC 复用
///   `ciphershield.tamper.state.v1` 别名（`SecurityBridge.signTamperState` 等，
///   稳定密钥、不参与解锁），canonical 带独立 domain 与 tamper-state 隔离；
/// - 非 Android / 测试宿主：内存实现（仅测试宿主，不持久化；专属测试通过
///   provider 注入 [FileVaultFailGuardStore] + fake signer 验证文件语义）；
/// - 读取永不抛异常：任何异常/验签失败都映射为 invalid/unavailable 空状态，
///   **不销毁、不误报**（由上层回退到 meta 中的计数）；
/// - 写入先签名后原子替换（tmp → rename），失败保留旧文件并清理临时文件。
///
/// 状态字段除失败计数与锁定闩锁外，还保存最近一次「可信时」的失败策略/阈值/
/// 失败延迟绑定（`hasPolicyBinding`）。控制器会把绑定值与当前未签名的
/// settings.json 取更严格者，避免篡改设置来逃避锁定/限速；成功解锁/建库后重新绑定。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'fail_policy.dart';
import 'tamper_state_envelope.dart';
import 'tamper_state_store.dart';
import 'unlock_throttle.dart';

/// 独立 domain：与 vault-meta / tamper-state 隔离，防跨协议混用同一 HMAC 密钥。
const String kVaultFailGuardDomain = 'ciphershield/vault-fail-guard/v1';
const int kVaultFailGuardVersion = 1;

/// fail_count 上限（防整数溢出/超大 JSON）。
const int kMaxVaultFailGuardCount = 1000000;

/// 旁路状态：失败计数 + 锁定闩锁 + 策略绑定快照。
class VaultFailGuardState {
  const VaultFailGuardState({
    this.failCount = 0,
    this.locked = false,
    this.policy = FailPolicy.lock,
    this.threshold = 0,
    this.hasPolicyBinding = false,
    this.delayMs = 0,
  });

  /// 受保护累计失败次数（单调递增直到成功解锁/恢复重置）。
  final int failCount;

  /// 锁定闩锁：达到处置阈值后持久化为 true，恢复密钥重置/成功解锁前不再解除。
  final bool locked;

  /// 绑定的失败处置策略（仅在 [hasPolicyBinding] 为 true 时可信）。
  final FailPolicy policy;

  /// 绑定的处置阈值（0 = 关闭处置；仅在 [hasPolicyBinding] 为 true 时可信）。
  final int threshold;

  /// 是否已有可信的策略绑定。
  final bool hasPolicyBinding;

  /// 绑定的失败重试基础延迟（毫秒，0..60000）；与当前设置取较大者。
  final int delayMs;

  /// 空状态（无历史记录 / 状态不可信时的安全回退）。
  static const VaultFailGuardState empty = VaultFailGuardState();

  VaultFailGuardState copyWith({
    int? failCount,
    bool? locked,
    FailPolicy? policy,
    int? threshold,
    bool? hasPolicyBinding,
    int? delayMs,
  }) => VaultFailGuardState(
    failCount: failCount ?? this.failCount,
    locked: locked ?? this.locked,
    policy: policy ?? this.policy,
    threshold: threshold ?? this.threshold,
    hasPolicyBinding: hasPolicyBinding ?? this.hasPolicyBinding,
    delayMs: delayMs ?? this.delayMs,
  );

  @override
  String toString() =>
      'VaultFailGuardState(failCount: $failCount, locked: $locked, '
      'policy: ${policy.name}, threshold: $threshold, '
      'bound: $hasPolicyBinding, delayMs: $delayMs)';
}

/// 编解码 + canonical（纯函数，无 IO）。
class VaultFailGuardCodec {
  VaultFailGuardCodec._();

  static const String _tagPrefix = TamperStateEnvelope.tagPrefix;
  static const int _tagBytes = TamperStateEnvelope.tagBytes;
  static const int _maxSignatureLength = TamperStateEnvelope.maxSignatureLength;
  static const Set<String> _topKeys = <String>{'v', 'state', 'tag'};
  static const Set<String> _stateKeys = <String>{
    'failCount',
    'locked',
    'policy',
    'threshold',
    'hasPolicyBinding',
    'delayMs',
  };

  /// 校验状态不变量；非法抛 `FormatException('bad-state')`。
  static void validate(VaultFailGuardState state) {
    if (state.failCount < 0 || state.failCount > kMaxVaultFailGuardCount) {
      throw const FormatException('bad-state');
    }
    if (state.threshold < kMinFailPolicyThreshold ||
        state.threshold > kMaxFailPolicyThreshold) {
      throw const FormatException('bad-state');
    }
    if (state.delayMs < 0 || state.delayMs > kMaxUnlockFailDelayMs) {
      throw const FormatException('bad-state');
    }
    // 枚举只有三个值；显式兜底防未来改动遗漏。
    switch (state.policy) {
      case FailPolicy.lock:
      case FailPolicy.lockAndDestroy:
      case FailPolicy.delayOnly:
        break;
    }
  }

  /// HMAC 输入：固定顺序 JSON 数组。
  static String canonical(VaultFailGuardState state) {
    validate(state);
    return jsonEncode(<Object?>[
      kVaultFailGuardDomain,
      kVaultFailGuardVersion,
      state.failCount,
      state.locked,
      failPolicyToJson(state.policy),
      state.threshold,
      state.hasPolicyBinding,
      state.delayMs,
    ]);
  }

  static bool isWellFormedTag(String tag) {
    if (!tag.startsWith(_tagPrefix)) return false;
    final String body = tag.substring(_tagPrefix.length);
    if (body.length != 44) return false;
    try {
      return base64.decode(body).length == _tagBytes;
    } on FormatException {
      return false;
    }
  }

  static String encode(VaultFailGuardState state, String tag) {
    validate(state);
    if (!isWellFormedTag(tag)) {
      throw const FormatException('bad-tag-format');
    }
    return jsonEncode(<String, Object?>{
      'v': kVaultFailGuardVersion,
      'state': <String, Object?>{
        'failCount': state.failCount,
        'locked': state.locked,
        'policy': failPolicyToJson(state.policy),
        'threshold': state.threshold,
        'hasPolicyBinding': state.hasPolicyBinding,
        'delayMs': state.delayMs,
      },
      'tag': tag,
    });
  }

  /// 严格解析封装（不验签）。失败抛 `FormatException(<原因码>)`。
  static ({VaultFailGuardState state, String tag}) parse(String raw) {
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
    if (keys.length != _topKeys.length || !keys.containsAll(_topKeys)) {
      throw const FormatException('bad-format');
    }
    final Object? v = decoded['v'];
    if (v is! int || v != kVaultFailGuardVersion) {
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
    final Object? count = rawState['failCount'];
    final Object? locked = rawState['locked'];
    final Object? policyRaw = rawState['policy'];
    final Object? threshold = rawState['threshold'];
    final Object? bound = rawState['hasPolicyBinding'];
    final Object? delayMs = rawState['delayMs'];
    if (count is! int || count < 0 || count > kMaxVaultFailGuardCount) {
      throw const FormatException('bad-state');
    }
    if (locked is! bool || bound is! bool) {
      throw const FormatException('bad-state');
    }
    if (policyRaw is! String) {
      throw const FormatException('bad-state');
    }
    final FailPolicy policy;
    switch (policyRaw) {
      case 'lock':
        policy = FailPolicy.lock;
      case 'lockAndDestroy':
        policy = FailPolicy.lockAndDestroy;
      case 'delayOnly':
        policy = FailPolicy.delayOnly;
      default:
        throw const FormatException('bad-state');
    }
    if (threshold is! int ||
        threshold < kMinFailPolicyThreshold ||
        threshold > kMaxFailPolicyThreshold) {
      throw const FormatException('bad-state');
    }
    if (delayMs is! int || delayMs < 0 || delayMs > kMaxUnlockFailDelayMs) {
      throw const FormatException('bad-state');
    }
    final Object? tag = decoded['tag'];
    if (tag is! String ||
        tag.length > _maxSignatureLength ||
        !isWellFormedTag(tag)) {
      throw const FormatException('bad-tag-format');
    }
    return (
      state: VaultFailGuardState(
        failCount: count,
        locked: locked,
        policy: policy,
        threshold: threshold,
        hasPolicyBinding: bound,
        delayMs: delayMs,
      ),
      tag: tag,
    );
  }
}

/// 旁路状态的加载结果类别。
enum VaultFailGuardLoadKind {
  /// 尚无旁路状态文件（首次使用/旧版本升级）。空状态，不算篡改。
  absent,

  /// 验签通过。
  valid,

  /// 文件存在但结构/验签失败（篡改、损坏）。
  invalid,

  /// 无法判定（读失败/通道不可用）。不误报。
  unavailable,
}

class VaultFailGuardLoad {
  const VaultFailGuardLoad(this.state, {required this.kind, this.reason});

  final VaultFailGuardState state;
  final VaultFailGuardLoadKind kind;
  final String? reason;
}

/// 旁路状态存储抽象（生产 = 文件 + Keystore HMAC；测试 = fake signer / 内存）。
abstract class VaultFailGuardStore {
  Future<VaultFailGuardLoad> load();

  /// 签名并原子写入；任何失败返回 false（旧文件不变），绝不抛出。
  Future<bool> save(VaultFailGuardState state);
}

/// 文件 + 签名封装实现。读取永不抛；写入失败保留旧文件。
class FileVaultFailGuardStore implements VaultFailGuardStore {
  FileVaultFailGuardStore(
    this._file, {
    this.signer = const KeystoreTamperStateSigner(),
    this.maxBytes = 4096,
  });

  final File _file;
  final TamperStateSigner signer;
  final int maxBytes;

  File get _tmp => File('${_file.path}.tmp');

  @override
  Future<VaultFailGuardLoad> load() async {
    final bool exists;
    try {
      exists = await _file.exists();
    } catch (_) {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.unavailable,
        reason: 'stat-failed',
      );
    }
    if (!exists) {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.absent,
        reason: 'no-file',
      );
    }
    final Uint8List bytes;
    try {
      bytes = await _file.readAsBytes();
    } catch (_) {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.unavailable,
        reason: 'read-failed',
      );
    }
    if (bytes.isEmpty || bytes.length > maxBytes) {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.invalid,
        reason: 'bad-size',
      );
    }
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.invalid,
        reason: 'bad-encoding',
      );
    }
    final VaultFailGuardState state;
    final String tag;
    try {
      final parsed = VaultFailGuardCodec.parse(raw);
      state = parsed.state;
      tag = parsed.tag;
    } on FormatException catch (e) {
      return VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.invalid,
        reason: e.message,
      );
    }
    bool? ok;
    try {
      ok = await signer.verify(
        canonical: VaultFailGuardCodec.canonical(state),
        tag: tag,
      );
    } catch (_) {
      ok = null;
    }
    if (ok == null) {
      return const VaultFailGuardLoad(
        VaultFailGuardState.empty,
        kind: VaultFailGuardLoadKind.unavailable,
        reason: 'verify-unavailable',
      );
    }
    if (ok) {
      return VaultFailGuardLoad(
        state,
        kind: VaultFailGuardLoadKind.valid,
        reason: 'verified',
      );
    }
    return const VaultFailGuardLoad(
      VaultFailGuardState.empty,
      kind: VaultFailGuardLoadKind.invalid,
      reason: 'bad-tag',
    );
  }

  @override
  Future<bool> save(VaultFailGuardState state) async {
    try {
      final String canonical = VaultFailGuardCodec.canonical(state);
      final String? tag = await signer.sign(canonical);
      if (tag == null || !VaultFailGuardCodec.isWellFormedTag(tag)) {
        return false;
      }
      final String raw = VaultFailGuardCodec.encode(state, tag);
      await _file.parent.create(recursive: true);
      final File tmp = _tmp;
      await tmp.writeAsString(raw, flush: true);
      await tmp.rename(_file.path);
      return true;
    } catch (_) {
      try {
        final File tmp = _tmp;
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }
}

/// 内存实现（非 Android 宿主 / 单测）。仅测试宿主使用，不用于 Android 生产。
class InMemoryVaultFailGuardStore implements VaultFailGuardStore {
  InMemoryVaultFailGuardStore([VaultFailGuardState? initial])
    : _state = initial ?? VaultFailGuardState.empty;

  VaultFailGuardState _state;

  @override
  Future<VaultFailGuardLoad> load() async =>
      VaultFailGuardLoad(_state, kind: VaultFailGuardLoadKind.valid);

  @override
  Future<bool> save(VaultFailGuardState state) async {
    _state = state;
    return true;
  }
}

/// 生产/测试共用工厂：
/// - Android：`<appSupport>/vault_guard/fail_guard.json` + Keystore HMAC（复用
///   tamper-state 稳定别名，canonical domain 独立）；
/// - 非 Android（桌面 / flutter test 宿主）：内存实现；
/// - 目录解析异常：内存实现（此时 vault 通常也不可用）。
Future<VaultFailGuardStore> openVaultFailGuardStore({
  Directory? supportDir,
}) async {
  try {
    if (!Platform.isAndroid) return InMemoryVaultFailGuardStore();
    final Directory sup = supportDir ?? await getApplicationSupportDirectory();
    return FileVaultFailGuardStore(
      File('${sup.path}/vault_guard/fail_guard.json'),
    );
  } catch (_) {
    return InMemoryVaultFailGuardStore();
  }
}
