import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';

Directory _vaultDir() => isolatedVaultRoot;

void main() {
  setUp(() {
    startIsolatedVault('delete_password');
    for (final String p in <String>['', '_decoy']) {
      final Directory d = Directory('${_vaultDir().path}$p');
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  tearDown(endIsolatedVault);

  test('删除密码：设置策略冲突 → 命中后进入空壳 decoy 并销毁真实测试库', () async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('main-pass-123', mKib: 1024, t: 1, p: 1);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
    // 放一个密文对象文件验证真实库目录会被清理。
    File('${dir.path}/dummy.cbox').writeAsBytesSync(<int>[1, 2, 3, 4]);

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final VaultController c = container.read(vaultControllerProvider.notifier);
    expect(await c.unlock('main-pass-123'), isTrue);
    expect(container.read(vaultControllerProvider).hasDeletePassword, isFalse);

    // 不能与主密码相同。
    expect(await c.setDeletePassword('main-pass-123'), isFalse);
    expect(
      container.read(vaultControllerProvider).lastError,
      '删除密码不能与主密码或胁迫密码相同',
    );
    expect(await c.setDeletePassword('delete-pass-123'), isTrue);
    expect(container.read(vaultControllerProvider).hasDeletePassword, isTrue);
    // 胁迫密码不能与删除密码相同。
    expect(await c.setDuressPassword('delete-pass-123'), isFalse);
    expect(
      container.read(vaultControllerProvider).lastError,
      '胁迫密码不能与主密码或删除密码相同',
    );
    expect(container.read(vaultControllerProvider).hasDuressPassword, isFalse);
    final String metaOnDisk = File('${dir.path}/vault.meta').readAsStringSync();
    expect(metaOnDisk, contains('"delete"'));

    // 主密码仍正常；锁定后用删除密码：进入空壳 decoy，不打开真实库。
    c.lock();
    expect(await c.unlock('delete-pass-123'), isTrue);
    final VaultState s = container.read(vaultControllerProvider);
    expect(s.phase, VaultPhase.decoy);
    expect(s.handle, isNull);
    expect(s.metaJson, isNull);
    // 桌面测试路径：仅销毁测试 vault 目录（不触碰 systemTemp 其它内容）。
    expect(dir.existsSync(), isFalse);

    // 用主密码已无法再打开（真实 meta 已毁）。
    c.lock();
    expect(await c.unlock('main-pass-123'), isFalse);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('清除删除密码不销毁任何数据，原密码恢复为普通错误密码', () async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('main-pass-123', mKib: 1024, t: 1, p: 1);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final VaultController c = container.read(vaultControllerProvider.notifier);
    expect(await c.unlock('main-pass-123'), isTrue);
    expect(await c.setDeletePassword('delete-pass-123'), isTrue);
    expect(await c.clearDeletePassword(), isTrue);
    expect(container.read(vaultControllerProvider).hasDeletePassword, isFalse);
    expect(dir.existsSync(), isTrue);
    c.lock();
    expect(await c.unlock('delete-pass-123'), isFalse);
    expect(await c.unlock('main-pass-123'), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
