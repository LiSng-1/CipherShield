import 'dart:io';

import 'models.dart';

/// 当前保险箱的文件安全扫描结果（只读，不修改/不解密文件）。
///
/// 依据密盾的落盘布局：
/// - `vault.meta`、`index.enc`、`objects/<id>.cbox`、`thumbs/<ref>.cbox`；
/// - 对象/缩略图只应是 `.cbox` 密文；任何其他扩展名都可能是明文残留；
/// - 缺失对象/缩略图、孤儿 `.cbox`、明文扩展名、遗留临时文件都会降低文件安全分。
class FileSecurityAudit {
  const FileSecurityAudit({
    this.available = false,
    this.activeEntries = 0,
    this.recycledEntries = 0,
    this.thumbRefCount = 0,
    this.objectFiles = 0,
    this.missingObjects = 0,
    this.orphanObjects = 0,
    this.nonCipherObjects = 0,
    this.thumbFiles = 0,
    this.missingThumbs = 0,
    this.orphanThumbs = 0,
    this.nonCipherThumbs = 0,
    this.plaintextFiles = 0,
    this.tempFiles = 0,
    this.metaPresent = false,
    this.indexPresent = false,
    this.backupAgeDays = -1,
  });

  final bool available;
  final int activeEntries;
  final int recycledEntries;
  final int thumbRefCount;
  final int objectFiles;
  final int missingObjects;
  final int orphanObjects;
  final int nonCipherObjects;
  final int thumbFiles;
  final int missingThumbs;
  final int orphanThumbs;
  final int nonCipherThumbs;
  final int plaintextFiles;
  final int tempFiles;
  final bool metaPresent;
  final bool indexPresent;

  /// 最近备份距今天数；-1 = 从未备份/未知。
  final int backupAgeDays;

  static const FileSecurityAudit unavailable = FileSecurityAudit();

  int get missingTotal => missingObjects + missingThumbs;
  int get orphanTotal => orphanObjects + orphanThumbs;
  int get nonCipherTotal => nonCipherObjects + nonCipherThumbs;

  /// 对象/缩略图目录中没有出现非 `.cbox` 文件，也没有 vault 内明文扩展名。
  bool get noPlaintextLeak => nonCipherTotal == 0 && plaintextFiles == 0;

  /// 索引/对象/缩略图/meta 全部齐备且密文格式正确。
  bool get structureClean =>
      available &&
      metaPresent &&
      indexPresent &&
      missingTotal == 0 &&
      nonCipherTotal == 0;

  static Future<FileSecurityAudit> audit({
    required String? vaultDir,
    required List<Entry> entries,
    required bool libraryLoaded,
    required int lastBackupAtSeconds,
    required int nowMs,
  }) async {
    if (vaultDir == null || vaultDir.isEmpty) {
      return FileSecurityAudit.unavailable;
    }
    final Directory dir = Directory(vaultDir);
    try {
      if (!await dir.exists()) return FileSecurityAudit.unavailable;
      final List<FileSystemEntity> top = await dir
          .list(followLinks: false)
          .toList();
      final bool meta = top.any(
        (e) => e is File && e.uri.pathSegments.last == 'vault.meta',
      );
      final bool index = top.any(
        (e) => e is File && e.uri.pathSegments.last == 'index.enc',
      );

      final Set<String> expectedObjects = <String>{
        for (final Entry e in entries) '${e.id}.cbox',
      };
      final Set<String> expectedThumbs = <String>{
        for (final Entry e in entries)
          if (e.thumbRef != null) '${e.thumbRef}.cbox',
      };

      Future<({int total, int nonCipher})> scanDir(String name) async {
        final Directory sub = Directory(
          '${dir.path}${Platform.pathSeparator}$name',
        );
        if (!await sub.exists()) return (total: 0, nonCipher: 0);
        int total = 0;
        int nonCipher = 0;
        await for (final FileSystemEntity f in sub.list(followLinks: false)) {
          if (f is! File) continue;
          total++;
          if (!f.path.endsWith('.cbox')) nonCipher++;
        }
        return (total: total, nonCipher: nonCipher);
      }

      Future<Set<String>> namesIn(String name) async {
        final Directory sub = Directory(
          '${dir.path}${Platform.pathSeparator}$name',
        );
        if (!await sub.exists()) return <String>{};
        final Set<String> out = <String>{};
        await for (final FileSystemEntity f in sub.list(followLinks: false)) {
          if (f is File) out.add(f.uri.pathSegments.last);
        }
        return out;
      }

      final Set<String> objectNames = await namesIn('objects');
      final Set<String> thumbNames = await namesIn('thumbs');
      final ({int total, int nonCipher}) objScan = await scanDir('objects');
      final ({int total, int nonCipher}) thumbScan = await scanDir('thumbs');

      int missingObjects = 0;
      for (final String n in expectedObjects) {
        if (!objectNames.contains(n)) missingObjects++;
      }
      int missingThumbs = 0;
      for (final String n in expectedThumbs) {
        if (!thumbNames.contains(n)) missingThumbs++;
      }
      int orphanObjects = 0;
      for (final String n in objectNames) {
        if (n.endsWith('.cbox') && !expectedObjects.contains(n)) {
          orphanObjects++;
        }
      }
      int orphanThumbs = 0;
      for (final String n in thumbNames) {
        if (n.endsWith('.cbox') && !expectedThumbs.contains(n)) {
          orphanThumbs++;
        }
      }

      // 扫描 vault 内所有明文扩展名与临时残留（只读文件名，不读内容）。
      const Set<String> plaintextExt = <String>{
        '.jpg',
        '.jpeg',
        '.png',
        '.webp',
        '.gif',
        '.bmp',
        '.heic',
        '.mp4',
        '.mov',
        '.mkv',
        '.avi',
        '.webm',
        '.m4v',
        '.pdf',
        '.txt',
        '.json',
        '.doc',
        '.docx',
        '.xls',
        '.xlsx',
        '.zip',
      };
      int plaintextFiles = 0;
      int tempFiles = 0;
      try {
        await for (final FileSystemEntity f in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (f is! File) continue;
          final String lower = f.path.toLowerCase();
          if (lower.endsWith('.tmp') || lower.endsWith('.part')) {
            tempFiles++;
            continue;
          }
          for (final String ext in plaintextExt) {
            if (lower.endsWith(ext)) {
              plaintextFiles++;
              break;
            }
          }
        }
      } catch (_) {}

      int backupAge = -1;
      // 兼容直接调用方传入毫秒值（设置字段历史上存在秒/毫秒两种单位）；
      // 与 security_assessment.normalizeBackupAtSeconds 保持同一判定。
      final int backupAtSec =
          lastBackupAtSeconds > 0 && lastBackupAtSeconds >= 1000000000000
          ? lastBackupAtSeconds ~/ 1000
          : lastBackupAtSeconds;
      if (backupAtSec > 0) {
        final int secs = (nowMs ~/ 1000) - backupAtSec;
        backupAge = secs < 0 ? 0 : secs ~/ 86400;
      }

      return FileSecurityAudit(
        available: true,
        activeEntries: entries.where((e) => !e.recycled).length,
        recycledEntries: entries.where((e) => e.recycled).length,
        thumbRefCount: expectedThumbs.length,
        objectFiles: objScan.total,
        missingObjects: missingObjects,
        orphanObjects: orphanObjects,
        nonCipherObjects: objScan.nonCipher,
        thumbFiles: thumbScan.total,
        missingThumbs: missingThumbs,
        orphanThumbs: orphanThumbs,
        nonCipherThumbs: thumbScan.nonCipher,
        plaintextFiles: plaintextFiles,
        tempFiles: tempFiles,
        metaPresent: meta,
        indexPresent: index && libraryLoaded,
        backupAgeDays: backupAge,
      );
    } catch (_) {
      return FileSecurityAudit.unavailable;
    }
  }
}
