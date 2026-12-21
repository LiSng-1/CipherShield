import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../bridge/cbx_core.dart';
import '../security/account_deletion.dart';
import '../security/fail_policy.dart';
import '../security/hardware_key_store.dart';
import '../security/password_policy.dart';
import '../security/secure_erase.dart';
import '../security/security_log.dart';
import '../security/tamper_response.dart';
import '../security/tamper_runtime.dart';
import '../security/tamper_strike.dart';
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
  standard(256 * 1024, 4, 2, '标准档'),
  low(32 * 1024, 3, 1, '低配档');

  const KdfTier(this.mKib, this.t, this.p, this.label);
  final int mKib;
  final int t;
  final int p;
  final String label;
}

/// 测试专用钩子（`flutter test` 宿主）：覆盖桌面分支的保险库根目录。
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

  // ---- 失败/提示文案（§7.11；测试直接引用这些常量） ----
  static const String kErrBadPassword = '密码错误';
  static const String kErrLocked = '尝试次数过多，账户已锁定，请用恢复密钥重置。数据未被删除。';
  static const String kErrMeta = '保险箱元数据异常或版本不受支持，请用恢复密钥恢复。';
  static const String kErrHardwareMissing =
      '本机硬件密钥不存在或已失效，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机（数据不会丢失）。';
  static const String kErrHardwareInvalid =
      '本机硬件密钥与保险箱不匹配，无法用主密码解锁。请用恢复密钥重置主密码并重新绑定本机。';
  static const String kErrHardwareUnavailable =
      '本机硬件密钥服务暂时不可用，请稍后重试；若持续失败，请用恢复密钥重置主密码。';
  static const String kErrCreateHardware =
      '无法创建本机硬件密钥（Keystore 不可用），未创建保险箱；请重启设备后重试。';
  static const String kErrRecoveryOnlyHint = '当前可先用恢复密钥进入并导出数据。';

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
    final String base = switch (kind) {
      HardwareKeyErrorKind.missing => kErrHardwareMissing,
      HardwareKeyErrorKind.invalid => kErrHardwareInvalid,
      _ => kErrHardwareUnavailable,
    };
    return (
      kind: VaultFailureKind.hardware,
      message: recovery ? '$base$kErrRecoveryOnlyHint' : base,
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
      final File f = File('${dir.path}/vault.meta');
      if (await f.exists()) {
        state = VaultState(
          phase: VaultPhase.locked,
          metaJson: await f.readAsString(),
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
    try {
      return await _integrity.verify(metaJson);
    } catch (_) {
      return VaultMetaIntegrity.unavailable;
    }
  }

  /// 标记异常只警告/记日志，绝不影响 Rust 的密码验证结果。
  void _flagIntegrityMismatch() {
    if (_integrityAlerted) return;
    _integrityAlerted = true;
    startupTamperWarning.value = '保险箱元数据完整性校验异常：文件可能被修改，已记录安全日志';
    unawaited(SecurityLog.append('meta_integrity_mismatch'));
  }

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
    final created = _core.createVault(duressPassword, mKib: mKib, t: t, p: p);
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
        return _core.unlock(await f.readAsString(), duressPassword);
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
        final created = _core.createVault(
          password,
          mKib: tier.mKib,
          t: tier.t,
          p: tier.p,
        );
        final String metaWithRecovery = _core.addRecoverySlot(
          created.handle,
          created.metaJson,
          recoveryKey,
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
      final created = _core.createVaultV2(
        password,
        vaultId,
        secret.h,
        secret.slotJson,
        mKib: tier.mKib,
        t: tier.t,
        p: tier.p,
      );
      handle = created.handle;
      final String metaWithRecovery = _core.addRecoverySlot(
        created.handle,
        created.metaJson,
        recoveryKey,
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
    } catch (e) {
      if (handle != null) _closeQuietly(handle);
      // createSecret 失败已写入友好文案；其它失败也不把底层异常直接展示到 UI。
      if (state.lastError == null || state.lastError!.isEmpty) {
        state = state.copyWith(
          busy: false,
          lastError: '创建保险箱失败，未写入任何数据；请重试。',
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
    // 连续失败处置（锁定档）已锁定：正常主密码也不再校验/计数（防继续猜、防 Oracle），
    // 只能走恢复密钥重置（recoverAndResetPassword）解除。
    if (_failLockedNow(meta)) {
      _setUnlockFailure(VaultFailureKind.locked, kErrLocked);
      return false;
    }
    state = state.copyWith(
      busy: true,
      clearError: true,
      lastFailure: VaultFailureKind.none,
    );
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
      final int h = _core.unlock(meta, password);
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
    } on CbxException {
      // 结构/版本/降级标记等：不计数、不写盘、不进入诱饵；提示用恢复密钥恢复。
      _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
      return false;
    }
  }

  /// v2 解锁：先纯 Rust `precheck`（delete→duress，零 Keystore 调用），再取 H 并解 v2 槽。
  Future<bool> _unlockV2(String meta, String password) async {
    // (A) 快捷判定：必须在任何硬件操作（含 meta_tag 校验）之前。
    try {
      _core.precheckPassword(meta, password);
    } on CbxDelete {
      // 删除密码：即便 H 缺失/损坏也能命中；全量销毁真实主账号（见 docs/14）。
      await _handleDeletePassword();
      return true;
    } on CbxDuress {
      // 胁迫密码：即便 H 缺失/损坏也能命中；只打开 v1 诱饵库，真实槽绝不打开。
      final int? dh = await _openDecoyVault(password, meta);
      state = VaultState(
        phase: VaultPhase.decoy,
        metaJson: meta,
        handle: dh,
        lastFailure: VaultFailureKind.none,
      );
      return true;
    } on CbxException {
      // precheck 的结构错误（宽松解析失败等）：不计数、不进入诱饵、不写盘。
      _setUnlockFailure(VaultFailureKind.meta, kErrMeta);
      return false;
    }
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
        final int h = _core.unlockV2(meta, password, hSecret);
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
      } on CbxException catch (e) {
        // 结构/降级/会话异常：不计数、不写盘。
        _setUnlockFailure(VaultFailureKind.meta, '解锁失败（${e.code}），请用恢复密钥恢复。');
        return false;
      }
    } finally {
      if (hSecret != null) hSecret.fillRange(0, hSecret.length, 0);
    }
  }

  /// 普通错误主密码（v1/v2 共用）：仅可信/absent 标记才持久化 fail_count，达阈值触发既有自毁。
  Future<void> _handleBadPassword(
    String meta,
    VaultMetaIntegrity integrity,
  ) async {
    unawaited(SecurityLog.append('unlock_failed'));
    String failedMeta = meta;
    // 完整性异常时绝不能把被改过的 meta 自增后再请 Keystore 签名（签名预言机）；
    // 只有当前标记可信（valid）或旧库首次标记（absent）才持久化失败次数。
    if (integrity == VaultMetaIntegrity.valid ||
        integrity == VaultMetaIntegrity.absent) {
      try {
        final Map<String, dynamic> map = Map<String, dynamic>.from(
          jsonDecode(meta) as Map<String, dynamic>,
        );
        final int old = (map['fail_count'] as num?)?.toInt() ?? 0;
        map['fail_count'] = old + 1;
        failedMeta = await _sealAndWriteMeta(jsonEncode(map));
      } catch (_) {
        failedMeta = meta;
      }
    }
    state = state.copyWith(
      busy: false,
      lastError: kErrBadPassword,
      lastFailure: VaultFailureKind.badPassword,
      metaJson: failedMeta,
    );
    // 连续失败处置（三档：failPolicy + 处置阈值 selfDestructThreshold）：
    // - lock（默认/推荐）：达阈值 → 写入签名保护的 `fail_locked` 锁定账户，
    //   主密码拒绝解锁、数据不销毁（防"故意输错密码销毁数据"的 DoS）；
    // - lockAndDestroy：达阈值 → crypto-shred 整库（旧「连续失败自毁」行为，
    //   与 TamperStrike 的确凿类同一执行端）；
    // - delayOnly：不锁不毁，仅由解锁延迟累加减慢猜解。
    final FailPolicy policy = failPolicyFrom(
      ref.read(settingsProvider).failPolicy,
    );
    final int threshold = ref.read(settingsProvider).selfDestructThreshold;
    if (threshold > 0 && failCount >= threshold) {
      switch (policy) {
        case FailPolicy.lock:
          await _enterFailLocked(failedMeta);
        case FailPolicy.lockAndDestroy:
          await TamperResponse.destroy(
            TamperDecision(
              TamperAction.destroy,
              signature: 'unlock_failures:$threshold',
              strikes: threshold,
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
      final String migrated = _core.enableHardware(
        handle,
        meta,
        password,
        secret.h,
        secret.slotJson,
        newVaultId,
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

  /// vault.meta 中记录的连续解锁失败次数（A2；体验层限速数据）。
  int get failCount {
    final String? meta = state.metaJson;
    if (meta == null) return 0;
    try {
      final Object? decoded = jsonDecode(meta);
      if (decoded is Map) return (decoded['fail_count'] as num?)?.toInt() ?? 0;
    } catch (_) {
      // 损坏的 meta 按 0 处理（真正解锁时由 Rust 报错）
    }
    return 0;
  }

  /// 当前是否处于「连续失败锁定」态（UI 锁屏页据此展示锁定界面）。
  bool get isFailLocked {
    final String? meta = state.metaJson;
    return meta != null && _failLockedNow(meta);
  }

  /// 锁定态判定（双保险，防绕过）：
  /// 1. meta 中签名保护的 `fail_locked == true` 显式标记（meta_tag canonical 覆盖，
  ///    篡改/剥离会被完整性校验发现）；
  /// 2. 推导兜底：锁定档 + `fail_count >= 处置阈值`（fail_count 同样在 meta_tag
  ///    canonical 保护下）——即使标记字段被清掉，只要失败计数仍在即维持锁定。
  /// 二者任一成立即锁定；清数据/卸载重装不会带来"数据仍在但锁定被绕过"的状态。
  bool _failLockedNow(String meta) {
    final Map<String, dynamic>? map = _metaMapOf(meta);
    if (map == null) return false;
    if (map['fail_locked'] == true) return true;
    final FailPolicy policy = failPolicyFrom(
      ref.read(settingsProvider).failPolicy,
    );
    if (policy != FailPolicy.lock) return false;
    final int threshold = ref.read(settingsProvider).selfDestructThreshold;
    return threshold > 0 && failCount >= threshold;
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
      state = state.copyWith(lastError: '仅解锁状态可设置胁迫密码');
      return false;
    }
    if (password.runes.length < kMinDuressPasswordLength) {
      state = state.copyWith(lastError: '胁迫密码至少 $kMinDuressPasswordLength 位');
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
        newMeta = _core.setDuressV2(meta, hSecret, password);
      } else {
        newMeta = _core.setDuress(meta, password);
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
      state = state.copyWith(busy: false, lastError: '胁迫密码不能与主密码或删除密码相同');
      return false;
    } on CbxHardwareRequired {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareUnavailable,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: '设置失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: '设置失败');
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
      state = state.copyWith(lastError: '仅解锁状态可设置删除密码');
      return false;
    }
    if (password.runes.length < kMinDuressPasswordLength) {
      state = state.copyWith(lastError: '删除密码至少 $kMinDuressPasswordLength 位');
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
        newMeta = _core.setDeleteV2(meta, hSecret, password);
      } else {
        newMeta = _core.setDelete(meta, password);
      }
      final String sealed = await _sealAndWriteMeta(newMeta);
      state = state.copyWith(busy: false, metaJson: sealed);
      return true;
    } on CbxPolicyViolation {
      state = state.copyWith(busy: false, lastError: '删除密码不能与主密码或胁迫密码相同');
      return false;
    } on CbxHardwareRequired {
      state = state.copyWith(
        busy: false,
        lastError: kErrHardwareUnavailable,
        lastFailure: VaultFailureKind.hardware,
      );
      return false;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: '设置失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: '设置失败');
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
      state = state.copyWith(lastError: '仅解锁状态可清除删除密码');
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
      state = state.copyWith(busy: false, lastError: '关闭失败（${e.code}）');
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: '关闭失败');
      return false;
    }
  }

  /// 关闭/清除胁迫密码（真实库）。旧密码只成为普通错误密码，不影响 VMK。
  Future<bool> clearDuressPassword() async {
    final String? meta = state.metaJson;
    final int? h = state.handle;
    if (meta == null || h == null || state.phase != VaultPhase.unlocked) {
      state = state.copyWith(lastError: '仅解锁状态可清除胁迫密码');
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
      state = state.copyWith(busy: false, lastError: '关闭失败（${e.code}）');
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: '关闭失败');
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
      final int h = _core.unlockWithRecovery(meta, recoveryKey);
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
      return true;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: e is CbxBadPassword ? '恢复密钥无效' : '恢复失败（${e.code}）',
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
      handle = _core.unlockWithRecovery(meta, recoveryKey);
    } on CbxBadPassword {
      state = state.copyWith(
        busy: false,
        lastError: '恢复密钥无效',
        lastFailure: VaultFailureKind.badPassword,
      );
      return RecoveryResetOutcome.invalidRecoveryKey;
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: '恢复失败（${e.code}），请确认备份/元数据未损坏。',
        lastFailure: VaultFailureKind.meta,
      );
      return RecoveryResetOutcome.failed;
    } catch (_) {
      state = state.copyWith(
        busy: false,
        lastError: '恢复失败，请重试。',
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
        newMeta = _core.resetPassword(
          handle,
          meta,
          newPassword,
          hwSecret: hSecret,
          hardwareSlotJson: secret?.slotJson,
          newVaultId: secret != null ? targetVaultId : null,
        );
      } on CbxPolicyViolation {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: '新主密码不能与胁迫密码或删除密码相同',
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
      } on CbxException catch (e) {
        _closeQuietly(handle);
        handle = null;
        state = state.copyWith(
          busy: false,
          lastError: '重置失败（${e.code}），原数据未变，请重试。',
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
          lastError: '重置失败：无法写入保险箱元数据，原数据未变，请重试。',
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
      state = state.copyWith(lastError: '仅解锁状态可修改主密码');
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
      state = state.copyWith(lastError: '新密码与原密码相同（拒绝，换一个新密码）');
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
        newMeta = _core.changePasswordV2(
          h,
          meta,
          hSecret,
          oldPassword,
          newPassword,
        );
      } else {
        newMeta = _core.changePassword(h, meta, oldPassword, newPassword);
      }
      final String sealed = await _sealAndWriteMeta(newMeta);
      state = state.copyWith(
        busy: false,
        metaJson: sealed,
        lastFailure: VaultFailureKind.none,
      );
      return true;
    } on CbxPolicyViolation {
      state = state.copyWith(busy: false, lastError: '新主密码不能与胁迫密码或删除密码相同');
      return false;
    } on CbxBadPassword catch (_) {
      // v2 下 old 命中 duress/delete 也走这里（CbxDuress/CbxDelete 同属 CbxException）；
      // 改密对话框里输入这些密码只报“原密码错误”，不销毁、不进诱饵。
      state = state.copyWith(
        busy: false,
        lastError: '原密码错误',
        lastFailure: VaultFailureKind.badPassword,
      );
      return false;
    } on CbxDuress {
      state = state.copyWith(
        busy: false,
        lastError: '原密码错误',
        lastFailure: VaultFailureKind.badPassword,
      );
      return false;
    } on CbxDelete {
      state = state.copyWith(
        busy: false,
        lastError: '原密码错误',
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
    } on CbxException catch (e) {
      state = state.copyWith(
        busy: false,
        lastError: '修改失败（${e.code}）',
        lastFailure: VaultFailureKind.meta,
      );
      return false;
    } catch (_) {
      state = state.copyWith(busy: false, lastError: '修改失败');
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
      state = state.copyWith(lastError: '仅解锁状态可导出备份');
      throw StateError('仅解锁状态可导出备份');
    }
    if (password.isEmpty) {
      state = state.copyWith(lastError: '请输入主密码');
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
      final String unbound = _core.exportUnboundMeta(
        h,
        meta,
        password,
        hwSecret: hSecret,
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
    final int? h = state.handle;
    if (h != null) _core.close(h);
    final String? meta = state.metaJson;
    state = meta == null
        ? const VaultState(phase: VaultPhase.noVault)
        : VaultState(phase: VaultPhase.locked, metaJson: meta);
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
      state = f.existsSync()
          ? VaultState(phase: VaultPhase.locked, metaJson: f.readAsStringSync())
          : const VaultState(phase: VaultPhase.noVault);
      return;
    }
    try {
      final String dir = _dirPath ?? (await _dirFuture!).path;
      _dirPath = dir;
      final File f = File('$dir/vault.meta');
      if (await f.exists()) {
        state = VaultState(
          phase: VaultPhase.locked,
          metaJson: await f.readAsString(),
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
  if (oldPassword.isEmpty) return '请输入原密码';
  if (newPassword.isEmpty) return '请输入新密码';
  // 新密码走完整硬策略（不再是“仅 12 位”）；原密码不应用新策略（旧 8–11 位可继续改密）。
  final MasterPasswordPolicyResult policy = evaluateNewMasterPassword(
    newPassword,
    label: '新密码',
  );
  if (!policy.accepted) return policy.message;
  if (newPassword != confirmPassword) return '两次输入的新密码不一致';
  if (newPassword == oldPassword) return '新密码与原密码相同（拒绝，换一个新密码）';
  return null;
}

final NotifierProvider<VaultController, VaultState> vaultControllerProvider =
    NotifierProvider<VaultController, VaultState>(VaultController.new);
