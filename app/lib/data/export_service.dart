import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../bridge/cbx_core.dart';
import '../bridge/saf_bridge.dart';
import '../l10n/l10n.dart';
import 'models.dart';
import '../security/security_log.dart';

/// 导出进度（已写入明文字节数 / 预期总字节数）。
class ExportProgress {
  const ExportProgress(this.writtenBytes, this.totalBytes, {this.stage});
  final int writtenBytes;
  final int totalBytes;
  final String? stage;

  double? get fraction =>
      totalBytes > 0 ? (writtenBytes / totalBytes).clamp(0.0, 1.0) : null;
}

/// 导出完成信息；[exifStripped] 只在确实重新编码/剥离后才为 true。
class ExportOutcome {
  const ExportOutcome({
    required this.bytesWritten,
    this.exifStripped = false,
    this.warning,
  });
  final int bytesWritten;
  final bool exifStripped;
  final String? warning;
}

/// 导出审计日志出口；默认写 [SecurityLog.append]，测试可注入以校验内容。
typedef ExportAuditLogger = Future<void> Function(String type, {String detail});

/// 生成 `op_export_plain` 的 detail：只记录非敏感字段。
///
/// incidents.jsonl 未加密，绝不能包含文件名、相簿名、来源路径等用户内容；
/// 这里只允许出现条目 id、写出字节数、是否剥离 EXIF 以及固定的格式提示码。
String exportAuditDetail({
  required String entryId,
  required int bytesWritten,
  required bool exifStripped,
  bool formatWarning = false,
}) {
  final StringBuffer buf = StringBuffer(
    'id=$entryId bytes=$bytesWritten exif_stripped=$exifStripped',
  );
  if (formatWarning) buf.write(' warning=exif_unsupported');
  return buf.toString();
}

/// 导出失败（面向用户的可读原因）。
class ExportException implements Exception {
  const ExportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 明文导出目标。实现负责接收分块并最终关闭；[abort] 必须幂等并清理半成品。
abstract class ExportSink {
  Future<void> write(Uint8List chunk);
  Future<void> close();
  Future<void> abort();
}

/// Android SAF 目标：用户通过 ACTION_CREATE_DOCUMENT 选择保存位置，
/// 明文分块直接写入 ContentResolver 输出流，不落在应用私有目录。
class SafExportSink implements ExportSink {
  SafExportSink(this.uri);
  final String uri;
  int? _handle;

  @override
  Future<void> write(Uint8List chunk) async {
    int? h = _handle;
    if (h == null) {
      h = await SafBridge.instance.openWrite(uri);
      _handle = h;
    }
    await SafBridge.instance.writeChunk(h, chunk);
  }

  @override
  Future<void> close() async {
    final int? h = _handle;
    _handle = null;
    if (h != null) await SafBridge.instance.closeWrite(h);
  }

  @override
  Future<void> abort() async {
    final int? h = _handle;
    _handle = null;
    if (h != null) {
      try {
        await SafBridge.instance.closeWrite(h);
      } catch (_) {}
    }
    try {
      await SafBridge.instance.deleteDocument(uri);
    } catch (_) {}
  }
}

/// 桌面/测试与回退导出目标：流式写入指定文件；失败/中断删除半成品。
class FileExportSink implements ExportSink {
  FileExportSink(this.file);
  final File file;
  IOSink? _out;

  @override
  Future<void> write(Uint8List chunk) async {
    final IOSink out = _out ??= file.openWrite();
    out.add(chunk);
  }

  @override
  Future<void> close() async {
    final IOSink? out = _out;
    _out = null;
    if (out != null) {
      await out.flush();
      await out.close();
    }
  }

  @override
  Future<void> abort() async {
    final IOSink? out = _out;
    _out = null;
    if (out != null) {
      try {
        await out.close();
      } catch (_) {}
    }
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }
}

const int kExportImageDecodeMaxBytes = 64 * 1024 * 1024;

bool _isJpegName(String name) {
  final String n = name.toLowerCase();
  return n.endsWith('.jpg') || n.endsWith('.jpeg');
}

bool _willStripExif(Entry entry, bool stripExif, int imageDecodeMaxBytes) =>
    stripExif &&
    entry.kind == EntryKind.image &&
    _isJpegName(entry.fileName) &&
    entry.plainSize <= imageDecodeMaxBytes;

/// 清理用作系统保存对话框标题的文件名（不信任重命名输入中的路径分隔符/控制字符）。
String sanitizeExportFileName(String name) {
  final String cleaned = name
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'ciphershield_export_${DateTime.now().millisecondsSinceEpoch}';
  }
  return cleaned;
}

/// 系统保存对话框显示的目标文件名：JPEG 重编码后统一 .jpg；
/// 其他类型原样保留（不再把 PNG/GIF/WebP 强制转成 JPEG，避免丢动画/透明度）。
String exportFileNameFor(
  Entry entry, {
  required bool stripExif,
  int imageDecodeMaxBytes = kExportImageDecodeMaxBytes,
}) {
  if (_willStripExif(entry, stripExif, imageDecodeMaxBytes)) {
    final int dot = entry.fileName.lastIndexOf('.');
    final String stem = dot > 0
        ? entry.fileName.substring(0, dot)
        : entry.fileName;
    return sanitizeExportFileName('$stem.jpg');
  }
  return sanitizeExportFileName(entry.fileName);
}

/// 供 ACTION_CREATE_DOCUMENT 使用的 MIME 类型（未知类型 application/octet-stream）。
String exportMimeFor(String fileName) {
  final String n = fileName.toLowerCase();
  if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.webp')) return 'image/webp';
  if (n.endsWith('.gif')) return 'image/gif';
  if (n.endsWith('.bmp')) return 'image/bmp';
  if (n.endsWith('.mp4') || n.endsWith('.m4v')) return 'video/mp4';
  if (n.endsWith('.mkv')) return 'video/x-matroska';
  if (n.endsWith('.webm')) return 'video/webm';
  if (n.endsWith('.mov')) return 'video/quicktime';
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.txt')) return 'text/plain';
  if (n.endsWith('.json')) return 'application/json';
  if (n.endsWith('.svg')) return 'image/svg+xml';
  if (n.endsWith('.heic')) return 'image/heic';
  if (n.endsWith('.heif')) return 'image/heif';
  if (n.endsWith('.zip')) return 'application/zip';
  if (n.endsWith('.tar')) return 'application/x-tar';
  if (n.endsWith('.gz') || n.endsWith('.tgz')) return 'application/gzip';
  if (n.endsWith('.epub')) return 'application/epub+zip';
  if (n.endsWith('.docx')) {
    return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  }
  if (n.endsWith('.xlsx')) {
    return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  }
  if (n.endsWith('.pptx')) {
    return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
  }
  if (n.endsWith('.mp3')) return 'audio/mpeg';
  if (n.endsWith('.m4a')) return 'audio/mp4';
  if (n.endsWith('.ogg')) return 'audio/ogg';
  if (n.endsWith('.aac')) return 'audio/aac';
  if (n.endsWith('.flac')) return 'audio/flac';
  if (n.endsWith('.wav')) return 'audio/wav';
  return 'application/octet-stream';
}

/// 在后台 isolate 里把 JPEG 解码 → 按 EXIF 方向摆正 → 重新编码，彻底去除元数据。
/// 返回 null 表示不是可解码的 JPEG / 编码失败。
Uint8List? _stripJpegExifAndBake(Uint8List bytes) {
  try {
    final img.Image? decoded = img.decodeJpg(bytes);
    if (decoded == null) return null;
    return Uint8List.fromList(
      img.encodeJpg(img.bakeOrientation(decoded), quality: 92),
    );
  } catch (_) {
    return null;
  }
}

/// 加密条目 → 流式解密导出到 [sink]：
/// - JPEG + 开启剥离 EXIF + <= decode 上限：解密后重编码摆正方向（后台 isolate）、不保留 EXIF；
/// - 其他文件/视频/图片：分块解密直接写出，内存 O(块)；
/// - 任何失败（含密文篡改/写入中断）：关闭流并 `sink.abort()` 清理半成品。
/// 调用方必须先用 [exportFileNameFor] 决定目标文件名。
Future<ExportOutcome> exportEntry({
  required Entry entry,
  required CbxCore core,
  required int handle,
  required String cboxPath,
  required ExportSink sink,
  required bool stripExif,
  int chunkSize = 256 * 1024,
  int imageDecodeMaxBytes = kExportImageDecodeMaxBytes,
  void Function(ExportProgress progress)? onProgress,
  ExportAuditLogger? auditLog,
}) async {
  int written = 0;
  void audit(String detail) {
    final ExportAuditLogger log = auditLog ?? SecurityLog.append;
    unawaited(log('op_export_plain', detail: detail));
  }

  try {
    String? warning;
    if (stripExif && entry.kind == EntryKind.image) {
      if (_isJpegName(entry.fileName)) {
        if (entry.plainSize > imageDecodeMaxBytes) {
          throw ExportException(
            gL10n?.data_export_exif_too_large(
                  imageDecodeMaxBytes ~/ (1024 * 1024),
                ) ??
                '图片过大（超过 ${imageDecodeMaxBytes ~/ (1024 * 1024)} MB），'
                    '无法在内存中安全剥离 EXIF。请关闭设置「导出时剥离 EXIF」后重试。',
          );
        }
        onProgress?.call(
          ExportProgress(
            0,
            0,
            stage: gL10n?.data_export_exif_processing ?? '正在处理图片并剥离 EXIF…',
          ),
        );
        final Uint8List plain = core.decryptBytes(
          handle,
          File(cboxPath).readAsBytesSync(),
        );
        final Uint8List? stripped = await Isolate.run(
          () => _stripJpegExifAndBake(plain),
        );
        if (stripped == null) {
          throw ExportException(
            gL10n?.data_export_exif_undecodable ??
                '该 JPEG 图片无法解码，已取消导出（关闭「导出时剥离 EXIF」后可原样导出）。',
          );
        }
        for (int off = 0; off < stripped.length; off += chunkSize) {
          final int end = off + chunkSize < stripped.length
              ? off + chunkSize
              : stripped.length;
          await sink.write(Uint8List.sublistView(stripped, off, end));
          written += end - off;
          onProgress?.call(
            ExportProgress(
              written,
              stripped.length,
              stage: gL10n?.data_export_exif_writing ?? '已剥离 EXIF，正在写入…',
            ),
          );
        }
        await sink.close();
        audit(
          exportAuditDetail(
            entryId: entry.id,
            bytesWritten: written,
            exifStripped: true,
          ),
        );
        return ExportOutcome(bytesWritten: written, exifStripped: true);
      }
      warning =
          gL10n?.data_export_exif_non_jpeg_warning ??
          '仅 JPEG 图片支持自动剥离 EXIF；当前图片按原格式导出。';
    }

    final ({int stream, int size}) dec = core.streamDecryptBegin(
      handle,
      cboxPath,
    );
    bool streamClosed = false;
    try {
      while (true) {
        final Uint8List chunk = core.streamDecryptRead(dec.stream, chunkSize);
        if (chunk.isEmpty) break;
        await sink.write(chunk);
        written += chunk.length;
        onProgress?.call(ExportProgress(written, entry.plainSize));
      }
      await sink.close();
    } finally {
      if (!streamClosed) {
        try {
          core.streamClose(dec.stream);
        } catch (_) {}
        streamClosed = true;
      }
    }
    audit(
      exportAuditDetail(
        entryId: entry.id,
        bytesWritten: written,
        exifStripped: false,
        formatWarning: warning != null,
      ),
    );
    return ExportOutcome(
      bytesWritten: written,
      exifStripped: false,
      warning: warning,
    );
  } catch (_) {
    // 任何路径失败都清理目标半成品（幂等）。
    try {
      await sink.abort();
    } catch (_) {}
    rethrow;
  }
}
