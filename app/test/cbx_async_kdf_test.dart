// E. 重 KDF 的 worker isolate 异步变体测试：
// - CbxCore.*Async（createVault/createVaultV2/addRecoverySlot/unlock/unlockV2/precheck/
//   changePassword/changePasswordV2/enableHardware/resetPassword/unlockWithRecovery/
//   setDuress/setDelete/setDuressV2/setDeleteV2/exportUnboundMeta）经 Isolate.run 执行，
//   返回值/句柄/异常（CbxDuress/CbxDelete/CbxBadPassword 等）语义与同步版本一致；
// - VaultController 在 debugForceAsyncKdf=true 下走异步 KDF 接线（Android 生产路径）。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/hardware_key_store.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_hardware_key_store.dart';
import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Directory _guardDir() => Directory('${isolatedVaultParent.path}/vault_guard');

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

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
    startIsolatedVault('cbx_async_kdf');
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

  test('CbxCore.*Async v1：跨 worker 句柄/异常语义与同步版一致（含 duress/delete/recovery/reset）', () async {
    final CbxCore core = CbxCore.instance();
    final created = await core.createVaultAsync(
      'initial-pass-123',
      mKib: 1024,
      t: 1,
      p: 1,
    );
    expect(created.handle, greaterThan(0));
    final String recovery = core.generateRecoveryKey();
    final String withRecovery = await core.addRecoverySlotAsync(
      created.handle,
      created.metaJson,
      recovery,
    );
    final String withDuress = await core.setDuressAsync(
      withRecovery,
      'duress-pass-999',
    );
    final String withDelete = await core.setDeleteAsync(
      withDuress,
      'delete-pass-888',
    );

    // precheck：普通密码返回 None（正常完成）；duress/delete 精确抛对应异常。
    await core.precheckPasswordAsync(withDelete, 'wrong-password-xx');
    await expectLater(
      core.precheckPasswordAsync(withDelete, 'duress-pass-999'),
      throwsA(isA<CbxDuress>()),
    );
    await expectLater(
      core.precheckPasswordAsync(withDelete, 'delete-pass-888'),
      throwsA(isA<CbxDelete>()),
    );
    await expectLater(
      core.precheckPasswordAsync(withDelete, 'initial-pass-123'),
      completes,
    );

    // 同步 unlock（主线程打开库）与 worker unlock 共用同一 DLL 全局会话表。
    final int h = await core.unlockAsync(withDelete, 'initial-pass-123');
    expect(h, greaterThan(0));
    final String changed = await core.changePasswordAsync(
      h,
      withDelete,
      'initial-pass-123',
      'newpassword1',
    );
    expect(_map(changed).containsKey('password_slot'), isTrue);
    await expectLater(
      core.unlockAsync(changed, 'initial-pass-123'),
      throwsA(isA<CbxBadPassword>()),
    );
    final int h2 = await core.unlockAsync(changed, 'newpassword1');
    expect(h2, greaterThan(0));

    // 恢复密钥异步解锁 + 异步重置主密码（v1 原地重置）。
    final int rh = await core.unlockWithRecoveryAsync(changed, recovery);
    expect(rh, greaterThan(0));
    final String reset = await core.resetPasswordAsync(
      rh,
      changed,
      'reset-master-pass-77',
    );
    expect(_map(reset)['fail_count'], 0);
    final int h3 = await core.unlockAsync(reset, 'reset-master-pass-77');
    expect(h3, greaterThan(0));
    await expectLater(
      core.unlockAsync(reset, 'newpassword1'),
      throwsA(isA<CbxBadPassword>()),
    );

    core.close(created.handle);
    core.close(h);
    core.close(h2);
    core.close(rh);
    core.close(h3);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('CbxCore.*Async v2：createVaultV2/unlockV2/precheck/changePasswordV2/enableHardware/exportUnboundMeta', () async {
    final CbxCore core = CbxCore.instance();
    final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
    final String vaultId = core.generateVaultId();
    final HardwareSecret sec = await fake.createSecret(vaultId);
    final created = await core.createVaultV2Async(
      'initial-pass-123',
      vaultId,
      sec.h,
      sec.slotJson,
      mKib: 1024,
      t: 1,
      p: 1,
    );
    expect(created.handle, greaterThan(0));
    final String recovery = core.generateRecoveryKey();
    final String meta = await core.addRecoverySlotAsync(
      created.handle,
      created.metaJson,
      recovery,
    );
    expect(_map(meta)['schema'], 2);

    final int h = await core.unlockV2Async(meta, 'initial-pass-123', sec.h);
    expect(h, greaterThan(0));
    await expectLater(
      core.unlockV2Async(meta, 'wrong-password-xx', sec.h),
      throwsA(isA<CbxBadPassword>()),
    );

    // v2 duress/delete 设置走 worker；precheck 仍只做纯密码判定。
    final String withDuress = await core.setDuressV2Async(
      meta,
      sec.h,
      'duress-pass-999',
    );
    final String withDelete = await core.setDeleteV2Async(
      withDuress,
      sec.h,
      'delete-pass-888',
    );
    await expectLater(
      core.precheckPasswordAsync(withDelete, 'duress-pass-999'),
      throwsA(isA<CbxDuress>()),
    );
    await expectLater(
      core.precheckPasswordAsync(withDelete, 'delete-pass-888'),
      throwsA(isA<CbxDelete>()),
    );

    final String changed = await core.changePasswordV2Async(
      h,
      withDelete,
      sec.h,
      'initial-pass-123',
      'newpassword1',
    );
    final int h2 = await core.unlockV2Async(changed, 'newpassword1', sec.h);
    expect(h2, greaterThan(0));

    // 导出解绑 meta：无 hardware_slot / schema 1（备份不被本函数修改）。
    final String unbound = await core.exportUnboundMetaAsync(
      h2,
      changed,
      'newpassword1',
      hwSecret: sec.h,
    );
    expect(_map(unbound)['schema'], 1);
    expect(_map(unbound).containsKey('hardware_slot'), isFalse);

    // v1 → v2 迁移（enableHardwareAsync）。
    final v1 = await core.createVaultAsync(
      'initial-pass-123',
      mKib: 1024,
      t: 1,
      p: 1,
    );
    final String newVaultId = core.generateVaultId();
    final HardwareSecret sec2 = await fake.createSecret(newVaultId);
    final String migrated = await core.enableHardwareAsync(
      v1.handle,
      v1.metaJson,
      'initial-pass-123',
      sec2.h,
      sec2.slotJson,
      newVaultId,
    );
    expect(_map(migrated)['schema'], 2);
    final int mh = await core.unlockV2Async(
      migrated,
      'initial-pass-123',
      sec2.h,
    );
    expect(mh, greaterThan(0));

    core.close(created.handle);
    core.close(h);
    core.close(h2);
    core.close(v1.handle);
    core.close(mh);
    sec.wipe();
    sec2.wipe();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('VaultController 异步 KDF 接线（debugForceAsyncKdf）：建库/解锁/设置 duress+delete/逃生', () async {
    debugForceAsyncKdf = true;
    final ProviderContainer c = ProviderContainer();
    addTearDown(() async {
      final VaultState s = c.read(vaultControllerProvider);
      if (s.handle != null) c.read(vaultControllerProvider.notifier).lock();
      c.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    final VaultController ctl = c.read(vaultControllerProvider.notifier);
    await ctl.createVault(
      password: 'initial-pass-123',
      tier: KdfTier.low,
      recoveryKey: ctl.generateRecoveryKey(),
    );
    expect(c.read(vaultControllerProvider).phase, VaultPhase.unlocked);
    ctl.lock();
    expect(await ctl.unlock('wrong-password-xx'), isFalse);
    expect(
      c.read(vaultControllerProvider).lastFailure,
      VaultFailureKind.badPassword,
    );
    expect(await ctl.unlock('initial-pass-123'), isTrue);
    expect(c.read(vaultControllerProvider).phase, VaultPhase.unlocked);

    expect(await ctl.setDuressPassword('duress-pass-999'), isTrue);
    expect(await ctl.setDeletePassword('delete-pass-888'), isTrue);
    final String meta = File('${_vaultDir().path}/vault.meta').readAsStringSync();
    expect(meta, contains('"duress"'));
    expect(meta, contains('"delete"'));

    // duress 逃生（诱饵库的 createVaultAsync/unlockAsync 也走 worker）。
    ctl.lock();
    expect(await ctl.unlock('duress-pass-999'), isTrue);
    expect(c.read(vaultControllerProvider).phase, VaultPhase.decoy);
    await ctl.reloadFromDisk();
    expect(await ctl.unlock('delete-pass-888'), isTrue);
    expect(c.read(vaultControllerProvider).phase, VaultPhase.decoy);
    expect(c.read(vaultControllerProvider).metaJson, isNull);
    expect(_vaultDir().existsSync(), isFalse);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
