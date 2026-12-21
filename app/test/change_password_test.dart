import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/password_policy.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';

Directory _vaultDir() => isolatedVaultRoot;

void main() {
  setUp(() {
    startIsolatedVault('change_password');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  group('validatePasswordChange（改密输入校验纯函数）', () {
    test('原密码为空拒绝（优先于新密码策略）', () {
      expect(
        validatePasswordChange(
          oldPassword: '',
          newPassword: 'password1234', // 同时是弱新密码，但原密码空优先
          confirmPassword: 'password1234',
        ),
        '请输入原密码',
      );
    });

    test('新密码为空拒绝', () {
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: '',
          confirmPassword: '',
        ),
        '请输入新密码',
      );
    });

    test('新密码短于 12 位拒绝（label 为“新密码”）', () {
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: 'short',
          confirmPassword: 'short',
        ),
        '新密码至少 12 位',
      );
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: 'a' * 11,
          confirmPassword: 'a' * 11,
        ),
        '新密码至少 12 位',
      );
    });

    test('新密码走完整策略：常见弱口令/全相同/序列/键盘/短纯数字均拒绝', () {
      String? check(String next) => validatePasswordChange(
        oldPassword: 'abcdefghij',
        newPassword: next,
        confirmPassword: next,
      );
      expect(check('password1234'), '密码过于常见（包括简单的变形），请换一个或使用生成器');
      expect(check('a' * 12), '密码几乎只有一个字符，请使用更随机的组合');
      expect(check('abcdefghijkl'), '密码是明显的连续升序或降序，请换一个更随机的密码');
      expect(check('qwertyuiopas'), '密码是常见的键盘走位序列，请换一个更随机的密码');
      expect(check('583920174625'), '纯数字密码太短，容易被猜中；请加入字母或使用生成器');
      // 12 位 no longer 足够：旧值 'abcdefghijkl' 现在按序列拒绝。
      expect(check('abcdefghijkl'), isNot(isNull));
    });

    test('两次输入不一致拒绝', () {
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: 'newpassword1',
          confirmPassword: 'newpassword2',
        ),
        '两次输入的新密码不一致',
      );
    });

    test('新旧密码相同拒绝（改为合法旧值 initial-pass-123）', () {
      expect(
        validatePasswordChange(
          oldPassword: 'initial-pass-123',
          newPassword: 'initial-pass-123',
          confirmPassword: 'initial-pass-123',
        ),
        '新密码与原密码相同（拒绝，换一个新密码）',
      );
    });

    test('合法输入通过（返回 null）；旧 10 位/8 位原密码不应用新策略', () {
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: 'newpassword1',
          confirmPassword: 'newpassword1',
        ),
        isNull,
      );
      // 原密码甚至可以是 8 位/黑名单旧值：只要求非空，不套用新主密码策略。
      expect(
        validatePasswordChange(
          oldPassword: '12345678',
          newPassword: 'initial-pass-123',
          confirmPassword: 'initial-pass-123',
        ),
        isNull,
      );
      expect(
        validatePasswordChange(
          oldPassword: 'password123',
          newPassword: 'initial-pass-123',
          confirmPassword: 'initial-pass-123',
        ),
        isNull,
      );
    });

    test('合法但强度“弱/一般”的新密码允许（强度仅提示，不拦截）', () {
      for (final String next in <String>[
        'aabbccddeeff', // 弱
        'newpassword1', // 一般
        '5839201746258392', // 16 位纯数字：允许但强度一般
      ]) {
        expect(
          validatePasswordChange(
            oldPassword: 'abcdefghij',
            newPassword: next,
            confirmPassword: next,
          ),
          isNull,
          reason: next,
        );
      }
      expect(
        assessMasterPassword('aabbccddeeff').band,
        PasswordStrengthBand.weak,
      );
      expect(assessMasterPassword('aabbccddeeff').policy.accepted, isTrue);
    });

    test('校验顺序：旧空 → 新空 → 新密码策略 → 两次一致 → 新旧相同', () {
      // 弱新密码 + 两次不一致：先报策略错误。
      expect(
        validatePasswordChange(
          oldPassword: 'abcdefghij',
          newPassword: 'password1234',
          confirmPassword: 'password12345',
        ),
        '密码过于常见（包括简单的变形），请换一个或使用生成器',
      );
      // 新密码合法 + 两次不一致：报不一致（不误报新旧相同）。
      expect(
        validatePasswordChange(
          oldPassword: 'initial-pass-123',
          newPassword: 'newpassword1',
          confirmPassword: 'newpassword2',
        ),
        '两次输入的新密码不一致',
      );
      // 新密码合法 + 两次一致 + 与旧相同：报相同。
      expect(
        validatePasswordChange(
          oldPassword: 'initial-pass-123',
          newPassword: 'initial-pass-123',
          confirmPassword: 'initial-pass-123',
        ),
        '新密码与原密码相同（拒绝，换一个新密码）',
      );
    });
  });

  group('VaultController.changePassword（真实 FFI 全链）', () {
    test('错误原密码→false+错误码8文案；正确原密码→重包裹落盘，新密码可解锁旧密码拒绝', () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );

      // 低配档创建（Argon2id 快速档，测试提速）；新策略要求合规主密码。
      await c.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      final int? handle = container.read(vaultControllerProvider).handle;
      expect(handle, isNotNull);

      // ① 错误原密码：false + lastError=原密码错误（Rust BadPassword→8）
      expect(await c.changePassword('wrongwrong1', 'newpassword1'), isFalse);
      expect(container.read(vaultControllerProvider).lastError, '原密码错误');

      // ② 正确原密码：true，meta 原子写回，会话句柄不变仍解锁态
      expect(
        await c.changePassword('initial-pass-123', 'newpassword1'),
        isTrue,
      );
      final VaultState st = container.read(vaultControllerProvider);
      expect(st.phase, VaultPhase.unlocked);
      expect(st.handle, handle);

      // ③ 落盘 vault.meta：新密码可解锁、旧密码被拒（BadPassword=8）
      final String meta = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      final CbxCore core = CbxCore.instance();
      final int h = core.unlock(meta, 'newpassword1');
      core.close(h);
      expect(
        () => core.unlock(meta, 'initial-pass-123'),
        throwsA(isA<CbxBadPassword>()),
      );

      // ④ 未解锁态不可改密
      c.lock();
      expect(await c.changePassword('newpassword1', 'anotherpw123'), isFalse);
      expect(container.read(vaultControllerProvider).lastError, '仅解锁状态可修改主密码');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('控制器兜底：弱新密码/新旧相同均被拒绝且不写盘；旧密码仍可解锁', () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(() {
        final VaultState s = container.read(vaultControllerProvider);
        if (s.handle != null) {
          container.read(vaultControllerProvider.notifier).lock();
        }
        container.dispose();
      });
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      final File metaFile = File('${_vaultDir().path}/vault.meta');
      final String before = metaFile.readAsStringSync();

      // 常见弱口令（绕过 UI 仍拒绝）：先策略、后验旧；不进入 Argon2/不写盘。
      expect(
        await c.changePassword('initial-pass-123', 'password1234'),
        isFalse,
      );
      expect(
        container.read(vaultControllerProvider).lastError,
        '密码过于常见（包括简单的变形），请换一个或使用生成器',
      );
      expect(metaFile.readAsStringSync(), before);

      // 全相同 12 位（旧测试误当合法）。
      expect(await c.changePassword('initial-pass-123', 'a' * 12), isFalse);
      expect(
        container.read(vaultControllerProvider).lastError,
        '密码几乎只有一个字符，请使用更随机的组合',
      );

      // 12 位纯数字。
      expect(
        await c.changePassword('initial-pass-123', '583920174625'),
        isFalse,
      );
      expect(
        container.read(vaultControllerProvider).lastError,
        '纯数字密码太短，容易被猜中；请加入字母或使用生成器',
      );

      // 新旧相同：合法旧值/新值一致，必须拒绝。
      expect(
        await c.changePassword('initial-pass-123', 'initial-pass-123'),
        isFalse,
      );
      expect(
        container.read(vaultControllerProvider).lastError,
        '新密码与原密码相同（拒绝，换一个新密码）',
      );
      expect(metaFile.readAsStringSync(), before);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );

      // 旧密码仍可解锁。
      c.lock();
      expect(await c.unlock('initial-pass-123'), isTrue);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('合法但强度“弱”的 aabbccddeeff 可作为新密码（强度仅提示）', () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(() {
        final VaultState s = container.read(vaultControllerProvider);
        if (s.handle != null) {
          container.read(vaultControllerProvider.notifier).lock();
        }
        container.dispose();
      });
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: 'initial-pass-123',
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      expect(
        assessMasterPassword('aabbccddeeff').band,
        PasswordStrengthBand.weak,
      );
      expect(
        await c.changePassword('initial-pass-123', 'aabbccddeeff'),
        isTrue,
      );
      c.lock();
      expect(await c.unlock('aabbccddeeff'), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('旧 10 位库：旧密码不应用新策略，可改为合规新密码；旧密码失效、新密码生效', () async {
      // 旧版本/直接内核产生的 10 位密码库（abcdefghij），不经过新策略。
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final legacy = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(legacy.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(legacy.metaJson);

      final ProviderContainer container = ProviderContainer();
      addTearDown(() {
        final VaultState s = container.read(vaultControllerProvider);
        if (s.handle != null) {
          container.read(vaultControllerProvider.notifier).lock();
        }
        container.dispose();
      });
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      // 10 位旧密码可解锁（新策略只约束新建/改密，不约束旧密码/解锁）。
      expect(await c.unlock('abcdefghij'), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );

      final File metaFile = File('${dir.path}/vault.meta');
      final String before = metaFile.readAsStringSync();

      // 弱新密码：控制器兜底拒绝，不写盘，旧密码仍有效。
      expect(await c.changePassword('abcdefghij', 'password1234'), isFalse);
      expect(
        container.read(vaultControllerProvider).lastError,
        contains('过于常见'),
      );
      expect(metaFile.readAsStringSync(), before);

      // 合法新密码（旧 10 位原密码不被新策略拦）：成功重包裹落盘。
      expect(await c.changePassword('abcdefghij', 'initial-pass-123'), isTrue);
      final String meta = metaFile.readAsStringSync();
      final int h = core.unlock(meta, 'initial-pass-123');
      core.close(h);
      expect(
        () => core.unlock(meta, 'abcdefghij'),
        throwsA(isA<CbxBadPassword>()),
      );

      // 锁屏后验证：旧密码失效、新密码生效。
      c.lock();
      expect(await c.unlock('abcdefghij'), isFalse);
      expect(container.read(vaultControllerProvider).lastError, '密码错误');
      c.lock();
      expect(await c.unlock('initial-pass-123'), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
      // 旧 10 位库原文件未被覆盖为不合规格式：成功改密后的 meta 仍可被内核解开（上面已验证）。
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
