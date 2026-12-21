import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'secure_erase.dart';

/// 删除密码触发的"全量销毁"编排（真实库；不涉及外部导出文件）。
///
/// 设计目标：输入删除密码后，即使被胁迫者/系统强行中断，数据也不能恢复。
///
/// 两阶段：
/// 1. **先毁密钥材料（同步、快速、不可逆）**：覆写并删除真实 `vault/vault.meta`、
///    `vault/index.enc`；清理 decoy 的同类文件；对 `backups/*.cbbx` 解析 CBBX 目录，
///    仅覆写其中内嵌的 `vault.meta`/`index.enc` 数据区（不读也不重写整份大备份）。
///    一旦这一步完成，剩余的对象/缩略图/备份即使被恢复也只是密文，且没有 VMK 可解。
/// 2. **后台全量覆写**：对 support 目录下除 journal 外的全部文件做 随机→零→随机
///    三遍覆写并删除（vault、vault_decoy、backups、security 日志、settings.json 等），
///    清理目录；期间 UI 不显示进度/提示，已进入 decoy 空壳界面。
///
/// 中断安全：第一阶段开始前先写 `wipe_pending.json` 日志；若进程在任一时刻被杀，
/// 下次启动 `VaultController` 检测到日志会先重新执行第一阶段（幂等），再继续后台覆写，
/// 并以空壳 decoy 界面启动（不暴露"删除密码"）。日志只含阶段与时间戳，不含密码。
///
/// 物理限制：Android 闪存的 FTL/磨损均衡使应用层覆写无法 100% 保证同一物理块被擦除；
/// 安全根是"密钥材料被毁 + 密文被多遍覆写"。用户外部导出的明文文件不在应用可控范围。
class AccountDeletion {
  AccountDeletion._();

  static const String journalName = 'wipe_pending.json';
  static const int _version = 1;

  static File journalFile(Directory supportDir) =>
      File('${supportDir.path}${Platform.pathSeparator}$journalName');

  static Future<bool> isPending(Directory supportDir) async {
    try {
      return await journalFile(supportDir).exists();
    } catch (_) {
      return false;
    }
  }

  /// 写/刷新恢复日志；第一行阶段字段便于诊断（键材料是否已毁）。
  static Future<void> _writeJournal(
    Directory supportDir, {
    required String phase,
  }) async {
    try {
      await supportDir.create(recursive: true);
      await journalFile(supportDir).writeAsString(
        jsonEncode(<String, Object?>{
          'version': _version,
          'phase': phase,
          'startedAt': DateTime.now().millisecondsSinceEpoch,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  static Future<void> clearJournal(Directory supportDir) async {
    try {
      final File f = journalFile(supportDir);
      if (await f.exists()) {
        await SecureErase.eraseFile(f, passes: 1);
      }
    } catch (_) {}
  }

  /// 从删除密码命中开始：写日志 → 快速毁密钥 → 返回（随后由调用方切 cover 并后台全量覆写）。
  static Future<void> beginKeyShred(Directory supportDir) async {
    await _writeJournal(supportDir, phase: 'key-shred');
    await shredKeyMaterial(supportDir);
    await _writeJournal(supportDir, phase: 'overwrite');
  }

  /// 启动恢复：若存在 pending 日志，先重新毁密钥（幂等），返回 true；调用方随后
  /// `unawaited(AccountDeletion.wipeEverything(...))`。若没有 pending 返回 false。
  static Future<bool> resumeIfPending(Directory supportDir) async {
    if (!await isPending(supportDir)) return false;
    await shredKeyMaterial(supportDir);
    return true;
  }

  /// 第一阶段：毁掉所有能解出 VMK 的本地材料（幂等、快速、不等待大文件全量覆写）。
  static Future<void> shredKeyMaterial(Directory supportDir) async {
    // 真实库 + 诱饵库：meta / index 及其临时副本。
    for (final String sub in <String>['vault', 'vault_decoy']) {
      final Directory dir = Directory(
        '${supportDir.path}${Platform.pathSeparator}$sub',
      );
      if (!await dir.exists()) continue;
      try {
        await for (final FileSystemEntity ent in dir.list(followLinks: false)) {
          if (ent is! File) continue;
          final String name = ent.uri.pathSegments.last;
          if (name == 'vault.meta' ||
              name == 'vault.meta.tmp' ||
              name == 'index.enc' ||
              name == 'index.enc.tmp') {
            await SecureErase.eraseFile(ent, passes: 3);
          }
        }
      } catch (_) {}
    }
    // 备份 CBBX：找到内嵌的 vault.meta / index.enc 数据区并覆写。
    final Directory backups = Directory(
      '${supportDir.path}${Platform.pathSeparator}backups',
    );
    if (await backups.exists()) {
      try {
        await for (final FileSystemEntity ent in backups.list(
          followLinks: false,
        )) {
          if (ent is File && ent.path.toLowerCase().endsWith('.cbbx')) {
            await _shredBackupKeyMaterial(ent);
          }
        }
      } catch (_) {}
    }
  }

  /// 解析 CBBX v1 的条目目录：header 18B → [pathLen u16 | dataLen u64 | path | data]…
  /// 找到 `vault.meta`/`index.enc` 的 data 区间并用随机数据覆写（保留文件其余部分，
  /// 使备份仍看似存在但永远无法解出 VMK）。解析失败则对整份备份做一遍随机覆写。
  static Future<void> _shredBackupKeyMaterial(File file) async {
    RandomAccessFile? raf;
    try {
      final int total = await file.length();
      if (total < 36) {
        await SecureErase.overwriteOnly(file, passes: 1);
        return;
      }
      raf = await file.open(mode: FileMode.read);
      final Uint8List header = await raf.read(18);
      if (header.length < 18 ||
          header[0] != 0x43 || // C
          header[1] != 0x42 || // B
          header[2] != 0x42 || // B
          header[3] != 0x58) {
        await raf.close();
        raf = null;
        await SecureErase.overwriteOnly(file, passes: 1);
        return;
      }
      final int fileCount =
          (header[6] << 24) | (header[7] << 16) | (header[8] << 8) | header[9];
      final List<({int offset, int length})> regions =
          <({int offset, int length})>[];
      int pos = 18;
      for (int i = 0; i < fileCount && i < 100000; i++) {
        if (pos + 10 > total) break;
        await raf.setPosition(pos);
        final Uint8List head = await raf.read(10);
        if (head.length < 10) break;
        final int pathLen = (head[0] << 8) | head[1];
        final int dataLen =
            (head[2] << 56) |
            (head[3] << 48) |
            (head[4] << 40) |
            (head[5] << 32) |
            (head[6] << 24) |
            (head[7] << 16) |
            (head[8] << 8) |
            head[9];
        if (pathLen <= 0 || pathLen > 65535) break;
        final int pathStart = pos + 10;
        if (pathStart + pathLen > total) break;
        await raf.setPosition(pathStart);
        final Uint8List pathBytes = await raf.read(pathLen);
        final String path = utf8.decode(pathBytes, allowMalformed: true);
        final int dataStart = pathStart + pathLen;
        if (dataStart + dataLen > total) break;
        final String norm = path.replaceAll('\\', '/');
        if (norm == 'vault.meta' ||
            norm == 'index.enc' ||
            norm.endsWith('/vault.meta') ||
            norm.endsWith('/index.enc')) {
          regions.add((offset: dataStart, length: dataLen));
        }
        pos = dataStart + dataLen;
      }
      await raf.close();
      raf = null;
      if (regions.isEmpty) {
        // 解析不到（旧格式/异常备份）：整份随机覆写一遍，确保 key 材料被覆盖。
        await SecureErase.overwriteOnly(file, passes: 1);
        return;
      }
      for (final ({int offset, int length}) r in regions) {
        await SecureErase.overwriteRange(file, r.offset, r.length);
      }
    } catch (_) {
      try {
        await raf?.close();
      } catch (_) {}
      try {
        await SecureErase.overwriteOnly(file, passes: 1);
      } catch (_) {}
    }
  }

  /// Step 3（D2）：全量擦除时是否保留该文件路径。
  ///
  /// 删除密码/全量擦除会删 `tamper.json`，但 Keystore 别名 `ciphershield.tamper.state.v1`
  /// 不会随之删除；若删状态留别名，下次启动会落入“缺文件 + 别名在”的 invalid 态，在
  /// 诱饵空壳顶部弹出防篡改红色横幅，破坏删除路径“无可观察痕迹”的目标。因此保留
  /// support 根目录下 `tamper/` 内的文件（仅含环境签名、命中计数与 destroyed 布尔，
  /// 不含用户内容/密钥材料），让状态文件与 Keystore 别名保持一致；`security/` 日志等
  /// 其它文件照常擦除。仅匹配 support 根下第一层的 `tamper/`，其它同名嵌套目录不豁免。
  static bool _preserveDuringWipe(Directory supportDir, String entityPath) {
    String base = supportDir.path.replaceAll('\\', '/');
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final String p = entityPath.replaceAll('\\', '/');
    return p.startsWith('$base/tamper/');
  }

  /// 第二阶段：后台把 support 目录下除 journal 与 `tamper/` 外的所有文件 3 遍覆写并删除，
  /// 再移除空目录。任何单文件失败都记录但不抛；成功/部分成功均删除 journal
  /// （若仍有残留，下轮启动/下次触发继续；我们不把失败日志留成明显标记）。
  static Future<SecureEraseResult> wipeEverything(
    Directory supportDir, {
    int passes = SecureErase.defaultPasses,
  }) async {
    final List<String> failures = <String>[];
    int files = 0;
    int bytes = 0;
    try {
      if (!await supportDir.exists()) return const SecureEraseResult();
      final List<File> toErase = <File>[];
      await for (final FileSystemEntity ent in supportDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (ent is File) {
          final String name = ent.uri.pathSegments.last;
          if (name == journalName) continue;
          // D2：保留 `tamper/`（与 Keystore 别名保持一致，避免诱饵壳重启后弹红条）。
          if (_preserveDuringWipe(supportDir, ent.path)) continue;
          toErase.add(ent);
        }
      }
      // 小文件优先：先毁日志/设置等小文件，再处理大备份/媒体（数据密钥已毁）。
      toErase.sort((File a, File b) {
        int sa = 0, sb = 0;
        try {
          sa = a.lengthSync();
          sb = b.lengthSync();
        } catch (_) {}
        return sa.compareTo(sb);
      });
      for (final File f in toErase) {
        final SecureEraseResult r = await SecureErase.eraseFile(
          f,
          passes: passes,
        );
        files += r.files;
        bytes += r.bytes;
        failures.addAll(r.failures);
      }
      // 清理空目录（保留 supportDir 本身与 journal 所在目录）。
      try {
        final List<Directory> dirs = <Directory>[];
        await for (final FileSystemEntity ent in supportDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (ent is Directory) dirs.add(ent);
        }
        dirs.sort((a, b) => b.path.length.compareTo(a.path.length));
        for (final Directory d in dirs) {
          try {
            if (await d.list(followLinks: false).isEmpty) await d.delete();
          } catch (_) {}
        }
      } catch (_) {}
      await clearJournal(supportDir);
    } catch (e) {
      failures.add('wipe: $e');
    }
    return SecureEraseResult(
      files: files,
      bytes: bytes,
      passes: passes,
      failures: failures,
    );
  }
}
