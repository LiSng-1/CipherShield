// 锁屏页在「连续失败锁定」态仍必须允许输入与提交（delete/duress 逃生）：
// - 输入框 enabled、解锁按钮 onPressed 非空（即使存在重试倒计时）；
// - 普通主密码提交后由 controller 返回 locked 错误提示、计数不增长；
// - duress 提交后仍能进入诱饵壳（恢复密钥入口保留）。
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/fail_policy.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/vault_fail_guard.dart';
import 'package:cipher_shield/ui/ds/ds_button.dart';
import 'package:cipher_shield/ui/widgets/secret_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_fail_guard_signer.dart';
import 'support/fake_meta_tag_hmac.dart';
import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Directory _guardDir() => Directory('${isolatedVaultParent.path}/vault_guard');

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

  setUp(() async {
    startIsolatedVault('lock_page_escape');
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

  Future<ProviderContainer> seedLocked(
    WidgetTester tester, {
    required int delayMs,
  }) async {
    // testWidgets 默认运行在 FakeAsync 中：建库/失败计数涉及真实文件 IO 与
    // MethodChannel 异步，必须在 runAsync 里完成种子阶段。
    final ProviderContainer? seeded = await tester.runAsync(() async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault(
      'initial-pass-123',
      mKib: 1024,
      t: 1,
      p: 1,
    );
    final String recovery = core.generateRecoveryKey();
    String meta = core.addRecoverySlot(created.handle, created.metaJson, recovery);
    meta = core.setDuress(meta, 'duress-pass-999');
    meta = core.setDelete(meta, 'delete-pass-888');
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(tagVaultMeta(meta));

    final ProviderContainer c = ProviderContainer(
      overrides: [
        vaultFailGuardStoreProvider.overrideWithValue(
          FileVaultFailGuardStore(
            File('${_guardDir().path}/fail_guard.json'),
            signer: FakeFailGuardSigner(),
          ),
        ),
      ],
    );
    addTearDown(() async {
      final VaultState s = c.read(vaultControllerProvider);
      if (s.handle != null) c.read(vaultControllerProvider.notifier).lock();
      c.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await c.read(settingsProvider.notifier).set((AppSettings s) {
      s.failPolicy = failPolicyToJson(FailPolicy.lock);
      s.selfDestructThreshold = 2;
      s.unlockFailDelayMs = delayMs;
    });
    final VaultController ctl = c.read(vaultControllerProvider.notifier);
    expect(await ctl.unlock('wrong-password-xx'), isFalse);
    expect(await ctl.unlock('wrong-password-xx'), isFalse);
    expect(ctl.isFailLocked, isTrue);
    expect(ctl.failCount, 2);
    return c;
    });
    return seeded!;
  }

  testWidgets('锁定态仍可输入/提交：普通密码得到 locked 提示且不计数，duress 进入诱饵（倒计时不挡逃生）', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // 60 秒重试延迟：锁定态 + 存在倒计时时也必须可以提交逃生密码。
    final ProviderContainer container = await seedLocked(
      tester,
      delayMs: 60000,
    );
    final VaultController ctl = container.read(
      vaultControllerProvider.notifier,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CipherShieldApp(),
      ),
    );
    await _settle(tester);
    expect(find.text('账户已锁定'), findsOneWidget);
    // 恢复密钥入口保留。
    expect(find.byKey(const ValueKey('lock.recover')), findsOneWidget);

    final SecretField field = tester.widget<SecretField>(
      find.byKey(const ValueKey('secret.lock')),
    );
    expect(field.enabled, isTrue, reason: '锁定态输入框必须保持可输入');
    final DsButton unlockBtn = tester.widget<DsButton>(
      find.widgetWithText(DsButton, '解锁'),
    );
    expect(
      unlockBtn.onPressed,
      isNotNull,
      reason: '锁定态（含倒计时）解锁按钮必须可提交逃生密码',
    );

    // 普通主密码：controller 返回 locked，不计数；页面给出锁定错误提示。
    await tester.enterText(
      find.byKey(const ValueKey('secret.lock')),
      'initial-pass-123',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('解锁'));
    await tester.tap(find.text('解锁'));
    await _settle(tester, ms: 250);
    expect(ctl.failCount, 2, reason: '锁定态普通密码不得计数');
    expect(
      container.read(vaultControllerProvider).lastFailure,
      VaultFailureKind.locked,
    );
    expect(container.read(vaultControllerProvider).lastError, VaultController.kErrLocked);
    expect(find.text(VaultController.kErrLocked), findsOneWidget);
    expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);

    // duress：即使倒计时仍在，仍能进入诱饵壳。
    await tester.enterText(
      find.byKey(const ValueKey('secret.lock')),
      'duress-pass-999',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('解锁'));
    await tester.tap(find.text('解锁'));
    await _settle(tester, ms: 700);
    expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
    expect(find.text('图片'), findsWidgets);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
