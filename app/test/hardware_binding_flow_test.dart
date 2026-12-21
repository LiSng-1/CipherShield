import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/backup_service.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/fail_policy.dart';
import 'package:cipher_shield/security/hardware_key_store.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_hardware_key_store.dart';
import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Directory _backupRoot() => Directory('${isolatedVaultRoot.path}_backup');

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  FakeMetaTagHmac hmac = FakeMetaTagHmac();

  setUp(() {
    startIsolatedVault('hw_flow');
    for (final Directory d in <Directory>[
      _vaultDir(),
      Directory('${_vaultDir().path}_decoy'),
      _backupRoot(),
    ]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    hmac = FakeMetaTagHmac();
    messenger.setMockMethodCallHandler(_security, hmac.handle);
    startupTamperWarning.value = null;
  });

  tearDown(() {
    endIsolatedVault(extraDirs: <Directory>[_backupRoot()]);
    messenger.setMockMethodCallHandler(_security, null);
    startupTamperWarning.value = null;
  });

  ProviderContainer newContainer(FakeHardwareKeyStore fake) {
    final ProviderContainer c = ProviderContainer(
      overrides: [hardwareKeyStoreProvider.overrideWithValue(fake)],
    );
    addTearDown(() {
      final VaultState s = c.read(vaultControllerProvider);
      if (s.handle != null) c.read(vaultControllerProvider.notifier).lock();
      c.dispose();
    });
    return c;
  }

  /// 直接用真实 DLL + fake 生成 v2 库落盘（m=1024,t=1,p=1 快档），再建 controller。
  Future<
    ({
      ProviderContainer container,
      VaultController c,
      FakeHardwareKeyStore fake,
      String recovery,
      String meta,
    })
  >
  seedV2({String password = 'initial-pass-123'}) async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
    final CbxCore core = CbxCore.instance();
    final String recovery = core.generateRecoveryKey();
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
    secret.wipe();
    String meta = core.addRecoverySlot(
      created.handle,
      created.metaJson,
      recovery,
    );
    meta = tagVaultMeta(meta);
    File('${dir.path}/vault.meta').writeAsStringSync(meta);
    core.close(created.handle);
    final ProviderContainer container = newContainer(fake);
    final VaultController c = container.read(vaultControllerProvider.notifier);
    expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
    return (
      container: container,
      c: c,
      fake: fake,
      recovery: recovery,
      meta: meta,
    );
  }

  /// 直接用真实 DLL 生成 v1 库落盘（可带恢复槽/胁迫/删除），返回带 tag 的 meta。
  ({String recovery, String meta}) seedV1({
    String password = 'legacy-pass-10',
    String? recovery,
    String? duress,
    String? delete,
  }) {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final String rk = recovery ?? core.generateRecoveryKey();
    final v1 = core.createVault(password, mKib: 1024, t: 1, p: 1);
    String meta = core.addRecoverySlot(v1.handle, v1.metaJson, rk);
    if (duress != null) meta = core.setDuress(meta, duress);
    if (delete != null) meta = core.setDelete(meta, delete);
    core.close(v1.handle);
    final String tagged = tagVaultMeta(meta);
    File('${dir.path}/vault.meta').writeAsStringSync(tagged);
    return (recovery: rk, meta: tagged);
  }

  group('v2 新建（fail-closed）', () {
    test('createVault（fake 硬件）：磁盘 schema 2 / v2- id / hardware_slot / recovery_slot / 有效 tag；H 用后清零；可重解锁', () async {
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      final String recovery = c.generateRecoveryKey();
      await c.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: recovery,
      );
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(st.lastError, isNull);
      expect(st.schema, 2);
      expect(st.isHardwareBound, isTrue);
      expect(st.isLegacyV1, isFalse);
      expect(st.handle, isNotNull);
      expect(fake.createCalls, 1);
      expect(fake.generation, 1);
      expect(fake.lastIssuedH, isNotNull);
      expect(
        fake.lastIssuedH!.every((int b) => b == 0),
        isTrue,
        reason: 'createSecret 返回给控制器的 H 必须已清零',
      );

      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final String disk = metaFile.readAsStringSync();
      final Map<String, dynamic> meta = _map(disk);
      expect(meta['schema'], 2);
      expect(meta['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(meta['hardware_slot'], isA<Map>());
      expect(meta['recovery_slot'], isA<Map>());
      expect(meta['recovery_salt'], isA<String>());
      final Map<String, dynamic> slot = (meta['hardware_slot'] as Map)
          .cast<String, dynamic>();
      expect(slot['v'], 1);
      expect(slot['nonce'], hasLength(24));
      expect(slot['ct'], hasLength(96));
      // meta_tag 有效（canonical 覆盖 v2 字段），且 tag 由控制器 seal 写入。
      expect(VaultMetaIntegrityService.readTag(disk), isNotNull);
      expect(
        await const VaultMetaIntegrityService().verify(disk),
        VaultMetaIntegrity.valid,
      );

      // 锁定后正确密码可解锁（走 v2 + fake unwrap），H 副本用后清零。
      c.lock();
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(await c.unlock('initial-pass-123'), isTrue);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(fake.unwrapCalls, 1);
      expect(fake.lastUnwrappedH, isNotNull);
      expect(
        fake.lastUnwrappedH!.every((int b) => b == 0),
        isTrue,
        reason: 'unwrap 返回给控制器的 H 必须已清零',
      );
      expect(st.isHardwareBound, isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('createVault 硬件失败：fail-closed（不写 vault.meta、不退回 v1、lastError=硬件文案、lastFailure=hardware）', () async {
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore()
        ..failCreate = true;
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await expectLater(
        c.createVault(
          password: 'initial-pass-123',
          tier: KdfTier.low,
          recoveryKey: c.generateRecoveryKey(),
        ),
        throwsA(isA<StateError>()),
      );
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, isNot(VaultPhase.unlocked));
      expect(st.busy, isFalse);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, VaultController.kErrCreateHardware);
      expect(st.lastError, contains('未创建保险箱'));
      expect(fake.createCalls, 1);
      expect(File('${_vaultDir().path}/vault.meta').existsSync(), isFalse);
      expect(
        Directory(_vaultDir().path).existsSync() &&
            Directory(_vaultDir().path).listSync().isNotEmpty,
        isFalse,
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('createVault 策略错误仍抛 ArgumentError（Step 2 语义），不调用硬件、不写盘', () async {
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await expectLater(
        c.createVault(
          password: 'short',
          tier: KdfTier.low,
          recoveryKey: c.generateRecoveryKey(),
        ),
        throwsArgumentError,
      );
      expect(fake.createCalls, 0);
      expect(File('${_vaultDir().path}/vault.meta').existsSync(), isFalse);
      expect(container.read(vaultControllerProvider).lastError, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('v2 解锁 / 失败矩阵', () {
    test('正确密码成功；错误密码 → 密码错误、fail_count +1；正确密码清零；正常解锁不写盘', () async {
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      final container = env.container;
      final File metaFile = File('${_vaultDir().path}/vault.meta');

      expect(await c.unlock('wrong-password-xx'), isFalse);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.lastError, '密码错误');
      expect(st.lastFailure, VaultFailureKind.badPassword);
      expect(fake.unwrapCalls, 1);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 1);
      expect(startupTamperWarning.value, isNull);

      expect(await c.unlock('wrong-password-xx'), isFalse);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 2);
      expect(fake.unwrapCalls, 2);

      expect(await c.unlock('initial-pass-123'), isTrue);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(st.lastError, isNull);
      expect(fake.unwrapCalls, 3);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
      expect(st.metaJson, metaFile.readAsStringSync());
      expect(fake.lastUnwrappedH!.every((int b) => b == 0), isTrue);

      // 正常再次解锁（tag 有效、count=0）：不重签/不写盘。
      final int signs = hmac.signCalls;
      final String diskBefore = metaFile.readAsStringSync();
      c.lock();
      expect(await c.unlock('initial-pass-123'), isTrue);
      expect(hmac.signCalls, signs);
      expect(metaFile.readAsStringSync(), diskBefore);
      expect(fake.unwrapCalls, 4);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('硬件缺失/不匹配/不可用：硬件文案 + fail_count 不增 + meta 字节不变；缺 H 时 duress/delete 仍零 unwrap 短路', () async {
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      final container = env.container;
      expect(await c.unlock('initial-pass-123'), isTrue);
      expect(await c.setDuressPassword('duress-password-9'), isTrue);
      expect(await c.setDeletePassword('delete-password-7'), isTrue);
      c.lock();
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final String metaBefore = metaFile.readAsStringSync();
      expect(_map(metaBefore)['fail_count'], 0);

      // ---- 别名丢失（换机/卸载重装/清数据）----
      fake.simulateKeyLost();
      int unwrapBefore = fake.unwrapCalls;
      expect(await c.unlock('initial-pass-123'), isFalse);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, VaultController.kErrHardwareMissing);
      expect(st.lastError, contains('恢复密钥'));
      expect(fake.unwrapCalls, unwrapBefore + 1);
      expect(metaFile.readAsStringSync(), metaBefore, reason: '硬件失败不签/不写 meta');
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);

      // 错误密码 + 缺 H：仍报硬件错误而非“密码错误”，fail_count 不增。
      expect(await c.unlock('wrong-password-xx'), isFalse);
      st = container.read(vaultControllerProvider);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, VaultController.kErrHardwareMissing);
      expect(metaFile.readAsStringSync(), metaBefore);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);

      // ---- duress：缺 H 仍进诱饵，且零 unwrap ----
      final int uw = fake.unwrapCalls;
      expect(await c.unlock('duress-password-9'), isTrue);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.decoy);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(fake.unwrapCalls, uw, reason: 'duress 命中必须零 Keystore 调用');
      expect(metaFile.readAsStringSync(), metaBefore);
      c.lock();

      // ---- delete：缺 H 仍全量销毁（桌面测试路径），零 unwrap ----
      expect(await c.unlock('delete-password-7'), isTrue);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.decoy);
      expect(fake.unwrapCalls, uw, reason: 'delete 命中必须零 Keystore 调用');
      expect(metaFile.existsSync(), isFalse);
      expect(_vaultDir().existsSync(), isFalse);
      expect(Directory('${_vaultDir().path}_decoy').existsSync(), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
      'invalid / unavailable / missing 注入：kind 与文案正确、不计数、不写盘、不导流诱饵',
      () async {
        final env = await seedV2();
        final c = env.c;
        final fake = env.fake;
        final container = env.container;
        final File metaFile = File('${_vaultDir().path}/vault.meta');
        final String metaBefore = metaFile.readAsStringSync();

        // 别名仍在但密钥被重建/槽不匹配 → invalid。
        fake.simulateKeyReplaced();
        expect(await c.unlock('initial-pass-123'), isFalse);
        VaultState st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareInvalid);
        expect(st.phase, VaultPhase.locked);
        expect(metaFile.readAsStringSync(), metaBefore);

        // Keystore 暂时不可用 → unavailable。
        fake.failUnwrapUnavailable = true;
        expect(await c.unlock('initial-pass-123'), isFalse);
        st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareUnavailable);
        expect(st.lastError, contains('重试'));
        expect(metaFile.readAsStringSync(), metaBefore);
        fake.failUnwrapUnavailable = false;

        // 明确 missing 注入（别名在但契约报 missing）→ missing。
        fake.failUnwrapMissing = true;
        expect(await c.unlock('initial-pass-123'), isFalse);
        st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareMissing);
        expect(metaFile.readAsStringSync(), metaBefore);
        expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('结构/降级错误：v2 缺 hardware_slot → meta 文案；schema=1 带 v2 标记 → meta 文案；均不计数、不进诱饵、不调用 unwrap', () async {
      // v2 meta 缺 hardware_slot（磁盘上手工破坏，保留 tag 或去掉 tag 均可）。
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      final container = env.container;
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final Map<String, dynamic> noHw = _map(env.meta);
      noHw.remove('hardware_slot');
      final String noHwJson = tagVaultMeta(jsonEncode(noHw));
      metaFile.writeAsStringSync(noHwJson);
      await c.reloadFromDisk();
      int uw = fake.unwrapCalls;
      expect(await c.unlock('initial-pass-123'), isFalse);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.lastFailure, VaultFailureKind.meta);
      expect(st.lastError, VaultController.kErrMeta);
      expect(st.phase, VaultPhase.locked);
      expect(fake.unwrapCalls, uw, reason: '结构错误在 unwrap 前被拒');
      expect(metaFile.readAsStringSync(), noHwJson, reason: '不写盘、不计数');
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);

      // v2 被降级成 schema=1（带 hardware_slot / v2- id）→ 不走 v1 槽、不 unwrap、不计数。
      final Map<String, dynamic> downgraded = _map(env.meta);
      downgraded['schema'] = 1;
      final String downJson = tagVaultMeta(jsonEncode(downgraded));
      metaFile.writeAsStringSync(downJson);
      await c.reloadFromDisk();
      uw = fake.unwrapCalls;
      expect(await c.unlock('initial-pass-123'), isFalse);
      st = container.read(vaultControllerProvider);
      expect(st.lastFailure, VaultFailureKind.meta);
      expect(st.lastError, VaultController.kErrMeta);
      expect(fake.unwrapCalls, uw);
      expect(metaFile.readAsStringSync(), downJson);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
      // 正确密码与错误密码都只得到 meta 错误（不泄漏槽信息、不进入诱饵）。
      expect(await c.unlock('wrong-password-xx'), isFalse);
      expect(
        container.read(vaultControllerProvider).lastFailure,
        VaultFailureKind.meta,
      );
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);

      // v2 meta 改坏 hardware_slot.ct 形状 → 结构错误（meta），不 unwrap。
      final Map<String, dynamic> badSlot = _map(env.meta);
      (badSlot['hardware_slot'] as Map)['ct'] = 'zz';
      final String badSlotJson = tagVaultMeta(jsonEncode(badSlot));
      metaFile.writeAsStringSync(badSlotJson);
      await c.reloadFromDisk();
      uw = fake.unwrapCalls;
      expect(await c.unlock('initial-pass-123'), isFalse);
      st = container.read(vaultControllerProvider);
      expect(st.lastFailure, VaultFailureKind.meta);
      expect(st.lastError, VaultController.kErrMeta);
      expect(fake.unwrapCalls, uw);
      expect(metaFile.readAsStringSync(), badSlotJson);

      // schema=2 但 vault_id 不是 v2- 格式 → 结构错误（meta），不 unwrap、不计数。
      final Map<String, dynamic> badId = _map(env.meta);
      badId['vault_id'] = 'v-0123456789abcdef';
      final String badIdJson = tagVaultMeta(jsonEncode(badId));
      metaFile.writeAsStringSync(badIdJson);
      await c.reloadFromDisk();
      uw = fake.unwrapCalls;
      expect(await c.unlock('initial-pass-123'), isFalse);
      st = container.read(vaultControllerProvider);
      expect(st.lastFailure, VaultFailureKind.meta);
      expect(st.lastError, VaultController.kErrMeta);
      expect(fake.unwrapCalls, uw);
      expect(metaFile.readAsStringSync(), badIdJson);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
      '处置阈值（锁定并销毁档）：仅真密码错计数；正确 H 连续错密码触发既有 destroy+reload 分支；缺 H 反复尝试不触发、不计数',
      () async {
        // ---- 缺 H：4 次错误尝试，不计数、不销毁、不重载 ----
        final env = await seedV2();
        final c = env.c;
        final container = env.container;
        final fake = env.fake;
        final File metaFile = File('${_vaultDir().path}/vault.meta');
        await container.read(settingsProvider.notifier).set((s) {
          s.failPolicy = failPolicyToJson(FailPolicy.lockAndDestroy);
          s.selfDestructThreshold = 2;
        });
        fake.simulateKeyLost();
        final String metaBefore = metaFile.readAsStringSync();
        for (int i = 0; i < 4; i++) {
          expect(await c.unlock('wrong-password-xx'), isFalse);
          final VaultState st = container.read(vaultControllerProvider);
          expect(st.phase, VaultPhase.locked);
          expect(st.lastFailure, VaultFailureKind.hardware);
          expect(st.lastError, VaultController.kErrHardwareMissing);
        }
        expect(metaFile.readAsStringSync(), metaBefore);
        expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
        expect(metaFile.existsSync(), isTrue);

        // ---- 正确 H：连续 2 次错密码 → 达到阈值进入 destroy + reloadFromDisk ----
        // 新库 + 新 fake（旧 fake 的别名已丢失，不可恢复）。
        if (_vaultDir().existsSync()) _vaultDir().deleteSync(recursive: true);
        final env2 = await seedV2();
        final c2 = env2.c;
        final container2 = env2.container;
        final File metaFile2 = File('${_vaultDir().path}/vault.meta');
        await container2.read(settingsProvider.notifier).set((s) {
          s.failPolicy = failPolicyToJson(FailPolicy.lockAndDestroy);
          s.selfDestructThreshold = 2;
        });
        expect(await c2.unlock('wrong-password-xx'), isFalse);
        VaultState st2 = container2.read(vaultControllerProvider);
        expect(st2.lastFailure, VaultFailureKind.badPassword);
        expect(st2.lastError, '密码错误');
        expect(_map(metaFile2.readAsStringSync())['fail_count'], 1);
        expect(await c2.unlock('wrong-password-xx'), isFalse);
        st2 = container2.read(vaultControllerProvider);
        expect(st2.phase, VaultPhase.locked);
        expect(_map(metaFile2.readAsStringSync())['fail_count'], 2);
        // host 测试宿主无 path_provider：TamperResponse.destroy 无法确认真实库（返回 false、
        // 不删临时库），但控制器确实走入了阈值分支并 reloadFromDisk → lastError/lastFailure 归零。
        expect(
          st2.lastError,
          isNull,
          reason: '达到阈值后进入 destroy + reloadFromDisk',
        );
        expect(st2.lastFailure, VaultFailureKind.none);
        // 未达到阈值前仍按 badPassword 计数（不误清）。
        // 之后正确密码仍可解锁（host 上销毁未生效，不伪造“已销毁”）。
        expect(await c2.unlock('initial-pass-123'), isTrue);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('v1→v2 自动迁移', () {
    test('迁移成功：schema 2 / v2 id / hardware_slot；保留 recovery/duress/delete；fail_count=0；无 v1 备份；旧 v1 FFI 拒 v2；恢复密钥仍可解', () async {
      const String legacyPw = 'legacy-pass-10';
      final ({String recovery, String meta}) seeded = seedV1(
        password: legacyPw,
        duress: 'duress-password-9',
        delete: 'delete-password-7',
      );
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final Map<String, dynamic> oldMap = _map(seeded.meta);
      oldMap['fail_count'] = 2;
      final String oldMeta = tagVaultMeta(jsonEncode(oldMap));
      metaFile.writeAsStringSync(oldMeta);
      final CbxCore core = CbxCore.instance();
      // 迁移前旧 v1 meta 可解锁。
      final int preH = core.unlock(oldMeta, legacyPw);
      expect(preH, greaterThan(0));
      core.close(preH);

      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(container.read(vaultControllerProvider).isLegacyV1, isTrue);
      expect(container.read(vaultControllerProvider).isHardwareBound, isFalse);
      expect(await c.unlock(legacyPw), isTrue);
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.isLegacyV1, isFalse);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(fake.createCalls, 1);
      expect(fake.lastIssuedH!.every((int b) => b == 0), isTrue);

      final String newMetaStr = metaFile.readAsStringSync();
      final Map<String, dynamic> after = _map(newMetaStr);
      final Map<String, dynamic> before = _map(oldMeta);
      expect(after['schema'], 2);
      expect(after['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(after['vault_id'], isNot(before['vault_id']));
      expect(after['hardware_slot'], isA<Map>());
      expect(after['fail_count'], 0);
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(after['argon_salt'], isNot(before['argon_salt']));
      for (final String key in <String>[
        'recovery_slot',
        'recovery_salt',
        'duress',
        'delete',
      ]) {
        expect(after[key], before[key], reason: '$key 应原样保留');
      }
      expect(
        await const VaultMetaIntegrityService().verify(newMetaStr),
        VaultMetaIntegrity.valid,
      );
      // 成功后不保留 v1 meta 备份/临时文件；磁盘上只有新 v2 meta。
      final List<String> names = _vaultDir()
          .listSync()
          .map(
            (FileSystemEntity e) => e.path.split(Platform.pathSeparator).last,
          )
          .toList();
      expect(names, contains('vault.meta'));
      expect(
        names.where(
          (String n) =>
              n != 'vault.meta' &&
              (n.contains('v1') || n.contains('bak') || n.contains('tmp')),
        ),
        isEmpty,
      );
      expect(newMetaStr, isNot(contains('"schema":1')));

      // 旧密码 + 新 H 可解锁（走 controller/fake）；旧 v1 FFI 不再接受该 v2 meta。
      c.lock();
      expect(await c.unlock(legacyPw), isTrue);
      c.lock();
      expect(
        () => core.unlock(newMetaStr, legacyPw),
        throwsA(isA<CbxHardwareRequired>()),
      );
      // 恢复密钥仍可解锁（恢复槽未变）。
      expect(await c.unlockWithRecovery(seeded.recovery), isTrue);
      expect(container.read(vaultControllerProvider).isHardwareBound, isTrue);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('迁移失败保留 v1：本次解锁仍成功、磁盘逐字节不变；修复硬件后下次成功解锁迁移', () async {
      const String legacyPw = 'legacy-pass-10';
      final ({String recovery, String meta}) seeded = seedV1(
        password: legacyPw,
      );
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final String oldMeta = seeded.meta;

      final FakeHardwareKeyStore fake = FakeHardwareKeyStore()
        ..failCreate = true;
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      expect(await c.unlock(legacyPw), isTrue);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isLegacyV1, isTrue);
      expect(st.isHardwareBound, isFalse);
      expect(fake.createCalls, 1);
      expect(metaFile.readAsStringSync(), oldMeta, reason: '迁移失败不覆盖旧 v1 meta');
      expect(st.metaJson, oldMeta);
      c.lock();

      // 下一次成功解锁重试迁移。
      fake.failCreate = false;
      expect(await c.unlock(legacyPw), isTrue);
      st = container.read(vaultControllerProvider);
      expect(st.isHardwareBound, isTrue);
      expect(st.isLegacyV1, isFalse);
      expect(fake.createCalls, 2);
      expect(_map(metaFile.readAsStringSync())['schema'], 2);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
      // 恢复槽保留。
      c.lock();
      expect(await c.unlockWithRecovery(seeded.recovery), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('旧 8 位/10 位弱口令库仍可解锁并迁移（迁移不套用新密码策略）', () async {
      for (final String legacyPw in <String>['12345678', 'abcdefghij']) {
        if (_vaultDir().existsSync()) _vaultDir().deleteSync(recursive: true);
        seedV1(password: legacyPw);
        final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
        final ProviderContainer container = newContainer(fake);
        final VaultController c = container.read(
          vaultControllerProvider.notifier,
        );
        expect(
          await c.unlock(legacyPw),
          isTrue,
          reason: '$legacyPw 旧口令应可解锁并迁移',
        );
        expect(container.read(vaultControllerProvider).isHardwareBound, isTrue);
        expect(fake.createCalls, 1);
        c.lock();
        // 迁移后旧口令 + 新 H 仍可解锁。
        expect(await c.unlock(legacyPw), isTrue);
        c.lock();
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('v2 改密 / 胁迫 / 删除 / 清除', () {
    test(
      'changePassword v2：保留 H/硬件槽/vault_id/恢复槽；旧密码失效、新密码生效；策略/旧密错/冲突/缺 H 均不写盘',
      () async {
        final env = await seedV2();
        final c = env.c;
        final fake = env.fake;
        final container = env.container;
        expect(await c.unlock('initial-pass-123'), isTrue);
        expect(await c.setDuressPassword('duress-password-9'), isTrue);
        final File metaFile = File('${_vaultDir().path}/vault.meta');
        final String snap0 = metaFile.readAsStringSync();
        final Map<String, dynamic> before = _map(snap0);

        // Step 2 策略保留：弱新密码先被拒（不调用 Rust/不写盘）。
        expect(
          await c.changePassword('initial-pass-123', 'password1234'),
          isFalse,
        );
        expect(
          container.read(vaultControllerProvider).lastError,
          '密码过于常见（包括简单的变形），请换一个或使用生成器',
        );
        expect(metaFile.readAsStringSync(), snap0);
        // 新旧相同拒绝。
        expect(
          await c.changePassword('initial-pass-123', 'initial-pass-123'),
          isFalse,
        );
        expect(
          container.read(vaultControllerProvider).lastError,
          '新密码与原密码相同（拒绝，换一个新密码）',
        );
        expect(metaFile.readAsStringSync(), snap0);

        // 错误旧密码 → 原密码错误；不写盘、不销毁。
        expect(
          await c.changePassword('wrong-old-pass-xx', 'new-password-456'),
          isFalse,
        );
        VaultState st = container.read(vaultControllerProvider);
        expect(st.lastError, '原密码错误');
        expect(st.lastFailure, VaultFailureKind.badPassword);
        expect(st.phase, VaultPhase.unlocked);
        expect(metaFile.readAsStringSync(), snap0);
        // 旧密码命中 duress → 同样只报“原密码错误”，不销毁/不进诱饵。
        expect(
          await c.changePassword('duress-password-9', 'new-password-456'),
          isFalse,
        );
        st = container.read(vaultControllerProvider);
        expect(st.lastError, '原密码错误');
        expect(st.phase, VaultPhase.unlocked);
        expect(metaFile.readAsStringSync(), snap0);
        // 新密码 == duress → Policy 文案。
        expect(
          await c.changePassword('initial-pass-123', 'duress-password-9'),
          isFalse,
        );
        expect(
          container.read(vaultControllerProvider).lastError,
          '新主密码不能与胁迫密码或删除密码相同',
        );
        expect(metaFile.readAsStringSync(), snap0);

        // 硬件暂时不可用 → 改密失败、磁盘不变；之后恢复。
        fake.failUnwrapUnavailable = true;
        expect(
          await c.changePassword('initial-pass-123', 'new-password-456'),
          isFalse,
        );
        st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareUnavailable);
        expect(st.phase, VaultPhase.unlocked);
        expect(metaFile.readAsStringSync(), snap0);
        fake.failUnwrapUnavailable = false;

        // 成功改密：H / hardware_slot / vault_id / 恢复槽 / duress 不变。
        final int uwBefore = fake.unwrapCalls;
        expect(
          await c.changePassword('initial-pass-123', 'new-password-456'),
          isTrue,
        );
        expect(fake.unwrapCalls, uwBefore + 1);
        final Map<String, dynamic> after = _map(metaFile.readAsStringSync());
        for (final String key in <String>[
          'hardware_slot',
          'vault_id',
          'recovery_slot',
          'recovery_salt',
          'duress',
        ]) {
          expect(after[key], before[key], reason: '$key 应保持不变');
        }
        expect(after['password_slot'], isNot(before['password_slot']));
        expect(after['argon_salt'], isNot(before['argon_salt']));
        expect(fake.generation, 1, reason: '改密不换 H / 不重建别名');
        st = container.read(vaultControllerProvider);
        expect(st.phase, VaultPhase.unlocked);
        expect(st.lastFailure, VaultFailureKind.none);
        expect(st.lastError, isNull);

        // 旧密码失效、新密码可解锁、duress 仍进诱饵、恢复密钥仍可解。
        c.lock();
        expect(await c.unlock('initial-pass-123'), isFalse);
        expect(container.read(vaultControllerProvider).lastError, '密码错误');
        expect(await c.unlock('new-password-456'), isTrue);
        c.lock();
        expect(await c.unlock('duress-password-9'), isTrue);
        expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
        c.lock();
        expect(await c.unlockWithRecovery(env.recovery), isTrue);
        expect(container.read(vaultControllerProvider).isHardwareBound, isTrue);
        c.lock();
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'v2 setDuress/setDelete：正常（用 H 检查冲突）、冲突文案不变、缺 key 失败且磁盘不变；clear 不需 H 成功',
      () async {
        final env = await seedV2();
        final c = env.c;
        final fake = env.fake;
        final container = env.container;
        expect(await c.unlock('initial-pass-123'), isTrue);
        final File metaFile = File('${_vaultDir().path}/vault.meta');
        final String snap0 = metaFile.readAsStringSync();
        final Map<String, dynamic> before = _map(snap0);

        // 长度校验保持。
        expect(await c.setDuressPassword('short'), isFalse);
        expect(container.read(vaultControllerProvider).lastError, '胁迫密码至少 8 位');
        expect(metaFile.readAsStringSync(), snap0);
        // 冲突：与主密码相同（v2 用真实 H 检测）→ 既有文案、不写盘。
        expect(await c.setDuressPassword('initial-pass-123'), isFalse);
        expect(
          container.read(vaultControllerProvider).lastError,
          '胁迫密码不能与主密码或删除密码相同',
        );
        expect(metaFile.readAsStringSync(), snap0);

        // 正常设置 duress（v2 → setDuressV2；fake.unwrapCalls +1）。
        final int uw0 = fake.unwrapCalls;
        expect(await c.setDuressPassword('duress-password-9'), isTrue);
        expect(fake.unwrapCalls, uw0 + 1);
        expect(
          container.read(vaultControllerProvider).hasDuressPassword,
          isTrue,
        );
        final Map<String, dynamic> afterD = _map(metaFile.readAsStringSync());
        expect(afterD['duress'], isA<Map>());
        for (final String key in <String>[
          'hardware_slot',
          'vault_id',
          'password_slot',
          'recovery_slot',
        ]) {
          expect(afterD[key], before[key], reason: '$key 不应被 duress 修改');
        }

        // 删除密码与胁迫冲突 → 既有文案。
        expect(await c.setDeletePassword('duress-password-9'), isFalse);
        expect(
          container.read(vaultControllerProvider).lastError,
          '删除密码不能与主密码或胁迫密码相同',
        );
        // 正常设置 delete。
        expect(await c.setDeletePassword('delete-password-7'), isTrue);
        expect(
          container.read(vaultControllerProvider).hasDeletePassword,
          isTrue,
        );
        final String snapD = metaFile.readAsStringSync();
        final Map<String, dynamic> afterDel = _map(snapD);
        expect(afterDel['delete'], isA<Map>());
        for (final String key in <String>[
          'hardware_slot',
          'vault_id',
          'password_slot',
          'duress',
        ]) {
          expect(afterDel[key], afterD[key], reason: '$key 不应被 delete 修改');
        }

        // 缺 H：设置失败、磁盘不变、lastFailure=hardware。
        fake.failUnwrapUnavailable = true;
        expect(await c.setDuressPassword('another-duress-9'), isFalse);
        VaultState st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareUnavailable);
        expect(metaFile.readAsStringSync(), snapD);
        expect(await c.setDeletePassword('another-delete-7'), isFalse);
        st = container.read(vaultControllerProvider);
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrHardwareUnavailable);
        expect(metaFile.readAsStringSync(), snapD);
        fake.failUnwrapUnavailable = false;

        // clear 不需要 H：别名丢失后也能清除（v2 仍保持，硬件槽不动）。
        fake.simulateKeyLost();
        final int uw1 = fake.unwrapCalls;
        expect(await c.clearDuressPassword(), isTrue);
        expect(fake.unwrapCalls, uw1, reason: 'clearDuressPassword 不得取 H');
        expect(
          container.read(vaultControllerProvider).hasDuressPassword,
          isFalse,
        );
        expect(await c.clearDeletePassword(), isTrue);
        expect(fake.unwrapCalls, uw1, reason: 'clearDeletePassword 不得取 H');
        expect(
          container.read(vaultControllerProvider).hasDeletePassword,
          isFalse,
        );
        final Map<String, dynamic> afterClear = _map(
          metaFile.readAsStringSync(),
        );
        expect(afterClear['duress'], isNull);
        expect(afterClear['delete'], isNull);
        expect(afterClear['schema'], 2);
        expect(afterClear['hardware_slot'], afterDel['hardware_slot']);
        expect(afterClear['vault_id'], afterDel['vault_id']);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('恢复密钥重置（recoverAndResetPassword）', () {
    test('v2 重置：先验恢复密钥；新 H/槽/密码；旧密码失效；恢复密钥仍可解；duress/delete 保留；fail_count=0；硬件失败不写盘并关闭会话', () async {
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      final container = env.container;
      expect(await c.unlock('initial-pass-123'), isTrue);
      expect(await c.setDuressPassword('duress-password-9'), isTrue);
      expect(await c.setDeletePassword('delete-password-7'), isTrue);
      c.lock();
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      // 错一次密码 → fail_count=1（恢复重置后应清零）。
      expect(await c.unlock('wrong-password-xx'), isFalse);
      final String snap = metaFile.readAsStringSync();
      final Map<String, dynamic> before = _map(snap);
      expect(before['fail_count'], 1);

      // 1) 恢复密钥错误：先报无效恢复密钥，不调用硬件。
      final int createBefore = fake.createCalls;
      final RecoveryResetOutcome o1 = await c.recoverAndResetPassword(
        recoveryKey: c.generateRecoveryKey(),
        newPassword: 'reset-password-789',
      );
      expect(o1, RecoveryResetOutcome.invalidRecoveryKey);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.lastError, '恢复密钥无效');
      expect(st.phase, VaultPhase.locked);
      expect(fake.createCalls, createBefore);
      expect(metaFile.readAsStringSync(), snap);

      // 2) 新主密码策略（Step 2）：弱口令 → policyRejected。
      final RecoveryResetOutcome o2 = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'short',
      );
      expect(o2, RecoveryResetOutcome.policyRejected);
      expect(container.read(vaultControllerProvider).lastError, isNotEmpty);
      expect(metaFile.readAsStringSync(), snap);
      // 3) 新密码 == duress → Rust Policy → policyRejected，既有文案。
      final RecoveryResetOutcome o3 = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'duress-password-9',
      );
      expect(o3, RecoveryResetOutcome.policyRejected);
      expect(
        container.read(vaultControllerProvider).lastError,
        '新主密码不能与胁迫密码或删除密码相同',
      );
      expect(metaFile.readAsStringSync(), snap);

      // 4) v2 + 硬件失败：不降级、不写盘、关闭会话、phase 仍 locked。
      fake.failCreate = true;
      final RecoveryResetOutcome o4 = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'reset-password-789',
      );
      expect(o4, RecoveryResetOutcome.hardwareUnavailable);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.handle, isNull);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, contains('恢复密钥'));
      expect(st.lastError, contains('导出数据'));
      expect(metaFile.readAsStringSync(), snap);
      // o3（新密码命中 duress，Rust 在 createSecret 之后才校验 Policy）→ +1；
      // o4（failCreate）→ +1。
      expect(fake.createCalls, createBefore + 2);
      // 仅恢复访问：unlockWithRecovery 仍有效（不改写磁盘）。
      expect(await c.unlockWithRecovery(env.recovery), isTrue);
      expect(container.read(vaultControllerProvider).isHardwareBound, isTrue);
      c.lock();
      expect(metaFile.readAsStringSync(), snap);

      // 5) 修复硬件后重试成功：新 H / 新槽 / 新密码槽 / 新盐；恢复槽/duress/delete 保留。
      fake.failCreate = false;
      final RecoveryResetOutcome o5 = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'reset-password-789',
      );
      expect(o5, RecoveryResetOutcome.success);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(st.lastError, isNull);
      expect(st.handle, isNotNull);
      final Map<String, dynamic> after = _map(metaFile.readAsStringSync());
      expect(after['schema'], 2);
      expect(
        after['vault_id'],
        before['vault_id'],
        reason: 'v2 重置复用合法 v2- vault_id',
      );
      expect(after['hardware_slot'], isNot(before['hardware_slot']));
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(after['argon_salt'], isNot(before['argon_salt']));
      expect(after['fail_count'], 0);
      for (final String key in <String>[
        'recovery_slot',
        'recovery_salt',
        'duress',
        'delete',
      ]) {
        expect(after[key], before[key], reason: '$key 应原样保留');
      }
      expect(
        fake.generation,
        3,
        reason: 'seed 1 次 + o3 的 createSecret 1 次 + 重置成功 1 次',
      );

      // 旧密码失效；新密码可解锁；恢复密钥仍可解；duress 仍进诱饵。
      c.lock();
      expect(await c.unlock('initial-pass-123'), isFalse);
      expect(container.read(vaultControllerProvider).lastError, '密码错误');
      expect(await c.unlock('reset-password-789'), isTrue);
      c.lock();
      expect(await c.unlockWithRecovery(env.recovery), isTrue);
      expect(container.read(vaultControllerProvider).isHardwareBound, isTrue);
      c.lock();
      expect(await c.unlock('duress-password-9'), isTrue);
      expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('纯 v1 重置：硬件不可用 → 原地 v1 重置成功（可用性降级）；硬件可用 → 升级 v2；恢复槽保留', () async {
      const String legacyPw = 'legacy-pass-10';
      final ({String recovery, String meta}) seeded = seedV1(
        password: legacyPw,
        duress: 'duress-password-9',
      );
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final Map<String, dynamic> before = _map(seeded.meta);
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore()
        ..failCreate = true;
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );

      // ---- 硬件不可用：纯 v1 原地重置 ----
      final RecoveryResetOutcome o1 = await c.recoverAndResetPassword(
        recoveryKey: seeded.recovery,
        newPassword: 'v1-reset-pass-123',
      );
      expect(o1, RecoveryResetOutcome.success);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isLegacyV1, isTrue);
      expect(st.isHardwareBound, isFalse);
      expect(st.lastFailure, VaultFailureKind.none);
      Map<String, dynamic> after = _map(metaFile.readAsStringSync());
      expect(after['schema'], 1);
      expect(after.containsKey('hardware_slot'), isFalse);
      expect(after['vault_id'], before['vault_id']);
      expect(after['recovery_slot'], before['recovery_slot']);
      expect(after['recovery_salt'], before['recovery_salt']);
      expect(after['duress'], before['duress']);
      expect(after['fail_count'], 0);
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(fake.createCalls, 1);
      c.lock();
      expect(await c.unlock(legacyPw), isFalse);
      expect(await c.unlock('v1-reset-pass-123'), isTrue);
      c.lock();

      // ---- 硬件恢复可用：再次恢复重置 → 升级 v2 ----
      fake.failCreate = false;
      final RecoveryResetOutcome o2 = await c.recoverAndResetPassword(
        recoveryKey: seeded.recovery,
        newPassword: 'v2-upgraded-pass-123',
      );
      expect(o2, RecoveryResetOutcome.success);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.isLegacyV1, isFalse);
      after = _map(metaFile.readAsStringSync());
      expect(after['schema'], 2);
      expect(after['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(after['vault_id'], isNot(before['vault_id']));
      expect(after['hardware_slot'], isA<Map>());
      expect(after['recovery_slot'], before['recovery_slot']);
      expect(after['duress'], before['duress']);
      expect(after['fail_count'], 0);
      expect(fake.createCalls, 3, reason: '失败 1 次 + 成功 1 次 + 升级 v2 1 次');
      c.lock();
      expect(await c.unlock('v2-upgraded-pass-123'), isTrue);
      c.lock();
      expect(await c.unlockWithRecovery(seeded.recovery), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('备份/恢复集成（CBBX 不变，真实 BackupService + fake）', () {
    File backupFile(String name) => File('${_backupRoot().path}/$name.cbbx');

    Future<File> makeBackup(String name) async {
      final File out = backupFile(name);
      await BackupService().createBackup(vaultDir: _vaultDir(), output: out);
      return out;
    }

    test('同设备恢复 v2：fake 状态未变 → 原密码解锁成功，数据对象完整恢复', () async {
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      expect(await c.unlock('initial-pass-123'), isTrue);
      // 写入一个 dummy 密文对象（控制器不参与，仅验证整库往返）。
      final Directory objects = Directory('${_vaultDir().path}/objects/aa');
      objects.createSync(recursive: true);
      final File obj = File('${objects.path}/bb.cbox');
      final List<int> payload = List<int>.generate(257, (int i) => i & 0xff);
      obj.writeAsBytesSync(payload, flush: true);
      c.lock();
      final File backup = await makeBackup('same_device_v2');
      expect(backup.existsSync(), isTrue);

      // 恢复替换当前库 → 回锁屏。
      await BackupService().restoreBackup(
        backup: backup,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      await c.reloadFromDisk();
      expect(
        env.container.read(vaultControllerProvider).phase,
        VaultPhase.locked,
      );
      expect(fake.generation, 1);
      expect(fake.present, isTrue);
      expect(
        File('${_vaultDir().path}/objects/aa/bb.cbox').readAsBytesSync(),
        payload,
      );

      expect(await c.unlock('initial-pass-123'), isTrue);
      final VaultState st = env.container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(fake.unwrapCalls, 2, reason: '备份前解锁 1 次 + 恢复后解锁 1 次');
      // 恢复后 meta_tag 仍有效（同一 HMAC key / 同 canonical）。
      expect(
        await const VaultMetaIntegrityService().verify(
          File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        ),
        VaultMetaIntegrity.valid,
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('换机/丢 key 恢复 v2 备份：原密码报硬件错误不计数、不销毁；恢复密钥重置后新密码可解锁、旧密码失效', () async {
      final env = await seedV2();
      final c = env.c;
      final fake = env.fake;
      expect(await c.unlock('initial-pass-123'), isTrue);
      c.lock();
      final File backup = await makeBackup('cross_device_v2');

      // 模拟换机/卸载重装/别名丢失：然后恢复备份并回锁屏。
      fake.simulateKeyLost();
      await BackupService().restoreBackup(
        backup: backup,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      await c.reloadFromDisk();
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final String restoredMeta = metaFile.readAsStringSync();
      expect(_map(restoredMeta)['schema'], 2);

      // 原密码：硬件缺失 → 明确硬件错误；fail_count 不增、meta 不写、不销毁。
      expect(await c.unlock('initial-pass-123'), isFalse);
      VaultState st = env.container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, VaultController.kErrHardwareMissing);
      expect(st.lastError, contains('恢复密钥'));
      expect(metaFile.readAsStringSync(), restoredMeta);
      expect(_map(metaFile.readAsStringSync())['fail_count'], 0);
      expect(_map(metaFile.readAsStringSync())['schema'], 2);

      // 用恢复密钥重置主密码并重建绑定（createSecret 在别名缺失时新建）。
      final RecoveryResetOutcome outcome = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'backup-reset-123',
      );
      expect(outcome, RecoveryResetOutcome.success);
      st = env.container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      final Map<String, dynamic> after = _map(metaFile.readAsStringSync());
      expect(after['schema'], 2);
      expect(after['fail_count'], 0);
      expect(
        after['hardware_slot'],
        isNot(_map(restoredMeta)['hardware_slot']),
      );
      c.lock();
      // 旧密码失效；新密码可解锁；恢复密钥仍有效。
      expect(await c.unlock('initial-pass-123'), isFalse);
      expect(await c.unlock('backup-reset-123'), isTrue);
      c.lock();
      expect(await c.unlockWithRecovery(env.recovery), isTrue);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('旧 v1 备份恢复：原密码解锁成功后自动迁移为 v2；恢复密钥仍可解', () async {
      const String legacyPw = 'legacy-pass-10';
      final ({String recovery, String meta}) seeded = seedV1(
        password: legacyPw,
      );
      final File backup = await makeBackup('legacy_v1');
      final String v1Meta = seeded.meta;
      expect(_map(v1Meta)['schema'], 1);

      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      fake.simulateKeyLost(); // 跨设备/清空 fake 状态
      await BackupService().restoreBackup(
        backup: backup,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.reloadFromDisk();
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(container.read(vaultControllerProvider).isLegacyV1, isTrue);

      expect(await c.unlock(legacyPw), isTrue);
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(fake.createCalls, 1);
      final Map<String, dynamic> after = _map(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
      );
      expect(after['schema'], 2);
      expect(after['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(after['hardware_slot'], isA<Map>());
      expect(after['recovery_slot'], _map(v1Meta)['recovery_slot']);
      expect(after['fail_count'], 0);
      c.lock();
      expect(await c.unlockWithRecovery(seeded.recovery), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('旧 v1 备份换机恢复：恢复密钥重置直接升级为 v2（新密码可用、旧密码失效）', () async {
      const String legacyPw = 'legacy-pass-10';
      final ({String recovery, String meta}) seeded = seedV1(
        password: legacyPw,
      );
      final File backup = await makeBackup('legacy_v1_cross_device');

      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      fake.simulateKeyLost();
      await BackupService().restoreBackup(
        backup: backup,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      final ProviderContainer container = newContainer(fake);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.reloadFromDisk();
      expect(container.read(vaultControllerProvider).isLegacyV1, isTrue);

      final RecoveryResetOutcome outcome = await c.recoverAndResetPassword(
        recoveryKey: seeded.recovery,
        newPassword: 'v1-backup-upgraded-123',
      );
      expect(outcome, RecoveryResetOutcome.success);
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      final Map<String, dynamic> after = _map(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
      );
      expect(after['schema'], 2);
      expect(after['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(after['hardware_slot'], isA<Map>());
      expect(after['recovery_slot'], _map(seeded.meta)['recovery_slot']);
      expect(after['fail_count'], 0);
      c.lock();
      expect(await c.unlock(legacyPw), isFalse);
      expect(await c.unlock('v1-backup-upgraded-123'), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('解绑 meta 备份：换机后主密码直接解锁（无需恢复密钥/无需 H）并自动重建硬件绑定', () async {
      final env = await seedV2();
      final c = env.c;
      final FakeHardwareKeyStore fake = env.fake;
      expect(await c.unlock('initial-pass-123'), isTrue);
      // 写入数据对象（备份后按字节比对）。
      final Directory objects = Directory('${_vaultDir().path}/objects/aa');
      objects.createSync(recursive: true);
      final List<int> payload = List<int>.generate(257, (int i) => i & 0xff);
      final File obj = File('${objects.path}/bb.cbox');
      obj.writeAsBytesSync(payload, flush: true);

      // 导出「硬件解绑」meta：无 hardware_slot、v1 兼容密码槽、恢复槽保留。
      final String unboundJson = await c.exportUnboundMeta('initial-pass-123');
      final Map<String, dynamic> unboundMap = _map(unboundJson);
      expect(unboundMap['schema'], 1);
      expect(unboundMap.containsKey('hardware_slot'), isFalse);
      expect(unboundMap['vault_id'], matches(RegExp(r'^v-[0-9a-f]{16}$')));
      expect(unboundMap['recovery_slot'], _map(env.meta)['recovery_slot']);
      expect(unboundMap['fail_count'], _map(env.meta)['fail_count']);
      // 错密码不产出备份（BadPassword）。
      await expectLater(
        c.exportUnboundMeta('wrong-password-9'),
        throwsA(isA<CbxBadPassword>()),
      );
      // 导出不触碰磁盘 meta。
      expect(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        env.meta,
      );
      c.lock();

      // 备份内嵌解绑 meta（vault 数据/对象/索引不变，只换 meta 密钥槽）。
      final File out = File('${_backupRoot().path}/unbound_backup.cbbx');
      await BackupService().createBackup(
        vaultDir: _vaultDir(),
        output: out,
        unboundMeta: utf8.encode(unboundJson),
      );

      // 换机 / 清数据：Keystore 别名全部丢失。
      fake.simulateKeyLost();
      await BackupService().restoreBackup(
        backup: out,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      await c.reloadFromDisk();
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      // 恢复端不感知差异：vault.meta 按字节还原为解绑 meta。
      expect(metaFile.readAsStringSync(), unboundJson);
      expect(
        env.container.read(vaultControllerProvider).isHardwareBound,
        isFalse,
      );

      // 核心断言：主密码直接解锁（不需要恢复密钥、不需要本机 H）。
      expect(await c.unlock('initial-pass-123'), isTrue);
      VaultState st = env.container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.lastFailure, VaultFailureKind.none);
      // 解锁成功后经既有 v1→v2 自动迁移通道重建硬件绑定。
      expect(st.isHardwareBound, isTrue);
      expect(fake.createCalls, greaterThanOrEqualTo(2));
      final Map<String, dynamic> after = _map(metaFile.readAsStringSync());
      expect(after['schema'], 2);
      expect(after['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
      expect(after['hardware_slot'], isA<Map>());
      expect(after['recovery_slot'], _map(unboundJson)['recovery_slot']);
      expect(after['fail_count'], 0);
      // 数据对象完整。
      expect(obj.readAsBytesSync(), payload);
      c.lock();

      // 恢复密钥仍可解（恢复槽保留）；重建绑定后主密码走 v2 路径仍可解。
      expect(await c.unlockWithRecovery(env.recovery), isTrue);
      c.lock();
      expect(await c.unlock('initial-pass-123'), isTrue);
      c.lock();
      expect(await c.unlock('wrong-password-9'), isFalse);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('解绑 meta 备份换机恢复 + 恢复密钥重置：升级 v2（硬件不可用时主密码解锁仍可用）', () async {
      final env = await seedV2();
      final c = env.c;
      final FakeHardwareKeyStore fake = env.fake;
      expect(await c.unlock('initial-pass-123'), isTrue);
      final String unboundJson = await c.exportUnboundMeta('initial-pass-123');
      c.lock();
      final File out = File('${_backupRoot().path}/unbound_backup2.cbbx');
      await BackupService().createBackup(
        vaultDir: _vaultDir(),
        output: out,
        unboundMeta: utf8.encode(unboundJson),
      );

      // 换机后硬件不可用（Keystore 异常）：恢复 + 恢复密钥重置走纯 v1 就地回退。
      fake.simulateKeyLost();
      fake.failCreate = true;
      await BackupService().restoreBackup(
        backup: out,
        vaultDir: _vaultDir(),
        replaceExisting: true,
      );
      await c.reloadFromDisk();
      // 解绑 meta 上硬件不可用不阻断主密码解锁（迁移失败保留 v1 形态）。
      expect(await c.unlock('initial-pass-123'), isTrue);
      final Map<String, dynamic> mid = _map(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
      );
      expect(mid['schema'], 1);
      expect(mid.containsKey('hardware_slot'), isFalse);
      c.lock();
      // 恢复密钥重置（就地 v1）后新密码可解锁、旧密码失效、恢复槽保留。
      final RecoveryResetOutcome outcome = await c.recoverAndResetPassword(
        recoveryKey: env.recovery,
        newPassword: 'unbound-reset-123',
      );
      expect(outcome, RecoveryResetOutcome.success);
      final Map<String, dynamic> after = _map(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
      );
      expect(after['recovery_slot'], _map(unboundJson)['recovery_slot']);
      c.lock();
      expect(await c.unlock('initial-pass-123'), isFalse);
      expect(await c.unlock('unbound-reset-123'), isTrue);
      c.lock();
      expect(await c.unlockWithRecovery(env.recovery), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
