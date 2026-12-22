import 'dart:io';
import 'dart:typed_data';

import '../bridge/saf_bridge.dart';
import '../l10n/l10n.dart';
import '../security/app_lock.dart';
import 'export_service.dart';

/// 备份导出 MIME：CBBX 本身已是密文容器，按二进制原样复制，不做任何再加密。
const String kBackupExportMime = 'application/octet-stream';

/// 导出流式复制的默认块大小（1 MiB）。
/// 8 GiB 级大备份也只占 O(块) 内存，绝不整读进内存。
const int kBackupExportChunkSize = 1024 * 1024;

/// 系统保存对话框的默认文件名：`cipher_shield_YYYYMMDD_HHMMSS.cbbx`。
String backupExportFileName(DateTime time) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'cipher_shield_${time.year}${two(time.month)}${two(time.day)}'
      '_${two(time.hour)}${two(time.minute)}${two(time.second)}.cbbx';
}

/// 备份导出失败（message 为面向用户的可读原因，UI 可直接展示）。
class BackupExportException implements Exception {
  const BackupExportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 备份导出成功：目标位置（SAF document Uri 或文件路径）与写出的字节数。
class BackupExportResult {
  const BackupExportResult({required this.target, required this.bytesWritten});

  /// 用户选择的保存目标（ACTION_CREATE_DOCUMENT 返回的 document Uri）。
  final String target;

  /// 实际写出的字节数（应等于备份文件大小）。
  final int bytesWritten;

  @override
  String toString() => 'BackupExportResult($target, $bytesWritten bytes)';
}

/// 保存位置选择器：返回新文档 Uri；用户取消时返回 null（整个导出随即取消）。
typedef BackupTargetPicker = Future<String?> Function({
  required String fileName,
  required String mime,
});

/// 目标打开器：为选中的目标创建流式写入 sink（默认走 SAF 输出流）。
typedef BackupSinkFactory = ExportSink Function(String target);

/// 默认选择器：Android 系统保存位置选择器（SAF ACTION_CREATE_DOCUMENT）。
Future<String?> pickSafBackupTarget({
  required String fileName,
  required String mime,
}) => SafBridge.instance.createExportDocument(fileName: fileName, mime: mime);

/// 默认导出目标：SAF 流式输出（直接写 ContentResolver 输出流，
/// 不经过应用私有存储），复用 [SafExportSink] 的分块写/半成品清理。
ExportSink safBackupSink(String target) => SafExportSink(target);

/// 把 SAF document Uri 解析为用户可读的保存位置（解析失败回退原始字符串）。
/// 例如 `content://.../document/primary%3ADownload%2Fx.cbbx` → `Download/x.cbbx`。
String describeBackupExportTarget(String target) {
  final Uri? uri = Uri.tryParse(target);
  if (uri == null || uri.scheme != 'content') return target;
  if (uri.pathSegments.isEmpty) return target;
  final String last = uri.pathSegments.last;
  if (last.isEmpty) return target;
  String decoded;
  try {
    decoded = Uri.decodeComponent(last);
  } on ArgumentError {
    return target;
  }
  // externalstorage documents 用 "primary:Download/x" 形式表示树内路径。
  final int colon = decoded.indexOf(':');
  final String path = colon >= 0 ? decoded.substring(colon + 1) : decoded;
  return path.isEmpty ? target : path;
}

/// 流式把 CBBX [backup] 原样复制到 [sink]（不解密、不重新加密）：
/// 分块读 → 分块写，内存 O(chunkSize)，8 GiB 大备份同样安全；
/// [sink] 收到的每块都是独立拷贝，允许 sink 异步排队写出而不踩踏读缓冲。
/// 任何失败（含写入中断）都会 `sink.abort()` 清理目标半成品后抛
/// [BackupExportException]。成功时返回写出的字节数。
Future<int> copyBackupToSink({
  required File backup,
  required ExportSink sink,
  int chunkSize = kBackupExportChunkSize,
  void Function(int writtenBytes, int totalBytes)? onProgress,
}) async {
  if (chunkSize <= 0) {
    throw ArgumentError.value(chunkSize, 'chunkSize', 'must be positive');
  }
  RandomAccessFile? raf;
  int written = 0;
  try {
    raf = await backup.open(mode: FileMode.read);
    final int total = await raf.length();
    final Uint8List buffer = Uint8List(chunkSize);
    onProgress?.call(0, total);
    while (true) {
      final int n = await raf.readInto(buffer, 0, chunkSize);
      if (n <= 0) break;
      await sink.write(Uint8List.fromList(Uint8List.sublistView(buffer, 0, n)));
      written += n;
      onProgress?.call(written, total);
    }
    await sink.close();
    return written;
  } catch (error) {
    try {
      await sink.abort();
    } catch (_) {
      // 清理失败不掩盖主错误。
    }
    if (error is BackupExportException) rethrow;
    throw BackupExportException(
      gL10n?.data_backup_export_interrupted(error) ??
          '导出失败：写入目标中断（未完成文件已清理）：$error',
    );
  } finally {
    final RandomAccessFile? open = raf;
    if (open != null) {
      try {
        await open.close();
      } catch (_) {
        // 关闭读句柄失败不掩盖主错误。
      }
    }
  }
}

/// 备份导出完整流程：
/// 1. [pickTarget]（默认 ACTION_CREATE_DOCUMENT）弹系统保存位置选择器，
///    建议文件名 [suggestedFileName]（默认 `cipher_shield_YYYYMMDD_HHMMSS.cbbx`）、
///    MIME `application/octet-stream`；返回 null 表示用户取消，不产生任何目标文件；
/// 2. [sinkFor]（默认 SAF 流式输出）打开目标，分块原样复制 CBBX 密文；
/// 3. 成功返回 [BackupExportResult]；失败抛 [BackupExportException] 并清理半成品。
///
/// 自动锁闸门（[AppLockGuard]）**只覆盖真正的写文件 I/O 临界区**（打开 sink +
/// 分块拷贝）：用户在系统保存位置选择器停留期间（[pickTarget] 尚未返回）不持有
/// 闸门，自动锁定不会被无限延后；选择器返回后才 begin，拷贝成功/失败（含打开
/// 目标失败）都会在 finally 中配对 end。调用方不要再把整个函数包进
/// `AppLockGuard.protectAsync`。
Future<BackupExportResult?> exportBackupFile({
  required File backup,
  String? suggestedFileName,
  BackupTargetPicker pickTarget = pickSafBackupTarget,
  BackupSinkFactory sinkFor = safBackupSink,
  int chunkSize = kBackupExportChunkSize,
  void Function(int writtenBytes, int totalBytes)? onProgress,
}) async {
  if (!await backup.exists()) {
    throw BackupExportException(
      gL10n?.data_backup_export_file_missing ??
          '导出失败：备份文件不存在（可能已被删除）',
    );
  }
  final String fileName = sanitizeExportFileName(
    suggestedFileName ?? backupExportFileName(DateTime.now()),
  );
  String? target;
  try {
    target = await pickTarget(fileName: fileName, mime: kBackupExportMime);
  } catch (error) {
    throw BackupExportException(
      gL10n?.data_backup_export_picker_failed(error) ??
          '导出失败：无法打开系统保存位置选择器：$error',
    );
  }
  if (target == null || target.isEmpty) {
    return null; // 用户取消：目标侧不会有任何文件。
  }
  final String resolvedTarget = target;
  // 只在临界区持有自动锁闸门：pickTarget（可能长时间等待用户操作）已返回。
  // protectAsync 的 finally 保证拷贝成功 / 写入失败 / 打开目标失败都只释放一次。
  return AppLockGuard.protectAsync(() async {
    ExportSink sink;
    try {
      sink = sinkFor(resolvedTarget);
    } catch (error) {
      throw BackupExportException(
        gL10n?.data_backup_export_open_failed(error) ??
            '导出失败：无法打开导出目标：$error',
      );
    }
    final int written = await copyBackupToSink(
      backup: backup,
      sink: sink,
      chunkSize: chunkSize,
      onProgress: onProgress,
    );
    return BackupExportResult(target: resolvedTarget, bytesWritten: written);
  });
}
