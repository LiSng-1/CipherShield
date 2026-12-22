import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

import '../bridge/cbx_core.dart';
import '../bridge/image_thumb_bridge.dart';
import '../bridge/video_thumb_bridge.dart';
import 'app_settings.dart';
import 'import_progress.dart';
import 'models.dart';
import 'special_image_decode.dart';

class ImportOutcome {
  ImportOutcome({
    List<Entry>? imported,
    List<String>? quarantined,
    List<String>? errors,
  }) : imported = imported ?? <Entry>[],
       quarantined = quarantined ?? <String>[],
       errors = errors ?? <String>[];
  final List<Entry> imported;
  final List<String> quarantined;
  final List<String> errors;
}

/// 导入管线：明文 -> CBOX 对象（Rust 加密）+ 加密缩略图 + 索引条目。
class ImportService {
  ImportService({
    required this.core,
    required this.vaultDir,
    required this.handle,
    this.thumbPx = 512,
    this.chunkSize = 256 * 1024,
    this.imageDecodeMaxBytes = 64 * 1024 * 1024,
  });

  /// 按当前设置创建导入服务：`thumbQualityPx` 决定新生成缩略图（含视频抽帧）的宽度。
  factory ImportService.fromSettings({
    required CbxCore core,
    required String vaultDir,
    required int handle,
    required AppSettings settings,
  }) => ImportService(
    core: core,
    vaultDir: vaultDir,
    handle: handle,
    thumbPx: settings.thumbQualityPx,
  );

  final CbxCore core;
  final String vaultDir;
  final int handle;
  final int thumbPx;

  /// 流式加密的分块大小（内存 O(块)）。
  final int chunkSize;

  /// 图片解码缓冲上限：超出则跳过缩略图（条目仍入库，查看器可看）。
  final int imageDecodeMaxBytes;

  String get objectsDir => '$vaultDir/objects';
  String get thumbsDir => '$vaultDir/thumbs';

  static String sha256Hex(Uint8List b) => sha256.convert(b).toString();

  static const Set<String> imageExt = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.bmp',
    // docs/21：HEIC/HEIF（原生解码）与 SVG（预渲染位图）归图片类
    '.heic',
    '.heif',
    '.svg',
  };
  static const Set<String> videoExt = {
    '.mp4',
    '.mkv',
    '.mov',
    '.avi',
    '.webm',
    '.m4v',
    '.3gp',
  };

  static EntryKind kindOf(String fileName) {
    final String n = fileName.toLowerCase();
    final int dot = n.lastIndexOf('.');
    final String ext = dot >= 0 ? n.substring(dot) : '';
    if (imageExt.contains(ext)) return EntryKind.image;
    if (videoExt.contains(ext)) return EntryKind.video;
    return EntryKind.file;
  }

  static String _newId() {
    final int now = DateTime.now().microsecondsSinceEpoch;
    final String ts = now.toRadixString(16);
    return 'ent-${ts.substring(ts.length - 8)}';
  }

  /// 导入单个文件字节；返回索引条目（缩略图/对象写盘）。
  /// 内部按 [chunkSize] 分块推入 Rust 流式加密（与整块版本行为一致）。
  Entry importBytes(
    String fileName,
    Uint8List bytes, {
    String? relPath,
    int? nowMs,
  }) {
    Directory(objectsDir).createSync(recursive: true);
    Directory(thumbsDir).createSync(recursive: true);
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final _ObjectWriter w = _ObjectWriter(this, fileName, collectImages: false);
    try {
      for (int off = 0; off < bytes.length; off += chunkSize) {
        final int end = (off + chunkSize < bytes.length)
            ? off + chunkSize
            : bytes.length;
        w.add(Uint8List.sublistView(bytes, off, end));
      }
      final ({String sha256, int size}) r = w.finish();
      // 输入字节已在内存：直接作为图片解码源（语义与旧版一致，不设上限）
      return _finishEntry(
        fileName,
        w.id,
        w.kind,
        r.sha256,
        r.size,
        relPath: relPath,
        now: now,
        imageBytes: w.kind == EntryKind.image ? bytes : null,
      );
    } catch (e) {
      w.abort();
      rethrow;
    }
  }

  /// 流式导入单个来源（SAF 等）：分块读 -> 分块加密写 `objects/<id>.cbox`，
  /// SHA-256 流式计算；图片累积至 [imageDecodeMaxBytes] 生成缩略图
  /// （超限跳过缩略图，条目仍入库）。失败自动清理导入产物。
  Future<Entry> importStreamed(
    String fileName,
    Stream<Uint8List> chunks, {
    String? relPath,
    int? nowMs,
  }) async {
    Directory(objectsDir).createSync(recursive: true);
    Directory(thumbsDir).createSync(recursive: true);
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final _ObjectWriter w = _ObjectWriter(this, fileName);
    try {
      await for (final Uint8List c in chunks) {
        w.add(c);
      }
      final ({String sha256, int size}) r = w.finish();
      return await _finishEntryAsync(
        fileName,
        w.id,
        w.kind,
        r.sha256,
        r.size,
        relPath: relPath,
        now: now,
        imageBytes: w.collectedImage,
      );
    } catch (e) {
      w.abort();
      rethrow;
    }
  }

  /// 异步导入已在后台处理完成的图片字节（编辑器保存副本用）：流式加密写对象，
  /// 缩略图生成走后台 isolate / 原生解码，不阻塞调用方主线程。
  Future<Entry> importImageBytesAsync(
    String fileName,
    Uint8List bytes, {
    String? relPath,
    int? nowMs,
  }) async {
    Directory(objectsDir).createSync(recursive: true);
    Directory(thumbsDir).createSync(recursive: true);
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final _ObjectWriter w = _ObjectWriter(this, fileName);
    try {
      for (int off = 0; off < bytes.length; off += chunkSize) {
        final int end = (off + chunkSize < bytes.length)
            ? off + chunkSize
            : bytes.length;
        w.add(Uint8List.sublistView(bytes, off, end));
      }
      final ({String sha256, int size}) r = w.finish();
      return await _finishEntryAsync(
        fileName,
        w.id,
        w.kind,
        r.sha256,
        r.size,
        relPath: relPath,
        now: now,
        imageBytes: w.collectedImage,
      );
    } catch (e) {
      w.abort();
      rethrow;
    }
  }

  /// 清理已写盘的导入产物（manifest 校验不符的文件：对象与缩略图一并删除）。
  void discardImported(Entry e) {
    final File obj = File('$objectsDir/${e.id}.cbox');
    if (obj.existsSync()) obj.deleteSync();
    final File th = File('$thumbsDir/${e.id}.cbox');
    if (th.existsSync()) th.deleteSync();
  }

  /// 组装缩略图/尺寸与索引条目（同步路径：退回当前 isolate 解码）。
  Entry _finishEntry(
    String fileName,
    String id,
    EntryKind kind,
    String sha,
    int size, {
    String? relPath,
    required int now,
    Uint8List? imageBytes,
  }) {
    final _ThumbnailData thumb = (kind == EntryKind.image && imageBytes != null)
        ? _buildThumbnailImage(imageBytes, thumbPx)
        : const _ThumbnailData(0, 0, null);
    return _entryWithThumbnail(
      fileName: fileName,
      id: id,
      kind: kind,
      sha: sha,
      size: size,
      relPath: relPath,
      now: now,
      thumb: thumb,
    );
  }

  /// 异步路径：整图解码/缩放/JPEG 编码是纯 CPU 工作，放到临时后台 isolate，
  /// 主 isolate 只做轻量的 CBOX 加密与落盘，避免导入多张大图时 UI 卡顿。
  Future<Entry> _finishEntryAsync(
    String fileName,
    String id,
    EntryKind kind,
    String sha,
    int size, {
    String? relPath,
    required int now,
    Uint8List? imageBytes,
  }) async {
    _ThumbnailData thumb = const _ThumbnailData(0, 0, null);
    if (kind == EntryKind.image && imageBytes != null) {
      // M6 SVG：flutter_svg 预渲染（Picture.toImage 需要 dart:ui，只能留在主
      // isolate，不能进下面的 Isolate.run）。铺白底避免网格透明背景透出，
      // 宽高取 viewBox 内容尺寸；缓存键含尺寸的位图缓存见查看器侧。
      final SpecialImageBitmap? svg =
          sniffSpecialImageFormat(imageBytes) == SpecialImageFormat.svg
          ? await prerenderSvg(
              imageBytes,
              maxWidth: thumbPx,
              maxHeight: thumbPx,
              background: true,
            )
          : null;
      if (svg != null) {
        thumb = _ThumbnailData(svg.contentWidth, svg.contentHeight, svg.bytes);
      } else {
        // Android 优先走 BitmapFactory 采样解码（12MP 照片逐张纯 Dart 解码是批量
        // 导入的主要耗时）；HEIC/HEIF 同样由该通道原生解码（BitmapFactory 支持
        // HEIF）。非 Android / 通道不可用 / 解码失败时保留原纯 Dart 后台路径。
        final ImageThumbResult? native = await ImageThumbBridge.instance
            .makeThumbnail(imageBytes, maxPx: thumbPx);
        thumb = native != null
            ? _ThumbnailData(native.width, native.height, native.jpeg)
            : await Isolate.run(() => _buildThumbnailImage(imageBytes, thumbPx));
      }
    }
    return _entryWithThumbnail(
      fileName: fileName,
      id: id,
      kind: kind,
      sha: sha,
      size: size,
      relPath: relPath,
      now: now,
      thumb: thumb,
    );
  }

  Entry _entryWithThumbnail({
    required String fileName,
    required String id,
    required EntryKind kind,
    required String sha,
    required int size,
    required String? relPath,
    required int now,
    required _ThumbnailData thumb,
  }) {
    String? thumbRef;
    if (thumb.jpeg != null) {
      try {
        final Uint8List thumbCipher = core.encryptBytes(
          handle,
          '$id.thumb',
          thumb.jpeg!,
        );
        File('$thumbsDir/$id.cbox').writeAsBytesSync(thumbCipher, flush: true);
        thumbRef = id;
      } catch (_) {
        // 解码/加密失败仍保留为图片对象（查看器显示损坏占位）
      }
    }
    return Entry(
      id: id,
      kind: kind,
      fileName: fileName,
      relPath: relPath,
      plainSize: size,
      plainSha256: sha,
      takenAt: now,
      importedAt: now,
      inbox: true,
      objSalt: '',
      width: thumb.width,
      height: thumb.height,
      thumbRef: thumbRef,
    );
  }

  /// 解密缩略图字节（PNG/JPG），不存在返回 null。
  Uint8List? readThumb(Entry e) {
    final String? ref = e.thumbRef;
    if (ref == null) return null;
    final File f = File('$thumbsDir/$ref.cbox');
    if (!f.existsSync()) return null;
    try {
      return core.decryptBytes(handle, f.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  /// 解密条目原始字节（查看器用）。
  Uint8List readObject(Entry e) {
    final File f = File('$objectsDir/${e.id}.cbox');
    return core.decryptBytes(handle, f.readAsBytesSync());
  }

  /// C11（Q4）：为视频条目抽取真帧缩略图并加密落盘。
  ///
  /// 只处理 `kind == EntryKind.video && thumbRef == null` 的条目，其余原样跳过。每个
  /// 候选条目：`loopbackStart` 起本机解密代理 → 原生 `cbx/video_thumb` 抽帧（JPEG）→
  /// `encryptBytes` 加密写 `thumbs/<id>.cbox` → 就地回填 [Entry.thumbRef]（= id）、
  /// [Entry.width]/[Entry.height]。条目字段本身可变，所以无需返回新列表；返回传入的
  /// [entries] 便于链式调用。
  ///
  /// 逐条独立容错：无有效帧/不支持的编码/通道缺失/超时/加解密失败都只静默跳过该条，
  /// 不抛异常、不影响其它条目；每条无论成败 finally 都会 `loopbackStop(port)`。
  /// 应在 `LibraryController.addImported` **之前** await，使缩略图引用随索引持久化。
  Future<List<Entry>> attachVideoThumbnails(
    List<Entry> entries, {
    void Function(int done, int total)? onProgress,
  }) async {
    final List<Entry> videos = entries
        .where((Entry e) => e.kind == EntryKind.video && e.thumbRef == null)
        .toList();
    int done = 0;
    for (final Entry e in entries) {
      if (e.kind != EntryKind.video || e.thumbRef != null) continue;
      try {
        await _attachVideoThumbnail(e);
      } catch (_) {
        // 单条失败静默跳过，继续处理其余条目。
      }
      done++;
      onProgress?.call(done, videos.length);
    }
    return entries;
  }

  /// 单个视频条目抽帧并写加密缩略图；失败保持条目原样（不抛）。
  Future<void> _attachVideoThumbnail(Entry e) async {
    final File obj = File('$objectsDir/${e.id}.cbox');
    if (!obj.existsSync()) return;
    int? port;
    try {
      final ({int port, String token}) lb = core.loopbackStart(
        handle,
        obj.path,
        mime: 'video/mp4',
      );
      port = lb.port;
      final String url = 'http://127.0.0.1:${lb.port}/${lb.token}';
      final VideoThumbFrame? frame = await extractVideoFrameData(
        url,
        maxWidth: thumbPx,
      );
      if (frame == null || frame.bytes.isEmpty) return;
      int width = frame.width;
      int height = frame.height;
      if (width <= 0 || height <= 0) {
        // 兼容只回字节的原生实现：按 JPEG 尺寸兜底（缩略图尺寸）。
        try {
          final img.Image? decoded = img.decodeJpg(frame.bytes);
          if (decoded != null) {
            width = decoded.width;
            height = decoded.height;
          }
        } catch (_) {}
      }
      final Uint8List cipher = core.encryptBytes(
        handle,
        '${e.id}.thumb',
        frame.bytes,
      );
      Directory(thumbsDir).createSync(recursive: true);
      final File dest = File('$thumbsDir/${e.id}.cbox');
      final File part = File('${dest.path}.part');
      try {
        // 先写同目录临时文件再改名：崩溃时不会留下半截缩略图被索引引用。
        part.writeAsBytesSync(cipher, flush: true);
        part.renameSync(dest.path);
      } catch (_) {
        try {
          if (part.existsSync()) part.deleteSync();
        } catch (_) {}
        rethrow;
      }
      e.width = width;
      e.height = height;
      e.thumbRef = e.id;
    } catch (_) {
      // 抽帧/加密/写盘失败：静默跳过该条（不影响其它条目）。
    } finally {
      final int? p = port;
      if (p != null) {
        try {
          core.loopbackStop(p);
        } catch (_) {}
      }
    }
  }

  /// 扫描明文字典并导入（文件夹树，保留相对路径）。发现 manifest.sha256 时逐文件校验，
  /// 不一致的文件进入隔离区且不入索引（已写盘的导入产物一并清理）。
  /// 文件按 [chunkSize] 分块流式加密（大文件内存 O(块)）。
  ImportOutcome importDirectory(Directory src) {
    final ImportOutcome out = ImportOutcome();
    final Map<String, String> manifest = _readManifest(src);
    final List<FileSystemEntity> all = src.listSync(
      recursive: true,
      followLinks: false,
    );
    for (final FileSystemEntity e in all) {
      if (e is! File) continue;
      final String rel = e.path
          .substring(src.path.length + 1)
          .replaceAll('\\', '/');
      final String base = rel.split('/').last;
      if (base == 'manifest.sha256') continue;
      try {
        final Entry entry = _importFile(base, e, relPath: rel);
        if (manifest.isNotEmpty) {
          final String? expect = manifest[rel] ?? manifest[base];
          if (expect == null ||
              expect.toLowerCase() != entry.plainSha256.toLowerCase()) {
            discardImported(entry);
            out.quarantined.add(rel);
            continue;
          }
        }
        out.imported.add(entry);
      } catch (err) {
        out.errors.add('$rel: $err');
      }
    }
    return out;
  }

  /// 异步/可让出事件循环的本地目录导入（大文件不阻塞 UI 线程，避免 ANR）：
  /// 与 [importDirectory] 语义一致；每 [yieldEveryChunks] 块让出一次事件循环，
  /// 使「导入中…」可重绘、系统输入事件可被及时分发；文件之间也各让出一次。
  Future<ImportOutcome> importDirectoryAsync(
    Directory src, {
    int yieldEveryChunks = 1,
    void Function(ImportProgress progress)? onProgress,
  }) async {
    final ImportOutcome out = ImportOutcome();
    final Map<String, String> manifest = _readManifest(src);
    final List<FileSystemEntity> all = src.listSync(
      recursive: true,
      followLinks: false,
    );
    final List<(File, String, String)> files = <(File, String, String)>[];
    for (final FileSystemEntity e in all) {
      if (e is! File) continue;
      final String rel = e.path
          .substring(src.path.length + 1)
          .replaceAll('\\', '/');
      final String base = rel.split('/').last;
      if (base == 'manifest.sha256') continue;
      files.add((e, rel, base));
    }
    onProgress?.call(
      ImportProgress(phase: ImportPhase.preparing, total: files.length),
    );
    for (int i = 0; i < files.length; i++) {
      final (File e, String rel, String base) = files[i];
      final int totalBytes = e.lengthSync();
      onProgress?.call(
        ImportProgress(
          phase: ImportPhase.reading,
          total: files.length,
          completed: i,
          currentName: rel,
          currentBytesTotal: totalBytes,
        ),
      );
      try {
        final Entry entry = await _importFileAsync(
          base,
          e,
          relPath: rel,
          yieldEveryChunks: yieldEveryChunks,
          onBytes: (int bytesDone) {
            onProgress?.call(
              ImportProgress(
                phase: ImportPhase.reading,
                total: files.length,
                completed: i,
                currentName: rel,
                currentBytesDone: bytesDone,
                currentBytesTotal: totalBytes,
              ),
            );
          },
        );
        if (manifest.isNotEmpty) {
          final String? expect = manifest[rel] ?? manifest[base];
          if (expect == null ||
              expect.toLowerCase() != entry.plainSha256.toLowerCase()) {
            discardImported(entry);
            out.quarantined.add(rel);
            onProgress?.call(
              ImportProgress(
                phase: ImportPhase.reading,
                total: files.length,
                completed: i + 1,
              ),
            );
            continue;
          }
        }
        out.imported.add(entry);
      } catch (err) {
        out.errors.add('$rel: $err');
      }
      onProgress?.call(
        ImportProgress(
          phase: ImportPhase.reading,
          total: files.length,
          completed: i + 1,
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }
    return out;
  }

  Future<Entry> _importFileAsync(
    String fileName,
    File f, {
    String? relPath,
    int yieldEveryChunks = 4,
    void Function(int bytesDone)? onBytes,
  }) async {
    Directory(objectsDir).createSync(recursive: true);
    Directory(thumbsDir).createSync(recursive: true);
    final int now = DateTime.now().millisecondsSinceEpoch;
    final _ObjectWriter w = _ObjectWriter(this, fileName);
    RandomAccessFile? raf;
    try {
      raf = f.openSync();
      final Uint8List buf = Uint8List(chunkSize);
      int chunks = 0;
      while (true) {
        final int n = raf.readIntoSync(buf);
        if (n <= 0) break;
        w.add(Uint8List.sublistView(buf, 0, n));
        onBytes?.call(w.size);
        chunks++;
        if (yieldEveryChunks > 0 && chunks % yieldEveryChunks == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      final ({String sha256, int size}) r = w.finish();
      return await _finishEntryAsync(
        fileName,
        w.id,
        w.kind,
        r.sha256,
        r.size,
        relPath: relPath,
        now: now,
        imageBytes: w.collectedImage,
      );
    } catch (e) {
      w.abort();
      rethrow;
    } finally {
      raf?.closeSync();
    }
  }

  /// 本地文件流式导入（分块读 -> 分块加密）。
  Entry _importFile(String fileName, File f, {String? relPath, int? nowMs}) {
    Directory(objectsDir).createSync(recursive: true);
    Directory(thumbsDir).createSync(recursive: true);
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final _ObjectWriter w = _ObjectWriter(this, fileName);
    RandomAccessFile? raf;
    try {
      raf = f.openSync();
      final Uint8List buf = Uint8List(chunkSize);
      while (true) {
        final int n = raf.readIntoSync(buf);
        if (n <= 0) break;
        w.add(Uint8List.sublistView(buf, 0, n));
      }
      final ({String sha256, int size}) r = w.finish();
      return _finishEntry(
        fileName,
        w.id,
        w.kind,
        r.sha256,
        r.size,
        relPath: relPath,
        now: now,
        imageBytes: w.collectedImage,
      );
    } catch (e) {
      w.abort();
      rethrow;
    } finally {
      raf?.closeSync();
    }
  }

  static Map<String, String> _readManifest(Directory src) {
    final File mf = File('${src.path}/manifest.sha256');
    if (!mf.existsSync()) return <String, String>{};
    return parseManifest(mf.readAsStringSync());
  }

  /// 解析 sha256sum 清单：`<64hex>  <相对路径>`（支持 `*path` 二进制标记与 ./ 前缀）。
  static Map<String, String> parseManifest(String content) {
    final Map<String, String> map = <String, String>{};
    for (final String line in const LineSplitter().convert(content)) {
      final String t = line.trim();
      if (t.isEmpty || t.startsWith('#')) continue;
      final int sp = t.indexOf(RegExp(r'\s'));
      if (sp <= 0) continue;
      final String hash = t.substring(0, sp).trim();
      String path = t.substring(sp).trim();
      if (path.startsWith('*')) path = path.substring(1);
      if (path.startsWith('./')) path = path.substring(2);
      map[path.replaceAll('\\', '/')] = hash;
    }
    return map;
  }
}

/// 缩略图生成结果：原图宽高 + JPEG 缩略图字节（解码失败时宽高 0、jpeg null）。
/// 纯数据对象，可跨 isolate 返回。
class _ThumbnailData {
  const _ThumbnailData(this.width, this.height, this.jpeg);
  final int width;
  final int height;
  final Uint8List? jpeg;
}

/// 纯 CPU 的缩略图生成：整图解码 → 方向校正 → 等比缩到 [thumbPx] → JPEG(80)。
/// 不访问全局会话/句柄/磁盘，因此可以安全地在后台 isolate 运行。
_ThumbnailData _buildThumbnailImage(Uint8List bytes, int thumbPx) {
  img.Image? decoded;
  try {
    decoded = img.decodeImage(bytes);
  } catch (_) {
    return const _ThumbnailData(0, 0, null);
  }
  if (decoded == null) return const _ThumbnailData(0, 0, null);
  int width = 0;
  int height = 0;
  try {
    decoded = img.bakeOrientation(decoded);
    width = decoded.width;
    height = decoded.height;
    final img.Image thumb = decoded.width > thumbPx
        ? img.copyResize(
            decoded,
            width: thumbPx,
            interpolation: img.Interpolation.average,
          )
        : decoded;
    final Uint8List jpeg = Uint8List.fromList(
      img.encodeJpg(thumb, quality: 80),
    );
    return _ThumbnailData(width, height, jpeg);
  } catch (_) {
    return _ThumbnailData(width, height, null);
  }
}

class _DigestBox implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// 单对象流式写入器：分块加密写 `objects/<id>.cbox.part`（收尾后改名），
/// SHA-256 流式更新；可选累积图片字节（受解码上限保护）。
class _ObjectWriter {
  _ObjectWriter(this.service, this.fileName, {this.collectImages = true})
    : id = ImportService._newId(),
      kind = ImportService.kindOf(fileName) {
    partPath = '${service.objectsDir}/$id.cbox.part';
    _enc = service.core.streamEncryptBegin(service.handle, partPath, fileName);
    _hash = sha256.startChunkedConversion(_box);
  }

  final ImportService service;
  final String fileName;
  final bool collectImages;
  final String id;
  final EntryKind kind;
  late final String partPath;
  late final int _enc;
  final _DigestBox _box = _DigestBox();
  late final ByteConversionSink _hash;
  final List<Uint8List> _imgParts = <Uint8List>[];
  int _imgLen = 0;
  bool _imgOverflow = false;
  bool _finished = false;
  int size = 0;

  /// 图片字节（未超上限且确为图片时非空）。
  Uint8List? get collectedImage {
    if (kind != EntryKind.image || _imgOverflow || _imgLen == 0) return null;
    final Uint8List all = Uint8List(_imgLen);
    int off = 0;
    for (final Uint8List p in _imgParts) {
      all.setRange(off, off + p.length, p);
      off += p.length;
    }
    return all;
  }

  void add(Uint8List chunk) {
    if (chunk.isEmpty) return;
    service.core.streamUpdate(_enc, chunk);
    _hash.add(chunk);
    size += chunk.length;
    if (collectImages && kind == EntryKind.image && !_imgOverflow) {
      if (_imgLen + chunk.length <= service.imageDecodeMaxBytes) {
        // 持有独立副本：调用方可能复用底层读缓冲
        _imgParts.add(Uint8List.fromList(chunk));
        _imgLen += chunk.length;
      } else {
        _imgOverflow = true;
        _imgParts.clear();
        _imgLen = 0;
      }
    }
  }

  /// 收尾：写尾部清单（含 plainSha256/size）并把 .part 改名为正式对象。
  ({String sha256, int size}) finish() {
    _hash.close();
    service.core.streamFinish(_enc);
    _finished = true;
    File(partPath).renameSync('${service.objectsDir}/$id.cbox');
    return (sha256: _box.value.toString(), size: size);
  }

  /// 中止：释放流并删除导入产物（半成品/正式对象）。
  void abort() {
    if (!_finished) service.core.streamClose(_enc);
    final File part = File(partPath);
    if (part.existsSync()) part.deleteSync();
    final File done = File('${service.objectsDir}/$id.cbox');
    if (done.existsSync()) done.deleteSync();
  }
}
