import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../bridge/cbx_core.dart';
import '../bridge/security_bridge.dart';
import '../l10n/l10n.dart';
import '../security/account_deletion.dart';
import '../security/fail_policy.dart';
import '../security/hardware_key_store.dart';
import '../security/password_policy.dart';
import '../security/secure_erase.dart';
import '../security/security_log.dart';
import '../security/tamper_response.dart';
import '../security/tamper_runtime.dart';
import '../security/tamper_strike.dart';
import '../security/unlock_throttle.dart';
import '../security/vault_fail_guard.dart';
import '../security/vault_meta_integrity.dart';
import 'settings_provider.dart';

enum VaultPhase { unknown, noVault, locked, unlocked, decoy }

/// 最近一次解锁/恢复失败类别：只有 [badPassword] 才启用限速（fail_count 也只对真密码错自增）。
/// [locked]：连续失败处置（锁定档）已锁定账户，主密码拒绝解锁（不计数、不校验密码）。
enum VaultFailureKind { none, badPassword, hardware, meta, locked, other }

/// [VaultController.recoverAndResetPassword] 的结果（RecoveryPage 据此展示错误/次要入口）。
enum RecoveryResetOutcome {
  success,
  invalidRecoveryKey,
  policyRejected,
  hardwareUnavailable,
  failed,
}

class VaultState {
  const VaultState({
    required this.phase,
    this.metaJson,
    this.handle,
    this.busy = false,
    this.lastError,
    this.lastFailure = VaultFailureKind.none,
  });

  final VaultPhase phase;
  final String? metaJson;
  final int? handle;
  final bool busy;
  final String? lastError;

  /// 最近一次失败类别；成功/锁定/重置后回到 [VaultFailureKind.none]。
  final VaultFailureKind lastFailure;

  bool get isUnlocked => phase == VaultPhase.unlocked;
  bool get isDecoy => phase == VaultPhase.decoy;

  /// 只读解析 v2 标记（不抛异常）。
  Map<String, dynamic>? get _metaMap {
    final String? m = metaJson;
    if (m == null) return null;
    try {
      final Object? decoded = jsonDecode(m);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 损坏的 meta 视为无 schema（真正解锁时由 Rust 报结构错误）。
    }
    return null;
  }

  /// `vault.meta` 的 schema（1/2/...）；缺失/损坏返回 null。
  int? get schema {
    final Object? raw = _metaMap?['schema'];
    return raw is num ? raw.toInt() : null;
  }

  /// schema==2 且带 hardware_slot 对象（v2 硬件绑定库）。
  bool get isHardwareBound {
    final Map<String, dynamic>? m = _metaMap;
    return m != null && m['schema'] == 2 && m['hardware_slot'] is Map;
  }

  /// 旧版 v1 库（下次密码解锁成功后自动迁移到 v2）。
  bool get isLegacyV1 => schema == 1;

  /// 当前真实库是否已设置胁迫密码（只读解析真实 meta；诱饵态恒 false）。
  bool get hasDuressPassword {
    if (phase != VaultPhase.unlocked) return false;
    final String? m = metaJson;
    if (m == null) return false;
    try {
      final Object? decoded = jsonDecode(m);
      return decoded is Map && decoded['duress'] is Map;
    } catch (_) {
      return false;
    }
  }

  /// 当前真实库是否已设置删除密码（只读解析；诱饵态恒 false）。
  bool get hasDeletePassword {
    if (phase != VaultPhase.unlocked) return false;
    final String? m = metaJson;
    if (m == null) return false;
    try {
      final Object? decoded = jsonDecode(m);
      return decoded is Map && decoded['delete'] is Map;
    } catch (_) {
      return false;
    }
  }

  VaultState copyWith({
    VaultPhase? phase,
    String? metaJson,
    int? handle,
    bool clearHandle = false,
    bool? busy,
    String? lastError,
    bool clearError = false,
    VaultFailureKind? lastFailure,
  }) => VaultState(
    phase: phase ?? this.phase,
    metaJson: metaJson ?? this.metaJson,
    handle: clearHandle ? null : (handle ?? this.handle),
    busy: busy ?? this.busy,
    lastError: clearError ? null : (lastError ?? this.lastError),
    lastFailure: lastFailure ?? this.lastFailure,
  );
}

/// KDF 档位（对应 SetupPage 选择项与方案 §2.5）。
enum KdfTier {
  standard(256 * 1024, 4, 2),
  low(32 * 1024, 3, 1);

  const KdfTier(this.mKib, this.t, this.p);
  final int mKib;
  final int t;
  final int p;

  /// 档位显示名：数据层 gL10n 模式（未同步回退中文原文）。
  String get label => switch (this) {
    KdfTier.standard => gL10n?.data_kdf_tier_standard ?? '标准档',
    KdfTier.low => gL10n?.data_kdf_tier_low ?? '低配档',
  };
}

/// 桌面测试用的保险箱根目录覆盖（测试隔离钩子）。
///
/// 生产运行时恒为 `null`（无人赋值），桌面默认路径语义完全不变；
/// 单测在 setUp 里为每个用例赋独立临时目录实现测试隔离，tearDown 复位为 `null`。
/// 仅测试赋值，不改变任何运行时行为。
String? debugDesktopVaultRootOverride;

/// 保险箱生命周期控制器：真实读写 `<appSupport>/vault/vault.meta`，调用 Rust 内核。
class VaultController extends Notifier<VaultState> {
  late CbxCore _core;
  late HardwareKeyStore _hardware;
  bool get _isMobile => Platform.isAndroid || Platform.isIOS;
  String? _dirPath;
  Future<Directory>? _dirFuture;
  static const VaultMetaIntegrityService _integrity =
      VaultMetaIntegrityService();
  bool _integrityAlerted = false;

  // ---- 失败计数/锁定旁路签名状态（vault_fail_guard.dart） ----
  VaultFailGuardStore? _guardStore;
  VaultFailGuardState _guard = VaultFailGuardState.empty;
  bool _guardLoaded = false;
  // 旁路状态代际：异步 load 若在期间已有更新的写入/重置/重新加载，则必须丢弃，
  // 避免迟到的旧文件读取覆盖刚写入的计数清零/锁定闩锁。
  int _guardEpoch = 0;
  String? _integrityMetaCache;
  VaultMetaIntegrity? _integrityCache;

  // ---- 失败/提示文案（§7.11；测试直接引用这些访问器） ----
  // 数据层无 context：gL10n 未同步（测试宿主/首帧前）回退中文原文（§5）。
  static String get kErrBadPassword =>
      gL10n?.data_err_bad_password ?? '密码错误';

  static String get kErrLocked =>
      gL10n?.data_err_fail_locked ??
      '尝试次数过多，账户已锁定，请用恢复密钥重置。数据未被删除。';

  static String get kErrMeta =>
      gL10n?.data_err_meta ??
      '保险箱元数据异常或版本不受支持，请用恢复密钥恢复。';

  static String get kErrHardwareMissing =>
      gL10n?.data_err_hardware_missing ??
      '本机硬件密钥不存在或已失效，无法用主密码解锁。'
          '请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。';

  /// 恢复流程整体文案（基础文案 + 恢复提示；§4.2 禁止运行时拼接）。
  static String get kErrHardwareMissingRecovery =>
      gL10n?.data_err_hardware_missing_recovery ??
      '本机硬件密钥不存在或已失效，无法用主密码解锁。'
          '请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。'
          '当前可先用恢复密钥进入并导出数据。';

  static String get kErrHardwareInvalid =>
      gL10n?.data_err_hardware_invalid ??
      '本机硬件密钥与保险箱不匹配，无法用主密码解锁。'
          '请用恢复密钥重置主密码并重新绑定本机。';

  static String get kErrHardwareInvalidRecovery =>
      gL10n?.data_err_hardware_invalid_recovery ??
      '本机硬件密钥与保险箱不匹配，无法用主密码解锁。'
          '请用恢复密钥重置主密码并重新绑定本机。'
          '当前可先用恢复密钥进入并导出数据。';

  static String get kErrHardwareUnavailable =>
      gL10n?.data_err_hardware_unavailable ??
      '本机硬件密钥服务暂时不可用，请稍后重试；'
          '若持续失败，请用恢复密钥重置主密码。';

  static String get kErrHardwareUnavailableRecovery =>
      gL10n?.data_err_hardware_unavailable_recovery ??
      '本机硬件密钥服务暂时不可用，请稍后重试；'
          '若持续失败，请用恢复密钥重置主密码。'
          '当前可先用恢复密钥进入并导出数据。';

  static String get kErrCreateHardware =>
      gL10n?.data_err_create_hardware ??
      '无法创建本机硬件密钥（Keystore 不可用），未创建保险箱；'
          '请重启设备后重试。';

  @override
  VaultState build() {
    _core = CbxCore.instance();
    // 只读一次：生产 Android → AndroidHardwareKeyStore；桌面/既有测试 →
    // UnsupportedHardwareKeyStore（isSupported=false → 继续走原 v1 路径）。
    _hardware = ref.read(hardwareKeyStoreProvider);
    if (_isMobile) {
      _dirFuture = _resolveMobileDir();
      Future<void>.microtask(_initAsync);
      return const VaultState(phase: VaultPhase.unknown);
    }
    // 桌面 / flutter test 宿主：同步使用临时目录，避免 FakeAsync 与插件依赖
    final Directory dir = Directory(
      debugDesktopVaultRootOverride ??
          '${Directory.systemTemp.path}/cipher_shield_test_vault',
    );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _dirPath = dir.path;
    final File f = File('${dir.path}/vault.meta');
    if (f.existsSync()) {
      // 桌面/host 测试宿主：build() 必须同步返回，旁路签名状态异步加载完成后
      // 触发一次状态刷新（生产 Android 在 _initAsync 中先加载再发布 locked 状态）。
      Future<void>.microtask(() async {
        await _ensureGuardLoaded();
        try {
          state = state.copyWith(metaJson: state.metaJson);
        } catch (_) {
          // 容器已销毁：忽略。
        }
      });
      return VaultState(
        phase: VaultPhase.locked,
        metaJson: f.readAsStringSync(),
      );
    }
    return const VaultState(phase: VaultPhase.noVault);
  }

  // ---- Step 4：v2 / 硬件绑定内部辅助 ----

  static Map<String, dynamic>? _metaMapOf(String metaJson) {
    try {
      final Object? decoded = jsonDecode(metaJson);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 损坏的 JSON 交给 Rust 报结构错误。
    }
    return null;
  }

  static int? _schemaOf(String metaJson) {
    final Object? raw = _metaMapOf(metaJson)?['schema'];
    return raw is num ? raw.toInt() : null;
  }

  static bool _isV2Meta(String metaJson) => _schemaOf(metaJson) == 2;

  static bool _isHexOfLength(Object? raw, int bytes) {
    if (raw is! String || raw.length != bytes * 2) return false;
    for (int i = 0; i < raw.length; i++) {
      final int c = raw.codeUnitAt(i);
      final bool ok =
          (c >= 0x30 && c <= 0x39) ||
          (c >= 0x61 && c <= 0x66) ||
          (c >= 0x41 && c <= 0x46);
      if (!ok) return false;
    }
    return true;
  }

  static bool _isValidV2VaultId(String? id) =>
      id != null && RegExp(r'^v2-[0-9a-f]{16}$').hasMatch(id);

  /// 只读解析 v2 的 `hardware_slot` + `vault_id`；任何形状异常返回 null（→ meta 错误）。
  ({String vaultId, String nonce, String ct})? _readHardwareSlot(
    String metaJson,
  ) {
    final Map<String, dynamic>? meta = _metaMapOf(metaJson);
    if (meta == null) return null;
    final Object? vaultId = meta['vault_id'];
    final Object? rawSlot = meta['hardware_slot'];
    // 严格解析口径：schema=2 的 vault_id 必须是 v2- + 16 位小写 hex；
    // 不符合时按元数据异常处理（不进入 Keystore / 不尝试解槽）。
    if (vaultId is! String || !_isValidV2VaultId(vaultId) || rawSlot is! Map) {
      return null;
    }
    final Object? v = rawSlot['v'];
    final Object? nonce = rawSlot['nonce'];
    final Object? ct = rawSlot['ct'];
    if (v is! num || v.toInt() != 1) return null;
    if (!_isHexOfLength(nonce, 12) || !_isHexOfLength(ct, 48)) return null;
    return (vaultId: vaultId, nonce: nonce as String, ct: ct as String);
  }

  static ({VaultFailureKind kind, String message}) _hardwareFailure(
    HardwareKeyErrorKind kind, {
    bool recovery = false,
  }) {
    if (kind == HardwareKeyErrorKind.invalidArgument) {
      return (kind: VaultFailureKind.meta, message: kErrMeta);
    }
    // 恢复流程用「基础文案 + 恢复提示」的整体 key（§4.2 禁止运行时拼接）。
    final (String base, String withHint) = switch (kind) {
      HardwareKeyErrorKind.missing => (
        kErrHardwareMissing,
        kErrHardwareMissingRecovery,
      ),
      HardwareKeyErrorKind.invalid => (
        kErrHardwareInvalid,
        kErrHardwareInvalidRecovery,
      ),
      _ => (
        kErrHardwareUnavailable,
        kErrHardwareUnavailableRecovery,
      ),
    };
    return (
      kind: VaultFailureKind.hardware,
      message: recovery ? withHint : base,
    );
  }

  void _setUnlockFailure(VaultFailureKind kind, String message) {
    state = state.copyWith(busy: false, lastError: message, lastFailure: kind);
  }

  void _closeQuietly(int handle) {
    try {
      _core.close(handle);
    } catch (_) {
      // 关闭失败不影响失败返回；句柄由 Rust 侧最终回收。
    }
  }

  Future<Directory> _resolveMobileDir() async {
    final Directory sup = await getApplicationSupportDirectory();
    final Directory base = Directory('${sup.path}/vault');
    if (!await base.exists()) await base.create(recursive: true);
    return base;
  }

  Future<void> _initAsync() async {
    try {
      final Directory dir = await _dirFuture!;
      _dirPath = dir.path;
      final Directory support = dir.parent;
      // 上次由删除密码触发的全量销毁被中断：先幂等重做密钥材料销毁，再继续后台覆写，
      // 并以空壳 decoy 界面启动（不显示"删除密码"/进度，避免暴露）。
      if (await AccountDeletion.isPending(support)) {
        await AccountDeletion.resumeIfPending(support);
        state = const VaultState(phase: VaultPhase.decoy);
        unawaited(AccountDeletion.wipeEverything(support));
        return;
      }
      // 先加载受保护的失败计数/锁定旁路状态并判定 meta_tag，再发布 locked 状态：
      // 保证锁屏页第一次 build 就能看到正确的 isFailLocked/failCount。
      await _reloadGuard();
      final File f = File('${dir.path}/vault.meta');
      if (await f.exists()) {
        final String metaJson = await f.readAsString();
        await _checkIntegrity(metaJson);
        state = VaultState(
          phase: VaultPhase.locked,
          metaJson: metaJson,
        );
      } else {
        state = const VaultState(phase: VaultPhase.noVault);
      }
    } catch (_) {
      state = const VaultState(phase: VaultPhase.noVault);
    }
  }

  Future<void> _writeMeta(String metaJson) async {
    String? dir = _dirPath;
    if (dir == null) {
      dir = (await _dirFuture!).path;
      _dirPath = dir;
    }
    final File f = File('$dir/vault.meta');
    // 首次启动/自毁后 `vault/` 目录可能已不存在，而 `_dirPath` 仍缓存着旧路径；
    // 原子写之前必须重建父目录，否则“清空后重新创建保险箱”会 PathNotFound。
    f.parent.createSync(recursive: true);
    if (!_isMobile) {
      final File tmp = File('${f.path}.tmp');
      tmp.writeAsStringSync(metaJson, flush: true);
      tmp.renameSync(f.path);
      return;
    }
    final File tmp = File('${f.path}.tmp');
    await tmp.writeAsString(metaJson, flush: true);
    await tmp.rename(f.path);
  }

  /// 先向 Android Keystore 请求轮换签名，再原子落盘；返回实际写入的 JSON。
  /// 通道缺失/签名失败时 seal 会移除旧 tag（绝不把过期 tag 写到已变更的 meta）。
  Future<String> _sealAndWriteMeta(String metaJson) async {
    final String sealed = await _integrity.seal(metaJson);
    await _writeMeta(sealed);
    return sealed;
  }

  Future<VaultMetaIntegrity> _checkIntegrity(String metaJson) async {
    if (_integrityMetaCache == metaJson && _integrityCache != null) {
      return _integrityCache!;
    }
    VaultMetaIntegrity result;
    try {
      result = await _integrity.verify(metaJson);
    } catch (_) {
      result = VaultMetaIntegrity.unavailable;
    }
    _integrityMetaCache = metaJson;
    _integrityCache = result;
    return result;
  }

  /// meta 中的 fail_count / fail_locked 是否可作为锁定依据：
  /// 仅当已判定当前 meta 的 meta_tag 为 mismatch 时视为不可信（篡改的文件不能
  /// 单独把正确主密码挡在门外，也不能伪造高计数造成 DoS）；其余状态保持既有行为。
  bool _metaTrustedForLock(String meta) {
    if (_integrityMetaCache != meta) return true;
    return _integrityCache != VaultMetaIntegrity.mismatch;
  }

  /// 标记异常只警告/记日志，绝不影响 Rust 的密码验证结果。
  void _flagIntegrityMismatch() {
    if (_integrityAlerted) return;
    _integrityAlerted = true;
    startupTamperWarning.value = gL10n?.data_integrity_warning ??
        '保险箱元数据完整性校验异常：文件可能被修改，已记录安全日志';
    unawaited(SecurityLog.append('meta_integrity_mismatch'));
  }

  // ---- 失败计数/锁定的受保护旁路状态（vault_fail_guard.dart） ----
  // 目的：meta_tag mismatch 时不能再次签名被篡改的 meta（防签名预言机），但失败
  // 计数/锁定不能因此失效。旁路状态由 Keystore HMAC 保护，独立于 vault.meta；
  // 锁定判定取两者计数的较大者，策略/阈值取「受保护绑定 vs 当前设置」的更严格者。

  Future<VaultFailGuardStore> _ensureGuardStore() async {
    final VaultFailGuardStore? existing = _guardStore;
    if (existing != null) return existing;
    final VaultFailGuardStore? injected = ref.read(vaultFailGuardStoreProvider);
    if (injected != null) return _guardStore = injected;
    Directory? support;
    String? dir = _dirPath;
    if (dir == null) {
      try {
        dir = (await _dirFuture!).path;
      } catch (_) {
        dir = null;
      }
    }
    if (dir != null) support = Directory(dir).parent;
    return _guardStore = await openVaultFailGuardStore(supportDir: support);
  }

  /// 首次使用/重载时读取旁路状态（永不抛异常；invalid/unavailable 回退为空状态，
  /// 由 meta 中计数兜底，绝不因旁路状态异常而误销毁或阻断密码解锁）。
  Future<void> _ensureGuardLoaded() async {
    if (_guardLoaded) return;
    final int epoch = _guardEpoch;
    try {
      final VaultFailGuardStore store = await _ensureGuardStore();
      final VaultFailGuardLoad load = await store.load();
      // 期间已有 write/reset/reload：丢弃过期的读取结果。
      if (epoch != _guardEpoch) return;
      _guard = load.kind == VaultFailGuardLoadKind.valid
          ? load.state
          : VaultFailGuardState.empty;
      if (load.kind == VaultFailGuardLoadKind.invalid) {
        unawaited(SecurityLog.append('vault_guard_invalid'));
      }
    } catch (_) {
      if (epoch != _guardEpoch) return;
      _guard = VaultFailGuardState.empty;
    } finally {
      if (epoch == _guardEpoch) _guardLoaded = true;
    }
  }

  Future<void> _reloadGuard() async {
    _guardEpoch++;
    _guardLoaded = false;
    await _ensureGuardLoaded();
  }

  Future<void> _persistGuard(VaultFailGuardState next) async {
    try {
      final VaultFailGuardStore store = await _ensureGuardStore();
      final bool ok = await store.save(next);
      if (!ok) unawaited(SecurityLog.append('vault_guard_save_failed'));
    } catch (_) {
      unawaited(SecurityLog.append('vault_guard_save_failed'));
    }
  }

  /// 先更新内存态再尽力落盘：写失败不阻断本次会话的锁定语义。
  Future<void> _saveGuard(VaultFailGuardState next) async {
    _guardEpoch++;
    _guard = next;
    _guardLoaded = true;
    await _persistGuard(next);
  }

  FailPolicy _currentFailPolicy() =>
      failPolicyFrom(ref.read(settingsProvider).failPolicy);

  int _currentFailThreshold() =>
      clampFailPolicyThreshold(ref.read(settingsProvider).selfDestructThreshold);

  int _currentFailDelayMs() =>
      clampUnlockFailDelayMs(ref.read(settingsProvider).unlockFailDelayMs);

  /// 生效失败策略/阈值/延迟 = 受保护绑定与当前（未签名）设置的更严格者：
  /// - 同策略：取更小**正**阈值（0=关闭处置视为最宽松）；
  /// - 不同策略：按处置强度 lockAndDestroy > lock > delayOnly 取更严格者。
  /// - 失败重试延迟：取两者较大值（延迟越大 = 越严格）。
  /// 因此篡改 settings.json 把策略改成 delayOnly、把阈值调大或把 delay 清零，
  /// 都不能逃避旧绑定。
  ({FailPolicy policy, int threshold, int delayMs}) _effectiveFailPolicy() {
    final FailPolicy current = _currentFailPolicy();
    final int currentThreshold = _currentFailThreshold();
    final int currentDelay = _currentFailDelayMs();
    if (!_guard.hasPolicyBinding) {
      return (
        policy: current,
        threshold: currentThreshold,
        delayMs: currentDelay,
      );
    }
    final FailPolicy bound = _guard.policy;
    final int boundThreshold = _guard.threshold;
    final int delayMs = max(_guard.delayMs, currentDelay);
    if (bound == current) {
      final int threshold;
      if (boundThreshold == 0) {
        threshold = currentThreshold;
      } else if (currentThreshold == 0) {
        threshold = boundThreshold;
      } else {
        threshold = min(boundThreshold, currentThreshold);
      }
      return (policy: bound, threshold: threshold, delayMs: delayMs);
    }
    int rank(FailPolicy p) => switch (p) {
      FailPolicy.delayOnly => 0,
      FailPolicy.lock => 1,
      FailPolicy.lockAndDestroy => 2,
    };
    return rank(bound) >= rank(current)
        ? (policy: bound, threshold: boundThreshold, delayMs: delayMs)
        : (policy: current, threshold: currentThreshold, delayMs: delayMs);
  }

  /// 生效的失败重试基础延迟（毫秒）：受保护绑定与当前未签名设置的较大者。
  /// 锁屏页倒计时用它而不是直接读 settings，避免篡改 settings 缩短/取消失败延迟。
  int get effectiveUnlockFailDelayMs => _effectiveFailPolicy().delayMs;

  /// 生效的失败处置阈值：受保护绑定与当前未签名设置的更严格者。
  int get effectiveFailThreshold => _effectiveFailPolicy().threshold;

  /// 成功解锁/建库/恢复重置后：清零计数、解除闩锁、把当前设置绑定为可信基线。
  Future<void> _resetGuardAfterSuccess() async {
    await _saveGuard(
      VaultFailGuardState(
        failCount: 0,
        locked: false,
        policy: _currentFailPolicy(),
        threshold: _currentFailThreshold(),
        hasPolicyBinding: true,
        delayMs: _currentFailDelayMs(),
      ),
    );
  }

  /// 解锁态 → 锁定态（主动/自动锁屏）：已认证会话内允许合法修改设置后立即生效，
  /// 把当前设置刷新为新的绑定（计数/闩锁本就处于清零态）。
  void _rebindGuardOnLock() {
    _guardEpoch++;
    final VaultFailGuardState next = VaultFailGuardState(
      failCount: 0,
      locked: false,
      policy: _currentFailPolicy(),
      threshold: _currentFailThreshold(),
      hasPolicyBinding: true,
      delayMs: _currentFailDelayMs(),
    );
    _guard = next;
    _guardLoaded = true;
    unawaited(_persistGuard(next));
  }

  /// 重 KDF 调用统一入口：Android/iOS 走 worker isolate（CbxCore.*Async），
  /// 桌面/测试宿主默认保留同步调用（既有 FakeAsync widget 测试稳定）；
  /// 专属测试可置 [debugForceAsyncKdf]=true 覆盖并验证异步接线。
  bool get _useAsyncKdf => _isMobile || debugForceAsyncKdf;

  Future<T> _kdf<T>(
    Future<T> Function() asyncCall,
    T Function() syncCall,
  ) async => _useAsyncKdf ? await asyncCall() : syncCall();

  /// 独立诱饵保险箱目录：真实库目录同级的 `vault_decoy/`。
  /// 它拥有自己的随机 VMK、密码槽/索引/对象目录，使用胁迫密码单独派生密钥；
  /// 真实备份（只遍历 `vault/`）、Keystore HMAC 与主/恢复密钥槽都不涉及它。
  String? get _decoyDirPath {
    final String? dir = _dirPath;
    return dir == null ? null : '${dir}_decoy';
  }

  /// 创建全新诱饵保险箱（随机 VMK，沿用真实库的 KDF 参数）并用胁迫密码包裹。
  /// 已有诱饵库会被 crypto-shred：更换/重置胁迫密码时诱饵内容随之重置，
  /// 这是与独立密钥方案配套的明确取舍。返回已打开的新会话句柄。
  Future<int> _createFreshDecoyVault(
    String duressPassword,
    String realMetaJson,
  ) async {
    final String? dir = _decoyDirPath;
    if (dir == null) throw StateError('vault dir unresolved');
    final Directory decoyDir = Directory(dir);
    await TamperResponse.shredVaultDir(decoyDir);
    await decoyDir.create(recursive: true);
    int mKib = 262144;
    int t = 4;
    int p = 2;
    try {
      final Map<String, dynamic> meta = Map<String, dynamic>.from(
        jsonDecode(realMetaJson) as Map<String, dynamic>,
      );
      final Map<String, dynamic> kdf = Map<String, dynamic>.from(
        meta['kdf'] as Map<String, dynamic>,
      );
      mKib = (kdf['m_kib'] as num?)?.toInt() ?? mKib;
      t = (kdf['t'] as num?)?.toInt() ?? t;
      p = (kdf['p'] as num?)?.toInt() ?? p;
    } catch (_) {}
    final created = await _kdf<({String metaJson, int handle})>(
      () => _core.createVaultAsync(duressPassword, mKib: mKib, t: t, p: p),
      () => _core.createVault(duressPassword, mKib: mKib, t: t, p: p),
    );
    try {
      final File metaFile = File('${decoyDir.path}/vault.meta');
      final File tmp = File('${metaFile.path}.tmp');
      await tmp.writeAsString(created.metaJson, flush: true);
      await tmp.rename(metaFile.path);
      return created.handle;
    } catch (_) {
      _core.close(created.handle);
      rethrow;
    }
  }

  /// 用已校验的胁迫密码打开独立诱饵库；旧版本用户首次命中时按需创建。
  /// 若已有诱饵库无法被当前胁迫密码解开（如上次重置中断），重建空库兜底，
  /// 不触碰真实库/真实密钥槽，并返回 null 表示该次只能进入无会话空库。
  Future<int?> _openDecoyVault(
    String duressPassword,
    String realMetaJson,
  ) async {
    final String? dir = _decoyDirPath;
    if (dir == null) return null;
    final File f = File('$dir/vault.meta');
    if (f.existsSync()) {
      try {
        final String decoyMeta = await f.readAsString();
        return await _kdf<int>(
          () => _core.unlockAsync(decoyMeta, duressPassword),
          () => _core.unlock(decoyMeta, duressPassword),
        );
      } on CbxException {
        // 不匹配/损坏：重建隔离库，绝不回退或解锁真实库。
      } catch (_) {}
    }
    try {
      return await _createFreshDecoyVault(duressPassword, realMetaJson);
    } catch (_) {
      return null;
    }
  }

  Future<void> _wipeDecoyVault() async {
    final String? dir = _decoyDirPath;
    if (dir == null) return;
    // 常见路径（尚未设置过胁迫密码/首次创建）没有诱饵目录，同步判断后直接返回，
    // 避免一次无意义的真实异步 IO，也避免创建流程末尾被额外微任务拖延。
    if (!Directory(dir).existsSync()) return;
    try {
      await TamperResponse.shredVaultDir(Directory(dir));
    } catch (_) {}
  }

  /// 删除密码命中：先写恢复日志 → 快速毁掉真实库/诱饵库/备份中的密钥材料
  /// → 立刻切到空壳 decoy 界面（无任何可见提示/进度）→ 后台全量覆写。
  /// 密钥材料销毁完成后，即使进程被强杀，剩余密文也无法解出明文。
  Future<void> _handleDeletePassword() async {
    if (!_isMobile) {
      // 桌面仅测试宿主：只销毁当前测试 vault 目录（及其诱饵兄弟），
      // 绝不能对 systemTemp 父目录执行 wipeEverything。
      final String? dir = _dirPath;
      if (dir != null) {
        for (final String p in <String>['$dir/vault.meta', '$dir/index.enc']) {
          final File f = File(p);
          if (await f.exists()) await SecureErase.eraseFile(f);
        }
        final Directory vaultDir = Directory(dir);
        if (await vaultDir.exists()) {
          await vaultDir.delete(recursive: true);
        }
        final Directory decoyDir = Directory('${dir}_decoy');
        if (await decoyDir.exists()) {
          await decoyDir.delete(recursive: true);
        }
      }
      state = const VaultState(phase: VaultPhase.decoy);
      return;
    }
    final Directory support = _dirPath != null
        ? Directory(_dirPath!).parent
        : await getApplicationSupportDirectory();
    await AccountDeletion.beginKeyShred(support);
    // 丢弃真实 meta / 句柄，不保留任何真实数据在控制器状态里。
    state = const VaultState(phase: VaultPhase.decoy);
    // 不等待全量覆写：UI 已进入与胁迫/空诱饵完全一致的空壳，不暴露销毁过程。
    unawaited(AccountDeletion.wipeEverything(support));
  }

  /// 创建新保险箱并立即处于解锁态（持有 Rust 会话句柄）。失败抛异常。
  Future<void> createVault({
    required String password,
    required KdfTier tier,
    required String recoveryKey,
  }) async {
    final String? policyError = validateNewMasterPassword(password);
    if (policyError != null) {
      state = state.copyWith(lastError: policyError);
      throw ArgumentError(policyError);
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    // 桌面/既有测试默认 UnsupportedHardwareKeyStore → 原 v1 路径（语义/测试不变）。
    if (!_hardware.isSupported) {
      try {
        final created = await _kdf<({String metaJson, int handle})>(
          () => _core.createVaultAsync(
            password,
            mKib: tier.mKib,
            t: tier.t,
            p: tier.p,
          ),
          () => _core.createVault(
            password,
            mKib: tier.mKib,
            t: tier.t,
            p: tier.p,
          ),
        );
        final String metaWithRecovery = await _kdf<String>(
          () => _core.addRecoverySlotAsync(
            created.handle,
            created.metaJson,
            recoveryKey,
          ),
          () => _core.addRecoverySlot(
            created.handle,
            created.metaJson,
            recoveryKey,
          ),
        );
        final String sealed = await _sealAndWriteMeta(metaWithRecovery);
        // 新真实库不沿用旧真实库的诱饵库；旧诱饵对象/索引一并清理。
        await _wipeDecoyVault();
        state = VaultState(
          phase: VaultPhase.unlocked,
          metaJson: sealed,
          handle: created.handle,
          lastFailure: VaultFailureKind.none,
        );
        await _resetGuardAfterSuccess();
      } catch (e) {
        state = state.copyWith(busy: false, lastError: e.toString());
        rethrow;
      }
      return;
    }
    // ---- 硬件绑定平台（Android / 注入 fake 的 host 测试）：fail-closed 新建 v2 ----
    HardwareSecret? secret;
    int? handle;
    try {
      final String vaultId = _core.generateVaultId();
      try {
        secret = await _hardware.createSecret(vaultId);
      } on HardwareKeyException {
        // D2 fail-closed：不退回 v1，不写任何 meta；别名可能已生成但无 meta 引用（无害）。
        state = state.copyWith(
          busy: false,
          lastError: kErrCreateHardware,
          lastFailure: VaultFailureKind.hardware,
        );
        throw StateError(kErrCreateHardware);
      }
      final HardwareSecret sec = secret;
      final created = await _kdf<({String metaJson, int handle})>(
        () => _core.createVaultV2Async(
          password,
          vaultId,
          sec.h,
          sec.slotJson,
          mKib: tier.mKib,
          t: tier.t,
          p: tier.p,
        ),
        () => _core.createVaultV2(
          password,
          vaultId,
          sec.h,
          sec.slotJson,
          mKib: tier.mKib,
          t: tier.t,
          p: tier.p,
        ),
      );
      handle = created.handle;
      final String metaWithRecovery = await _kdf<String>(
        () => _core.addRecoverySlotAsync(
          created.handle,
          created.metaJson,
          recoveryKey,
        ),
        () => _core.addRecoverySlot(
          created.handle,
          created.metaJson,
          recoveryKey,
        ),
      );
      final String sealed = await _sealAndWriteMeta(metaWithRecovery);
      // 新真实库不沿用旧真实库的诱饵库；旧诱饵对象/索引一并清理。
      await _wipeDecoyVault();
      handle = null; // 会话归 state 所有，失败分支不再关闭。
      state = VaultState(
        phase: VaultPhase.unlocked,
        metaJson: sealed,
        handle: created.handle,
        lastFailure: VaultFailureKind.none,
      );
      await _resetGuardAfterSuccess();
    } catch (e) {
      if (handle != null) _closeQuietly(handle);
      // createSecret 失败已写入友好文案；其它失败也不把底层异常直接展示到 UI。
      if (state.lastError == null || state.lastError!.isEmpty) {
        state = state.copyWith(
          busy: false,
          lastError: gL10n?.data_create_vault_failed ??
            '创建保险箱失败，未写入任何数据；请重试。',
          lastFailure: VaultFailureKind.other,
        );
      } else if (state.busy) {
        state = state.copyWith(busy: false);
      }
      rethrow;
    } finally {
      // H 明文 best-effort 清零（控制器任何路径都不保留 H）。
      secret?.wipe();
    }
  }

  String generateRecoveryKey() {
    try {
      return _core.generateRecoveryKey();
    } catch (_) {
      // 极端兜底（宿主缺少原生库）：仅生成展示用密钥
      final Random r = Random.secure();
      final String hex = List.generate(
        32,
        (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join().toUpperCase();
      final StringBuffer sb = StringBuffer();
      for (int i = 0; i < hex.length; i += 8) {
        if (i > 0) sb.write('-');
        sb.write(hex.substring(i, i + 8));
      }
      return sb.toString();
    }
  }

  /// 返回 true 表示进入保险箱（正常或胁迫假箱）。密码错误返回 false。
  Future<bool> unlock(String password) async {
    final String? meta = state.metaJson;
    if (meta == null) return false;
    await _ensureGuardLoaded();
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    // (A) 纯 Rust 预检必须最先执行（v1/v2 均支持）：锁定态下也必须允许输入
    // delete（触发销毁）/ duress（进入诱饵）逃生。主密码命中返回 None，不打开会话；
    // 因此正常解锁不会因预检而重复主密码 KDF（预检只算 duress/delete verifier，
    // 二者未设置时零 KDF）。预检结构错误按 meta 错误处理（不计数、不写盘）。
    if (password.isNotEmpty) {
      try {
        await _kdf<void>(
          () => _core.precheckPasswordAsync(meta, password),
          () => _core.precheckPassword(meta, password),
        );
      } on CbxDelete {
        // 删除密码：即便 H 缺失/损坏、即便账户已锁定也必须能命中；全量销毁真实库。
        await _handleDeletePassword();
        return true;
      } on CbxDuress {
        // 胁迫密码：即便 H 缺失/损坏、即便账户已锁定也必须能命中；只打开诱饵库。
        final int? dh = await _openDecoyVault(password, meta);
        state = VaultState(
          phase: VaultPhase.decoy,
          metaJson: meta,
          handle: dh,
          lastFailure: VaultFailureKind.none,
        );
        return true;
      } on CbxHardwareMismatch {
        _setUnlockFailure(VaultFailureKind.hardware, kErrHardwareInvalid);
        unawaited(SecurityLog.append('unlock_hardware_mismatch'));
        return false;
      } on CbxException {
        // precheck 的结构错误（宽松解析失败等）：按 meta 错误处理，不计数、不写盘。
        _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
        return false;
      }
    }
    // (B) 预检未命中：连续失败处置（锁定档）已锁定时，普通主密码直接拒绝，
    // 不再解锁/计数（防继续猜、防 Oracle）；只能走恢复密钥重置解除。
    // 先判定 meta_tag（纯完整性告警，不参与解密）：mismatch 时 meta 里的
    // fail_count/fail_locked 不可信，锁定只看受保护的旁路状态。
    await _checkIntegrity(meta);
    if (_failLockedNow(meta)) {
      _setUnlockFailure(VaultFailureKind.locked, kErrLocked);
      return false;
    }
    // 只有 schema==2 走硬件绑定路径；其余（schema==1、损坏/未知）交给 v1/Rust 的
    // 既有判定：旧库保持 v1 语义，v2 降级标记（schema1 + v2- id / hardware_slot）
    // 由 Rust 严格解析拒绝为 Meta，不会用 v1 KEK 探测。
    if (_schemaOf(meta) == 2) return _unlockV2(meta, password);
    return _unlockV1(meta, password);
  }

  /// v1（及 schema 未知/损坏）解锁路径：保持既有语义 + Android/fake 下自动迁移 v2。
  Future<bool> _unlockV1(String meta, String password) async {
    final VaultMetaIntegrity integrity = await _checkIntegrity(meta);
    if (integrity == VaultMetaIntegrity.mismatch) {
      _flagIntegrityMismatch();
    }
    try {
      final int h = await _kdf<int>(
        () => _core.unlockAsync(meta, password),
        () => _core.unlock(meta, password),
      );
      // 成功解锁清零失败计数并补签/修复标记。正常情况（tag 有效且 count=0）
      // 不写盘、不轮换，只做了一次异步校验。
      String unlockedMeta = meta;
      // 仅硬件绑定平台：旧 v1 库密码解锁成功后自动迁移（失败保留 v1、下次重试）。
      final String? migrated = _hardware.isSupported
          ? await _tryMigrateV1ToV2(h, meta, password)
          : null;
      if (migrated != null) {
        unlockedMeta = migrated;
      } else if (integrity != VaultMetaIntegrity.unavailable &&
          (integrity != VaultMetaIntegrity.valid || failCount > 0)) {
        try {
          final Map<String, dynamic> map = Map<String, dynamic>.from(
            jsonDecode(meta) as Map<String, dynamic>,
          );
          map['fail_count'] = 0;
          map.remove('fail_locked');
          unlockedMeta = await _sealAndWriteMeta(jsonEncode(map));
        } catch (_) {
          unlockedMeta = meta;
        }
      }
      unawaited(
        SecurityLog.append('op_unlock_success', detail: '主密码解锁（v1 路径）'),
      );
      await _resetGuardAfterSuccess();
      state = VaultState(
        phase: VaultPhase.unlocked,
        metaJson: unlockedMeta,
        handle: h,
        lastFailure: VaultFailureKind.none,
      );
      return true;
    } on CbxDelete {
      // 删除密码：不打开真实槽，也不进普通诱饵；全量销毁真实主账号（见 docs/14）。
      await _handleDeletePassword();
      return true;
    } on CbxDuress {
      // 胁迫密码：打开独立的诱饵保险箱（不同 VMK/不同目录），真实槽绝不打开。
      // 首次（旧版本设置过胁迫密码）或升版后按需创建；失败仍进入空内存诱饵态。
      final int? dh = await _openDecoyVault(password, meta);
      state = VaultState(
        phase: VaultPhase.decoy,
        metaJson: meta,
        handle: dh,
        lastFailure: VaultFailureKind.none,
      );
      return true;
    } on CbxBadPassword {
      await _handleBadPassword(meta, integrity);
      return false;
    } on CbxHardwareMismatch {
      // H 不匹配是硬件类失败：绝不按密码错误计数/锁定/销毁。
      _setUnlockFailure(VaultFailureKind.hardware, kErrHardwareInvalid);
      unawaited(SecurityLog.append('unlock_hardware_mismatch'));
      return false;
    } on CbxException {
      // 结构/版本/降级标记等：不计数、不写盘、不进入诱饵；提示用恢复密钥恢复。
      _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
      return false;
    }
  }

  /// v2 解锁：delete/duress 预检已在 [unlock] 最前面完成（锁定态也可逃生）；
  /// 这里只做完整性告警 + 取 H + 解 v2 槽，不重复预检。
  Future<bool> _unlockV2(String meta, String password) async {
    // (B) 完整性校验（meta_tag；仅告警，不是解锁因子，失败不阻断）。
    final VaultMetaIntegrity integrity = await _checkIntegrity(meta);
    if (integrity == VaultMetaIntegrity.mismatch) {
      _flagIntegrityMismatch();
    }
    // (C) 读取硬件槽 + Keystore unwrap（绝不创建/轮换别名）。
    final ({String vaultId, String nonce, String ct})? slot = _readHardwareSlot(
      meta,
    );
    if (slot == null) {
      _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
      return false;
    }
    Uint8List? hSecret;
    try {
      try {
        hSecret = await _hardware.unwrap(
          slot.vaultId,
          nonceHex: slot.nonce,
          ctHex: slot.ct,
        );
      } on HardwareKeyException catch (e) {
        final ({VaultFailureKind kind, String message}) f = _hardwareFailure(
          e.kind,
        );
        // 硬件失败：不增 fail_count、不签/不写 meta、不导流诱饵、不打开会话。
        _setUnlockFailure(f.kind, f.message);
        unawaited(SecurityLog.append('unlock_hardware_${e.kind.name}'));
        return false;
      }
      // (D) Rust v2 解锁（只校验 v2 槽；不重复 duress/delete）。
      try {
        final int h = await _kdf<int>(
          () => _core.unlockV2Async(meta, password, hSecret!),
          () => _core.unlockV2(meta, password, hSecret!),
        );
        String unlockedMeta = meta;
        // 成功：清零 fail_count/补签（与 v1 相同语义；正常情况不写盘）。
        if (integrity != VaultMetaIntegrity.unavailable &&
            (integrity != VaultMetaIntegrity.valid || failCount > 0)) {
          try {
            final Map<String, dynamic> map = Map<String, dynamic>.from(
              jsonDecode(meta) as Map<String, dynamic>,
            );
            map['fail_count'] = 0;
            map.remove('fail_locked');
            unlockedMeta = await _sealAndWriteMeta(jsonEncode(map));
          } catch (_) {
            unlockedMeta = meta;
          }
        }
        unawaited(
          SecurityLog.append('op_unlock_success', detail: '主密码解锁（v2 硬件绑定）'),
        );
        await _resetGuardAfterSuccess();
        state = VaultState(
          phase: VaultPhase.unlocked,
          metaJson: unlockedMeta,
          handle: h,
          lastFailure: VaultFailureKind.none,
        );
        return true;
      } on CbxBadPassword {
        // 只有这里的密码槽 GCM 失败才按“密码错误”计数/触发既有自毁阈值。
        await _handleBadPassword(meta, integrity);
        return false;
      } on CbxHardwareRequired {
        _setUnlockFailure(VaultFailureKind.hardware, kErrHardwareMissing);
        unawaited(SecurityLog.append('unlock_hardware_unavailable'));
        return false;
      } on CbxHardwareMismatch {
        // H 不匹配（code 18）：硬件类失败，绝不按密码错误计数/锁定/销毁。
        _setUnlockFailure(VaultFailureKind.hardware, kErrHardwareInvalid);
        unawaited(SecurityLog.append('unlock_hardware_mismatch'));
        return false;
      } on CbxException catch (e) {
        // 结构/降级/会话异常：不计数、不写盘。
        _setUnlockFailure(
          VaultFailureKind.meta,
          gL10n?.data_unlock_failed_code(e.code) ??
              '解锁失败（${e.code}），请用恢复密钥恢复。',
        );
        return false;
      }
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 普通错误主密码（v1/v2 共用）：
  /// - meta_tag 可信（valid/absent）时才把自增后的 fail_count 重新签名落盘；
  /// - mismatch/unavailable 时绝不把被改过的 meta 交给 Keystore 签名（防签名预言机），
  ///   但失败计数/锁定/策略绑定照常写入独立的受保护旁路状态 → 改 meta_tag /
  ///   fail_count 无法逃避失败锁定；
  /// - 生效策略/阈值 = 受保护绑定与当前（未签名）设置的更严格者。
  Future<void> _handleBadPassword(
    String meta,
    VaultMetaIntegrity integrity,
  ) async {
    unawaited(SecurityLog.append('unlock_failed'));
    await _ensureGuardLoaded();
    final Map<String, dynamic>? map = _metaMapOf(meta);
    final int metaOld = (map?['fail_count'] as num?)?.toInt() ?? 0;
    final bool metaTrusted =
        integrity == VaultMetaIntegrity.valid ||
        integrity == VaultMetaIntegrity.absent;
    String failedMeta = meta;
    // 完整性异常时绝不能把被改过的 meta 自增后再请 Keystore 签名（签名预言机）；
    // 只有当前标记可信（valid）或旧库首次标记（absent）才持久化失败次数。
    if (metaTrusted) {
      try {
        final Map<String, dynamic> m = Map<String, dynamic>.from(
          jsonDecode(meta) as Map<String, dynamic>,
        );
        m['fail_count'] = metaOld + 1;
        failedMeta = await _sealAndWriteMeta(jsonEncode(m));
      } catch (_) {
        failedMeta = meta;
      }
    }
    // 旁路受保护计数：meta 可信时取「meta 与旁路较大者」自增；meta 不可信时只信旁路。
    final int base = metaTrusted
        ? max(_guard.failCount, metaOld)
        : _guard.failCount;
    final int newCount = min(base + 1, kMaxVaultFailGuardCount);
    // 连续失败处置（三档：受保护绑定/当前设置取更严格者）：
    // - lock（默认/推荐）：达阈值 → 旁路持久化 locked 闩锁（meta 可信时同时写
    //   签名保护的 `fail_locked`），主密码拒绝解锁、数据不销毁；
    // - lockAndDestroy：达阈值 → crypto-shred 整库（旧「连续失败自毁」行为）；
    // - delayOnly：不锁不毁，仅由解锁延迟累加减慢猜解。
    final ({FailPolicy policy, int threshold, int delayMs}) eff =
        _effectiveFailPolicy();
    final bool reached = eff.threshold > 0 && newCount >= eff.threshold;
    final VaultFailGuardState next = VaultFailGuardState(
      failCount: newCount,
      locked: _guard.locked || (eff.policy == FailPolicy.lock && reached),
      policy: eff.policy,
      threshold: eff.threshold,
      hasPolicyBinding: true,
      delayMs: eff.delayMs,
    );
    await _saveGuard(next);
    state = state.copyWith(
      busy: false,
      lastError: kErrBadPassword,
      lastFailure: VaultFailureKind.badPassword,
      metaJson: failedMeta,
    );
    if (reached) {
      switch (eff.policy) {
        case FailPolicy.lock:
          if (metaTrusted) {
            await _enterFailLocked(failedMeta);
          } else {
            // meta 不可信：绝不把被篡改的 meta 再签名（否则篡改会被"洗白"为有效
            // meta_tag）。锁定语义已由旁路 locked 闩锁持久化承担。
            unawaited(SecurityLog.append('unlock_fail_locked'));
          }
        case FailPolicy.lockAndDestroy:
          await TamperResponse.destroy(
            TamperDecision(
              TamperAction.destroy,
              signature: 'unlock_failures:${eff.threshold}',
              strikes: eff.threshold,
            ),
          );
          await reloadFromDisk();
        case FailPolicy.delayOnly:
          break;
      }
    }
  }

  /// v1→v2 自动迁移：新建硬件秘密并重写密码槽/盐/硬件槽/v2 id；原子写成功才生效。
  /// 失败返回 null（磁盘 v1 未破坏，本次仍解锁成功；下次成功解锁重试）。
  Future<String?> _tryMigrateV1ToV2(
    int handle,
    String meta,
    String password,
  ) async {
    HardwareSecret? secret;
    try {
      final String newVaultId = _core.generateVaultId();
      secret = await _hardware.createSecret(newVaultId);
      final Uint8List h = secret.h;
      final String slotJson = secret.slotJson;
      final String migrated = await _kdf<String>(
        () => _core.enableHardwareAsync(
          handle,
          meta,
          password,
          h,
          slotJson,
          newVaultId,
        ),
        () => _core.enableHardware(
          handle,
          meta,
          password,
          h,
          slotJson,
          newVaultId,
        ),
      );
      // 原子写：tmp+rename 成功前旧 v1 meta 不变；成功后不保留 v1 meta 备份。
      final String sealed = await _sealAndWriteMeta(migrated);
      unawaited(SecurityLog.append('v1_v2_migrated'));
      return sealed;
    } catch (_) {
      unawaited(SecurityLog.append('v1_v2_migration_failed'));
      return null;
    } finally {
      secret?.wipe();
    }
  }

  /// 连续解锁失败次数 = meta 的 fail_count 与受保护旁路计数的较大者
  /// （A2；体验层限速数据）。meta 被篡改/清零时仍以旁路计数为准。
  int get failCount {
    final String? meta = state.metaJson;
    int metaCount = 0;
    // meta_tag mismatch 时 meta 里的计数不可信（可能是攻击者伪造的高值/清零），
    // 只采用受保护的旁路计数。
    if (meta != null && _metaTrustedForLock(meta)) {
      try {
        final Object? decoded = jsonDecode(meta);
        if (decoded is Map) {
          metaCount = (decoded['fail_count'] as num?)?.toInt() ?? 0;
        }
      } catch (_) {
        // 损坏的 meta 按 0 处理（真正解锁时由 Rust 报错）
      }
    }
    return max(metaCount, _guard.failCount);
  }

  /// 当前是否处于「连续失败锁定」态（UI 锁屏页据此展示锁定界面）。
  bool get isFailLocked {
    final String? meta = state.metaJson;
    return meta != null && _failLockedNow(meta);
  }

  /// 锁定态判定（多重保险，防绕过）：
  /// 1. meta 中 `fail_locked == true` 或受保护旁路状态的 `locked` 闩锁；
  /// 2. 推导兜底：生效策略为 lock 且 `max(meta.fail_count, 旁路 failCount) >=
  ///    生效阈值`——即使 fail_locked 字段/计数被清掉，只要旁路计数仍在即维持锁定。
  /// 生效策略/阈值 = 旁路绑定（上次成功解锁/锁定时的可信快照）与当前设置的更严格者，
  /// 因此篡改未签名的 settings.json 也不能把 lock 降级为 delayOnly 或调大阈值。
  /// 注：拥有应用私有文件写权限的攻击者若同时删除旁路文件并篡改 meta，属于可检测的
  /// 整体回滚（当前无硬件单调计数器可锚定），会在日志中留下 vault_guard_invalid 痕迹。
  bool _failLockedNow(String meta) {
    final Map<String, dynamic>? map = _metaMapOf(meta);
    if (map == null) return false;
    // 旁路锁定闩锁由 Keystore HMAC 保护，始终可信。
    if (_guard.locked) return true;
    final bool metaTrusted = _metaTrustedForLock(meta);
    if (metaTrusted && map['fail_locked'] == true) return true;
    final ({FailPolicy policy, int threshold, int delayMs}) eff =
        _effectiveFailPolicy();
    if (eff.policy != FailPolicy.lock) return false;
    final int metaCount = metaTrusted
        ? ((map['fail_count'] as num?)?.toInt() ?? 0)
        : 0;
    final int count = max(metaCount, _guard.failCount);
    return eff.threshold > 0 && count >= eff.threshold;
  }

  /// 锁定档达阈值：把 `fail_locked: true` 写入 meta 并签名落盘（受 meta_tag
  /// canonical 保护）。写失败时内存态仍拒绝解锁（推导兜底），下次失败重试写入。
  Future<void> _enterFailLocked(String currentMeta) async {
    unawaited(SecurityLog.append('unlock_fail_locked'));
    try {
      final Map<String, dynamic> map = Map<String, dynamic>.from(
        jsonDecode(currentMeta) as Map<String, dynamic>,
      );
      if (map['fail_locked'] == true) return;
      map['fail_locked'] = true;
      final String sealed = await _sealAndWriteMeta(jsonEncode(map));
      state = state.copyWith(metaJson: sealed);
    } catch (_) {
      // 写失败不阻断锁定语义（_failLockedNow 推导兜底仍拒绝解锁）。
    }
  }

  /// 设置/更新胁迫密码（A-2）：Rust 只保存 verifier（Argon2id 输出），不存明文。
  /// 仅 unlocked 状态可调用；成功后原子写回 vault.meta。
  Future<bool> setDuressPassword(String password) async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: gL10n?.data_duress_not_unlocked ??
            '仅解锁状态可设置胁迫密码');
      return false;
    }
    if (password.runes.length < kMinDuressPasswordLength) {
      state = state.copyWith(lastError: gL10n?.data_duress_min_length(kMinDuressPasswordLength) ??
            '胁迫密码至少 $kMinDuressPasswordLength 位');
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    final VaultMetaIntegrity integrity = await _checkIntegrity(meta);
    if (integrity == VaultMetaIntegrity.mismatch) {
      _flagIntegrityMismatch();
    }
    Uint8List? hSecret;
    try {
      final String newMeta;
      if (_isV2Meta(meta)) {
        // v2：需要真实 H 做“候选不得等于主密码”的检查（不符/缺失 → 硬件错误，不写盘）。
        final ({String vaultId, String nonce, String ct})? slot =
            _readHardwareSlot(meta);
        if (slot == null) {
          _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
          return false;
        }
        try {
          hSecret = await _hardware.unwrap(
            slot.vaultId,
            nonceHex: slot.nonce,
            ctHex: slot.ct,
          );
        } on HardwareKeyException catch (e) {
          final ({VaultFailureKind kind, String message}) f = _hardwareFailure(
            e.kind,
          );
          _setUnlockFailure(f.kind, f.message);
          unawaited(SecurityLog.append('duress_hardware_${e.kind.name}'));
          return false;
        }
        final Uint8List hs = hSecret;
        newMeta = await _kdf<String>(
          () => _core.setDuressV2Async(meta, hs, password),
          () => _core.setDuressV2(meta, hs, password),
        );
      } else {
        newMeta = await _kdf<String>(
          () => _core.setDuressAsync(meta, password),
          () => _core.setDuress(meta, password),
        );
      }
      final String sealed = await _sealAndWriteMeta(newMeta);
      // 预先生成独立诱饵库，避免首次被胁迫解锁时再等待一次 KDF；更换胁迫密码
      // 会重建诱饵库（旧诱饵内容重置），真实库/真实密钥槽不受影响。
      try {
        final int decoyHandle = await _createFreshDecoyVault(password, sealed);
        _core.close(decoyHandle);
      } catch (_) {
        // 创建失败不阻断真实库设置；首次以该胁迫密码解锁时会按需重试创建。
      }
      state = state.copyWith(busy: false, metaJson: sealed);
      return true;
    } on CbxPolicyViolation {
      state = state.copyWith(busy: false, lastError: gL10n?.data_duress_conflict ??
            '胁迫密码不能与主密码或删除密码相同');
      return false;
    } on CbxHardwareRequired {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareUnavailable,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxHardwareMismatch {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareInvalid,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_set_failed_code(e.code) ??
            '设置失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_set_failed ?? '设置失败');
      return false;
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 设置/更新删除密码（仅真实 unlocked）：只保存 Argon2id verifier；
  /// 命中后由客户端执行全量销毁。不创建诱饵、不改主密码/恢复槽/VMK。
  Future<bool> setDeletePassword(String password) async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: gL10n?.data_delete_not_unlocked ??
            '仅解锁状态可设置删除密码');
      return false;
    }
    if (password.runes.length < kMinDuressPasswordLength) {
      state = state.copyWith(lastError: gL10n?.data_delete_min_length(kMinDuressPasswordLength) ??
            '删除密码至少 $kMinDuressPasswordLength 位');
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    final VaultMetaIntegrity integrity = await _checkIntegrity(meta);
    if (integrity == VaultMetaIntegrity.mismatch) {
      _flagIntegrityMismatch();
    }
    Uint8List? hSecret;
    try {
      final String newMeta;
      if (_isV2Meta(meta)) {
        // v2：需要真实 H 做“候选不得等于主密码”的检查（不符/缺失 → 硬件错误，不写盘）。
        final ({String vaultId, String nonce, String ct})? slot =
            _readHardwareSlot(meta);
        if (slot == null) {
          _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
          return false;
        }
        try {
          hSecret = await _hardware.unwrap(
            slot.vaultId,
            nonceHex: slot.nonce,
            ctHex: slot.ct,
          );
        } on HardwareKeyException catch (e) {
          final ({VaultFailureKind kind, String message}) f = _hardwareFailure(
            e.kind,
          );
          _setUnlockFailure(f.kind, f.message);
          unawaited(SecurityLog.append('delete_hardware_${e.kind.name}'));
          return false;
        }
        final Uint8List hs = hSecret;
        newMeta = await _kdf<String>(
          () => _core.setDeleteV2Async(meta, hs, password),
          () => _core.setDeleteV2(meta, hs, password),
        );
      } else {
        newMeta = await _kdf<String>(
          () => _core.setDeleteAsync(meta, password),
          () => _core.setDelete(meta, password),
        );
      }
      final String sealed = await _sealAndWriteMeta(newMeta);
      state = state.copyWith(busy: false, metaJson: sealed);
      return true;
    } on CbxPolicyViolation {
      state = state.copyWith(busy: false, lastError: gL10n?.data_delete_conflict ??
            '删除密码不能与主密码或胁迫密码相同');
      return false;
    } on CbxHardwareRequired {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareUnavailable,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxHardwareMismatch {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareInvalid,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_set_failed_code(e.code) ??
            '设置失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_set_failed ?? '设置失败');
      return false;
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 清除删除密码 verifier：不会删除任何数据，之后该密码只作为普通错误密码。
  Future<bool> clearDeletePassword() async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: gL10n?.data_delete_clear_not_unlocked ??
            '仅解锁状态可清除删除密码');
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    try {
      final String newMeta = _core.clearDelete(meta);
      final String sealed = await _sealAndWriteMeta(newMeta);
      state = state.copyWith(busy: false, metaJson: sealed);
      return true;
    } on CbxException catch (e) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_close_failed_code(e.code) ??
            '关闭失败（${e.code}）');
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_close_failed ?? '关闭失败');
      return false;
    }
  }

  /// 关闭/清除胁迫密码（真实库）。旧密码只成为普通错误密码，不影响 VMK。
  Future<bool> clearDuressPassword() async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: gL10n?.data_duress_clear_not_unlocked ??
            '仅解锁状态可清除胁迫密码');
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    try {
      final String newMeta = _core.clearDuress(meta);
      final String sealed = await _sealAndWriteMeta(newMeta);
      await _wipeDecoyVault();
      state = state.copyWith(busy: false, metaJson: sealed);
      return true;
    } on CbxException catch (e) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_close_failed_code(e.code) ??
            '关闭失败（${e.code}）');
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_close_failed ?? '关闭失败');
      return false;
    }
  }

  /// 用恢复密钥解锁（重建访问权）；失败返回 false。
  Future<bool> unlockWithRecovery(String recoveryKey) async {
    final String? meta = state.metaJson;
    if (meta == null) return false;
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    final VaultMetaIntegrity integrity = await _checkIntegrity(meta);
    if (integrity == VaultMetaIntegrity.mismatch) {
      _flagIntegrityMismatch();
    }
    try {
      final int h = await _kdf<int>(
        () => _core.unlockWithRecoveryAsync(meta, recoveryKey),
        () => _core.unlockWithRecovery(meta, recoveryKey),
      );
      String unlockedMeta = meta;
      // 旧库补签或跨设备恢复后的标记重建；valid 且无需改动时不写盘。
      if (integrity == VaultMetaIntegrity.absent ||
          integrity == VaultMetaIntegrity.mismatch) {
        try {
          unlockedMeta = await _sealAndWriteMeta(meta);
        } catch (_) {
          unlockedMeta = meta;
        }
      }
      state = VaultState(
        phase: VaultPhase.unlocked,
        metaJson: unlockedMeta,
        handle: h,
        lastFailure: VaultFailureKind.none,
      );
      await _resetGuardAfterSuccess();
      return true;
    } on CbxHardwareMismatch {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareInvalid,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: e is CbxBadPassword
            ? (gL10n?.data_recovery_key_invalid ?? '恢复密钥无效')
            : (gL10n?.data_recovery_failed_code(e.code) ??
                '恢复失败（${e.code}）'),
        lastFailure: e is CbxBadPassword
            ? VaultFailureKind.badPassword
            : VaultFailureKind.meta,
      );
      return false;
    }
  }

  /// 恢复密钥 → 验证恢复会话 → 设置新主密码并重建硬件绑定（v2/升级）或原地 v1 重置。
  ///
  /// - 先校验恢复密钥（纯 Rust），不触碰 Keystore；恢复密钥错误不报硬件问题。
  /// - 硬件绑定库（schema 2 / 带 hardware_slot / v2- id）：必须新 H + 新硬件槽 + 新密码槽；
  ///   硬件失败不降级、不写盘、关闭会话，返回 [RecoveryResetOutcome.hardwareUnavailable]。
  /// - 纯 v1 + 硬件不可用：允许原地 v1 重置（可用性降级；下次密码解锁再尝试迁移）。
  /// - 新密码走 Step 2 完整策略；命中 duress/delete → policyRejected。
  Future<RecoveryResetOutcome> recoverAndResetPassword({
    required String recoveryKey,
    required String newPassword,
  }) async {
    final String? meta = state.metaJson;
    if (meta == null) return RecoveryResetOutcome.failed;
    final String? policyError = validateNewMasterPassword(newPassword);
    if (policyError != null) {
      state = state.copyWith(lastError: policyError);
      return RecoveryResetOutcome.policyRejected;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    // 1) 先验恢复密钥（不碰 Keystore；v1/v2 均可恢复会话）。
    int? handle;
    try {
      handle = await _kdf<int>(
        () => _core.unlockWithRecoveryAsync(meta, recoveryKey),
        () => _core.unlockWithRecovery(meta, recoveryKey),
      );
    } on CbxBadPassword {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_recovery_key_invalid ??
            '恢复密钥无效',
        lastFailure: VaultFailureKind.badPassword,
      );
      return RecoveryResetOutcome.invalidRecoveryKey;
    } on CbxHardwareMismatch {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareInvalid,
        lastFailure: VaultFailureKind.hardware,
      );
      return RecoveryResetOutcome.hardwareUnavailable;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_recovery_failed_meta(e.code) ??
            '恢复失败（${e.code}），请确认备份/元数据未损坏。',
        lastFailure: VaultFailureKind.meta,
      );
      return RecoveryResetOutcome.failed;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_recovery_failed_retry ??
            '恢复失败，请重试。',
        lastFailure: VaultFailureKind.other,
      );
      return RecoveryResetOutcome.failed;
    }
    // 2) 读取 v2/降级标记，决定是否需要 H 与目标 vault_id。
    final Map<String, dynamic>? map = _metaMapOf(meta);
    final Object? rawSchema = map?['schema'];
    final int? schema = rawSchema is num ? rawSchema.toInt() : null;
    final Object? rawVaultId = map?['vault_id'];
    final String? oldVaultId = rawVaultId is String ? rawVaultId : null;
    final bool needsHw =
        schema == 2 ||
        map?['hardware_slot'] != null ||
        (oldVaultId?.startsWith('v2-') ?? false);
    final String targetVaultId = needsHw && _isValidV2VaultId(oldVaultId)
        ? oldVaultId!
        : _core.generateVaultId();

    HardwareSecret? secret;
    Uint8List? hSecret;
    try {
      if (_hardware.isSupported) {
        try {
          secret = await _hardware.createSecret(targetVaultId);
          hSecret = secret.h;
        } on HardwareKeyException catch (e) {
          if (needsHw) {
            // v2/降级标记库：硬件失败不降级、不写盘；关闭恢复会话，返回硬件错误。
            final ({VaultFailureKind kind, String message}) f =
                _hardwareFailure(e.kind, recovery: true);
            _closeQuietly(handle);
            handle = null;
            _setUnlockFailure(f.kind, f.message);
            unawaited(
              SecurityLog.append('recovery_reset_hardware_${e.kind.name}'),
            );
            return RecoveryResetOutcome.hardwareUnavailable;
          }
          // 纯 v1 且硬件暂不可用：允许原地 v1 重置（可用性降级，不阻断恢复访问）。
          secret = null;
          hSecret = null;
          unawaited(SecurityLog.append('hw_reset_fallback_v1'));
        }
      }
      final String newMeta;
      try {
        final int resetHandle = handle;
        final Uint8List? resetHw = hSecret;
        final String? resetSlot = secret?.slotJson;
        final String? resetVaultId = secret != null ? targetVaultId : null;
        newMeta = await _kdf<String>(
          () => _core.resetPasswordAsync(
            resetHandle,
            meta,
            newPassword,
            hwSecret: resetHw,
            hardwareSlotJson: resetSlot,
            newVaultId: resetVaultId,
          ),
          () => _core.resetPassword(
            resetHandle,
            meta,
            newPassword,
            hwSecret: resetHw,
            hardwareSlotJson: resetSlot,
            newVaultId: resetVaultId,
          ),
        );
      } on CbxPolicyViolation {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: gL10n?.data_reset_password_conflict ??
            '新主密码不能与胁迫密码或删除密码相同',
          lastFailure: VaultFailureKind.none,
        );
        return RecoveryResetOutcome.policyRejected;
      } on CbxHardwareRequired {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: kErrHardwareMissing,
          lastFailure: VaultFailureKind.hardware,
        );
        return RecoveryResetOutcome.hardwareUnavailable;
      } on CbxHardwareMismatch {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: kErrHardwareInvalid,
          lastFailure: VaultFailureKind.hardware,
        );
        return RecoveryResetOutcome.hardwareUnavailable;
      } on CbxException catch (e) {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: gL10n?.data_reset_failed_code(e.code) ??
            '重置失败（${e.code}），原数据未变，请重试。',
          lastFailure: VaultFailureKind.meta,
        );
        return RecoveryResetOutcome.failed;
      }
      // 原子写成功后才切换状态；写失败保留旧 meta 与可用恢复密钥。
      // 恢复密钥重置同时解除连续失败锁定：清零 fail_count 并移除 fail_locked
      //（Rust resetPassword 已重置计数，这里显式清理锁定标记，保证语义完整可测）。
      String sealed;
      try {
        sealed = await _sealAndWriteMeta(_clearedFailState(newMeta));
      } catch (_) {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: gL10n?.data_reset_failed_write_meta ??
            '重置失败：无法写入保险箱元数据，原数据未变，请重试。',
          lastFailure: VaultFailureKind.other,
        );
        return RecoveryResetOutcome.failed;
      }
      final bool wasLocked = _failLockedNow(meta);
      state = VaultState(
        phase: VaultPhase.unlocked,
        metaJson: sealed,
        handle: handle,
        lastFailure: VaultFailureKind.none,
      );
      handle = null; // 会话归 state 所有。
      await _resetGuardAfterSuccess();
      if (wasLocked) {
        unawaited(SecurityLog.append('fail_lock_released'));
      }
      return RecoveryResetOutcome.success;
    } finally {
      if (handle != null) _closeQuietly(handle);
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
      secret?.wipe();
    }
  }

  /// 恢复/重置路径专用：清零 `fail_count` 并移除 `fail_locked`（解除连续失败锁定）。
  static String _clearedFailState(String metaJson) {
    try {
      final Map<String, dynamic> map = Map<String, dynamic>.from(
        jsonDecode(metaJson) as Map<String, dynamic>,
      );
      map['fail_count'] = 0;
      map.remove('fail_locked');
      return jsonEncode(map);
    } catch (_) {
      return metaJson;
    }
  }

  /// 修改主密码（App 内改密，docs/01 §3）：Rust 重包裹 VMK → 新 meta 原子写回。
  /// 会话句柄不变（VMK 未换，仅换包装）；旧密码错误返回 false 并置 lastError。
  Future<bool> changePassword(String oldPassword, String newPassword) async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: gL10n?.data_change_password_not_unlocked ??
            '仅解锁状态可修改主密码');
      return false;
    }
    // 控制器兜底：绕过 UI 直接调用也必须经过完整新密码策略 + 新旧不同拒绝；
    // 先策略、后 Rust 验旧（弱新密码不进入 Argon2、不写盘）。旧密码本身不应用新策略。
    final MasterPasswordPolicyResult policy = evaluateNewMasterPassword(
      newPassword,
      label: '新密码',
    );
    if (!policy.accepted) {
      state = state.copyWith(lastError: policy.message);
      return false;
    }
    if (newPassword == oldPassword) {
      state = state.copyWith(lastError: gL10n?.data_new_password_same_as_old ??
            '新密码与原密码相同（拒绝，换一个新密码）');
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
    Uint8List? hSecret;
    try {
      final String newMeta;
      if (_isV2Meta(meta)) {
        // v2：取同一 meta 的 hardware_slot → Keystore 解出真实 H → v2 改密。
        // H / hardware_slot / vault_id / 恢复槽不变；只重写密码槽与新盐。
        final ({String vaultId, String nonce, String ct})? slot =
            _readHardwareSlot(meta);
        if (slot == null) {
          _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
          return false;
        }
        try {
          hSecret = await _hardware.unwrap(
            slot.vaultId,
            nonceHex: slot.nonce,
            ctHex: slot.ct,
          );
        } on HardwareKeyException catch (e) {
          final ({VaultFailureKind kind, String message}) f = _hardwareFailure(
            e.kind,
          );
          _setUnlockFailure(f.kind, f.message);
          unawaited(
            SecurityLog.append('change_password_hardware_${e.kind.name}'),
          );
          return false;
        }
        final Uint8List hs = hSecret;
        newMeta = await _kdf<String>(
          () => _core.changePasswordV2Async(
            h,
            meta,
            hs,
            oldPassword,
            newPassword,
          ),
          () => _core.changePasswordV2(h, meta, hs, oldPassword, newPassword),
        );
      } else {
        newMeta = await _kdf<String>(
          () => _core.changePasswordAsync(h, meta, oldPassword, newPassword),
          () => _core.changePassword(h, meta, oldPassword, newPassword),
        );
      }
      final String sealed = await _sealAndWriteMeta(newMeta);
      state = state.copyWith(
        busy: false,
        metaJson: sealed,
        lastFailure: VaultFailureKind.none,
      );
      return true;
    } on CbxPolicyViolation {
      state = state.copyWith(busy: false, lastError: gL10n?.data_reset_password_conflict ??
            '新主密码不能与胁迫密码或删除密码相同');
      return false;
    } on CbxBadPassword catch (_) {
      // v2 下 old 命中 duress/delete 也走这里（CbxDuress/CbxDelete 同属 CbxException）；
      // 改密对话框里输入这些密码只报“原密码错误”，不销毁、不进诱饵。
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_old_password_wrong ?? '原密码错误',
        lastFailure: VaultFailureKind.badPassword,
      );
      return false;
    } on CbxDuress {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_old_password_wrong ?? '原密码错误',
        lastFailure: VaultFailureKind.badPassword,
      );
      return false;
    } on CbxDelete {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_old_password_wrong ?? '原密码错误',
        lastFailure: VaultFailureKind.badPassword,
      );
      return false;
    } on CbxHardwareRequired {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareUnavailable,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxHardwareMismatch {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareInvalid,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: gL10n?.data_change_failed_code(e.code) ??
            '修改失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: gL10n?.data_change_failed ?? '修改失败');
      return false;
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 导出「硬件解绑」备份 meta（CBBX 备份内嵌用，见 Rust `cbx_meta_export_unbound`）：
  /// 用当前会话 VMK + [password] 生成无 H 的 v1 兼容密码槽，返回解绑 meta JSON。
  ///
  /// 备份文件只由主密码保护（不含硬件绑定）：换机 / 清除数据 / 本机硬件密钥失效后
  /// 主密码可直接恢复整库；恢复后首次主密码解锁由既有 v1→v2 自动迁移（
  /// [_tryMigrateV1ToV2]）重建硬件绑定。主密码错抛 [CbxBadPassword]；v2 meta 需要
  /// 本机 H 验证主密码（缺失/失效抛 [CbxHardwareRequired]）；仅解锁状态可调用。
  /// 注意：`fail_count` 随解绑 meta 保留（推导兜底继续生效）；meta 中 Rust 结构
  /// 未建模的扩展字段不随备份保留。
  Future<String> exportUnboundMeta(String password) async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(
        lastError: gL10n?.data_export_not_unlocked ??
            '仅解锁状态可导出备份',
      );
      throw StateError(
      gL10n?.data_export_not_unlocked ?? '仅解锁状态可导出备份',
    );
    }
    if (password.isEmpty) {
      state = state.copyWith(
        lastError: gL10n?.data_enter_master_password ?? '请输入主密码',
      );
      throw ArgumentError.value(password, 'password', '不能为空');
    }
    state = state.copyWith(busy: true, clearError: true);
    Uint8List? hSecret;
    try {
      // v2 meta 需真实 H 验证主密码；v1 / 解绑 meta 走 v1 槽验证（无需 H）。
      if (_isV2Meta(meta)) {
        final ({String vaultId, String nonce, String ct})? slot =
            _readHardwareSlot(meta);
        if (slot == null) {
          _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
          throw CbxException(10, kErrMeta);
        }
        try {
          hSecret = await _hardware.unwrap(
            slot.vaultId,
            nonceHex: slot.nonce,
            ctHex: slot.ct,
          );
        } on HardwareKeyException catch (e) {
          final ({VaultFailureKind kind, String message}) f = _hardwareFailure(
            e.kind,
          );
          _setUnlockFailure(f.kind, f.message);
          unawaited(
            SecurityLog.append('export_backup_hardware_${e.kind.name}'),
          );
          throw CbxHardwareRequired();
        }
      }
      final Uint8List? hs = hSecret;
      final String unbound = await _kdf<String>(
        () => _core.exportUnboundMetaAsync(
          h,
          meta,
          password,
          hwSecret: hs,
        ),
        () => _core.exportUnboundMeta(h, meta, password, hwSecret: hs),
      );
      state = state.copyWith(busy: false);
      return unbound;
    } on CbxBadPassword {
      state = state.copyWith(
        busy: false,
        lastError: kErrBadPassword,
        lastFailure: VaultFailureKind.badPassword,
      );
      rethrow;
    } catch (_) {
      if (state.busy) state = state.copyWith(busy: false);
      rethrow;
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 关闭会话（Rust 侧 volatile 清零密钥）并回到锁定态。
  void lock() {
    final bool wasUnlocked = state.phase == VaultPhase.unlocked;
    final int? h = state.handle;
    if (h != null) _core.close(h);
    final String? meta = state.metaJson;
    state = meta == null
        ? const VaultState(phase: VaultPhase.noVault)
        : VaultState(phase: VaultPhase.locked, metaJson: meta);
    if (wasUnlocked) _rebindGuardOnLock();
  }

  /// 同设备「恢复备份」后修复 unbound meta 的完整性标记；在 [reloadFromDisk]
  /// 之后、锁屏解锁前调用。精确签名：`Future<void> reconcileRestoredMeta()`。
  ///
  /// 生产备份（`exportUnboundMeta`）导出的 `vault.meta` 是 schema=1、无 `meta_tag`
  /// 的解绑形态；同设备恢复时 Keystore 的 meta-integrity 别名仍在，
  /// [VaultMetaIntegrityService.verify] 会把「无 tag 但别名存在」判为 mismatch。
  /// 本方法仅在本机确有该别名、当前 meta 无 tag、且盘上内容与内存状态一致时，
  /// 复用 [_sealAndWriteMeta]（Keystore 签名 + 原子写回 `vault.meta`）补签。
  /// 不适用（无 meta / 已有 tag / 无别名 / 内容不一致 / 任何异常）一律 no-op，
  /// 不抛异常；备份文件本身（unbound meta）从不被修改。
  Future<void> reconcileRestoredMeta() async {
    try {
      final String? meta = state.metaJson;
      if (meta == null) return;
      final Map<String, dynamic>? map = _metaMapOf(meta);
      if (map == null) return;
      final Object? rawTag = map['meta_tag'];
      if (rawTag is String && rawTag.isNotEmpty) return;
      final bool? hasKey = await SecurityBridge.instance.hasMetaIntegrityKey();
      if (hasKey != true) return;
      // 只在本机盘上的 meta 仍是内存中这一份时才写回，避免覆盖并发更新/恢复失败。
      final String? disk = await _readMetaFromDisk();
      if (disk != meta) return;
      final String sealed = await _sealAndWriteMeta(meta);
      if (state.metaJson == meta) {
        state = state.copyWith(metaJson: sealed);
      }
    } catch (_) {
      // 不适用或落盘失败：no-op（不抛异常、不改变当前解锁流程）。
    }
  }

  Future<String?> _readMetaFromDisk() async {
    try {
      String? dir = _dirPath;
      if (dir == null) {
        final Future<Directory>? pending = _dirFuture;
        if (pending == null) return null;
        dir = (await pending).path;
        _dirPath = dir;
      }
      final File f = File('$dir/vault.meta');
      if (!await f.exists()) return null;
      return await f.readAsString();
    } catch (_) {
      return null;
    }
  }

  /// 重新从磁盘读取 vault.meta（备份恢复后 / 销毁后）：关闭旧会话并回到 locked / noVault。
  Future<void> reloadFromDisk() async {
    final int? h = state.handle;
    if (h != null) {
      try {
        _core.close(h);
      } catch (_) {}
    }
    if (!_isMobile) {
      final String path =
          _dirPath ??
          debugDesktopVaultRootOverride ??
          '${Directory.systemTemp.path}/cipher_shield_test_vault';
      final File f = File('$path/vault.meta');
      await _reloadGuard();
      if (f.existsSync()) {
        final String metaJson = f.readAsStringSync();
        await _checkIntegrity(metaJson);
        state = VaultState(phase: VaultPhase.locked, metaJson: metaJson);
      } else {
        state = const VaultState(phase: VaultPhase.noVault);
      }
      return;
    }
    try {
      final String dir = _dirPath ?? (await _dirFuture!).path;
      _dirPath = dir;
      final File f = File('$dir/vault.meta');
      await _reloadGuard();
      if (await f.exists()) {
        final String metaJson = await f.readAsString();
        await _checkIntegrity(metaJson);
        state = VaultState(
          phase: VaultPhase.locked,
          metaJson: metaJson,
        );
      } else {
        state = const VaultState(phase: VaultPhase.noVault);
      }
    } catch (_) {
      state = const VaultState(phase: VaultPhase.noVault);
    }
  }
}

/// 改密输入校验（纯函数，UI 与单测共用）：返回错误文案；null 表示通过。
/// 两次输入一致性/非空在 UI 层完成，此处统一口径便于测试。
String? validatePasswordChange({
  required String oldPassword,
  required String newPassword,
  required String confirmPassword,
}) {
  if (oldPassword.isEmpty) {
    return gL10n?.data_enter_old_password ?? '请输入原密码';
  }
  if (newPassword.isEmpty) {
    return gL10n?.data_enter_new_password ?? '请输入新密码';
  }
  // 新密码走完整硬策略（不再是“仅 12 位”）；原密码不应用新策略（旧 8–11 位可继续改密）。
  final MasterPasswordPolicyResult policy = evaluateNewMasterPassword(
    newPassword,
    label: '新密码',
  );
  if (!policy.accepted) return policy.message;
  if (newPassword != confirmPassword) {
    return gL10n?.data_password_mismatch ?? '两次输入的新密码不一致';
  }
  if (newPassword == oldPassword) {
    return gL10n?.data_new_password_same_as_old ??
        '新密码与原密码相同（拒绝，换一个新密码）';
  }
  return null;
}

final NotifierProvider<VaultController, VaultState> vaultControllerProvider =
    NotifierProvider<VaultController, VaultState>(VaultController.new);

/// 失败计数/锁定旁路状态存储注入点（默认 null → Android 用 Keystore-HMAC 文件，
/// 其它宿主用内存实现）。专属测试可 override 为 FileVaultFailGuardStore + fake signer。
final Provider<VaultFailGuardStore?> vaultFailGuardStoreProvider =
    Provider<VaultFailGuardStore?>((ref) => null);

/// 测试专用：为 true 时桌面/测试宿主也走 `CbxCore.*Async`（worker isolate）路径，
/// 用于验证生产 Android 的异步 KDF 接线。生产请保持 false。
bool debugForceAsyncKdf = false;
