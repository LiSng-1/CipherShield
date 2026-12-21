import 'dart:typed_data';

import '../bridge/saf_bridge.dart';
import 'import_service.dart';
import 'import_progress.dart';
import 'models.dart';

/// 通过 Android SAF 目录树导入：先读 manifest.sha256（若有）做校验，再逐文件读取并加密入库。
/// 提供 [chunks] 时走流式导入（分块读 -> 分块加密写 `objects/<id>.cbox`，内存 O(块)）；
/// 否则整读（兼容旧路径）。manifest 校验与隔离逻辑不变：不符/缺失的文件进隔离区且不入索引。
Future<ImportOutcome> importSafTree({
  required ImportService service,
  required List<SafEntry> entries,
  required Future<Uint8List> Function(String uri) readFile,
  ChunkSource? chunks,
  void Function(int done, int total)? onProgress,
  void Function(ImportProgress progress)? onProgressDetail,
  Future<void> Function(Entry entry)? onEntry,
}) async {
  final ImportOutcome out = ImportOutcome();
  Map<String, String> manifest = <String, String>{};
  SafEntry? manifestEntry;
  for (final SafEntry e in entries) {
    if (e.fileName == 'manifest.sha256' &&
        (e.path == 'manifest.sha256' || e.path.endsWith('/manifest.sha256'))) {
      manifestEntry = e;
      break;
    }
  }
  if (manifestEntry != null) {
    try {
      manifest = ImportService.parseManifest(
        String.fromCharCodes(await readFile(manifestEntry.uri)),
      );
    } catch (_) {
      manifest = <String, String>{};
    }
  }
  final List<SafEntry> files = entries
      .where((e) => e != manifestEntry)
      .toList();
  onProgressDetail?.call(
    ImportProgress(phase: ImportPhase.preparing, total: files.length),
  );
  int done = 0;
  for (final SafEntry e in files) {
    onProgressDetail?.call(
      ImportProgress(
        phase: ImportPhase.reading,
        total: files.length,
        completed: done,
        currentName: e.fileName,
        currentBytesTotal: e.size,
      ),
    );
    try {
      final String? expect = manifest.isNotEmpty
          ? (manifest[e.path] ?? manifest[e.fileName])
          : null;
      if (chunks != null) {
        // 流式路径：清单未收录的文件直接隔离（无需读取）；
        // 收录的文件流式入库后再按 SHA-256 比对，不符则清理产物并隔离。
        if (manifest.isNotEmpty && expect == null) {
          out.quarantined.add(e.path);
          done++;
          onProgress?.call(done, files.length);
          onProgressDetail?.call(
            ImportProgress(
              phase: ImportPhase.reading,
              total: files.length,
              completed: done,
            ),
          );
          continue;
        }
        final Entry entry = await service.importStreamed(
          e.fileName,
          _chunkStream(
            chunks,
            e.uri,
            chunkSize: service.chunkSize,
            onBytes: (int bytesDone) {
              onProgressDetail?.call(
                ImportProgress(
                  phase: ImportPhase.reading,
                  total: files.length,
                  completed: done,
                  currentName: e.fileName,
                  currentBytesDone: bytesDone,
                  currentBytesTotal: e.size,
                ),
              );
            },
          ),
          relPath: e.path,
        );
        if (expect != null &&
            expect.toLowerCase() != entry.plainSha256.toLowerCase()) {
          service.discardImported(entry);
          out.quarantined.add(e.path);
          done++;
          onProgress?.call(done, files.length);
          onProgressDetail?.call(
            ImportProgress(
              phase: ImportPhase.reading,
              total: files.length,
              completed: done,
            ),
          );
          continue;
        }
        out.imported.add(entry);
        await onEntry?.call(entry);
      } else {
        // 旧路径：整读 + 预校验（行为保持不变）
        final Uint8List bytes = await readFile(e.uri);
        if (manifest.isNotEmpty) {
          final String actual = ImportService.sha256Hex(bytes);
          if (expect == null || expect.toLowerCase() != actual.toLowerCase()) {
            out.quarantined.add(e.path);
            done++;
            onProgress?.call(done, files.length);
            onProgressDetail?.call(
              ImportProgress(
                phase: ImportPhase.reading,
                total: files.length,
                completed: done,
              ),
            );
            continue;
          }
        }
        final Entry entry = service.importBytes(
          e.fileName,
          bytes,
          relPath: e.path,
        );
        out.imported.add(entry);
        await onEntry?.call(entry);
      }
    } catch (err) {
      out.errors.add('${e.path}: $err');
    }
    done++;
    onProgress?.call(done, files.length);
    onProgressDetail?.call(
      ImportProgress(
        phase: ImportPhase.reading,
        total: files.length,
        completed: done,
      ),
    );
  }
  return out;
}

/// 把 [ChunkSource] 适配为分块字节流（空读 = EOF；异常/取消时关闭句柄）。
Stream<Uint8List> _chunkStream(
  ChunkSource src,
  String uri, {
  required int chunkSize,
  void Function(int bytesDone)? onBytes,
}) async* {
  final int h = await src.open(uri);
  int bytesDone = 0;
  try {
    while (true) {
      final Uint8List c = await src.read(h, chunkSize);
      if (c.isEmpty) break;
      yield c;
      bytesDone += c.length;
      onBytes?.call(bytesDone);
    }
  } finally {
    await src.close(h);
  }
}
