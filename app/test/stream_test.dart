import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/media_actions.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/saf_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

/// 模拟 SAF 流式读取：单次最多返回 [maxChunk] 字节（短读压测分块边界）。
class _FakeChunkSource implements ChunkSource {
  _FakeChunkSource(this.files, {this.maxChunk = 997});
  final Map<String, Uint8List> files;
  final int maxChunk;
  final Map<int, (String, int)> _pos = <int, (String, int)>{};
  final List<String> opened = <String>[];
  final List<String> closed = <String>[];
  int _next = 1;

  @override
  Future<int> open(String uri) async {
    opened.add(uri);
    final int h = _next++;
    _pos[h] = (uri, 0);
    return h;
  }

  @override
  Future<Uint8List> read(int handle, int maxBytes) async {
    final (String uri, int off) = _pos[handle]!;
    final Uint8List data = files[uri]!;
    if (off >= data.length) return Uint8List(0);
    final int n = math.min(math.min(maxBytes, maxChunk), data.length - off);
    _pos[handle] = (uri, off + n);
    return Uint8List.sublistView(data, off, off + n);
  }

  @override
  Future<void> close(int handle) async {
    final (String uri, _) = _pos.remove(handle)!;
    closed.add(uri);
  }
}

Uint8List _pattern(int len, int seed) =>
    Uint8List.fromList(List<int>.generate(len, (i) => (i * 7 + seed) % 251));

Uint8List _png(int w, int h, int r, int g, int b) {
  final img.Image im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(im));
}

Entry _entry(String id, EntryKind kind, String name, int size, String sha) =>
    Entry(
      id: id,
      kind: kind,
      fileName: name,
      plainSize: size,
      plainSha256: sha,
      takenAt: 0,
      importedAt: 0,
      objSalt: '',
    );

void main() {
  test('cbx 流式 FFI：加密/解密往返 + 跨段分块边界 + 错误码', () {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_ffi_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    // 2.1 MiB：跨 1 MiB 默认段边界
    final Uint8List plain = _pattern(2_200_000, 3);
    final String path = '${tmp.path}/obj.cbox';

    final int enc = core.streamEncryptBegin(
      created.handle,
      path,
      'big.bin',
      mime: 'video/mp4',
    );
    // 乱序分块推入：1 / 4095 / 1MiB-1 / 100003 / 其余
    int off = 0;
    for (final int n in <int>[1, 4095, 1024 * 1024 - 1, 100003, plain.length]) {
      if (off >= plain.length) break;
      final int end = math.min(off + n, plain.length);
      core.streamUpdate(enc, Uint8List.sublistView(plain, off, end));
      off = end;
    }
    core.streamFinish(enc);
    // finish 后句柄失效
    expect(
      () => core.streamUpdate(enc, Uint8List(1)),
      throwsA(isA<CbxException>()),
    );
    expect(File(path).readAsBytesSync().sublist(0, 4), <int>[
      0x43,
      0x42,
      0x4f,
      0x58,
    ]); // CBOX

    // 流式解密：小缓冲拉取 + 与整块 API 互操作校验
    final dec = core.streamDecryptBegin(created.handle, path);
    expect(dec.size, plain.length);
    final BytesBuilder got = BytesBuilder();
    int readLen = 0;
    while (true) {
      final int n = (readLen++ % 3 == 0) ? 7777 : 65536;
      final Uint8List c = core.streamDecryptRead(dec.stream, n);
      if (c.isEmpty) break;
      got.add(c);
    }
    expect(got.toBytes(), plain);
    core.streamClose(dec.stream);
    core.streamClose(dec.stream); // 幂等
    expect(
      core.decryptBytes(created.handle, File(path).readAsBytesSync()),
      plain,
    ); // 整块解密等价

    // 中途放弃：streamClose 删除半成品
    final String part = '${tmp.path}/part.cbox';
    final int enc2 = core.streamEncryptBegin(created.handle, part, 'x.bin');
    core.streamUpdate(enc2, _pattern(1000, 9));
    core.streamClose(enc2);
    expect(File(part).existsSync(), false);
    // 无效句柄 -> 13
    try {
      core.streamDecryptRead(999999, 16);
      fail('应当抛出');
    } on CbxException catch (e) {
      expect(e.code, 13);
    }
    core.close(created.handle);
  });

  test('导入流式管线：分块加密入库 + SHA 一致 + 跨段往返', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_imp_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
    );

    final Uint8List plain = _pattern(2_100_000, 11);
    Stream<Uint8List> chunks() async* {
      int off = 0;
      for (final int n in <int>[1, 4095, 1024 * 1024, 100003, plain.length]) {
        if (off >= plain.length) break;
        final int end = math.min(off + n, plain.length);
        yield Uint8List.sublistView(plain, off, end);
        off = end;
      }
    }

    final Entry e = await svc.importStreamed(
      'movie.mp4',
      chunks(),
      relPath: 'a/movie.mp4',
    );
    expect(e.kind, EntryKind.video);
    expect(e.plainSize, plain.length);
    expect(e.plainSha256, ImportService.sha256Hex(plain));
    expect(e.relPath, 'a/movie.mp4');
    expect(e.thumbRef, isNull); // 非图片无缩略图
    expect(svc.readObject(e), plain); // 解密往返
    // 密文不含明文特征，且无 .part 残留
    final Uint8List cipher = File('${vault.path}/objects/${e.id}.cbox')
        .readAsBytesSync();
    expect(cipher.sublist(0, 4), <int>[0x43, 0x42, 0x4f, 0x58]);
    expect(
      Directory('${vault.path}/objects')
          .listSync()
          .where((f) => f.path.endsWith('.part')),
      isEmpty,
    );
    core.close(created.handle);
  });

  test('SAF 流式导入：manifest 校验/隔离回归 + 进度回调（含隔离分支）', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_saf_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
    );

    final Uint8List good = _png(24, 12, 10, 20, 30);
    final Uint8List bad = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
    final Uint8List stray = _pattern(500, 7);
    final _FakeChunkSource fake = _FakeChunkSource(<String, Uint8List>{
      'content://tree/manifest': Uint8List.fromList(
        '${ImportService.sha256Hex(good)}  ok/a.png\n${'0' * 64}  bad.png\n'
            .codeUnits,
      ),
      'content://tree/a': good,
      'content://tree/b': bad,
      'content://tree/s': stray,
    }, maxChunk: 33); // 33 字节短读：压测分块边界
    final List<SafEntry> entries = <SafEntry>[
      SafEntry(
        path: 'manifest.sha256',
        uri: 'content://tree/manifest',
        size: 100,
      ),
      SafEntry(path: 'ok/a.png', uri: 'content://tree/a', size: good.length),
      SafEntry(path: 'bad.png', uri: 'content://tree/b', size: bad.length),
      SafEntry(path: 'stray.bin', uri: 'content://tree/s', size: stray.length),
    ];
    final List<int> progress = <int>[];
    final ImportOutcome out = await importSafTree(
      service: svc,
      entries: entries,
      readFile: (String uri) async => fake.files[uri]!,
      chunks: fake,
      onProgress: (int done, int total) => progress.add(done),
    );
    // 隔离逻辑回归：哈希不符 + 清单未收录（未读取即隔离）
    expect(out.imported.length, 1);
    expect(out.quarantined, <String>['bad.png', 'stray.bin']);
    expect(progress, <int>[1, 2, 3]); // 含隔离分支上报
    expect(fake.opened.contains('content://tree/s'), false); // 未收录文件不读取
    expect(fake.closed, <String>[
      'content://tree/a',
      'content://tree/b',
    ]); // 句柄不泄漏
    // 入库结果：图片缩略图 + 明文往返 + 隔离文件产物已清理
    final Entry e = out.imported.single;
    expect(e.fileName, 'a.png');
    expect(e.width, 24);
    expect(e.height, 12);
    expect(e.thumbRef, isNotNull);
    expect(img.decodeImage(svc.readThumb(e)!), isNotNull);
    expect(svc.readObject(e), good);
    final List<String> objs = Directory('${vault.path}/objects')
        .listSync()
        .map((f) => f.path.split(Platform.pathSeparator).last)
        .toList();
    expect(objs.length, 1);
    expect(objs.single, '${e.id}.cbox');
    core.close(created.handle);
  });

  test('importDirectory 流式：manifest 隔离回归 + 产物清理', () {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_dir_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory src = Directory('${tmp.path}/src')
      ..createSync(recursive: true);
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);
    final Uint8List a = _pattern(300_000, 1);
    File('${src.path}/a.bin').writeAsBytesSync(a);
    File('${src.path}/b.bin').writeAsBytesSync(_pattern(100, 2));
    File('${src.path}/c.bin').writeAsBytesSync(_pattern(100, 3));
    File('${src.path}/manifest.sha256').writeAsStringSync(
      '${ImportService.sha256Hex(a)}  a.bin\n${'0' * 64}  b.bin\n',
    );

    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
    );
    final ImportOutcome out = svc.importDirectory(src);
    expect(out.imported.length, 1);
    expect(out.quarantined.toSet(), <String>{'b.bin', 'c.bin'}); // 顺序不敏感
    expect(svc.readObject(out.imported.single), a);
    // 隔离文件（含清单未收录）的导入产物已清理
    final List<FileSystemEntity> objs = Directory('${vault.path}/objects')
        .listSync();
    expect(objs.length, 1);
    core.close(created.handle);
  });

  test('writeExportStreamed：大文件流式导出 + 同名去重 + 篡改失败清理', () {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_exp_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory outDir = Directory('${tmp.path}/exports')
      ..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final Uint8List plain = _pattern(3_000_000, 5);
    final String cbox = '${tmp.path}/big.cbox';
    File(cbox)
        .writeAsBytesSync(core.encryptBytes(created.handle, 'big.bin', plain));
    final Entry e = _entry(
      'ent-1',
      EntryKind.file,
      'big.bin',
      plain.length,
      ImportService.sha256Hex(plain),
    );

    final String p1 = writeExportStreamed(
      entry: e,
      core: core,
      handle: created.handle,
      cboxPath: cbox,
      stripExif: true,
      dir: outDir,
    );
    expect(p1.endsWith('big.bin'), true);
    expect(File(p1).readAsBytesSync(), plain);
    final String p2 = writeExportStreamed(
      entry: e,
      core: core,
      handle: created.handle,
      cboxPath: cbox,
      stripExif: true,
      dir: outDir,
    );
    expect(p2.endsWith('big (1).bin'), true);

    // 密文篡改：导出失败并清理半成品
    final Uint8List tampered = File(cbox).readAsBytesSync();
    tampered[112] ^= 0x80;
    final String badPath = '${tmp.path}/bad.cbox';
    File(badPath).writeAsBytesSync(tampered);
    expect(
      () => writeExportStreamed(
        entry: e,
        core: core,
        handle: created.handle,
        cboxPath: badPath,
        stripExif: true,
        dir: outDir,
      ),
      throwsA(isA<CbxException>()),
    );
    expect(File('${outDir.path}/big (2).bin').existsSync(), false); // 无残留
    core.close(created.handle);
  });

  test('writeExportStreamed：小图剥离 EXIF 走内存重编码（语义不变）', () {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_stream_expimg_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory outDir = Directory('${tmp.path}/exports')
      ..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final Uint8List png = _png(40, 30, 5, 50, 90);
    final String cbox = '${tmp.path}/img.cbox';
    File(cbox)
        .writeAsBytesSync(core.encryptBytes(created.handle, 'photo.png', png));
    final Entry e = _entry(
      'ent-2',
      EntryKind.image,
      'photo.png',
      png.length,
      ImportService.sha256Hex(png),
    );

    final String p = writeExportStreamed(
      entry: e,
      core: core,
      handle: created.handle,
      cboxPath: cbox,
      stripExif: true,
      dir: outDir,
    );
    expect(p.endsWith('photo.jpg'), true); // 重编码为 JPEG（与 writeExport 一致）
    final Uint8List out = File(p).readAsBytesSync();
    expect(out[0], 0xFF);
    expect(out[1], 0xD8);
    expect(img.decodeImage(out), isNotNull);
    core.close(created.handle);
  });
}
