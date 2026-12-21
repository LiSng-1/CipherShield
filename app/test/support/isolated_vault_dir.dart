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
/// 本库把 vault 根目录放在**唯一临时父目录**下（`<unique>/vault`），原因：
/// - `VaultController` 的 fail-guard 旁路状态默认落在 `vaultDir.parent`
///   （`<parent>/vault_guard/fail_guard.json`），父目录唯一化后
///   fail_count / fail_locked 状态也随用例隔离，不跨用例泄漏；
/// - 诱饵库 `${vaultDir}_decoy`、删除密码桌面销毁范围（vault + 诱饵兄弟）
///   都以 vaultDir 为基准，自动跟随唯一目录。
///
/// 用法（每个共享 vault 目录的测试文件）：
/// 1. `Directory _vaultDir() => isolatedVaultRoot;`（替换硬编码路径）；
/// 2. setUp 开头调用 [startIsolatedVault]（每个用例一个唯一目录，
///    并通过 `debugDesktopVaultRootOverride` 让产品代码指向它）；
/// 3. tearDown 调用 [endIsolatedVault] 复位钩子并删除整个唯一父目录。
///
/// 断言里继续用 `_vaultDir()` 拼路径即可自动跟随唯一目录，期望值语义不变。
Directory _vaultRoot = Directory(
  '${Directory.systemTemp.path}/cipher_shield_test_vault',
);

/// 当前用例的隔离 vault 根目录（[startIsolatedVault] 之后为 `<unique>/vault`）。
Directory get isolatedVaultRoot => _vaultRoot;

/// 当前用例唯一的临时父目录：fail-guard（`vault_guard/`）、备份等伴生目录
/// 都应放在它下面，随用例一起创建/删除。
Directory get isolatedVaultParent => _vaultRoot.parent;

/// setUp 开头调用：为当前用例创建唯一父目录并把产品代码指向其中的 vault 根。
Directory startIsolatedVault(String label) {
  final Directory parent = Directory.systemTemp.createTempSync(
    'cbx_${label}_',
  );
  _vaultRoot = Directory('${parent.path}/vault');
  debugDesktopVaultRootOverride = _vaultRoot.path;
  return _vaultRoot;
}

/// tearDown 调用：复位产品代码钩子，并删除本用例的整个唯一父目录
/// （覆盖 vault、`vault_decoy`、`vault_guard`、backup 等伴生目录，
/// 以及 [extraDirs] 列出的父目录之外的额外目录）。
///
/// 在途异步写盘可能短暂重建目录导致删除不完全；残留仅是 systemTemp 垃圾，
/// 目录本身已唯一化，不会影响任何其它用例。
void endIsolatedVault({List<Directory> extraDirs = const <Directory>[]}) {
  debugDesktopVaultRootOverride = null;
  final Directory parent = _vaultRoot.parent;
  final List<Directory> dirs = <Directory>[parent, ...extraDirs];
  for (final Directory d in dirs) {
    try {
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }
}
