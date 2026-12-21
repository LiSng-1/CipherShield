// 连续失败处置（fail_policy）系列测试：
//   1. 三档解析/序列化 + 旧配置语义迁移（自毁 → 锁定，拍板：防 DoS 优先）；
//   2. 三档行为（锁定 / 锁定并销毁 / 仅延迟累加）与处置阈值触发；
//   3. 锁定态拒绝解锁（正确主密码也不行、不自增计数）；
//   4. 恢复密钥重置解除锁定（复用 recoverAndResetPassword）；
//   5. 解锁失败递增延迟 v2（前 1–3 次等长、其后递增、联动处置次数与封顶）；
//   6. 锁定标记持久化防绕过（meta_tag canonical 覆盖 + fail_count 推导兜底）。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/fail_policy.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/unlock_throttle.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeMetaTagHmac hmac;

  setUp(() {
    startIsolatedVault('fail_policy');
    for (final Directory d in <Directory>[
      _vaultDir(),
      Directory('${_vaultDir().path}_decoy'),
    ]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    hmac = FakeMetaTagHmac();
    messenger.setMockMethodCallHandler(_security, hmac.handle);
    startupTamperWarning.value = null;
  });

  tearDown(() {
    endIsolatedVault();
    messenger.setMockMethodCallHandler(_security, null);
    startupTamperWarning.value = null;
  });

  Future<
    ({ProviderContainer container, VaultController c, String recovery})
  >
  seed({String password = 'initial-pass-123'}) async {
    final ProviderContainer container = ProviderContainer();
    addTearDown(() {
      final VaultState s = container.read(vaultControllerProvider);
      if (s.handle != null) {
        container.read(vaultControllerProvider.notifier).lock();
      }
      container.dispose();
    });
    final VaultController c = container.read(vaultControllerProvider.notifier);
    final String recovery = c.generateRecoveryKey();
    await c.createVault(
      password: password,
      tier: KdfTier.low,
      recoveryKey: recovery,
    );
    c.lock();
    return (container: container, c: c, recovery: recovery);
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

  File metaFile() => File('${_vaultDir().path}/vault.meta');

  // =====================================================================
  // 1. 三档解析 / 序列化 / 旧配置语义迁移
  // =====================================================================
  group('FailPolicy 解析与设置迁移', () {
    test('三档解析/序列化 roundtrip；null/非法值回退 lock（安全默认）', () {
      expect(failPolicyFrom('lock'), FailPolicy.lock);
      expect(failPolicyFrom('lockAndDestroy'), FailPolicy.lockAndDestroy);
      expect(failPolicyFrom('LOCK_AND_DESTROY'), FailPolicy.lockAndDestroy);
      expect(failPolicyFrom('lock-and-destroy'), FailPolicy.lockAndDestroy);
      expect(failPolicyFrom('delayOnly'), FailPolicy.delayOnly);
      expect(failPolicyFrom('delay_only'), FailPolicy.delayOnly);
      expect(failPolicyFrom(null), FailPolicy.lock);
      expect(failPolicyFrom(''), FailPolicy.lock);
      expect(failPolicyFrom('nuke-everything'), FailPolicy.lock);
      for (final FailPolicy p in FailPolicy.values) {
        expect(failPolicyFrom(failPolicyToJson(p)), p);
        expect(failPolicyLabel(p), isNotEmpty);
        expect(failPolicySummary(p), isNotEmpty);
      }
    });

    test('旧配置（无 failPolicy 字段）迁移为 lock：旧自毁用户也改为锁定（拍板）', () {
      final AppSettings legacyOn = AppSettings.fromJson(<String, dynamic>{
        'selfDestructEnabled': true,
        'selfDestructThreshold': 7,
      });
      expect(legacyOn.failPolicy, 'lock', reason: '升级用户从自毁迁移过来时也改成锁定');
      expect(legacyOn.selfDestructThreshold, 7, reason: '处置阈值沿用旧自毁阈值');
      final AppSettings legacyOff = AppSettings.fromJson(<String, dynamic>{
        'selfDestructEnabled': false,
      });
      expect(legacyOff.failPolicy, 'lock');
    });

    test('显式三档值经 roundtrip 保持不变；非法值回退 lock', () {
      final AppSettings a = AppSettings()..failPolicy = 'lockAndDestroy';
      final AppSettings b = AppSettings.fromJson(a.toJson());
      expect(b.failPolicy, 'lockAndDestroy');
      expect(AppSettings.fromJson(<String, dynamic>{'failPolicy': 'delayOnly'})
          .failPolicy, 'delayOnly');
      expect(AppSettings.fromJson(<String, dynamic>{'failPolicy': 'NUKE'})
          .failPolicy, 'lock');
      expect(AppSettings.normalizeFailPolicy('delayOnly'), 'delayOnly');
      expect(clampFailPolicyThreshold(-5), 0);
      expect(clampFailPolicyThreshold(1000), 100);
      expect(clampFailPolicyThreshold(10), 10);
    });
  });

  // =====================================================================
  // 2. 三档行为 / 阈值触发
  // =====================================================================
  group('三档处置行为', () {
    test('lock 档：达到阈值锁定账户（fail_locked 落盘），数据不销毁', () async {
      final env = await seed();
      await setPolicy(env.container, 'lock', 3);
      for (int i = 1; i <= 3; i++) {
        expect(await env.c.unlock('wrong-password-xx'), isFalse);
        final VaultState st = env.container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.badPassword);
        expect(st.lastError, VaultController.kErrBadPassword);
      }
      expect(env.c.failCount, 3);
      expect(env.c.isFailLocked, isTrue);
      // 锁定标记持久化在 vault.meta（meta_tag canonical 保护）；整库仍在。
      final Map<String, dynamic> meta = _map(metaFile().readAsStringSync());
      expect(meta['fail_locked'], isTrue);
      expect(meta['fail_count'], 3);
      expect(metaFile().existsSync(), isTrue, reason: '锁定档绝不销毁数据');
    });

    test('lock 档阈值边界：阈值 3 时 2 次不锁定、第 3 次锁定', () async {
      final env = await seed();
      await setPolicy(env.container, 'lock', 3);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(env.c.isFailLocked, isFalse);
      expect(env.c.failCount, 2);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(env.c.isFailLocked, isTrue);
    });

    test('lock 档锁定态拒绝解锁：正确主密码也不行、不自增计数（防继续猜）', () async {
      final env = await seed();
      await setPolicy(env.container, 'lock', 2);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(env.c.isFailLocked, isTrue);
      for (int i = 0; i < 3; i++) {
        expect(await env.c.unlock('initial-pass-123'), isFalse);
        final VaultState st = env.container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.locked);
        expect(st.lastError, VaultController.kErrLocked);
        expect(st.phase, VaultPhase.locked);
      }
      expect(env.c.failCount, 2, reason: '锁定后拒绝解锁不得继续自增');
    });

    test('恢复密钥重置解除锁定：fail_count 清零、fail_locked 移除、新密码可解锁', () async {
      final env = await seed();
      await setPolicy(env.container, 'lock', 2);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(env.c.isFailLocked, isTrue);
      // 锁定态下恢复密钥链路立即可用（不需要主密码）。
      final RecoveryResetOutcome out = await env.c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'new-master-pass-99',
      );
      expect(out, RecoveryResetOutcome.success);
      final Map<String, dynamic> meta = _map(metaFile().readAsStringSync());
      expect(meta['fail_count'], 0);
      expect(meta.containsKey('fail_locked'), isFalse, reason: '重置后锁定标记必须清除');
      env.c.lock();
      expect(env.c.isFailLocked, isFalse);
      expect(await env.c.unlock('new-master-pass-99'), isTrue);
    });

    test('lockAndDestroy 档：达到阈值进入 destroy+reload 分支（旧自毁行为），不写锁定标记', () async {
      final env = await seed();
      await setPolicy(env.container, 'lockAndDestroy', 2);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(_map(metaFile().readAsStringSync())['fail_count'], 1);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      // host 测试宿主无 path_provider：TamperResponse.destroy 无法确认真实库
      //（返回 false、不删临时库），但控制器确实进入阈值分支并 reloadFromDisk。
      final VaultState st = env.container.read(vaultControllerProvider);
      expect(st.lastError, isNull, reason: '达到阈值后进入 destroy + reloadFromDisk');
      expect(st.lastFailure, VaultFailureKind.none);
      expect(
        _map(metaFile().readAsStringSync()).containsKey('fail_locked'),
        isFalse,
        reason: '锁定并销毁档不写锁定标记',
      );
    });

    test('delayOnly 档：超阈值不锁不毁，仅延迟累加（fail_count 持续计数）', () async {
      final env = await seed();
      await setPolicy(env.container, 'delayOnly', 2);
      for (int i = 1; i <= 4; i++) {
        expect(await env.c.unlock('wrong-password-xx'), isFalse);
      }
      expect(env.c.failCount, 4);
      expect(env.c.isFailLocked, isFalse);
      final Map<String, dynamic> meta = _map(metaFile().readAsStringSync());
      expect(meta.containsKey('fail_locked'), isFalse);
      expect(metaFile().existsSync(), isTrue);
      // 正确密码仍可解锁（不锁不毁）。
      expect(await env.c.unlock('initial-pass-123'), isTrue);
    });
  });

  // =====================================================================
  // 3. 锁定态持久化防绕过（防"清数据/删标记重置"）
  // =====================================================================
  group('锁定持久化防绕过', () {
    test('fail_locked 被删（保留旧 tag）后仍拒绝解锁：fail_count 推导兜底', () async {
      final env = await seed();
      await setPolicy(env.container, 'lock', 2);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(await env.c.unlock('wrong-password-xx'), isFalse);
      expect(env.c.isFailLocked, isTrue);
      // 模拟攻击者只删掉 fail_locked 标记（没有 Keystore 密钥，无法重签）。
      final Map<String, dynamic> tampered = _map(metaFile().readAsStringSync());
      tampered.remove('fail_locked');
      metaFile().writeAsStringSync(jsonEncode(tampered));
      await env.c.reloadFromDisk();
      expect(
        env.container.read(vaultControllerProvider.notifier).isFailLocked,
        isTrue,
        reason: 'fail_count>=阈值（meta_tag 保护）推导出的锁定不因标记被删而解除',
      );
      expect(await env.c.unlock('initial-pass-123'), isFalse);
      expect(
        env.container.read(vaultControllerProvider).lastError,
        VaultController.kErrLocked,
      );
    });

    test('fail_locked 进入 meta_tag canonical；剥离/篡改会被验签发现（mismatch）', () async {
      final Map<String, Object?> base = <String, Object?>{
        'schema': 1,
        'vault_id': 'v-test',
        'kdf': <String, Object?>{'m_kib': 1024, 't': 1, 'p': 1},
        'argon_salt': '00' * 16,
        'password_slot': <String, Object?>{'nonce': '01' * 12, 'ct': '02' * 48},
        'recovery_slot': null,
        'recovery_salt': null,
        'duress': null,
        'fail_count': 0,
      };
      final List<Object?> legacyCanonical = <Object?>[
        'ciphershield/vault-meta/v1',
        1,
        'v-test',
        <Object?>[1024, 1, 1],
        '00' * 16,
        <Object?>['01' * 12, '02' * 48],
        null,
        null,
        null,
        0,
      ];
      // 旧 meta（无 fail_locked）canonical 逐字符不变 → 既有 meta_tag 不失效。
      expect(
        VaultMetaIntegrityService.canonicalPayload(jsonEncode(base)),
        jsonEncode(legacyCanonical),
      );
      final Map<String, Object?> locked = <String, Object?>{
        ...base,
        'fail_locked': true,
      };
      expect(
        VaultMetaIntegrityService.canonicalPayload(jsonEncode(locked)),
        jsonEncode(<Object?>[...legacyCanonical, 'fail-locked/v1', true]),
      );
      // 带有效 tag 的锁定 meta 被篡改（fail_locked 移除）→ mismatch。
      const VaultMetaIntegrityService svc = VaultMetaIntegrityService();
      final String sealed = tagVaultMeta(jsonEncode(locked));
      expect(await svc.verify(sealed), VaultMetaIntegrity.valid);
      final Map<String, dynamic> tampered = _map(sealed)
        ..remove('fail_locked');
      expect(
        await svc.verify(jsonEncode(tampered)),
        VaultMetaIntegrity.mismatch,
      );
      // fail_locked 被翻转成 false 同样会被发现。
      final Map<String, dynamic> flipped = _map(sealed);
      flipped['fail_locked'] = false;
      expect(
        await svc.verify(jsonEncode(flipped)),
        VaultMetaIntegrity.mismatch,
      );
    });
  });

  // =====================================================================
  // 4. 延迟：递增 v2（前 1–3 次等长、其后递增、联动处置次数与封顶）
  //    完整曲线用例见 unlock_throttle_test.dart。
  // =====================================================================
  group('失败延迟（递增 v2）', () {
    test('前 1–3 次等长、第 N 次收敛 base×64、封顶随处置次数联动', () {
      expect(
        unlockRetryDelayMs(baseDelayMs: 500, failCount: 3, threshold: 5),
        500,
      );
      expect(
        unlockRetryDelayMs(baseDelayMs: 500, failCount: 5, threshold: 5),
        32000,
      );
      expect(
        unlockRetryDelayMs(baseDelayMs: 500, failCount: 3, threshold: 20),
        500,
      );
      expect(
        unlockRetryDelayMs(baseDelayMs: 500, failCount: 20, threshold: 20),
        32000,
      );
      expect(maxUnlockRetryDelayMs(5), 120000);
      expect(maxUnlockRetryDelayMs(20), 1800000);
    });
  });
}
