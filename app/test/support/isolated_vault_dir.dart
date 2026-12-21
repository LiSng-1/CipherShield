import 'dart:io';

import 'package:cipher_shield/data/vault_controller.dart'
    show debugDesktopVaultRootOverride;

/// 测试隔离：每个测试用例使用独立的临时 vault 根目录。
///
/// 产品代码（[VaultController] / LibraryController 的桌面/flutter test 分支）
/// 默认写死 `<systemTemp>/cipher_shield_test_vault`，多个测试文件/用例共享
/// 同一目录时会互相覆盖 `vault.meta` / `index.enc`（并发 isolate 互相删除写入；
/// 串行时前序用例的在途异步写盘会回灌进后续用例）。
///
/// 用法（每个共享 vault 目录的测试文件）：
/// 1. `Directory _vaultDir() => isolatedVaultRoot;`（替换硬编码路径）；
/// 2. setUp 开头调用 [startIsolatedVault]（每个用例一个唯一目录，
///    并通过 `debugDesktopVaultRootOverride` 让产品代码指向它）；
/// 3. tearDown 调用 [endIsolatedVault] 复位钩子并尽力清理目录。
///
/// 断言里继续用 `_vaultDir()` 拼路径即可自动跟随唯一目录，期望值语义不变。
Directory _vaultRoot = Directory(
  '${Directory.systemTemp.path}/cipher_shield_test_vault',
);

/// 当前用例的隔离 vault 根目录（[startIsolatedVault] 之后为唯一临时目录）。
Directory get isolatedVaultRoot => _vaultRoot;

/// setUp 开头调用：为当前用例创建唯一 vault 根目录，并把产品代码指向它。
Directory startIsolatedVault(String label) {
  _vaultRoot = Directory.systemTemp.createTempSync('cbx_${label}_');
  debugDesktopVaultRootOverride = _vaultRoot.path;
  return _vaultRoot;
}

/// tearDown 调用：复位产品代码钩子，并尽力删除本用例的 vault 目录
/// （含 `<root>_decoy` 诱饵目录与 [extraDirs]）。
///
/// 在途异步写盘可能短暂重建目录导致删除不完全；残留仅是 systemTemp 垃圾，
/// 目录本身已唯一化，不会影响任何其它用例。
void endIsolatedVault({
  bool withDecoy = true,
  List<Directory> extraDirs = const <Directory>[],
}) {
  debugDesktopVaultRootOverride = null;
  final Directory root = _vaultRoot;
  final List<Directory> dirs = <Directory>[root];
  if (withDecoy) dirs.add(Directory('${root.path}_decoy'));
  dirs.addAll(extraDirs);
  for (final Directory d in dirs) {
    try {
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }
}
