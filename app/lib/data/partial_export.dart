/// 部分自选加密导出：把选中条目打包为「迷你 CBBX 加密包」（.cbbx）。
///
/// 与整库备份（[BackupService]）同容器格式，但只含选中的条目：
/// - `vault.meta`：**独立导出密码**保护的新保险箱 meta（v1 密码槽形态，与硬件
///   无关），与主保险箱密钥完全隔离——导出密码泄露不影响主保险箱；
/// - `index.enc`：只含选中条目的加密索引（相簿按选中集过滤）；
/// - `objects/<id>.cbox`：选中条目的对象密文，逐个**流式转加密**
///   （VMK → 导出 VMK'，内存 O(块)），并按 `Entry.plainSha256` 校验源对象完好。
///
/// 密文包可用 `rust/cbx_recover`（密盾解密工具，输入导出密码）解出明文，
/// 也可被密盾的备份恢复通道当作 CBBX 处理。
library;

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../bridge/cbx_core.dart';
import '../l10n/l10n.dart';
import 'backup_service.dart';
import 'export_service.dart' show exportMimeFor;
import 'models.dart';
import '../security/security_log.dart';

/// 部分导出失败（message 为面向用户的可读原因）。
class PartialExportException implements Exception {
  PartialExportException(this.message);
  final String message;
  @override
  String toString() => 'PartialExportException: $message';
}

/// 部分导出进度阶段。
enum PartialExportPhase { preparing, transcoding, packing }

/// 部分导出进度：阶段 + 条目进度 + 转加密字节进度。
class PartialExportProgress {
  const PartialExportProgress({
    required this.phase,
    required this.doneEntries,
    required this.totalEntries,
    this.currentName,
    this.writtenBytes = 0,
    this.totalBytes = 0,
  });

  final PartialExportPhase phase;
  final int doneEntries;
  final int totalEntries;
  final String? currentName;

  /// 转加密阶段累计写出的明文字节（打包阶段为 CBBX 写出字节）。
  final int writtenBytes;
  final int totalBytes;
}

/// 部分导出结果：包文件与规模摘要。
class PartialExportResult {
  const PartialExportResult({
    required this.fileCount,
    required this.plainBytes,
    required this.output,
  });

  /// 包内对象条目数（= 选中条目数）。
  final int fileCount;

  /// 选中条目的明文总字节数。
  final int plainBytes;

  /// 生成的 .cbbx 包文件。
  final File output;

  @override
  String toString() =>
      'PartialExportResult(fileCount: $fileCount, plainBytes: $plainBytes, ${output.path})';
}

/// 过滤构造部分索引（纯函数）：只保留 [selected] 条目；相簿只保留仍被选中条目
/// 引用的，`coverId` 不在选中集时置空（cbx-recover 等恢复端按 entries.album_ids
/// 还原成员关系，Album 结构本身仅 id/name/coverId/order）。
///
/// 条目字段原样保留，仅 `thumbRef` 置空——导出包不含 `thumbs/`（恢复端不需要
/// 缩略图，密盾侧回导时会按需重建）。
VaultIndex buildPartialIndex({
  required List<Entry> selected,
  required List<Album> albums,
}) {
  final Set<String> ids = selected.map((Entry e) => e.id).toSet();
  final List<Entry> entries = <Entry>[
    for (final Entry e in selected)
      Entry(
        id: e.id,
        kind: e.kind,
        fileName: e.fileName,
        relPath: e.relPath,
        plainSize: e.plainSize,
        plainSha256: e.plainSha256,
        takenAt: e.takenAt,
        importedAt: e.importedAt,
        favorite: e.favorite,
        inbox: e.inbox,
        note: e.note,
        albumIds: e.albumIds,
        objSalt: e.objSalt,
        width: e.width,
        height: e.height,
        durationMs: e.durationMs,
        thumbRef: null,
        phash: e.phash,
        recycledAt: e.recycledAt,
        playbackPositionMs: e.playbackPositionMs,
      ),
  ];
  final List<Album> kept = <Album>[
    for (final Album a in albums)
      if (selected.any((Entry x) => x.albumIds.contains(a.id)))
        Album(
          id: a.id,
          name: a.name,
          coverId: a.coverId != null && ids.contains(a.coverId)
              ? a.coverId
              : null,
          order: a.order,
        ),
  ];
  return VaultIndex(entries: entries, albums: kept);
}

/// 部分自选加密导出主流程：
/// 1. 用 [exportPassword] 创建独立导出保险箱（新 VMK'）；
/// 2. 选中条目逐个流式转加密（VMK → VMK'）到临时目录，校验 `plainSha256`；
/// 3. 构造只含选中条目的加密索引；
/// 4. 打包 CBBX 到 [output]（自带自校验，失败不留半成品）；
/// 5. 无论成败清理临时产物；失败抛 [PartialExportException]。
Future<PartialExportResult> exportPartialEncrypted({
  required CbxCore core,
  required int sourceHandle,
  required String vaultDir,
  required List<Entry> selected,
  required List<Album> albums,
  required String exportPassword,
  required File output,
  void Function(PartialExportProgress progress)? onProgress,
}) async {
  if (selected.isEmpty) {
    throw PartialExportException(
      gL10n?.data_export_partial_empty ?? '没有选中任何条目',
    );
  }
  void report(
    PartialExportPhase phase,
    int done,
    String? name, {
    int written = 0,
    int total = 0,
  }) {
    onProgress?.call(
      PartialExportProgress(
        phase: phase,
        doneEntries: done,
        totalEntries: selected.length,
        currentName: name,
        writtenBytes: written,
        totalBytes: total,
      ),
    );
  }

  report(PartialExportPhase.preparing, 0, null);
  // 独立导出保险箱：新 VMK' 仅由导出密码保护（v1 密码槽，无硬件绑定，
  // 密盾解密工具 / 备份恢复通道均可凭导出密码解开）。
  final ({String metaJson, int handle}) exported = core.createVault(
    exportPassword,
  );
  final Directory tmp = await Directory.systemTemp.createTemp(
    'cbx_partial_export_',
  );
  bool packed = false;
  try {
    final Directory tmpObjects = Directory('${tmp.path}/objects');
    await tmpObjects.create(recursive: true);
    final List<BackupEntrySource> pack = <BackupEntrySource>[
      BackupEntrySource.inline(
        path: 'vault.meta',
        data: Uint8List.fromList(utf8.encode(exported.metaJson)),
      ),
    ];
    final int totalPlain = selected.fold(
      0,
      (int sum, Entry e) => sum + e.plainSize,
    );
    int plainDone = 0;
    for (int i = 0; i < selected.length; i++) {
      final Entry e = selected[i];
      report(
        PartialExportPhase.transcoding,
        i,
        e.fileName,
        written: plainDone,
        total: totalPlain,
      );
      final String srcPath = '$vaultDir/objects/${e.id}.cbox';
      if (!File(srcPath).existsSync()) {
        throw PartialExportException(
          gL10n?.data_export_partial_object_missing(e.fileName) ??
              '对象缺失，已取消导出：${e.fileName}',
        );
      }
      final String partPath = '${tmpObjects.path}/${e.id}.cbox.part';
      final String donePath = '${tmpObjects.path}/${e.id}.cbox';
      final ({int stream, int size}) src = core.streamDecryptBegin(
        sourceHandle,
        srcPath,
      );
      final int dst = core.streamEncryptBegin(
        exported.handle,
        partPath,
        e.fileName,
        mime: exportMimeFor(e.fileName),
      );
      final DigestSink digestSink = DigestSink();
      final ByteConversionSink hash = sha256.startChunkedConversion(
        digestSink,
      );
      try {
        while (true) {
          final Uint8List chunk = core.streamDecryptRead(
            src.stream,
            256 * 1024,
          );
          if (chunk.isEmpty) break;
          core.streamUpdate(dst, chunk);
          hash.add(chunk);
          plainDone += chunk.length;
          report(
            PartialExportPhase.transcoding,
            i,
            e.fileName,
            written: plainDone,
            total: totalPlain,
          );
        }
        hash.close();
        core.streamClose(src.stream);
        core.streamFinish(dst);
      } catch (error) {
        try {
          core.streamClose(src.stream);
        } catch (_) {}
        try {
          core.streamClose(dst);
        } catch (_) {}
        final File part = File(partPath);
        if (part.existsSync()) part.deleteSync();
        rethrow;
      }
      // 源对象完好性校验：转加密明文的 SHA-256 必须与索引记录一致，
      // 不一致说明源对象已损坏/被篡改，宁可取消导出也不产出坏包。
      final String actual = digestSink.value.toString();
      if (e.plainSha256.isNotEmpty &&
          actual.toLowerCase() != e.plainSha256.toLowerCase()) {
        File(partPath).deleteSync();
        throw PartialExportException(
          gL10n?.data_export_partial_verify_failed(e.fileName) ??
              '源对象校验不符，已取消导出：${e.fileName}',
        );
      }
      File(partPath).renameSync(donePath);
      pack.add(
        BackupEntrySource.file(
          path: 'objects/${e.id}.cbox',
          file: File(donePath),
          dataBytes: File(donePath).lengthSync(),
        ),
      );
    }
    report(PartialExportPhase.packing, selected.length, null);
    final VaultIndex idx = buildPartialIndex(selected: selected, albums: albums);
    final Uint8List idxCipher = core.encryptIndex(
      exported.handle,
      Uint8List.fromList(utf8.encode(jsonEncode(idx.toJson()))),
    );
    pack.add(BackupEntrySource.inline(path: 'index.enc', data: idxCipher));
    await BackupService().createBackupFromEntries(
      entries: pack,
      output: output,
      onProgress: (int done, int total) {
        report(
          PartialExportPhase.packing,
          selected.length,
          null,
          written: done,
          total: total,
        );
      },
    );
    unawaited(
      SecurityLog.append(
        'op_export_encrypted',
        detail: '${selected.length} 个条目 · 明文 $totalPlain 字节（独立密码包）',
      ),
    );
    packed = true;
    return PartialExportResult(
      fileCount: selected.length,
      plainBytes: totalPlain,
      output: output,
    );
  } on PartialExportException {
    rethrow;
  } catch (error) {
    throw PartialExportException(
      gL10n?.data_export_partial_failed(error) ?? '导出失败：$error',
    );
  } finally {
    if (!packed) {
      // 失败清理半成品输出（成功时由 _writeContainer 自校验后落盘）。
      try {
        if (output.existsSync()) output.deleteSync();
      } catch (_) {}
    }
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
    try {
      core.close(exported.handle);
    } catch (_) {}
  }
}

/// [crypto] 包的摘要收集盒（与 import_service 的转接一致）。
class DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
