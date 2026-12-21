import 'dart:convert';
import 'dart:io';
import 'dart:math' show Random;
import 'dart:typed_data';

/// CBBX v1 头部长度："CBBX" | version u16 | fileCount u32 | dataBytes u64。
const int cbbxHeaderLength = 18;

/// CBBX v1 尾标长度："CBXE" | version u16 | fileCount u32 | dataBytes u64。
const int cbbxTailLength = 18;

/// 唯一支持的 CBBX 版本。
const int cbbxVersion = 1;

const String cbbxMagic = 'CBBX';
const String cbbxTailMagic = 'CBXE';

/// 默认流式块大小（1 MiB）。
const int defaultBackupChunkSize = 1024 * 1024;

/// 备份 / 恢复失败基类。
class BackupException implements Exception {
  BackupException(this.message);

  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// CBBX 容器格式非法（对应 Rust `BackupMalformed`，code 12）。
class BackupFormatException extends BackupException {
  BackupFormatException(super.message);
}

/// 备份被截断或 header / tail 账目不一致（对应 Rust `BackupTruncated`，code 11）。
class BackupTruncatedException extends BackupFormatException {
  BackupTruncatedException([super.message = 'backup truncated']);
}

/// 备份格式非法：magic 错、空路径、坏 UTF-8、危险路径、重复路径、长度不符等。
class BackupMalformedException extends BackupFormatException {
  BackupMalformedException(super.message);
}

/// 备份版本不是当前支持的 v1。
class BackupUnsupportedVersionException extends BackupMalformedException {
  BackupUnsupportedVersionException(int version)
    : super('unsupported backup version $version (expected $cbbxVersion)');
}

/// 恢复目标不满足条件（非空、不是目录、符号链接、替换 / 清理失败等）。
class BackupRestoreException extends BackupException {
  BackupRestoreException(super.message);
}

/// CBBX 备份摘要。
class BackupSummary {
  const BackupSummary({
    required this.version,
    required this.fileCount,
    required this.dataBytes,
    required this.backupBytes,
  });

  final int version;

  /// entry 数（文件数）。
  final int fileCount;

  /// 所有 entry 的数据字节总数（不含路径 / 长度字段与头尾）。
  final int dataBytes;

  /// 整个备份容器文件的大小（含 header / 各 entry 的路径与长度字段 / tail）。
  final int backupBytes;

  @override
  String toString() =>
      'BackupSummary(version: $version, fileCount: $fileCount, dataBytes: $dataBytes, backupBytes: $backupBytes)';
}

/// 恢复结果：写入目标 vault 的条目数与数据字节数。
class RestoreResult {
  const RestoreResult({
    required this.fileCount,
    required this.dataBytes,
    required this.backupBytes,
  });

  final int fileCount;
  final int dataBytes;

  /// 来源备份容器的大小。
  final int backupBytes;

  @override
  String toString() =>
      'RestoreResult(fileCount: $fileCount, dataBytes: $dataBytes, backupBytes: $backupBytes)';
}

/// 自定义打包条目来源（部分自选加密导出等场景）：容器内路径 + 数据，
/// 内联字节（小数据，如 meta / 索引密文）或源文件（大对象流式复制）二选一。
class BackupEntrySource {
  /// 内联字节条目：随调用常驻内存，适合 meta / index 这类小密文。
  BackupEntrySource.inline({required this.path, required Uint8List data})
    : file = null,
      inlineData = data,
      dataBytes = data.length;

  /// 源文件条目：按 [dataBytes] 分块流式复制，不占大内存。
  BackupEntrySource.file({
    required this.path,
    required this.file,
    required this.dataBytes,
  }) : inlineData = null;

  /// CBBX 容器内相对路径（'/' 分隔，如 `objects/<id>.cbox`）。
  final String path;

  /// 源文件；[inlineData] 非空时不会被读取（可为 null）。
  final File? file;
  final Uint8List? inlineData;
  final int dataBytes;
}

/// CBBX v1 整库备份 / 恢复服务（纯 Dart、流式：大文件按 [chunkSize] 分块读写，
/// 运行内存 O(块)，不会把整个保险箱读入内存）。
///
/// 字节格式严格对齐 `rust/cbx_core/src/backup.rs`：所有整数均为大端；
/// header 18B → entries（pathLen u16 | dataLen u64 | UTF-8 path | data）→ tail 18B。
class BackupService {
  BackupService({this.chunkSize = defaultBackupChunkSize}) {
    if (chunkSize <= 0) {
      throw ArgumentError.value(chunkSize, 'chunkSize', 'must be positive');
    }
  }

  /// 流式复制 / 解包使用的块大小；内存占用 O(chunkSize)。
  final int chunkSize;

  /// 把 [vaultDir] 下全部普通文件递归备份到 [output]（CBBX v1）。
  ///
  /// - 条目按相对路径（'/' 分隔）字典序写出；目录本身不建条目，空子目录不会保留；
  /// - 跳过路径段以 `.tmp` / `.part` 结尾的临时物（`vault.meta.tmp`、
  ///   `index.enc.tmp`、`objects/<id>.cbox.part` 等）；不跟随符号链接；
  /// - 先写 `<output>.tmp`，关闭后重新 open 逐条自校验 header / tail / entries，
  ///   校验通过才改名到 [output]；失败会删除半成品，不破坏既有 [output]；
  /// - [onProgress] 的 done / total 都按 entry 数据字节计（不含路径与头尾），
  ///   total 恒定，done 单调不减，成功结束时 done == total；
  /// - [output] 不允许位于 [vaultDir] 内（避免自我包含或覆盖保险箱自身文件）。
  ///
  /// [unboundMeta]：非空时备份内嵌「硬件解绑」变体 meta —— `vault.meta` entry 的
  /// 数据用 [unboundMeta] 的字节替代磁盘原文件（其它 entry 与 CBBX 容器格式完全
  /// 不变，entry 长度/账目按覆盖后字节计算）；该变体只由主密码保护（不含硬件
  /// 绑定），换机 / 清除数据后主密码可直接恢复。省略时按原文件字节备份（旧行为）。
  /// 恢复端无需感知差异：两种 meta 均按字节还原。
  Future<BackupSummary> createBackup({
    required Directory vaultDir,
    required File output,
    void Function(int doneBytes, int totalBytes)? onProgress,
    Uint8List? unboundMeta,
  }) async {
    if (unboundMeta != null && unboundMeta.isEmpty) {
      throw BackupException('unboundMeta must not be empty');
    }
    final Directory root = _absoluteDirectory(vaultDir);
    if (FileSystemEntity.typeSync(root.path, followLinks: true) !=
        FileSystemEntityType.directory) {
      throw BackupException(
        'vault directory not found or not a directory: ${vaultDir.path}',
      );
    }
    final File out = File(_nativeSlashes(output.absolute.path));
    if (_isWithin(root.path, out.path)) {
      throw BackupException(
        'backup output must be outside the vault directory: ${output.path}',
      );
    }
    List<_BackupSource> sources = await _collectSources(root);
    if (unboundMeta != null) {
      sources = _withUnboundMeta(sources, unboundMeta);
    }
    return _writeContainer(sources: sources, out: out, onProgress: onProgress);
  }

  /// 按自定义条目列表打包 CBBX v1（部分自选加密导出等场景）：
  /// [entries] 逐条做与整库备份一致的路径安全校验（路径穿越 / 重名 / 文件目录
  /// 冲突），按给定顺序写出；写完同样逐 entry 自校验 header / tail / entries，
  /// 校验通过才改名落盘，失败删除半成品、不破坏既有 [output]。
  Future<BackupSummary> createBackupFromEntries({
    required List<BackupEntrySource> entries,
    required File output,
    void Function(int doneBytes, int totalBytes)? onProgress,
  }) async {
    if (entries.isEmpty) {
      throw BackupException('entries must not be empty');
    }
    final File out = File(_nativeSlashes(output.absolute.path));
    final Set<String> files = <String>{};
    final Set<String> directories = <String>{};
    final List<_BackupSource> sources = <_BackupSource>[];
    for (final BackupEntrySource e in entries) {
      _validateEntryPath(e.path, files, directories);
      final List<int> pathBytes = utf8.encode(e.path);
      if (pathBytes.isEmpty || pathBytes.length > 0xffff) {
        throw BackupException(
          'entry path length is not representable in CBBX v1: ${e.path}',
        );
      }
      sources.add(
        _BackupSource(
          file: e.file,
          path: e.path,
          pathBytes: pathBytes,
          dataBytes: e.dataBytes,
          inlineData: e.inlineData,
        ),
      );
    }
    return _writeContainer(sources: sources, out: out, onProgress: onProgress);
  }

  /// CBBX 写入核心：占位 header → entries → tail → 回填账目 → 自校验 → 落盘。
  Future<BackupSummary> _writeContainer({
    required List<_BackupSource> sources,
    required File out,
    void Function(int doneBytes, int totalBytes)? onProgress,
  }) async {
    if (sources.length > 0xffffffff) {
      throw BackupException('too many files for CBBX v1');
    }
    int totalBytes = 0;
    for (final _BackupSource source in sources) {
      totalBytes += source.dataBytes;
    }
    await out.parent.create(recursive: true);
    final File temp = File('${out.path}.tmp');
    RandomAccessFile? raf;
    bool finished = false;
    try {
      raf = await temp.open(mode: FileMode.writeOnly);
      // 先占位 header（magic + version，count/dataBytes 留 0），写完 tail 后回填。
      final Uint8List header = Uint8List(cbbxHeaderLength);
      _putMagic(header, 0, cbbxMagic);
      ByteData.sublistView(header).setUint16(4, cbbxVersion, Endian.big);
      await _writeAll(raf, header, 0, header.length);

      final Uint8List entryHeader = Uint8List(10);
      final ByteData entryView = ByteData.sublistView(entryHeader);
      final Uint8List buffer = Uint8List(chunkSize);
      int doneBytes = 0;
      onProgress?.call(0, totalBytes);
      for (final _BackupSource source in sources) {
        entryView.setUint16(0, source.pathBytes.length, Endian.big);
        entryView.setUint64(2, source.dataBytes, Endian.big);
        await _writeAll(raf, entryHeader, 0, entryHeader.length);
        await _writeAll(raf, source.pathBytes, 0, source.pathBytes.length);
        final Uint8List? inline = source.inlineData;
        if (inline != null) {
          await _writeAll(raf, inline, 0, inline.length);
          doneBytes += inline.length;
          onProgress?.call(doneBytes, totalBytes);
          continue;
        }
        final RandomAccessFile input = await source.file!.open(
          mode: FileMode.read,
        );
        try {
          int remaining = source.dataBytes;
          while (remaining > 0) {
            final int want = remaining < buffer.length
                ? remaining
                : buffer.length;
            final int n = await input.readInto(buffer, 0, want);
            if (n <= 0) {
              throw BackupMalformedException(
                'entry length mismatch: "${source.path}" shrank while backing up',
              );
            }
            await _writeAll(raf, buffer, 0, n);
            remaining -= n;
            doneBytes += n;
            onProgress?.call(doneBytes, totalBytes);
          }
          // 复制期间文件变长也要失败，避免写出与 dataLen 不符的容器。
          if (await input.readInto(buffer, 0, 1) > 0) {
            throw BackupMalformedException(
              'entry length mismatch: "${source.path}" grew while backing up',
            );
          }
        } finally {
          await input.close();
        }
      }

      final Uint8List tail = Uint8List(cbbxTailLength);
      _putMagic(tail, 0, cbbxTailMagic);
      final ByteData tailView = ByteData.sublistView(tail);
      tailView.setUint16(4, cbbxVersion, Endian.big);
      tailView.setUint32(6, sources.length, Endian.big);
      tailView.setUint64(10, totalBytes, Endian.big);
      await _writeAll(raf, tail, 0, tail.length);
      await raf.flush();
      final int end = await raf.position();

      // 回填 header 中 offset 4 起的 version / fileCount / dataBytes（固定 14B）。
      final Uint8List patch = Uint8List(14);
      final ByteData patchView = ByteData.sublistView(patch);
      patchView.setUint16(0, cbbxVersion, Endian.big);
      patchView.setUint32(2, sources.length, Endian.big);
      patchView.setUint64(6, totalBytes, Endian.big);
      await raf.setPosition(4);
      await _writeAll(raf, patch, 0, patch.length);
      await raf.setPosition(end);
      await raf.flush();
      await raf.close();
      raf = null;

      // 写完自校验：重新 open，先对账 18B tail 再逐 entry 走完全部结构。
      final BackupSummary verified = await verifyBackup(temp);
      if (verified.version != cbbxVersion ||
          verified.fileCount != sources.length ||
          verified.dataBytes != totalBytes ||
          verified.backupBytes != end) {
        throw BackupException(
          'backup self-check failed: written totals do not match',
        );
      }
      await temp.rename(out.path);
      finished = true;
      return verified;
    } finally {
      final RandomAccessFile? open = raf;
      if (open != null) {
        try {
          await open.close();
        } catch (_) {
          // 关闭失败不掩盖主错误。
        }
      }
      if (!finished) {
        try {
          if (await temp.exists()) await temp.delete();
        } catch (_) {
          // 清理半成品失败不掩盖主错误。
        }
      }
    }
  }

  /// 快速读取备份摘要：只校验 18B header、18B tail 及两者账目（O(1)），
  /// 不遍历 entry；要完整校验请用 [verifyBackup] 或直接 [restoreBackup]。
  Future<BackupSummary> readBackupInfo(File backup) async {
    final RandomAccessFile raf = await backup.open(mode: FileMode.read);
    try {
      final int length = await raf.length();
      final _CbbxFrame frame = await _readFrame(raf, length);
      return BackupSummary(
        version: frame.version,
        fileCount: frame.fileCount,
        dataBytes: frame.dataBytes,
        backupBytes: frame.length,
      );
    } finally {
      await raf.close();
    }
  }

  /// 完整结构校验：先校验 18B tail 与 header 对账，再从头遍历全部 entry
  /// （只读长度与路径、按 offset 跳过数据），校验路径安全、重复 / 目录冲突、
  /// entry 不越界、总数与 dataEnd 精确吻合。不写任何文件。
  ///
  /// [onProgress] 按已覆盖的 entry 数据字节上报（读取头部/路径时 done 不变）。
  /// 注意：CBBX v1 不含校验和，载荷数据字节被翻转无法由格式本身检测。
  Future<BackupSummary> verifyBackup(
    File backup, {
    void Function(int doneBytes, int totalBytes)? onProgress,
  }) async {
    final RandomAccessFile raf = await backup.open(mode: FileMode.read);
    try {
      final int length = await raf.length();
      final _CbbxFrame frame = await _readFrame(raf, length);
      onProgress?.call(0, frame.dataBytes);
      await _verifyEntries(raf, frame, onProgress: onProgress);
      return BackupSummary(
        version: frame.version,
        fileCount: frame.fileCount,
        dataBytes: frame.dataBytes,
        backupBytes: frame.length,
      );
    } finally {
      await raf.close();
    }
  }

  /// 从 [backup] 恢复整库到 [vaultDir]。
  ///
  /// 流程：目标准入检查 → 完整结构校验 → 解包到目标同级的临时目录
  /// `.cipher_shield_restore_*`（同一卷）→ 全部成功后再改名就位。
  /// [vaultDir] 可以是「不存在」或空目录；非空目录默认抛 [BackupRestoreException]；
  /// 普通文件与符号链接目标一律拒绝。[replaceExisting] 为 true 时允许替换已有
  /// vault：旧目录先改名到同级 `.cipher_shield_old_*`，新库就位后递归删除旧库。
  /// 任何失败都不改动原目标，并清理暂存目录。
  ///
  /// 内嵌 meta 无需感知差异：备份可能带「硬件解绑」变体 meta（仅主密码保护）或
  /// 原始硬件绑定 meta，恢复一律按字节还原 `vault.meta`，解锁端自行分流。
  ///
  /// [onProgress] 只在解包阶段按已写入的数据字节上报，total == 备份 dataBytes。
  Future<RestoreResult> restoreBackup({
    required File backup,
    required Directory vaultDir,
    void Function(int doneBytes, int totalBytes)? onProgress,
    bool replaceExisting = false,
  }) async {
    final Directory target = _absoluteDirectory(vaultDir);
    final FileSystemEntityType initialType = await FileSystemEntity.type(
      target.path,
      followLinks: false,
    );
    _checkTargetType(initialType, target.path);
    if (initialType == FileSystemEntityType.directory && !replaceExisting) {
      if (!await target.list(followLinks: false).isEmpty) {
        throw BackupRestoreException(
          'restore target is not empty: ${vaultDir.path}',
        );
      }
    }

    final RandomAccessFile raf = await backup.open(mode: FileMode.read);
    Directory? staging;
    try {
      final int backupLength = await raf.length();
      final _CbbxFrame frame = await _readFrame(raf, backupLength);
      // 先完整校验；任何截断 / 格式错误都在写盘前抛出，目标保持原样。
      await _verifyEntries(raf, frame);

      // 校验大备份期间目标可能被改动：创建暂存目录前按当前状态再检查一次。
      final FileSystemEntityType typeNow = await FileSystemEntity.type(
        target.path,
        followLinks: false,
      );
      _checkTargetType(typeNow, target.path);
      if (typeNow == FileSystemEntityType.directory && !replaceExisting) {
        if (!await target.list(followLinks: false).isEmpty) {
          throw BackupRestoreException(
            'restore target is not empty: ${vaultDir.path}',
          );
        }
      }
      await target.parent.create(recursive: true);
      staging = await target.parent.createTemp('.cipher_shield_restore_');
      await _extractEntries(
        raf,
        frame,
        staging.path,
        chunkSize: chunkSize,
        onProgress: onProgress,
      );
      await _commitRestore(
        staging: staging,
        target: target,
        replaceExisting: replaceExisting,
      );
      staging = null; // 已改名就位，不再归暂存清理。
      return RestoreResult(
        fileCount: frame.fileCount,
        dataBytes: frame.dataBytes,
        backupBytes: frame.length,
      );
    } catch (_) {
      final Directory? temp = staging;
      if (temp != null) {
        try {
          if (await temp.exists()) await temp.delete(recursive: true);
        } catch (_) {
          // 清理暂存失败不掩盖原始错误。
        }
      }
      rethrow;
    } finally {
      await raf.close();
    }
  }
}

/// [BackupService.createBackup] 的默认配置快捷入口。
Future<BackupSummary> createBackup({
  required Directory vaultDir,
  required File output,
  void Function(int doneBytes, int totalBytes)? onProgress,
  Uint8List? unboundMeta,
}) => BackupService().createBackup(
  vaultDir: vaultDir,
  output: output,
  onProgress: onProgress,
  unboundMeta: unboundMeta,
);

/// [BackupService.readBackupInfo] 的默认配置快捷入口。
Future<BackupSummary> readBackupInfo(File backup) =>
    BackupService().readBackupInfo(backup);

/// [BackupService.verifyBackup] 的默认配置快捷入口。
Future<BackupSummary> verifyBackup(
  File backup, {
  void Function(int doneBytes, int totalBytes)? onProgress,
}) => BackupService().verifyBackup(backup, onProgress: onProgress);

/// [BackupService.restoreBackup] 的默认配置快捷入口。
Future<RestoreResult> restoreBackup({
  required File backup,
  required Directory vaultDir,
  void Function(int doneBytes, int totalBytes)? onProgress,
  bool replaceExisting = false,
}) => BackupService().restoreBackup(
  backup: backup,
  vaultDir: vaultDir,
  onProgress: onProgress,
  replaceExisting: replaceExisting,
);

// ---------------------------------------------------------------------------
// 私有实现
// ---------------------------------------------------------------------------

class _BackupSource {
  const _BackupSource({
    this.file,
    required this.path,
    required this.pathBytes,
    required this.dataBytes,
    this.inlineData,
  }) : assert(inlineData != null || file != null);

  /// 源文件；[inlineData] 非空时不会被读取（可为 null）。
  final File? file;
  final String path;
  final List<int> pathBytes;
  final int dataBytes;

  /// 非空时 entry 数据直接取这里而不读 [file]：用于备份内嵌「硬件解绑」meta。
  final Uint8List? inlineData;
}

class _CbbxFrame {
  const _CbbxFrame({
    required this.length,
    required this.version,
    required this.fileCount,
    required this.dataBytes,
  });

  final int length;
  final int version;
  final int fileCount;
  final int dataBytes;

  /// 数据区结束位置（= tail 起始位置，tail 不参与 entry 数据）。
  int get dataEnd => length - cbbxTailLength;
}

class _CbbxEntry {
  const _CbbxEntry({
    required this.path,
    required this.dataOffset,
    required this.dataBytes,
  });

  final String path;
  final int dataOffset;
  final int dataBytes;
}

/// Windows 保留设备名（不区分大小写，带扩展名同样保留）。
const Set<String> _windowsReservedNames = <String>{
  'CON',
  'PRN',
  'AUX',
  'NUL',
  'COM1',
  'COM2',
  'COM3',
  'COM4',
  'COM5',
  'COM6',
  'COM7',
  'COM8',
  'COM9',
  'LPT1',
  'LPT2',
  'LPT3',
  'LPT4',
  'LPT5',
  'LPT6',
  'LPT7',
  'LPT8',
  'LPT9',
};

String _slash(String path) =>
    Platform.isWindows ? path.replaceAll('\\', '/') : path;

String _nativeSlashes(String path) =>
    Platform.isWindows ? path.replaceAll('/', '\\') : path;

String _trimTrailingSeparators(String path) {
  if (Platform.isWindows) {
    if (RegExp(r'^[A-Za-z]:[\\/]$').hasMatch(path)) return path; // 保留 "C:\" 根
    String p = path;
    while (p.isNotEmpty && (p.endsWith('\\') || p.endsWith('/'))) {
      if (RegExp(r'^[A-Za-z]:$').hasMatch(p)) return '$p\\';
      p = p.substring(0, p.length - 1);
    }
    return p;
  }
  String p = path;
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

Directory _absoluteDirectory(Directory dir) =>
    Directory(_trimTrailingSeparators(_nativeSlashes(dir.absolute.path)));

/// [candidate] 是否等于 [root] 或位于其内部（Windows 下忽略大小写）。
bool _isWithin(String root, String candidate) {
  String r = _slash(root);
  String c = _slash(candidate);
  if (Platform.isWindows) {
    r = r.toLowerCase();
    c = c.toLowerCase();
  }
  if (c == r) return true;
  final String prefix = r.endsWith('/') ? r : '$r/';
  return c.startsWith(prefix);
}

/// 同一路径的大小写/规范化判定键：Windows / macOS 的常见文件系统不区分大小写。
String _pathKey(String path) =>
    (Platform.isWindows || Platform.isMacOS) ? path.toLowerCase() : path;

/// 临时物：任一路径段以 `.tmp` 或 `.part` 结尾（不区分大小写）。
bool _isTemporaryArtifact(String relativePath) {
  for (final String part in relativePath.split('/')) {
    final String lower = part.toLowerCase();
    if (lower.endsWith('.tmp') || lower.endsWith('.part')) return true;
  }
  return false;
}

/// 校验 CBBX entry 的相对路径是否安全可移植；返回 null 表示通过。
/// 只接受规范的 '/' 分隔相对路径：拒绝绝对路径、空段、`.`/`..`、盘符/冒号、
/// 反斜杠、NUL 与 Windows 下的保留名 / 尾点尾空格 / 非法字符。
String? _entryPathError(String path) {
  if (path.isEmpty) return 'empty path';
  if (path.contains('\x00')) return 'contains NUL';
  if (path.startsWith('/')) return 'absolute path';
  if (path.contains('\\')) return 'contains backslash';
  if (path.contains(':')) return 'contains drive letter or colon';
  final List<String> segments = path.split('/');
  if (segments.length > 128) return 'too many path segments';
  for (final String segment in segments) {
    if (segment.isEmpty) return 'empty path segment';
    if (segment == '.' || segment == '..') return 'dot path segment';
    if (Platform.isWindows) {
      if (segment.endsWith('.') || segment.endsWith(' ')) {
        return 'Windows path ends with dot or space';
      }
      for (final int unit in segment.codeUnits) {
        if (unit < 0x20) return 'Windows control character in path';
        if (unit == 0x3c ||
            unit == 0x3e ||
            unit == 0x22 ||
            unit == 0x7c ||
            unit == 0x3f ||
            unit == 0x2a) {
          return 'Windows reserved character in path';
        }
      }
      final String stem = segment.split('.').first.toUpperCase();
      if (_windowsReservedNames.contains(stem)) {
        return 'reserved Windows device name';
      }
    }
  }
  return null;
}

/// 检查路径安全 + 登记重名 / 文件与目录冲突（后出现者拒绝）。
void _validateEntryPath(
  String path,
  Set<String> files,
  Set<String> directories,
) {
  final String? error = _entryPathError(path);
  if (error != null) {
    throw BackupMalformedException('unsafe entry path "$path": $error');
  }
  final String key = _pathKey(path);
  if (directories.contains(key)) {
    throw BackupMalformedException(
      'entry path conflict (file vs directory): $path',
    );
  }
  if (!files.add(key)) {
    throw BackupMalformedException('duplicate entry path: $path');
  }
  final List<String> segments = path.split('/');
  String prefix = '';
  for (int i = 0; i < segments.length - 1; i++) {
    prefix = i == 0 ? segments[i] : '$prefix/${segments[i]}';
    final String dirKey = _pathKey(prefix);
    if (files.contains(dirKey)) {
      throw BackupMalformedException(
        'entry path conflict (file vs directory): $path',
      );
    }
    directories.add(dirKey);
  }
}

Future<List<_BackupSource>> _collectSources(Directory root) async {
  final String rootSlash = _slash(root.path);
  final String prefix = rootSlash.endsWith('/') ? rootSlash : '$rootSlash/';
  final List<_BackupSource> sources = <_BackupSource>[];
  await for (final FileSystemEntity entity in root.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is! File) continue; // 不跟随符号链接；目录本身不建 entry
    final String full = _slash(entity.path);
    if (!full.startsWith(prefix)) continue;
    final String rel = full.substring(prefix.length);
    if (_isTemporaryArtifact(rel)) continue;
    final String? error = _entryPathError(rel);
    if (error != null) {
      throw BackupException('cannot back up vault path "$rel": $error');
    }
    final List<int> pathBytes = utf8.encode(rel);
    if (pathBytes.isEmpty || pathBytes.length > 0xffff) {
      throw BackupException(
        'vault path length is not representable in CBBX v1: $rel',
      );
    }
    sources.add(
      _BackupSource(
        file: entity,
        path: rel,
        pathBytes: pathBytes,
        dataBytes: await entity.length(),
      ),
    );
  }
  sources.sort((_BackupSource a, _BackupSource b) => a.path.compareTo(b.path));
  return sources;
}

/// 把 `vault.meta` entry 的内容换成 [unboundMeta]（「硬件解绑」变体 meta 字节）：
/// 条目存在则原地替换（dataLen / 总账目随覆盖字节数变化），不存在则按字典序
/// 补一个新条目。其余 entry 原样保留。
List<_BackupSource> _withUnboundMeta(
  List<_BackupSource> sources,
  Uint8List unboundMeta,
) {
  const String metaPath = 'vault.meta';
  final List<_BackupSource> out = <_BackupSource>[];
  bool replaced = false;
  for (final _BackupSource s in sources) {
    if (s.path == metaPath) {
      replaced = true;
      out.add(
        _BackupSource(
          path: s.path,
          pathBytes: s.pathBytes,
          dataBytes: unboundMeta.length,
          inlineData: unboundMeta,
        ),
      );
    } else {
      out.add(s);
    }
  }
  if (!replaced) {
    out.add(
      _BackupSource(
        path: metaPath,
        pathBytes: utf8.encode(metaPath),
        dataBytes: unboundMeta.length,
        inlineData: unboundMeta,
      ),
    );
    out.sort((_BackupSource a, _BackupSource b) => a.path.compareTo(b.path));
  }
  return out;
}

bool _hasMagic(Uint8List data, String magic) {
  for (int i = 0; i < magic.length; i++) {
    if (data[i] != magic.codeUnitAt(i)) return false;
  }
  return true;
}

void _putMagic(Uint8List target, int offset, String magic) {
  for (int i = 0; i < magic.length; i++) {
    target[offset + i] = magic.codeUnitAt(i);
  }
}

/// 读取 u64 大端字段；高位使值超出 Dart 非负 int 范围时按「长度越界/截断」拒绝。
int _readU64(ByteData data, int offset, String what) {
  final int high = data.getUint32(offset, Endian.big);
  final int low = data.getUint32(offset + 4, Endian.big);
  if (high > 0x7fffffff) {
    throw BackupTruncatedException('backup truncated: $what is out of range');
  }
  return (high << 32) | low;
}

Future<Uint8List> _readExact(
  RandomAccessFile raf,
  int count,
  String what,
) async {
  final Uint8List out = Uint8List(count);
  int offset = 0;
  while (offset < count) {
    final int n = await raf.readInto(out, offset, count);
    if (n <= 0) {
      throw BackupTruncatedException(
        'backup truncated: unexpected end of file while reading $what (wanted $count bytes, got $offset)',
      );
    }
    offset += n;
  }
  return out;
}

Future<void> _writeAll(
  RandomAccessFile raf,
  List<int> data,
  int start,
  int end,
) async {
  // RandomAccessFile.writeFrom 一次写完 [start, end) 并在完成后返回自身。
  if (start >= end) return;
  await raf.writeFrom(data, start, end);
}

/// 先校验 18B tail 与 header 对账（与 Rust `BackupReader::open` 相同的错误分类），
/// 不遍历 entry。
Future<_CbbxFrame> _readFrame(RandomAccessFile raf, int length) async {
  if (length < cbbxHeaderLength + cbbxTailLength) {
    throw BackupTruncatedException();
  }
  await raf.setPosition(0);
  final Uint8List header = await _readExact(raf, cbbxHeaderLength, 'header');
  if (!_hasMagic(header, cbbxMagic)) {
    throw BackupMalformedException('bad magic: expected $cbbxMagic');
  }
  final ByteData h = ByteData.sublistView(header);
  final int version = h.getUint16(4, Endian.big);
  if (version != cbbxVersion) {
    throw BackupUnsupportedVersionException(version);
  }
  final int count = h.getUint32(6, Endian.big);
  final int bytes = _readU64(h, 10, 'header dataBytes');

  await raf.setPosition(length - cbbxTailLength);
  final Uint8List tail = await _readExact(raf, cbbxTailLength, 'tail');
  if (!_hasMagic(tail, cbbxTailMagic)) {
    throw BackupTruncatedException(
      'backup truncated: missing $cbbxTailMagic tail marker',
    );
  }
  final ByteData t = ByteData.sublistView(tail);
  final int tailVersion = t.getUint16(4, Endian.big);
  final int tailCount = t.getUint32(6, Endian.big);
  final int tailBytes = _readU64(t, 10, 'tail dataBytes');
  if (tailVersion != version || tailCount != count || tailBytes != bytes) {
    throw BackupTruncatedException(
      'backup truncated: tail does not match header',
    );
  }
  return _CbbxFrame(
    length: length,
    version: version,
    fileCount: count,
    dataBytes: bytes,
  );
}

/// 从 [offset] 读取一条 entry 的头与路径；成功后文件指针位于 entry 数据起点。
/// 数据长度越界（包括越过 tail 起点）按 `backup truncated` 拒绝。
Future<_CbbxEntry> _readEntry(
  RandomAccessFile raf,
  _CbbxFrame frame,
  int offset,
) async {
  final int available = frame.dataEnd - offset;
  if (available < 10) {
    throw BackupTruncatedException(
      'backup truncated: incomplete entry header at offset $offset',
    );
  }
  await raf.setPosition(offset);
  final Uint8List raw = await _readExact(raf, 10, 'entry header');
  final ByteData head = ByteData.sublistView(raw);
  final int pathLength = head.getUint16(0, Endian.big);
  final int dataLength = _readU64(head, 2, 'entry data length');
  if (pathLength == 0) {
    throw BackupMalformedException('empty entry path at offset $offset');
  }
  if (pathLength > available - 10) {
    throw BackupTruncatedException(
      'backup truncated: entry path at offset $offset exceeds the data section',
    );
  }
  final Uint8List pathBytes = await _readExact(raf, pathLength, 'entry path');
  final String path;
  try {
    path = utf8.decode(pathBytes, allowMalformed: false);
  } on FormatException {
    throw BackupMalformedException('bad path utf8 in entry at offset $offset');
  }
  final int dataOffset = offset + 10 + pathLength;
  if (dataLength > frame.dataEnd - dataOffset) {
    throw BackupTruncatedException(
      'backup truncated: entry "$path" declares $dataLength data bytes, '
      'but only ${frame.dataEnd - dataOffset} remain before the tail',
    );
  }
  return _CbbxEntry(path: path, dataOffset: dataOffset, dataBytes: dataLength);
}

/// 完整结构校验（不读 / 不写 entry 数据，仅按 offset 跳过）。
Future<void> _verifyEntries(
  RandomAccessFile raf,
  _CbbxFrame frame, {
  void Function(int doneBytes, int totalBytes)? onProgress,
}) async {
  final Set<String> files = <String>{};
  final Set<String> directories = <String>{};
  int position = cbbxHeaderLength;
  int doneBytes = 0;
  for (int i = 0; i < frame.fileCount; i++) {
    if (position >= frame.dataEnd) {
      throw BackupTruncatedException(
        'backup truncated: missing entry ${i + 1} of ${frame.fileCount}',
      );
    }
    final _CbbxEntry entry = await _readEntry(raf, frame, position);
    _validateEntryPath(entry.path, files, directories);
    position = entry.dataOffset + entry.dataBytes;
    doneBytes += entry.dataBytes;
    if (doneBytes > frame.dataBytes) {
      throw BackupTruncatedException(
        'backup truncated: entry data length exceeds declared dataBytes (${frame.dataBytes})',
      );
    }
    onProgress?.call(doneBytes, frame.dataBytes);
  }
  if (position != frame.dataEnd) {
    throw BackupMalformedException(
      'entry length mismatch: ${frame.dataEnd - position} trailing bytes before tail',
    );
  }
  if (doneBytes != frame.dataBytes) {
    throw BackupTruncatedException(
      'backup truncated: entry data length mismatch (declared ${frame.dataBytes}, entries sum $doneBytes)',
    );
  }
}

/// 解包全部 entry 到全新的暂存目录（调用前已通过 [_verifyEntries]；此处再次
/// 逐条校验路径 / 重名 / 长度，防止校验与解包之间备份被改写）。
Future<void> _extractEntries(
  RandomAccessFile raf,
  _CbbxFrame frame,
  String stagePath, {
  required int chunkSize,
  void Function(int doneBytes, int totalBytes)? onProgress,
}) async {
  final Set<String> files = <String>{};
  final Set<String> directories = <String>{};
  final Uint8List buffer = Uint8List(chunkSize);
  int position = cbbxHeaderLength;
  int doneBytes = 0;
  onProgress?.call(0, frame.dataBytes);
  for (int i = 0; i < frame.fileCount; i++) {
    if (position >= frame.dataEnd) {
      throw BackupTruncatedException(
        'backup truncated: missing entry ${i + 1} of ${frame.fileCount}',
      );
    }
    final _CbbxEntry entry = await _readEntry(raf, frame, position);
    _validateEntryPath(entry.path, files, directories);
    if (doneBytes + entry.dataBytes > frame.dataBytes) {
      throw BackupTruncatedException(
        'backup truncated: entry data length exceeds declared dataBytes (${frame.dataBytes})',
      );
    }
    position = entry.dataOffset + entry.dataBytes;
    final File dest = _entryDestination(stagePath, entry.path);
    await dest.parent.create(recursive: true);
    final RandomAccessFile output = await dest.open(mode: FileMode.writeOnly);
    try {
      int remaining = entry.dataBytes;
      while (remaining > 0) {
        final int want = remaining < buffer.length ? remaining : buffer.length;
        final int n = await raf.readInto(buffer, 0, want);
        if (n <= 0) {
          throw BackupTruncatedException(
            'backup truncated: entry "${entry.path}" data ended early',
          );
        }
        await _writeAll(output, buffer, 0, n);
        remaining -= n;
        doneBytes += n;
        onProgress?.call(doneBytes, frame.dataBytes);
      }
      await output.flush();
    } finally {
      await output.close();
    }
  }
  if (position != frame.dataEnd) {
    throw BackupMalformedException(
      'entry length mismatch: ${frame.dataEnd - position} trailing bytes before tail',
    );
  }
  if (doneBytes != frame.dataBytes) {
    throw BackupTruncatedException(
      'backup truncated: entry data length mismatch (declared ${frame.dataBytes}, entries sum $doneBytes)',
    );
  }
}

/// 将已校验的相对 entry 路径映射到暂存目录内；兜底拒绝任何越出暂存目录的路径。
File _entryDestination(String stagePath, String entryPath) {
  final String separator = Platform.pathSeparator;
  final String base = stagePath.endsWith(separator)
      ? stagePath
      : '$stagePath$separator';
  final File dest = File('$base${entryPath.split('/').join(separator)}');
  if (!_isWithin(stagePath, dest.path)) {
    throw BackupMalformedException(
      'unsafe entry path "$entryPath" escapes the restore directory',
    );
  }
  return dest;
}

void _checkTargetType(FileSystemEntityType type, String path) {
  if (type == FileSystemEntityType.link) {
    throw BackupRestoreException(
      'restore target must not be a symbolic link: $path',
    );
  }
  if (type != FileSystemEntityType.notFound &&
      type != FileSystemEntityType.directory) {
    throw BackupRestoreException('restore target is not a directory: $path');
  }
}

String _newSiblingPath(Directory parent, String prefix) {
  final Random random = Random.secure();
  for (int attempt = 0; attempt < 32; attempt++) {
    final String name =
        '$prefix${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${random.nextInt(0x7fffffff).toRadixString(36)}';
    final String path = '${parent.path}${Platform.pathSeparator}$name';
    if (FileSystemEntity.typeSync(path, followLinks: false) ==
        FileSystemEntityType.notFound) {
      return path;
    }
  }
  throw BackupRestoreException(
    'unable to allocate a temporary path in ${parent.path}',
  );
}

/// 把已完成解包的暂存目录放到目标位置；replaceExisting=false 时绝不替换非空目录。
/// 只有目标被改名移开后才可能替换；若随后失败，会把旧目录改回原位再抛出。
Future<void> _commitRestore({
  required Directory staging,
  required Directory target,
  required bool replaceExisting,
}) async {
  final String targetPath = target.path;
  final FileSystemEntityType type = await FileSystemEntity.type(
    targetPath,
    followLinks: false,
  );
  if (type == FileSystemEntityType.notFound) {
    await staging.rename(targetPath);
    return;
  }
  _checkTargetType(type, targetPath);
  final bool empty = await target.list(followLinks: false).isEmpty;
  if (!empty && !replaceExisting) {
    throw BackupRestoreException('restore target is not empty: $targetPath');
  }

  final String oldPath = _newSiblingPath(target.parent, '.cipher_shield_old_');
  await target.rename(oldPath);
  try {
    if (!replaceExisting) {
      // 移开后再确认旧目录确实是空的，避免并发写入的内容被覆盖。
      if (!await Directory(oldPath).list(followLinks: false).isEmpty) {
        throw BackupRestoreException(
          'restore target is not empty: $targetPath',
        );
      }
    }
    await staging.rename(targetPath);
  } catch (error) {
    String? rollbackProblem;
    try {
      if (await FileSystemEntity.type(targetPath, followLinks: false) ==
          FileSystemEntityType.notFound) {
        await Directory(oldPath).rename(targetPath);
      } else {
        rollbackProblem = 'target path is occupied';
      }
    } catch (e) {
      rollbackProblem = '$e';
    }
    if (rollbackProblem != null) {
      throw BackupRestoreException(
        'restore failed and rollback failed; previous vault kept at $oldPath ($rollbackProblem): $error',
      );
    }
    rethrow;
  }

  // 新库已就位：递归删除旧库，确保旧内容（含旧 objects/thumbs/index）不残留。
  try {
    await Directory(oldPath).delete(recursive: true);
  } on FileSystemException catch (e) {
    throw BackupRestoreException(
      'new vault restored, but previous vault could not be removed at $oldPath: $e',
    );
  }
}
