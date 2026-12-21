/// TamperStrike 的执行端（M4 接线）：
/// 确凿类命中 → crypto-shredding：先毁掉 `vault.meta`（包裹 VMK 的唯一入口），
/// 再删除 `index.enc` 与全部密文对象；之后即使拿到剩余字节也无法解密。
///
/// Step 3（D1）：[destroy] / [shredVaultDir] 返回“是否确认已毁（真实 vault 目录不存在）”。
/// 运行时仅在真实库确认已被清除后，才把可信状态写回 clean 以消费 `destroyed` 闩锁；
/// 失败时保留闩锁，下次冷启动重试。
///
/// 注意：闪存的物理覆写不可保证，[shredVaultDir] 已对 key material 所在文件做
/// 零填充后再删除，这是 best-effort，安全根是「密钥材料不再存在」。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'security_log.dart';
import 'tamper_strike.dart';

class TamperResponse {
  TamperResponse._();

  /// crypto-shred 一个 vault 目录（纯文件操作，便于单测）。
  ///
  /// 返回 `true` 当且仅当删除尝试结束后该目录已不存在（含“本来就不存在”）；
  /// 删除失败/目录仍残留/状态查询异常 → `false`。不抛出。
  static Future<bool> shredVaultDir(Directory vaultDir) async {
    try {
      if (!await vaultDir.exists()) return true;
      final File meta = File('${vaultDir.path}/vault.meta');
      final File index = File('${vaultDir.path}/index.enc');
      // 先毁掉 key material：零填充 vault.meta 再删 index.enc，最后删全部。
      for (final File f in <File>[meta, index]) {
        try {
          if (await f.exists()) {
            final int len = await f.length();
            final RandomAccessFile raf = await f.open(mode: FileMode.append);
            try {
              await raf.setPosition(0);
              await raf.writeFrom(Uint8List(len > 0 ? len : 1));
              await raf.flush();
            } finally {
              await raf.close();
            }
            await f.delete();
          }
        } catch (_) {
          // 某个文件权限异常仍继续删除其余内容
        }
      }
      try {
        await vaultDir.delete(recursive: true);
      } catch (_) {
        // 目录可能已不存在（并发）或仍被占用；结果以下方 exists() 为准。
      }
      return !await vaultDir.exists();
    } catch (_) {
      return false;
    }
  }

  /// 确凿类命中的默认执行：shred 真实库 + 诱饵库（best-effort）+ 写入侵记录。
  ///
  /// 返回值只由**真实库**决定：`true` = 真实 `vault/` 已确认不存在（含原本就不存在）；
  /// 诱饵清理失败、日志写入失败、`getApplicationSupportDirectory` 异常均不影响/不抛出——
  /// 但拿不到支持目录时无法确认真实库已毁，返回 `false`（不消费闩锁，下次重试）。
  static Future<bool> destroy(
    TamperDecision decision, {
    Directory? supportDir,
  }) async {
    Directory? sup = supportDir;
    if (sup == null) {
      try {
        sup = await getApplicationSupportDirectory();
      } catch (_) {
        sup = null;
      }
    }
    if (sup == null) return false;

    bool realGone;
    try {
      realGone = await shredVaultDir(Directory('${sup.path}/vault'));
    } catch (_) {
      realGone = false;
    }
    // 真实库自毁/清除时，独立诱饵库也不应留存在设备上（best-effort，不影响真实库结论）。
    try {
      await shredVaultDir(Directory('${sup.path}/vault_decoy'));
    } catch (_) {}
    try {
      await SecurityLog.append(
        'tamper_destroy',
        detail: decision.signature ?? decision.action.name,
        supportDir: Directory('${sup.path}/security'),
      );
    } catch (_) {}
    return realGone;
  }
}
