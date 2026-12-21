import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/hardware_key_store.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/ui/ds/ds_button.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_hardware_key_store.dart';
import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

/// 推进真实异步 IO/Argon2（fake-async widget 测试里必须 runAsync）并等待动画收敛。
Future<void> _settle(WidgetTester tester, {int ms = 150}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump();
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 10));
  while (tester.binding.hasScheduledFrame &&
      DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeMetaTagHmac hmac;

  setUp(() {
    startIsolatedVault('hw_ui');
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

  /// 真实 DLL + fake 生成 v2 库落盘（快档 1024/1/1），可带 duress/delete；带有效 meta_tag。
  Future<({String recovery, String vaultId, Uint8List h})> seedV2(
    FakeHardwareKeyStore fake, {
    String password = 'initial-pass-123',
    String? duress,
    String? delete,
  }) async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final String vaultId = core.generateVaultId();
    final HardwareSecret secret = await fake.createSecret(vaultId);
    final Uint8List h = Uint8List.fromList(secret.h);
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
    final String recovery = core.generateRecoveryKey();
    String meta = core.addRecoverySlot(
      created.handle,
      created.metaJson,
      recovery,
    );
    if (duress != null) meta = core.setDuressV2(meta, h, duress);
    if (delete != null) meta = core.setDeleteV2(meta, h, delete);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(tagVaultMeta(meta));
    return (recovery: recovery, vaultId: vaultId, h: h);
  }

  Future<void> gotoTierStep(WidgetTester tester, String password) async {
    await tester.enterText(
      find.byKey(const ValueKey('secret.setup.pw')),
      password,
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('secret.setup.pw2')),
      password,
    );
    await tester.pump();
    await tester.ensureVisible(find.text('下一步'));
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.ensureVisible(find.text('下一步'));
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
  }

  Future<void> gotoRecovery(WidgetTester tester, ProviderContainer c) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(container: c, child: const CipherShieldApp()),
    );
    await _settle(tester);
    expect(find.text('输入主密码'), findsOneWidget);
    await tester.ensureVisible(find.text('用恢复密钥恢复'));
    await tester.tap(find.text('用恢复密钥恢复'));
    await tester.pumpAndSettle();
    expect(find.text('恢复密钥恢复'), findsOneWidget);
  }

  // =====================================================================
  // SetupPage
  // =====================================================================
  group('SetupPage 硬件绑定', () {
    testWidgets(
      'fake 硬件：第 3 步显示“本机硬件绑定”说明；完成创建 → 磁盘 v2（schema 2 / v2- id / hardware_slot / recovery_slot）',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 2800);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);
        final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
        final ProviderContainer container = newContainer(fake);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const CipherShieldApp(),
          ),
        );
        await _settle(tester);
        expect(find.text('设置主密码'), findsOneWidget);
        await gotoTierStep(tester, 'initial-pass-123');
        expect(find.text('密钥派生强度'), findsOneWidget);
        expect(find.text('本机硬件绑定'), findsOneWidget);
        expect(find.textContaining('需用恢复密钥重置主密码'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('setup.hardwareBinding')),
          findsOneWidget,
        );

        await tester.ensureVisible(find.text('低配档'));
        await tester.tap(find.text('低配档'));
        await tester.pump();
        await tester.ensureVisible(find.text('完成创建'));
        await tester.tap(find.text('完成创建'));
        await _settle(tester, ms: 900);

        expect(find.text('图片'), findsWidgets);
        final Map<String, dynamic> meta = _map(
          File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        );
        expect(meta['schema'], 2);
        expect(meta['vault_id'], matches(RegExp(r'^v2-[0-9a-f]{16}$')));
        expect(meta['hardware_slot'], isA<Map>());
        expect(meta['recovery_slot'], isA<Map>());
        expect(fake.createCalls, 1);
        final VaultState st = container.read(vaultControllerProvider);
        expect(st.phase, VaultPhase.unlocked);
        expect(st.isHardwareBound, isTrue);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets(
      'fake.failCreate：不写 vault.meta、留在向导并显示硬件创建失败文案（controller.lastError）',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(1200, 2800);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);
        final FakeHardwareKeyStore fake = FakeHardwareKeyStore()
          ..failCreate = true;
        final ProviderContainer container = newContainer(fake);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const CipherShieldApp(),
          ),
        );
        await _settle(tester);
        await gotoTierStep(tester, 'initial-pass-123');
        await tester.ensureVisible(find.text('低配档'));
        await tester.tap(find.text('低配档'));
        await tester.pump();
        await tester.ensureVisible(find.text('完成创建'));
        await tester.tap(find.text('完成创建'));
        await _settle(tester, ms: 600);

        expect(find.textContaining('无法创建本机硬件密钥'), findsOneWidget);
        expect(find.textContaining('未创建保险箱'), findsOneWidget);
        expect(File('${_vaultDir().path}/vault.meta').existsSync(), isFalse);
        expect(find.text('密钥派生强度'), findsOneWidget);
        expect(find.text('图片'), findsNothing);
        expect(fake.createCalls, 1);
        final VaultState st = container.read(vaultControllerProvider);
        expect(st.phase, isNot(VaultPhase.unlocked));
        expect(st.lastFailure, VaultFailureKind.hardware);
        expect(st.lastError, VaultController.kErrCreateHardware);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('默认 Unsupported（桌面/既有）：第 3 步不显示硬件绑定说明', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      await gotoTierStep(tester, 'initial-pass-123');
      expect(find.text('密钥派生强度'), findsOneWidget);
      expect(find.text('本机硬件绑定'), findsNothing);
      expect(find.byKey(const ValueKey('setup.hardwareBinding')), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  // =====================================================================
  // RecoveryPage
  // =====================================================================
  group('RecoveryPage 内联重置', () {
    testWidgets('策略/一致性提示与按钮门控；填恢复密钥+合规新密码 → 验证并重置主密码 → 进入 shell、新密码可解、旧密码失效', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      final ({String recovery, String vaultId, Uint8List h}) seeded =
          await seedV2(fake);
      final String oldMeta = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      final ProviderContainer container = newContainer(fake);
      await gotoRecovery(tester, container);
      expect(find.text('验证并重置主密码'), findsOneWidget);
      expect(find.text('仅恢复访问（不重置主密码）'), findsNothing);
      expect(find.byKey(const ValueKey('secret.recovery')), findsOneWidget);
      expect(find.byKey(const ValueKey('secret.recovery.new')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('secret.recovery.new2')),
        findsOneWidget,
      );

      DsButton resetButton() =>
          tester.widget<DsButton>(find.byKey(const ValueKey('recovery.reset')));
      expect(resetButton().onPressed, isNull, reason: '空表单主按钮禁用');

      // 新密码策略提示（复用 Step 2 口径：label=新密码）。
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new')),
        'short',
      );
      await tester.pump();
      expect(find.text('新密码至少 12 位'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('recovery.policy.error')),
        findsOneWidget,
      );
      expect(resetButton().onPressed, isNull);
      // 强度条存在（仅提示，不 gating）。
      expect(find.byKey(const ValueKey('recovery.strength')), findsOneWidget);

      // 合法新密码 + 不一致确认 → 不一致提示、主按钮仍禁用。
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new')),
        'reset-password-789',
      );
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new2')),
        'reset-password-78',
      );
      await tester.pump();
      expect(find.text('两次输入的新主密码不一致'), findsOneWidget);
      expect(resetButton().onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new2')),
        'reset-password-789',
      );
      await tester.pump();
      expect(find.text('两次输入的新主密码不一致'), findsNothing);
      // 尚未填恢复密钥 → 仍禁用。
      expect(resetButton().onPressed, isNull);
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery')),
        seeded.recovery,
      );
      await tester.pump();
      expect(resetButton().onPressed, isNotNull);

      await tester.ensureVisible(find.text('验证并重置主密码'));
      await tester.tap(find.text('验证并重置主密码'));
      await _settle(tester, ms: 1000);

      // 成功后进入 shell（HomeShell），状态 unlocked + 硬件绑定。
      expect(find.text('图片'), findsWidgets);
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.lastFailure, VaultFailureKind.none);
      final String newMetaStr = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      final Map<String, dynamic> after = _map(newMetaStr);
      expect(after['schema'], 2);
      expect(after['vault_id'], seeded.vaultId);
      expect(after['hardware_slot'], isNot(_map(oldMeta)['hardware_slot']));
      expect(after['password_slot'], isNot(_map(oldMeta)['password_slot']));
      expect(after['recovery_slot'], _map(oldMeta)['recovery_slot']);
      expect(after['fail_count'], 0);

      // 新密码 + 新 H 可解；旧密码失效（真实 DLL）。
      final CbxCore core = CbxCore.instance();
      final Map<String, dynamic> slot = (after['hardware_slot'] as Map)
          .cast<String, dynamic>();
      final Uint8List hNew = await fake.unwrap(
        seeded.vaultId,
        nonceHex: slot['nonce'] as String,
        ctHex: slot['ct'] as String,
      );
      final int h = core.unlockV2(newMetaStr, 'reset-password-789', hNew);
      expect(h, greaterThan(0));
      core.close(h);
      expect(
        () => core.unlockV2(newMetaStr, 'initial-pass-123', hNew),
        throwsA(isA<CbxBadPassword>()),
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('v2 硬件失败：显示硬件文案 + 次要按钮“仅恢复访问（不重置主密码）”；点击后进 shell 且磁盘 meta 未变', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      final ({String recovery, String vaultId, Uint8List h}) seeded =
          await seedV2(fake);
      fake.failCreate = true;
      final String metaBefore = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      final ProviderContainer container = newContainer(fake);
      await gotoRecovery(tester, container);
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery')),
        seeded.recovery,
      );
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new')),
        'reset-password-789',
      );
      await tester.enterText(
        find.byKey(const ValueKey('secret.recovery.new2')),
        'reset-password-789',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('验证并重置主密码'));
      await tester.tap(find.text('验证并重置主密码'));
      await _settle(tester, ms: 800);

      // 仍在恢复页；显示硬件失败文案；出现“仅恢复访问”次要按钮。
      expect(find.text('恢复密钥恢复'), findsOneWidget);
      expect(find.textContaining('本机硬件密钥'), findsWidgets);
      expect(find.byKey(const ValueKey('recovery.error')), findsOneWidget);
      expect(find.textContaining('当前可先用恢复密钥进入并导出数据'), findsOneWidget);
      expect(find.text('仅恢复访问（不重置主密码）'), findsOneWidget);
      expect(find.byKey(const ValueKey('recovery.only.hint')), findsOneWidget);
      // 不降级、不写盘、不建会话。
      VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.handle, isNull);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        metaBefore,
      );
      expect(fake.createCalls, 2, reason: 'seed 1 次 + 失败重置 1 次');

      // 次要入口：仅恢复访问（不重置主密码）→ 进入 shell，磁盘 meta 逐字节不变。
      await tester.ensureVisible(find.text('仅恢复访问（不重置主密码）'));
      await tester.tap(find.text('仅恢复访问（不重置主密码）'));
      await _settle(tester, ms: 800);
      expect(find.text('图片'), findsWidgets);
      st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.isHardwareBound, isTrue);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        metaBefore,
      );
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  // =====================================================================
  // LockPage
  // =====================================================================
  group('LockPage 失败类别与限速', () {
    testWidgets('错误主密码仍限速（请 N 秒后重试）；缺 H 时正确密码显示硬件文案、不限速、不显示“密码错误”', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      await seedV2(fake);
      final ProviderContainer container = newContainer(fake);
      await container.read(settingsProvider.notifier).set((AppSettings s) {
        s.unlockFailDelayMs = 500;
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CipherShieldApp(),
        ),
      );
      await _settle(tester);
      expect(find.text('输入主密码'), findsOneWidget);

      // ① 错误主密码（H 正常）：badPassword 才计入限速（base 500ms × failCount 1）。
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'wrong-password-xx',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 350);
      expect(find.text('请 1 秒后重试'), findsOneWidget);
      expect(
        container.read(vaultControllerProvider).lastFailure,
        VaultFailureKind.badPassword,
      );
      expect(container.read(vaultControllerProvider.notifier).failCount, 1);
      // 等待限速结束。
      await tester.pump(const Duration(milliseconds: 700));
      await _settle(tester, ms: 80);

      // ② 别名丢失后输入正确密码：显示硬件缺失文案、不限速。
      fake.simulateKeyLost();
      final String diskBefore = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'initial-pass-123',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 450);

      expect(find.textContaining('本机硬件密钥不存在或已失效'), findsOneWidget);
      expect(find.textContaining('请用恢复密钥重置主密码'), findsOneWidget);
      expect(find.text('密码错误'), findsNothing);
      expect(find.textContaining('秒后重试'), findsNothing);
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.locked);
      expect(st.lastFailure, VaultFailureKind.hardware);
      expect(st.lastError, VaultController.kErrHardwareMissing);
      expect(st.lastError, isNot('密码错误'));
      // 硬件失败：fail_count 不增、不写盘。
      expect(container.read(vaultControllerProvider.notifier).failCount, 1);
      expect(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        diskBefore,
      );
      expect(_map(diskBefore)['fail_count'], 1);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('缺 H 时输入 duress 仍进诱饵壳，且零 Keystore unwrap 调用', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final FakeHardwareKeyStore fake = FakeHardwareKeyStore();
      await seedV2(fake, duress: 'duress-password-9');
      fake.simulateKeyLost();
      final ProviderContainer container = newContainer(fake);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CipherShieldApp(),
        ),
      );
      await _settle(tester);
      expect(find.text('输入主密码'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'duress-password-9',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 700);

      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.decoy);
      expect(st.lastFailure, VaultFailureKind.none);
      expect(fake.unwrapCalls, 0, reason: 'duress 命中必须零 Keystore 调用');
      expect(find.text('图片'), findsWidgets);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
