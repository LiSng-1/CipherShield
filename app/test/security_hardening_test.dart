import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/password_policy.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:cipher_shield/security/window_security.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';

const MethodChannel _security = MethodChannel('cbx/security');

Directory _vaultDir() => isolatedVaultRoot;

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

String _fixtureJson({String tag = 'ks-hmac-sha256:v1:fake'}) {
  final Map<String, Object?> meta = <String, Object?>{
    'schema': 1,
    'vault_id': 'v-test',
    'kdf': <String, Object?>{'m_kib': 1024, 't': 1, 'p': 1},
    'argon_salt': '00' * 16,
    'password_slot': <String, Object?>{'nonce': '01' * 12, 'ct': '02' * 48},
    'recovery_slot': null,
    'recovery_salt': null,
    'duress': null,
    'fail_count': 0,
    'meta_tag': tag,
  };
  return jsonEncode(meta);
}

Future<Object?> _fakeHmac(MethodCall call) async {
  switch (call.method) {
    case 'hasMetaTagKey':
      return true;
    case 'signMetaTag':
      return 'ks-hmac-sha256:v1:rotated';
    case 'verifyMetaTag':
      return call.arguments['tag'] == 'ks-hmac-sha256:v1:current';
    default:
      throw MissingPluginException();
  }
}

/// 模拟 Android Keystore：每次签名换钥，旧 tag（旧 meta 的整对快照）立即失效。
class _RotatingHmac {
  int generation = 0;
  int signCalls = 0;
  String? activeTag;
  String? signedCanonical;

  Future<Object?> handle(MethodCall call) async {
    final Map<Object?, Object?> args =
        (call.arguments as Map?)?.cast<Object?, Object?>() ??
        <Object?, Object?>{};
    switch (call.method) {
      case 'hasMetaTagKey':
        return generation > 0;
      case 'signMetaTag':
        signCalls++;
        generation++;
        activeTag = 'ks-hmac-sha256:v1:gen-$generation';
        signedCanonical = args['canonical'] as String?;
        return activeTag;
      case 'verifyMetaTag':
        return activeTag != null &&
            args['tag'] == activeTag &&
            args['canonical'] == signedCanonical;
      case 'setSecure':
      case 'setSensitiveWindow':
        return true;
      default:
        throw MissingPluginException();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    startIsolatedVault('security_hardening');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
    startupTamperWarning.value = null;
  });

  tearDown(endIsolatedVault);

  group('主密码完整准入策略', () {
    test('边界：11 拒绝；12 位全相同按完整策略拒绝；按 Unicode 码点计数', () {
      expect(meetsMasterPasswordMinimum('a' * 11), isFalse);
      expect(meetsMasterPasswordMinimum('a' * 12), isTrue);
      expect(masterPasswordLength('密' * 12), 12);
      expect(meetsMasterPasswordMinimum('密' * 12), isTrue);
      expect(validateNewMasterPassword('a' * 11), '主密码至少 12 位');
      expect(validateNewMasterPassword(''), '请输入主密码');
      // Step 2：12 位不再等于合法；全相同按完整策略拒绝（不是长度原因）。
      expect(validateNewMasterPassword('a' * 12), '密码几乎只有一个字符，请使用更随机的组合');
      // 修改密码走同一口径。
      expect(
        validatePasswordChange(
          oldPassword: 'legacy-10',
          newPassword: 'a' * 11,
          confirmPassword: 'a' * 11,
        ),
        '新密码至少 12 位',
      );
    });

    test('控制器兜底：绕过 UI 也不能创建短密码/弱 12 位新库，且不写 vault.meta', () async {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await expectLater(
        c.createVault(
          password: 'a' * 11,
          tier: KdfTier.low,
          recoveryKey: c.generateRecoveryKey(),
        ),
        throwsArgumentError,
      );
      expect(File('${_vaultDir().path}/vault.meta').existsSync(), isFalse);

      // 12 位常见弱口令同样被完整策略拒绝；文案来自统一策略，且不落盘。
      await expectLater(
        c.createVault(
          password: 'password1234',
          tier: KdfTier.low,
          recoveryKey: c.generateRecoveryKey(),
        ),
        throwsArgumentError,
      );
      expect(
        container.read(vaultControllerProvider).lastError,
        contains('过于常见'),
      );
      expect(File('${_vaultDir().path}/vault.meta').existsSync(), isFalse);
    });

    test('强度仅提示：合法但“弱”的 aabbccddeeff 可创建且可正常解锁', () async {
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
        password: 'aabbccddeeff',
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
      expect(await c.unlock('aabbccddeeff'), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('窗口安全规则', () {
    test('敏感页面始终 FLAG_SECURE；业务壳跟随用户设置', () {
      expect(
        shouldApplySecureWindow(
          screenshotProtection: false,
          sensitiveWindow: true,
        ),
        isTrue,
      );
      expect(
        shouldApplySecureWindow(
          screenshotProtection: false,
          sensitiveWindow: false,
        ),
        isFalse,
      );
      expect(
        shouldApplySecureWindow(
          screenshotProtection: true,
          sensitiveWindow: false,
        ),
        isTrue,
      );
      expect(
        isSensitiveWindow(inShellStage: true, unlockedOrDecoy: true),
        isFalse,
      );
      expect(
        isSensitiveWindow(inShellStage: false, unlockedOrDecoy: true),
        isTrue,
      );
      expect(
        isSensitiveWindow(inShellStage: true, unlockedOrDecoy: false),
        isTrue,
      );
    });
  });

  group('回收站保留期', () {
    test('纯函数：只清理已移入回收站且超过保留期的条目', () {
      const int now = 200 * 86400000;
      expect(
        isRecycleExpired(
          recycledAt: now - 31 * 86400000,
          retentionDays: 30,
          nowMs: now,
        ),
        isTrue,
      );
      expect(
        isRecycleExpired(
          recycledAt: now - 30 * 86400000,
          retentionDays: 30,
          nowMs: now,
        ),
        isTrue,
      );
      expect(
        isRecycleExpired(
          recycledAt: now - 29 * 86400000,
          retentionDays: 30,
          nowMs: now,
        ),
        isFalse,
      );
      expect(
        isRecycleExpired(recycledAt: null, retentionDays: 30, nowMs: now),
        isFalse,
      );
    });
  });

  group('vault.meta canonical 与标记', () {
    test('canonical 与 key 顺序/空白/tag 无关', () {
      const String a =
          '{"schema":1,"vault_id":"v-1","kdf":{"m_kib":1024,"t":1,"p":1},"argon_salt":"00","password_slot":{"nonce":"01","ct":"02"},"recovery_slot":null,"recovery_salt":null,"duress":null,"fail_count":0,"meta_tag":"ks-hmac-sha256:v1:old"}';
      const String b =
          '{"fail_count":0,"duress":null,"recovery_salt":null,"recovery_slot":null,"password_slot":{"ct":"02","nonce":"01"},"argon_salt":"00","kdf":{"p":1,"t":1,"m_kib":1024},"vault_id":"v-1","schema":1}';
      expect(
        VaultMetaIntegrityService.canonicalPayload(a),
        VaultMetaIntegrityService.canonicalPayload(b),
      );
      expect(
        VaultMetaIntegrityService.canonicalPayload(a),
        isNot(contains('meta_tag')),
      );
      expect(
        VaultMetaIntegrityService.canonicalPayload(a),
        isNot(contains('ks-hmac-sha256')),
      );
    });

    test('主/恢复槽、盐、KDF、胁迫验证器、计数、schema、vault_id 任一变更都改变 canonical', () {
      final String base = VaultMetaIntegrityService.canonicalPayload(
        _fixtureJson(),
      );
      final Map<String, void Function(Map<String, dynamic>)> mutations =
          <String, void Function(Map<String, dynamic>)>{
            'schema': (Map<String, dynamic> m) => m['schema'] = 2,
            'vault_id': (Map<String, dynamic> m) => m['vault_id'] = 'v-other',
            'kdf.m': (Map<String, dynamic> m) =>
                (m['kdf'] as Map<String, dynamic>)['m_kib'] = 2048,
            'kdf.t': (Map<String, dynamic> m) =>
                (m['kdf'] as Map<String, dynamic>)['t'] = 2,
            'kdf.p': (Map<String, dynamic> m) =>
                (m['kdf'] as Map<String, dynamic>)['p'] = 2,
            'argon_salt': (Map<String, dynamic> m) =>
                m['argon_salt'] = 'ff' * 16,
            'password nonce': (Map<String, dynamic> m) =>
                (m['password_slot'] as Map<String, dynamic>)['nonce'] =
                    'ff' * 12,
            'password ct': (Map<String, dynamic> m) =>
                (m['password_slot'] as Map<String, dynamic>)['ct'] = 'ff' * 48,
            'recovery slot': (Map<String, dynamic> m) => m['recovery_slot'] =
                <String, dynamic>{'nonce': 'aa' * 12, 'ct': 'bb' * 48},
            'recovery salt': (Map<String, dynamic> m) =>
                m['recovery_salt'] = 'cc' * 16,
            'duress': (Map<String, dynamic> m) => m['duress'] =
                <String, dynamic>{'argon_salt': 'dd' * 16, 'hash': 'ee' * 32},
            'delete': (Map<String, dynamic> m) => m['delete'] =
                <String, dynamic>{'argon_salt': 'dd' * 16, 'hash': 'ee' * 32},
            'fail_count': (Map<String, dynamic> m) => m['fail_count'] = 1,
          };
      for (final MapEntry<String, void Function(Map<String, dynamic>)> e
          in mutations.entries) {
        final Map<String, dynamic> changed = _map(_fixtureJson());
        e.value(changed);
        expect(
          VaultMetaIntegrityService.canonicalPayload(jsonEncode(changed)),
          isNot(base),
          reason: e.key,
        );
      }
    });

    test('withTag 添加/移除并保留其它字段', () {
      final String bare = VaultMetaIntegrityService.withTag(
        _fixtureJson(),
        null,
      );
      expect(bare, isNot(contains('meta_tag')));
      expect(VaultMetaIntegrityService.readTag(bare), isNull);
      final String tagged = VaultMetaIntegrityService.withTag(
        bare,
        'ks-hmac-sha256:v1:abc',
      );
      expect(
        VaultMetaIntegrityService.readTag(tagged),
        'ks-hmac-sha256:v1:abc',
      );
      expect(_map(tagged)['vault_id'], 'v-test');
      expect(_map(bare)['fail_count'], 0);
    });
  });

  group('原生桥判定（mock cbx/security）', () {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(_security, null));

    test('valid：tag 前缀与 canonical/tag 原样传给原生', () async {
      String? seenCanonical;
      String? seenTag;
      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        if (call.method == 'verifyMetaTag') {
          seenCanonical = call.arguments['canonical'] as String?;
          seenTag = call.arguments['tag'] as String?;
          return true;
        }
        throw MissingPluginException();
      });
      const VaultMetaIntegrityService svc = VaultMetaIntegrityService();
      final String meta = _fixtureJson(tag: 'ks-hmac-sha256:v1:current');
      expect(await svc.verify(meta), VaultMetaIntegrity.valid);
      expect(seenCanonical, VaultMetaIntegrityService.canonicalPayload(meta));
      expect(seenTag, 'ks-hmac-sha256:v1:current');
    });

    test('mismatch：校验失败、无 tag 但别名存在、恶意格式均识别', () async {
      const VaultMetaIntegrityService svc = VaultMetaIntegrityService();
      final String meta = _fixtureJson(tag: 'ks-hmac-sha256:v1:current');
      final String currentCanonical =
          VaultMetaIntegrityService.canonicalPayload(meta);
      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        if (call.method == 'hasMetaTagKey') return true;
        if (call.method == 'verifyMetaTag') {
          return call.arguments['tag'] == 'ks-hmac-sha256:v1:current' &&
              call.arguments['canonical'] == currentCanonical;
        }
        throw MissingPluginException();
      });
      final Map<String, dynamic> tampered = _map(meta);
      tampered['fail_count'] = 1; // 旧 tag 不改，canonical 已变
      expect(
        await svc.verify(jsonEncode(tampered)),
        VaultMetaIntegrity.mismatch,
      );
      // 剥离 tag 但本机已有密钥别名 → mismatch，而不是可重签的旧库。
      expect(
        await svc.verify(VaultMetaIntegrityService.withTag(meta, null)),
        VaultMetaIntegrity.mismatch,
      );
      expect(
        await svc.verify(_fixtureJson(tag: 'not-a-valid-tag')),
        VaultMetaIntegrity.mismatch,
      );
      expect(await svc.verify('{broken'), VaultMetaIntegrity.mismatch);
    });

    test('absent：无 tag 且本机无别名（旧库）不误报；unavailable 不阻断', () async {
      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        if (call.method == 'hasMetaTagKey') return false;
        throw MissingPluginException();
      });
      const VaultMetaIntegrityService svc = VaultMetaIntegrityService();
      final String bare = VaultMetaIntegrityService.withTag(
        _fixtureJson(),
        null,
      );
      expect(await svc.verify(bare), VaultMetaIntegrity.absent);

      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        throw PlatformException(code: 'keystore_unavailable');
      });
      expect(await svc.verify(bare), VaultMetaIntegrity.unavailable);
      expect(
        await svc.verify(_fixtureJson(tag: 'ks-hmac-sha256:v1:current')),
        VaultMetaIntegrity.unavailable,
      );
    });

    test('seal：签名成功写入 tag；失败/非法返回值会移除旧 tag，不保留过期标记', () async {
      messenger.setMockMethodCallHandler(_security, _fakeHmac);
      const VaultMetaIntegrityService svc = VaultMetaIntegrityService();
      final String old = _fixtureJson(tag: 'ks-hmac-sha256:v1:old');
      final String sealed = await svc.seal(old);
      expect(
        VaultMetaIntegrityService.readTag(sealed),
        'ks-hmac-sha256:v1:rotated',
      );
      // fake 只接受 current，故旧 tag 必须已经被替换。
      expect(await svc.verify(sealed), VaultMetaIntegrity.mismatch);

      messenger.setMockMethodCallHandler(_security, (MethodCall call) async {
        if (call.method == 'signMetaTag') {
          return 'ks-hmac-sha256:v1:';
        }
        throw MissingPluginException();
      });
      final String stripped = await svc.seal(old);
      expect(VaultMetaIntegrityService.readTag(stripped), isNull);
      expect(_map(stripped)['password_slot'], isNotNull);
    });
  });

  group('VaultController 全链（真实 FFI + 模拟轮换 Keystore）', () {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const String password = 'initial-pass-123';

    tearDown(() {
      messenger.setMockMethodCallHandler(_security, null);
      startupTamperWarning.value = null;
    });

    ProviderContainer newContainer() {
      final ProviderContainer c = ProviderContainer();
      addTearDown(() {
        final VaultState s = c.read(vaultControllerProvider);
        if (s.handle != null) c.read(vaultControllerProvider.notifier).lock();
        c.dispose();
      });
      return c;
    }

    test('创建即带 tag；错密码自增后换钥使旧 tag 失效；正确密码清零并再次换钥；旧密码仍可解锁旧库', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      final String recovery = c.generateRecoveryKey();
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: recovery,
      );
      final String first = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      expect(
        VaultMetaIntegrityService.readTag(first),
        'ks-hmac-sha256:v1:gen-1',
      );
      expect(hmac.generation, 1);
      expect(hmac.signCalls, 1);
      final int firstHandle = container.read(vaultControllerProvider).handle!;
      c.lock();
      expect(c.generateRecoveryKey(), isNotEmpty);
      expect(firstHandle, greaterThan(0));

      expect(await c.unlock('wrong-password-xx'), isFalse);
      final String afterFailure = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      expect(_map(afterFailure)['fail_count'], 1);
      expect(
        VaultMetaIntegrityService.readTag(afterFailure),
        'ks-hmac-sha256:v1:gen-2',
      );
      expect(hmac.signCalls, 2);
      // 旧 meta+旧 tag 的整对回滚在当前密钥下失配。
      expect(
        await const VaultMetaIntegrityService().verify(first),
        VaultMetaIntegrity.mismatch,
      );

      expect(await c.unlock(password), isTrue);
      final String afterSuccess = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      expect(_map(afterSuccess)['fail_count'], 0);
      expect(
        VaultMetaIntegrityService.readTag(afterSuccess),
        'ks-hmac-sha256:v1:gen-3',
      );
      expect(hmac.signCalls, 3);
      c.lock();

      // 再正常解锁（count=0、tag 有效）不写盘、不换钥，仅一次校验。
      expect(await c.unlock(password), isTrue);
      expect(hmac.signCalls, 3);
      expect(
        VaultMetaIntegrityService.readTag(
          File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        ),
        'ks-hmac-sha256:v1:gen-3',
      );
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('篡改后错误尝试不触发签名预言机；正确密码可解密并重建标记、留下警告', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      c.lock();
      expect(await c.unlock('wrong-password-xx'), isFalse); // gen-2 / count=1
      final int callsBeforeTamper = hmac.signCalls;
      c.lock();

      // 直接改失败的明文计数，保留原 tag（等价于外部改 vault.meta）。
      final File file = File('${_vaultDir().path}/vault.meta');
      final Map<String, dynamic> tampered = _map(file.readAsStringSync());
      tampered['fail_count'] = 0;
      file.writeAsStringSync(jsonEncode(tampered));
      await c.reloadFromDisk();
      expect(_map(c.state.metaJson!)['fail_count'], 0);

      expect(await c.unlock('wrong-password-xx'), isFalse);
      expect(
        hmac.signCalls,
        callsBeforeTamper,
        reason: 'mismatch 时不能签名被篡改的 meta',
      );
      expect(_map(file.readAsStringSync())['fail_count'], 0);
      expect(startupTamperWarning.value, contains('完整性校验异常'));

      // tag 异常不是解锁因子：正确主密码仍由 Rust 解出原 VMK。
      expect(await c.unlock(password), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      expect(hmac.signCalls, callsBeforeTamper + 1);
      final String repaired = file.readAsStringSync();
      expect(_map(repaired)['fail_count'], 0);
      expect(
        VaultMetaIntegrityService.readTag(repaired),
        'ks-hmac-sha256:v1:gen-${hmac.generation}',
      );
      expect(
        await const VaultMetaIntegrityService().verify(repaired),
        VaultMetaIntegrity.valid,
      );
      // 警告不会因为修复而自动消失（进程重启后重新评估，日志留痕）。
      expect(startupTamperWarning.value, isNotNull);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('历史短密码库：通过恢复密钥整链仍可解锁，并补签旧库', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      // 旧版本/直接内核产生的 10 位密码库，无 tag。
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final legacy = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(legacy.handle);
      final String recovery = core.generateRecoveryKey();
      final int h = core.unlock(legacy.metaJson, 'abcdefghij');
      final String withRecovery = core.addRecoverySlot(
        h,
        legacy.metaJson,
        recovery,
      );
      core.close(h);
      File('${dir.path}/vault.meta').writeAsStringSync(withRecovery);
      expect(VaultMetaIntegrityService.readTag(withRecovery), isNull);
      expect(hmac.generation, 0);

      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      // 触发桌面同步初始化（build 时自动读取临时目录）。
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(await c.unlockWithRecovery(recovery), isTrue);
      expect(hmac.generation, 1);
      final String upgraded = File('${dir.path}/vault.meta').readAsStringSync();
      expect(
        VaultMetaIntegrityService.readTag(upgraded),
        'ks-hmac-sha256:v1:gen-1',
      );
      expect(_map(upgraded)['fail_count'], 0);
      c.lock();
      // 10 位历史密码在新策略下仍可解锁（长度只约束新建/改密）。
      expect(await c.unlock('abcdefghij'), isTrue);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('旧库兼容：8 位 / 11 位黑名单旧密码及 12 位黑名单旧密码在新策略下仍可解锁，恢复密钥照常', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );

      // 直接由内核创建，模拟旧版本 / 直接 FFI 产生的保险箱：不经过 Dart 新策略。
      for (final String legacyPw in <String>[
        '12345678', // 8 位：若走新策略会被 <12/顺序/黑名单拒绝
        'password123', // 11 位黑名单旧值
        'password1234', // 12 位黑名单旧值（新策略也会拒绝，但旧库必须仍可解锁）
      ]) {
        final legacy = core.createVault(legacyPw, mKib: 1024, t: 1, p: 1);
        final int h = core.unlock(legacy.metaJson, legacyPw);
        final String recovery = core.generateRecoveryKey();
        final String withRecovery = core.addRecoverySlot(
          h,
          legacy.metaJson,
          recovery,
        );
        core.close(h);
        core.close(legacy.handle);
        File('${dir.path}/vault.meta').writeAsStringSync(withRecovery);

        await c.reloadFromDisk();
        expect(
          container.read(vaultControllerProvider).phase,
          VaultPhase.locked,
        );
        expect(
          validateNewMasterPassword(legacyPw),
          isNotNull,
          reason: '$legacyPw 若作为新主密码应被新策略拒绝',
        );
        expect(
          await c.unlock(legacyPw),
          isTrue,
          reason: '旧密码 $legacyPw 应可解锁旧库（新策略只约束新建/改密）',
        );
        expect(
          container.read(vaultControllerProvider).phase,
          VaultPhase.unlocked,
        );
        c.lock();

        // 恢复密钥也不应用主密码策略；恢复后旧密码仍可解锁（不强制改密）。
        expect(
          await c.unlockWithRecovery(recovery),
          isTrue,
          reason: '恢复密钥应可解锁 $legacyPw 旧库',
        );
        c.lock();
        expect(await c.unlock(legacyPw), isTrue);
        c.lock();
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('自毁删除 vault 目录后仍可在同一控制器重新创建（重建父目录回归）', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      c.lock();
      // TamperResponse.shredVaultDir 会删除整个 vault 目录；_dirPath 仍缓存旧路径。
      final Directory dir = _vaultDir();
      dir.deleteSync(recursive: true);
      await c.reloadFromDisk();
      expect(container.read(vaultControllerProvider).phase, VaultPhase.noVault);

      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      expect(File('${dir.path}/vault.meta').existsSync(), isTrue);
      expect(
        VaultMetaIntegrityService.readTag(
          File('${dir.path}/vault.meta').readAsStringSync(),
        ),
        startsWith(VaultMetaIntegrityService.tagPrefix),
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('胁迫密码管理：拒绝与主密码冲突、进入诱饵、关闭后不再劫持旧密码', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      expect(
        container.read(vaultControllerProvider).hasDuressPassword,
        isFalse,
      );

      // 主密码不能同时作为胁迫密码。
      expect(await c.setDuressPassword(password), isFalse);
      expect(
        container.read(vaultControllerProvider).lastError,
        '胁迫密码不能与主密码或删除密码相同',
      );
      expect(
        container.read(vaultControllerProvider).hasDuressPassword,
        isFalse,
      );

      const String duress = 'duress-pass-123';
      expect(await c.setDuressPassword(duress), isTrue);
      expect(container.read(vaultControllerProvider).hasDuressPassword, isTrue);
      expect(
        _map(
          File('${_vaultDir().path}/vault.meta').readAsStringSync(),
        )['duress'],
        isA<Map>(),
      );

      // 改主密码不能改成当前胁迫密码，也不能破坏当前会话。
      expect(await c.changePassword(password, duress), isFalse);
      expect(
        container.read(vaultControllerProvider).lastError,
        '新主密码不能与胁迫密码或删除密码相同',
      );
      c.lock();

      // 胁迫密码进入独立诱饵保险箱：拥有自己的会话句柄与独立目录。
      expect(await c.unlock(duress), isTrue);
      expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
      expect(container.read(vaultControllerProvider).handle, isNotNull);
      expect(File('${_vaultDir().path}_decoy/vault.meta').existsSync(), isTrue);
      expect(
        container.read(vaultControllerProvider).hasDuressPassword,
        isFalse,
      );
      c.lock();

      // 真实主密码不被胁迫分支劫持。
      expect(await c.unlock(password), isTrue);
      expect(await c.clearDuressPassword(), isTrue);
      expect(
        container.read(vaultControllerProvider).hasDuressPassword,
        isFalse,
      );
      final String cleared = File('${_vaultDir().path}/vault.meta')
          .readAsStringSync();
      expect(_map(cleared)['duress'], isNull);
      expect(Directory('${_vaultDir().path}_decoy').existsSync(), isFalse);
      c.lock();

      // 关闭后旧胁迫密码只是普通错误密码（计数自增），主密码仍可正常解锁。
      expect(await c.unlock(duress), isFalse);
      expect(await c.unlock(password), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('策略不外溢：8 位纯数字 12345678 仍可设为胁迫/删除密码（不走主密码策略）', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      // 同一个值若作为新主密码会被完整策略拒绝（短/顺序/黑名单）；胁迫/删除只要求 ≥8 位。
      expect(validateNewMasterPassword('12345678'), isNotNull);
      expect(validateNewMasterPassword('87654321'), isNotNull);

      expect(await c.setDuressPassword('12345678'), isTrue);
      expect(await c.setDeletePassword('87654321'), isTrue);
      final Map<String, dynamic> meta = _map(
        File('${_vaultDir().path}/vault.meta').readAsStringSync(),
      );
      expect(meta['duress'], isA<Map>());
      expect(meta['delete'], isA<Map>());
      expect(container.read(vaultControllerProvider).hasDuressPassword, isTrue);
      expect(container.read(vaultControllerProvider).hasDeletePassword, isTrue);

      // 清除两种 8 位密码后主密码仍可正常解锁（未破坏真实槽）。
      expect(await c.clearDeletePassword(), isTrue);
      expect(await c.clearDuressPassword(), isTrue);
      c.lock();
      expect(await c.unlock(password), isTrue);
      expect(
        container.read(vaultControllerProvider).phase,
        VaultPhase.unlocked,
      );
      c.lock();
      expect(
        Directory('${_vaultDir().path}_decoy').existsSync(),
        isFalse,
        reason: '清除胁迫密码后诱饵库应被清理',
      );
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('回收站到期项目在真实会话中自动彻底清理，未到期项目保留', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      await container
          .read(settingsProvider.notifier)
          .set((AppSettings s) => s.recycleRetentionDays = 7);
      final LibraryController lib = container.read(libraryProvider.notifier);
      final int now = DateTime.now().millisecondsSinceEpoch;
      Entry item(String id, int recycledAt) => Entry(
        id: id,
        kind: EntryKind.file,
        fileName: '$id.txt',
        plainSize: 16,
        plainSha256: 'sha-$id',
        takenAt: now,
        importedAt: now,
        objSalt: 'salt-$id',
        recycledAt: recycledAt,
      );
      await lib.addImported(<Entry>[
        item('old', now - 8 * 86400000),
        item('fresh', now - 2 * 86400000),
      ]);
      expect(
        await lib.purgeExpiredRecycle(nowMs: now),
        1,
        reason: '只应清理超过 7 天的 old',
      );
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id).toList(),
        <String>['fresh'],
      );
      // 当前会话内已持久化：锁后重新解锁，旧库仍只剩 fresh。
      c.lock();
      expect(await c.unlock(password), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id).toList(),
        <String>['fresh'],
      );
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('诱饵库独立持久化：导入写入诱饵索引，重复解锁仍在；真实库保持为空', () async {
      final _RotatingHmac hmac = _RotatingHmac();
      messenger.setMockMethodCallHandler(_security, hmac.handle);
      final ProviderContainer container = newContainer();
      final VaultController c = container.read(
        vaultControllerProvider.notifier,
      );
      await c.createVault(
        password: password,
        tier: KdfTier.low,
        recoveryKey: c.generateRecoveryKey(),
      );
      const String duress = 'duress-pass-123';
      expect(await c.setDuressPassword(duress), isTrue);
      c.lock();
      expect(await c.unlock(duress), isTrue);
      expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
      final LibraryController lib = container.read(libraryProvider.notifier);
      expect(lib.vaultDir, endsWith('_decoy'));
      final int now = DateTime.now().millisecondsSinceEpoch;
      await lib.addImported(<Entry>[
        Entry(
          id: 'decoy-item-1',
          kind: EntryKind.file,
          fileName: '诱饵文档.txt',
          plainSize: 128,
          plainSha256: 'decoy-sha',
          takenAt: now,
          importedAt: now,
          objSalt: 'decoy-salt',
        ),
      ]);
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id),
        contains('decoy-item-1'),
      );
      expect(File('${_vaultDir().path}_decoy/index.enc').existsSync(), isTrue);
      expect(File('${_vaultDir().path}/index.enc').existsSync(), isFalse);

      c.lock();
      expect(await c.unlock(duress), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id),
        contains('decoy-item-1'),
      );
      c.lock();
      // 真实主密码进入的目录是另一套索引，不应看见诱饵导入项。
      expect(await c.unlock(password), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id),
        isNot(contains('decoy-item-1')),
      );
      expect(container.read(libraryProvider).entries, isEmpty);
      c.lock();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
