// Vault/安全层修复专项测试（A/B/C/D）：
// A. 失败锁定后 delete/duress 逃生路径仍可用（v1 + v2；普通主密码仍 locked 且不计数）；
// B. meta_tag mismatch 时失败计数/锁定仍生效（受保护旁路状态），密码解锁不受影响、
//    不误销毁；篡改未签名的 failPolicy/threshold 无法削弱绑定策略；
// C. 同设备恢复 unbound meta：reconcileRestoredMeta() 补签、不适用 no-op；
// D. 错误码 18 → CbxHardwareMismatch（CbxException 子类）。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/hardware_key_store.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/vault_fail_guard.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_fail_guard_signer.dart';
import 'support/fake_hardware_key_store.dart';
import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Directory _guardDir() => Directory('${isolatedVaultParent.path}/vault_guard');

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

File _metaFile() => File('${_vaultDir().path}/vault.meta');

FileVaultFailGuardStore _guardStore([FakeFailGuardSigner? signer]) =>
    FileVaultFailGuardStore(
      File('${_guardDir().path}/fail_guard.json'),
      signer: signer ?? FakeFailGuardSigner(),
    );

/// Windows 上未完成的异步写可能短暂占用文件；删除目录失败时重试。
Future<void> _cleanDir(Directory d) async {
  for (int i = 0; i < 40; i++) {
    try {
      if (await d.exists()) await d.delete(recursive: true);
      return;
    } catch (_) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeMetaTagHmac hmac;

  setUp(() async {
    startIsolatedVault('vault_escape_guard');
    for (final Directory d in <Directory>[
      _vaultDir(),
      Directory('${_vaultDir().path}_decoy'),
      _guardDir(),
    ]) {
      await _cleanDir(d);
    }
    hmac = FakeMetaTagHmac();
    messenger.setMockMethodCallHandler(_security, hmac.handle);
    startupTamperWarning.value = null;
    debugForceAsyncKdf = false;
  });

  tearDown(() {
    endIsolatedVault();
    messenger.setMockMethodCallHandler(_security, null);
    startupTamperWarning.value = null;
    debugForceAsyncKdf = false;
    for (final Directory d in <Directory>[
      _vaultDir(),
      Directory('${_vaultDir().path}_decoy'),
      _guardDir(),
    ]) {
      try {
        if (d.existsSync()) d.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  ProviderContainer newContainer({
    VaultFailGuardStore? guard,
    HardwareKeyStore? hardware,
  }) {
    final ProviderContainer c = ProviderContainer(
      overrides: [
        if (guard != null)
          vaultFailGuardStoreProvider.overrideWithValue(guard),
        if (hardware != null)
          hardwareKeyStoreProvider.overrideWithValue(hardware),
      ],
    );
    addTearDown(() async {
      final VaultState s = c.read(vaultControllerProvider);
      if (s.handle != null) c.read(vaultControllerProvider.notifier).lock();
      c.dispose();
      // 等 lock() 里 fire-and-forget 的旁路状态写入结束，避免污染下一个测试。
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    return c;
  }

  Future<void> setPolicy(
    ProviderContainer container,
    String policy,
    int threshold,
  ) async {
    await container.read(settingsProvider.notifier).set((AppSettings s) {
      s.failPolicy = policy;
      s.selfDestructThreshold = threshold;
    });
  }

  /// 真实 DLL 直接生成快速 v1 库（1024/1/1）落盘，可带 duress/delete，带有效 meta_tag。
  ({String meta, String recovery}) seedV1({
    String password = 'initial-pass-123',
    String? duress,
    String? delete,
  }) {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault(password, mKib: 1024, t: 1, p: 1);
    final String recovery = core.generateRecoveryKey();
    String meta = core.addRecoverySlot(created.handle, created.metaJson, recovery);
    if (duress != null) meta = core.setDuress(meta, duress);
    if (delete != null) meta = core.setDelete(meta, delete);
    core.close(created.handle);
    final String tagged = tagVaultMeta(meta);
    File('${dir.path}/vault.meta').writeAsStringSync(tagged);
    return (meta: tagged, recovery: recovery);
  }

  /// 真实 DLL + fake 硬件密钥 store 生成快速 v2 库落盘（可带 duress/delete）。
  Future<({String meta, String recovery})> seedV2(
    FakeHardwareKeyStore fake, {
    String password = 'initial-pass-123',
    String? duress,
    String? delete,
  }) async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final String vaultId = core.generateVaultId();
    final HardwareSecret secret = await fake.createSecret(vaultId);
    final created = core.createVaultV2(
      password,
      vaultId,
      secret.h,
      secret.slotJson,
      mKib: 1024,
      t: 1,
      p: 1,
    );
    final String recovery = core.generateRecoveryKey();
    String meta = core.addRecoverySlot(created.handle, created.metaJson, recovery);
    if (duress != null) meta = core.setDuressV2(meta, secret.h, duress);
    if (delete != null) meta = core.setDeleteV2(meta, secret.h, delete);
    core.close(created.handle);
    secret.wipe();
    final String tagged = tagVaultMeta(meta);
    File('${dir.path}/vault.meta').writeAsStringSync(tagged);
    return (meta: tagged, recovery: recovery);
  }

  // =====================================================================
  // A. 失败锁定早退不能挡住 delete/duress 逃生
  // =====================================================================
  group('A 失败锁定后的逃生路径', () {
    test('v1：锁后 duress 进诱饵、delete 触发销毁；普通主密码仍 locked 且不计数（跨实例持久）', () async {
      seedV1(duress: 'duress-pass-999', delete: 'delete-pass-888');
      final ProviderContainer c1 = newContainer(guard: _guardStore());
      final VaultController ctl = c1.read(vaultControllerProvider.notifier);
      await setPolicy(c1, 'lock', 2);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.isFailLocked, isTrue);
      expect(ctl.failCount, 2);
      final String metaAfterLock = _metaFile().readAsStringSync();
      expect(_map(metaAfterLock)['fail_count'], 2);
      expect(_map(metaAfterLock)['fail_locked'], isTrue);

      // 锁定态下普通主密码：仍返回锁定错误、不解锁、不计数、不写盘。
      for (int i = 0; i < 3; i++) {
        expect(await ctl.unlock('initial-pass-123'), isFalse);
        final VaultState st = c1.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.locked);
        expect(st.lastError, VaultController.kErrLocked);
        expect(st.phase, VaultPhase.locked);
      }
      expect(ctl.failCount, 2, reason: '锁定态普通密码不得继续计数');
      expect(_metaFile().readAsStringSync(), metaAfterLock);

      // 新控制器实例（模拟重启）仍从受保护旁路状态看到锁定。
      final ProviderContainer c2 = newContainer(guard: _guardStore());
      final VaultController ctl2 = c2.read(vaultControllerProvider.notifier);
      expect(ctl2.isFailLocked, isTrue);
      expect(ctl2.failCount, 2);
      expect(await ctl2.unlock('initial-pass-123'), isFalse);
      expect(
        c2.read(vaultControllerProvider).lastFailure,
        VaultFailureKind.locked,
      );

      // 锁定态 + duress：仍进入独立诱饵库，真实库保持原样。
      expect(await ctl.unlock('duress-pass-999'), isTrue);
      VaultState st = c1.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.decoy);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(_metaFile().existsSync(), isTrue, reason: 'duress 不得销毁真实库');
      expect(
        _metaFile().readAsStringSync(),
        metaAfterLock,
        reason: 'duress 不得改写真实 meta',
      );

      // 回到锁定态（真实 meta 仍在）→ delete 仍能触发销毁。
      await ctl.reloadFromDisk();
      expect(ctl.isFailLocked, isTrue);
      expect(await ctl.unlock('delete-pass-888'), isTrue);
      st = c1.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.decoy);
      expect(st.metaJson, isNull);
      // 桌面测试路径：delete 只清理测试 vault 目录（含诱饵兄弟目录）。
      expect(_vaultDir().existsSync(), isFalse);
      expect(Directory('${_vaultDir().path}_decoy').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('v2：锁后即使 H 缺失，duress/delete 也能命中；普通主密码仍 locked 不计数', () async {
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      await seedV2(
        fake,
        duress: 'duress-pass-999',
        delete: 'delete-pass-888',
      );
      final ProviderContainer c = newContainer(
        guard: _guardStore(),
        hardware: fake,
      );
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 2);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.isFailLocked, isTrue);
      expect(ctl.failCount, 2);

      final int unwrapBefore = fake.unwrapCalls;
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastFailure, VaultFailureKind.locked);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);
      expect(ctl.failCount, 2, reason: '锁定态普通密码不得继续计数');
      expect(fake.unwrapCalls, unwrapBefore, reason: '锁定态普通密码不应解硬件槽');

      // H 别名丢失后依然可用 duress/delete 逃生（预检先于硬件/锁定）。
      fake.simulateKeyLost();
      expect(await ctl.unlock('duress-pass-999'), isTrue);
      expect(c.read(vaultControllerProvider).phase, VaultPhase.decoy);
      expect(fake.unwrapCalls, unwrapBefore, reason: 'duress 命中必须零硬件 unwrap');
      expect(_metaFile().existsSync(), isTrue);

      await ctl.reloadFromDisk();
      expect(ctl.isFailLocked, isTrue);
      expect(await ctl.unlock('delete-pass-888'), isTrue);
      expect(c.read(vaultControllerProvider).phase, VaultPhase.decoy);
      expect(c.read(vaultControllerProvider).metaJson, isNull);
      expect(_vaultDir().existsSync(), isFalse);
      expect(fake.unwrapCalls, unwrapBefore, reason: 'delete 命中必须零硬件 unwrap');
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  // =====================================================================
  // B. meta_tag mismatch 下的失败计数/策略防篡改
  // =====================================================================
  group('B 失败计数/锁定防篡改', () {
    test('剥离 meta_tag 后错误密码仍计数；正确密码仍可解锁、不误销毁、不签名被改 meta', () async {
      seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 3);

      // 模拟攻击者剥离 meta_tag（保留剩余字段）→ 仅凭缺失标签不能绕过计数。
      final Map<String, dynamic> stripped = _map(_metaFile().readAsStringSync())
        ..remove('meta_tag');
      final String strippedJson = jsonEncode(stripped);
      _metaFile().writeAsStringSync(strippedJson);
      await ctl.reloadFromDisk();

      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.failCount, 1);
      expect(
        _metaFile().readAsStringSync(),
        strippedJson,
        reason: 'mismatch 时绝不能把被篡改的 meta 交给 Keystore 签名',
      );
      expect(startupTamperWarning.value, contains('完整性校验异常'));

      // 未到阈值前：正确主密码仍能解锁（meta_tag 不是解锁因子），且不销毁数据。
      expect(await ctl.unlock('initial-pass-123'), isTrue);
      final VaultState unlocked = c.read(vaultControllerProvider);
      expect(unlocked.phase, VaultPhase.unlocked);
      expect(ctl.failCount, 0, reason: '成功解锁清零旁路计数');
      expect(_vaultDir().existsSync(), isTrue);
      // 成功后补签修复（现有语义）：新 meta_tag 有效。
      expect(
        await const VaultMetaIntegrityService().verify(
          _metaFile().readAsStringSync(),
        ),
        VaultMetaIntegrity.valid,
      );
      ctl.lock();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('篡改 meta_tag 后连续错误仍按旁路阈值锁定；重启后仍锁定；恢复密钥可解除', () async {
      final seeded = seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 3);
      final Map<String, dynamic> badTag = _map(_metaFile().readAsStringSync())
        ..['meta_tag'] =
            'ks-hmac-sha256:v1:${base64Encode(List<int>.filled(32, 0x5a))}';
      final String badTagJson = jsonEncode(badTag);
      _metaFile().writeAsStringSync(badTagJson);
      await ctl.reloadFromDisk();

      for (int i = 1; i <= 3; i++) {
        expect(await ctl.unlock('wrong-password-xx'), isFalse);
        expect(ctl.failCount, i);
      }
      expect(ctl.isFailLocked, isTrue);
      final VaultState lockedState = c.read(vaultControllerProvider);
      expect(lockedState.lastFailure, VaultFailureKind.badPassword);
      expect(
        _metaFile().readAsStringSync(),
        badTagJson,
        reason: '整个失败计数过程都不得给被篡改的 meta 签名',
      );
      expect(_vaultDir().existsSync(), isTrue, reason: '锁定档不销毁数据');

      // 普通主密码：仍 locked，不计数。
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);
      expect(ctl.failCount, 3);

      // 新控制器实例：仅凭受保护的旁路状态仍锁定（meta 仍是被篡改的）。
      final ProviderContainer c2 = newContainer(guard: _guardStore());
      final VaultController ctl2 = c2.read(vaultControllerProvider.notifier);
      await ctl2.reloadFromDisk();
      expect(ctl2.isFailLocked, isTrue);
      expect(ctl2.failCount, 3);
      expect(await ctl2.unlock('initial-pass-123'), isFalse);
      expect(
        c2.read(vaultControllerProvider).lastError,
        VaultController.kErrLocked,
      );

      // 恢复密钥重置仍可解除锁定并重绑定（既有逃生入口保持不变）。
      final RecoveryResetOutcome out = await ctl2.recoverAndResetPassword(
        recoveryKey: seeded.recovery,
        newPassword: 'new-master-pass-99',
      );
      expect(out, RecoveryResetOutcome.success);
      expect(ctl2.isFailLocked, isFalse, reason: '恢复重置清除旁路锁定闩锁');
      ctl2.lock();
      expect(await ctl2.unlock('new-master-pass-99'), isTrue);
      expect(
        c2.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('篡改 fail_count（调低/调高）都不能逃避锁定或单独锁死正确密码', () async {
      final seeded = seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 2);

      // 攻击者在尚未失败前把 fail_count 伪造成超大值（保留旧 tag → mismatch）：
      // 仅凭被篡改的 meta 计数不得锁死正确密码。
      final Map<String, dynamic> huge = _map(_metaFile().readAsStringSync())
        ..['fail_count'] = 9999;
      _metaFile().writeAsStringSync(jsonEncode(huge));
      await ctl.reloadFromDisk();
      expect(ctl.isFailLocked, isFalse, reason: 'mismatch 时 meta 的伪造高计数不可信');
      expect(ctl.failCount, 0);

      // 失败 1 次（旁路计数 1）；攻击者随后把 meta 的 fail_count 清零并删除 fail_locked。
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.failCount, 1);
      final Map<String, dynamic> lowered = _map(_metaFile().readAsStringSync())
        ..['fail_count'] = 0
        ..remove('fail_locked')
        ..['vault_id'] = 'v-tampered-mismatch';
      final String loweredJson = jsonEncode(lowered);
      _metaFile().writeAsStringSync(loweredJson);
      await ctl.reloadFromDisk();
      expect(ctl.isFailLocked, isFalse);
      expect(ctl.failCount, 1, reason: '清零 meta 计数后旁路计数仍在');

      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.failCount, 2);
      expect(ctl.isFailLocked, isTrue, reason: '达到受保护阈值仍必须锁定');
      expect(
        _metaFile().readAsStringSync(),
        loweredJson,
        reason: 'mismatch 时不得写回被篡改的 meta（fail_count 仍为 0）',
      );
      expect(_vaultDir().existsSync(), isTrue, reason: '锁定档不销毁数据');
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);

      // 即使把最初那对「有效 meta + 旧 tag」整对回滚，旁路锁定闩锁仍拒绝解锁。
      _metaFile().writeAsStringSync(seeded.meta);
      await ctl.reloadFromDisk();
      expect(ctl.isFailLocked, isTrue, reason: '整对回滚不能解除已持久化的锁定');
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('篡改未签名的 settings（delayOnly / 调大阈值）不能削弱已绑定的失败策略', () async {
      seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 2);
      expect(await ctl.unlock('wrong-password-xx'), isFalse); // 绑定 lock/2，计数 1

      // 攻击者只能改应用私有目录里的 settings.json（经 provider 模拟）：
      // 把策略改成 delayOnly、阈值调大，期望第 2 次失败仍按旧绑定锁定。
      await setPolicy(c, 'delayOnly', 100);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(
        ctl.isFailLocked,
        isTrue,
        reason: '受保护绑定 lock/2 严于被篡改的 delayOnly/100',
      );
      expect(ctl.failCount, 2);
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('同一策略下调大阈值不能逃避绑定阈值', () async {
      seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 2);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      await setPolicy(c, 'lock', 100);
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.isFailLocked, isTrue, reason: '生效阈值取更小正阈值: min(2, 100)=2');
      expect(ctl.failCount, 2);
      expect(await ctl.unlock('initial-pass-123'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('篡改 unlockFailDelayMs 清零不能缩短绑定延迟；成功解锁后按新设置重新绑定', () async {
      seedV1();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 5);
      await c.read(settingsProvider.notifier).set((AppSettings s) {
        s.unlockFailDelayMs = 5000;
      });
      expect(ctl.effectiveUnlockFailDelayMs, 5000);
      expect(await ctl.unlock('wrong-password-xx'), isFalse); // 绑定 delay=5000
      expect(ctl.effectiveUnlockFailDelayMs, 5000);
      await c.read(settingsProvider.notifier).set((AppSettings s) {
        s.unlockFailDelayMs = 0; // 未签名设置被篡改为无延迟
      });
      expect(
        ctl.effectiveUnlockFailDelayMs,
        5000,
        reason: '受保护绑定延迟取较大者，不能被清零',
      );
      // 合法用户成功解锁后，按当前设置重新绑定（延迟 0 生效）。
      expect(await ctl.unlock('initial-pass-123'), isTrue);
      expect(ctl.effectiveUnlockFailDelayMs, 0);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  // =====================================================================
  // C. 同设备恢复 unbound meta 的 reconcileRestoredMeta
  // =====================================================================
  group('C 恢复备份后的 meta 补签', () {
    test('reconcileRestoredMeta：同设备恢复未签名元数据 → 用本机 key 补签并原子写回，不修改备份入参', () async {
      // 用控制器建库（low 档）并导出 unbound meta（模拟生产备份内嵌的 vault.meta）。
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await ctl.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: ctl.generateRecoveryKey(),
      );
      final String unbound = await ctl.exportUnboundMeta('initial-pass-123');
      final Map<String, dynamic> unboundMap = _map(unbound);
      expect(unboundMap['schema'], 1);
      expect(unboundMap.containsKey('hardware_slot'), isFalse);
      expect(VaultMetaIntegrityService.readTag(unbound), isNull);

      // 同设备恢复：把 unbound meta 写回 vault.meta。
      _metaFile().writeAsStringSync(unbound);
      await ctl.reloadFromDisk();
      expect(c.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(VaultMetaIntegrityService.readTag(_metaFile().readAsStringSync()), isNull);
      // 关键：同设备 Keystore 别名仍在 → 无 tag 会被判 mismatch。
      expect(
        await const VaultMetaIntegrityService().verify(
          _metaFile().readAsStringSync(),
        ),
        VaultMetaIntegrity.mismatch,
      );

      await ctl.reconcileRestoredMeta();
      final String repaired = _metaFile().readAsStringSync();
      expect(VaultMetaIntegrityService.readTag(repaired), isNotNull);
      expect(
        await const VaultMetaIntegrityService().verify(repaired),
        VaultMetaIntegrity.valid,
      );
      expect(
        c.read(vaultControllerProvider).metaJson,
        repaired,
        reason: '状态里的 metaJson 也要更新为带 tag 的版本',
      );
      expect(unboundMap['meta_tag'], isNull, reason: '备份入参（unbound meta）不得被修改');
      expect(_map(repaired)['schema'], 1);

      // 补签后主密码正常解锁。
      expect(await ctl.unlock('initial-pass-123'), isTrue);
      expect(c.read(vaultControllerProvider).phase, VaultPhase.unlocked);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('reconcileRestoredMeta：已带 tag / 无 Keystore key / 盘上内容不一致 / 无 meta → no-op 不抛', () async {
      seedV1();
      final String before = _metaFile().readAsStringSync();
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      // 已带 tag：no-op。
      await ctl.reconcileRestoredMeta();
      expect(_metaFile().readAsStringSync(), before);
      expect(hmac.signCalls, 0);

      // 无 Keystore 别名（hasMetaTagKey=false）：无 tag 的 meta 也不补签、不抛。
      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        if (call.method == 'hasMetaTagKey') return false;
        throw MissingPluginException();
      });
      final Map<String, dynamic> stripped = _map(before)..remove('meta_tag');
      final String strippedJson = jsonEncode(stripped);
      _metaFile().writeAsStringSync(strippedJson);
      await ctl.reloadFromDisk();
      await ctl.reconcileRestoredMeta();
      expect(_metaFile().readAsStringSync(), strippedJson);
      expect(hmac.signCalls, 0);

      // 盘上内容与内存状态不一致（并发更新/已被替换）：no-op。
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      await ctl.reloadFromDisk();
      final Map<String, dynamic> concurrent = _map(strippedJson)
        ..['concurrent'] = true;
      _metaFile().writeAsStringSync(jsonEncode(concurrent));
      await ctl.reconcileRestoredMeta();
      expect(_metaFile().readAsStringSync(), jsonEncode(concurrent));

      // 无 meta（noVault）状态：no-op 不抛。
      _metaFile().deleteSync();
      await ctl.reloadFromDisk();
      await ctl.reconcileRestoredMeta();
      expect(_metaFile().existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('同设备恢复 unbound meta 后、补签前：mismatch 下的失败计数仍生效并锁定', () async {
      final ProviderContainer c0 = newContainer(guard: _guardStore());
      final VaultController ctl0 = c0.read(vaultControllerProvider.notifier);
      await ctl0.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: ctl0.generateRecoveryKey(),
      );
      final String unbound = await ctl0.exportUnboundMeta('initial-pass-123');
      ctl0.lock();
      // 模拟同设备恢复后重启：unbound meta 写回、vault.meta 无 tag 而别名仍在。
      _metaFile().writeAsStringSync(unbound);
      final ProviderContainer c = newContainer(guard: _guardStore());
      final VaultController ctl = c.read(vaultControllerProvider.notifier);
      await setPolicy(c, 'lock', 2);
      // 补签前第一次错误：mismatch 也必须计数（旧实现完全不计数）。
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.failCount, 1);
      expect(
        VaultMetaIntegrityService.readTag(_metaFile().readAsStringSync()),
        isNull,
        reason: '失败路径不得给被篡改/未签名的 meta 自动签名',
      );
      expect(await ctl.unlock('wrong-password-xx'), isFalse);
      expect(ctl.failCount, 2);
      expect(ctl.isFailLocked, isTrue);
      expect(await ctl.unlock('initial-pass-123'), isFalse);
      expect(c.read(vaultControllerProvider).lastError, VaultController.kErrLocked);

      // 补签后仍被旁路锁定（补签不会清空失败计数/闩锁）。
      await ctl.reconcileRestoredMeta();
      expect(
        await const VaultMetaIntegrityService().verify(
          _metaFile().readAsStringSync(),
        ),
        VaultMetaIntegrity.valid,
      );
      expect(ctl.isFailLocked, isTrue);
      expect(await ctl.unlock('initial-pass-123'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  // =====================================================================
  // D. 错误码 18 → CbxHardwareMismatch
  // =====================================================================
  group('D 硬件不匹配错误码 18', () {
    test('checkErrorCode(18) → CbxHardwareMismatch（CbxException 子类，code 18）；其他错误码语义不变', () {
      expect(
        () => CbxCore.checkErrorCode(18),
        throwsA(
          isA<CbxHardwareMismatch>()
              .having((CbxException e) => e.code, 'code', 18)
              .having((CbxException e) => e.message, 'message', 'hardware mismatch'),
        ),
      );
      final CbxHardwareMismatch e = CbxHardwareMismatch();
      expect(e, isA<CbxException>());
      expect(e, isA<CbxHardwareMismatch>());
      expect(e, isNot(isA<CbxHardwareRequired>()));
      expect(e, isNot(isA<CbxBadPassword>()));
      expect(() => CbxCore.checkErrorCode(0), returnsNormally);
      expect(() => CbxCore.checkErrorCode(8), throwsA(isA<CbxBadPassword>()));
      expect(() => CbxCore.checkErrorCode(9), throwsA(isA<CbxDuress>()));
      expect(() => CbxCore.checkErrorCode(15), throwsA(isA<CbxPolicyViolation>()));
      expect(() => CbxCore.checkErrorCode(16), throwsA(isA<CbxDelete>()));
      expect(() => CbxCore.checkErrorCode(17), throwsA(isA<CbxHardwareRequired>()));
      expect(
        () => CbxCore.checkErrorCode(10),
        throwsA(
          isA<CbxException>()
              .having((CbxException e) => e.code, 'code', 10)
              .having(
                (CbxException e) => e,
                '精确类型',
                isNot(isA<CbxHardwareMismatch>()),
              ),
        ),
      );
    });
  });
}
