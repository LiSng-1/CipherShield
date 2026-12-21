import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/export_service.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _MemorySink implements ExportSink {
  final BytesBuilder _builder = BytesBuilder(copy: false);
  final List<int> writeSizes = <int>[];
  bool closed = false;
  bool aborted = false;

  Uint8List get bytes => _builder.toBytes();

  @override
  Future<void> write(Uint8List chunk) async {
    writeSizes.add(chunk.length);
    _builder.add(Uint8List.fromList(chunk));
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
    closed = false;
    _builder.clear();
  }
}

class _FailingSink extends _MemorySink {
  int _writes = 0;

  @override
  Future<void> write(Uint8List chunk) async {
    _writes++;
    if (_writes >= 2) throw StateError('target write failed');
    await super.write(chunk);
  }
}

class _AuditRecord {
  _AuditRecord(this.type, this.detail);
  final String type;
  final String detail;
}

Entry _entry(String name, EntryKind kind, int size, Uint8List bytes) => Entry(
  id: 'ent-export',
  kind: kind,
  fileName: name,
  plainSize: size,
  plainSha256: ImportService.sha256Hex(bytes),
  takenAt: 0,
  importedAt: 0,
  objSalt: '',
);

void main() {
  late Directory tmp;
  late CbxCore core;
  late int handle;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cbx_export_service_test');
    core = CbxCore.instance();
    handle = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1).handle;
  });

  tearDown(() {
    core.close(handle);
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  String writeObj(String name, Uint8List plain) {
    final String path = '${tmp.path}/$name.cbox';
    File(path).writeAsBytesSync(core.encryptBytes(handle, name, plain));
    return path;
  }

  test('exportEntry 流式导出文件：逐块写出、进度递增、最终字节一致', () async {
    final Uint8List plain = Uint8List.fromList(
      List<int>.generate(300000, (int i) => (i * 7) & 0xFF),
    );
    final String cbox = writeObj('blob.bin', plain);
    final Entry e = _entry('blob.bin', EntryKind.file, plain.length, plain);
    final _MemorySink sink = _MemorySink();
    final List<ExportProgress> progress = <ExportProgress>[];
    final ExportOutcome out = await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: sink,
      stripExif: true,
      chunkSize: 64 * 1024,
      onProgress: progress.add,
    );
    expect(sink.closed, isTrue);
    expect(sink.aborted, isFalse);
    expect(sink.bytes, plain);
    expect(out.bytesWritten, plain.length);
    expect(out.exifStripped, isFalse);
    expect(sink.writeSizes.length, greaterThan(1));
    expect(progress.last.writtenBytes, plain.length);
    expect(progress.last.fraction, closeTo(1.0, 0.0001));
  });

  test('写入目标失败：关闭流并 abort 清理半成品', () async {
    final Uint8List plain = Uint8List(300000);
    final String cbox = writeObj('big.bin', plain);
    final Entry e = _entry('big.bin', EntryKind.file, plain.length, plain);
    final _FailingSink sink = _FailingSink();
    await expectLater(
      exportEntry(
        entry: e,
        core: core,
        handle: handle,
        cboxPath: cbox,
        sink: sink,
        stripExif: false,
        chunkSize: 64 * 1024,
      ),
      throwsA(isA<StateError>()),
    );
    expect(sink.aborted, isTrue);
    expect(sink.closed, isFalse);
  });

  test('密文篡改：流式解密失败并 abort 目标', () async {
    final Uint8List plain = Uint8List.fromList(List<int>.filled(1000, 7));
    final String cbox = writeObj('bad.bin', plain);
    final Uint8List raw = File(cbox).readAsBytesSync();
    raw[raw.length ~/ 2] ^= 0x40;
    File(cbox).writeAsBytesSync(raw);
    final Entry e = _entry('bad.bin', EntryKind.file, plain.length, plain);
    final _MemorySink sink = _MemorySink();
    await expectLater(
      exportEntry(
        entry: e,
        core: core,
        handle: handle,
        cboxPath: cbox,
        sink: sink,
        stripExif: false,
      ),
      throwsA(isA<CbxException>()),
    );
    expect(sink.aborted, isTrue);
  });

  test('JPEG：导出文件名改 .jpg、重编码摆正方向并剥离 EXIF 标记', () async {
    final img.Image im = img.Image(width: 48, height: 32);
    img.fill(im, color: img.ColorRgb8(20, 130, 220));
    final Uint8List jpeg = Uint8List.fromList(img.encodeJpg(im, quality: 90));
    // 在 SOI 后插入一个 APP1 EXIF 段（含可识别的 "Exif\0\0" 与伪 GPS 文本）。
    final List<int> payload = <int>[
      0x45,
      0x78,
      0x69,
      0x66,
      0,
      0,
      ...'GPS-SECRET'.codeUnits,
    ];
    final BytesBuilder withExifBuilder = BytesBuilder();
    withExifBuilder.add(<int>[0xFF, 0xD8, 0xFF, 0xE1]);
    withExifBuilder.add(<int>[
      (payload.length + 2) >> 8,
      (payload.length + 2) & 0xFF,
    ]);
    withExifBuilder.add(payload);
    withExifBuilder.add(jpeg.sublist(2));
    final Uint8List withExif = withExifBuilder.toBytes();

    final String cbox = writeObj('photo.png', withExif);
    final Entry e = _entry(
      'photo.png',
      EntryKind.image,
      withExif.length,
      withExif,
    );
    // 只有 JPEG 扩展名才走 EXIF 重编码；模拟真实场景为 .jpg 文件。
    e.fileName = 'photo.jpg';
    expect(exportFileNameFor(e, stripExif: true), 'photo.jpg');
    expect(exportMimeFor('photo.jpg'), 'image/jpeg');
    final _MemorySink sink = _MemorySink();
    final ExportOutcome out = await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: sink,
      stripExif: true,
    );
    expect(out.exifStripped, isTrue);
    expect(out.bytesWritten, sink.bytes.length);
    expect(sink.closed, isTrue);
    expect(img.decodeJpg(sink.bytes), isNotNull);
    expect(String.fromCharCodes(sink.bytes).contains('GPS-SECRET'), isFalse);
    expect(String.fromCharCodes(sink.bytes).contains('Exif'), isFalse);
  });

  test('JPEG 开启剥离但超过解码上限：拒绝导出并 abort，不静默泄露 EXIF', () async {
    final img.Image im = img.Image(width: 10, height: 10);
    final Uint8List jpeg = Uint8List.fromList(img.encodeJpg(im));
    final String cbox = writeObj('big.jpg', jpeg);
    final Entry e = _entry('big.jpg', EntryKind.image, jpeg.length, jpeg);
    final _MemorySink sink = _MemorySink();
    await expectLater(
      exportEntry(
        entry: e,
        core: core,
        handle: handle,
        cboxPath: cbox,
        sink: sink,
        stripExif: true,
        imageDecodeMaxBytes: 10,
      ),
      throwsA(isA<ExportException>()),
    );
    expect(sink.aborted, isTrue);
  });

  test('PNG 等其他图片：原格式原样流式导出，不强制转 JPEG，并给出提示', () async {
    final img.Image im = img.Image(width: 16, height: 12);
    img.fill(im, color: img.ColorRgb8(1, 2, 3));
    final Uint8List png = Uint8List.fromList(img.encodePng(im));
    final String cbox = writeObj('anim.png', png);
    final Entry e = _entry('anim.png', EntryKind.image, png.length, png);
    expect(exportFileNameFor(e, stripExif: true), 'anim.png');
    final _MemorySink sink = _MemorySink();
    final ExportOutcome out = await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: sink,
      stripExif: true,
    );
    expect(sink.bytes, png);
    expect(out.exifStripped, isFalse);
    expect(out.warning, isNotNull);
  });

  test('sanitizeExportFileName 清理路径分隔符与控制字符', () {
    expect(sanitizeExportFileName('a/b\\c:d?.txt'), 'a_b_c_d_.txt');
    expect(
      sanitizeExportFileName('  ..  ').startsWith('ciphershield_export_'),
      isTrue,
    );
  });

  test('op_export_plain 日志不含文件名/路径，只含 id、字节数与 EXIF 标记', () async {
    const String secretName = '私密合同-客户名单-张伟-20260701.bin';
    final Uint8List plain = Uint8List.fromList(List<int>.filled(4096, 3));
    final String cbox = writeObj('audit.bin', plain);
    final Entry e = _entry(secretName, EntryKind.file, plain.length, plain);
    final List<_AuditRecord> logs = <_AuditRecord>[];
    Future<void> capture(String type, {String detail = ''}) async {
      logs.add(_AuditRecord(type, detail));
    }

    await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: _MemorySink(),
      stripExif: true,
      auditLog: capture,
    );

    expect(logs.length, 1);
    final _AuditRecord rec = logs.single;
    expect(rec.type, 'op_export_plain');
    expect(
      rec.detail,
      exportAuditDetail(
        entryId: e.id,
        bytesWritten: plain.length,
        exifStripped: false,
      ),
    );
    expect(rec.detail, contains('id=${e.id}'));
    expect(rec.detail, contains('bytes=${plain.length}'));
    expect(rec.detail, contains('exif_stripped=false'));
    // 未加密的 incidents.jsonl 不得出现任何用户内容（文件名片段、路径）。
    for (final String forbidden in <String>[
      secretName,
      '私密',
      '合同',
      '客户名单',
      '张伟',
      '20260701',
      '.bin',
      tmp.path,
    ]) {
      expect(
        rec.detail.contains(forbidden),
        isFalse,
        reason: 'detail 泄露了敏感内容 "$forbidden"：${rec.detail}',
      );
    }
    expect(rec.detail.contains('/'), isFalse);
    expect(rec.detail.contains('\\'), isFalse);
  });

  test('JPEG 剥离 EXIF 的日志只记录 id/字节数/exif_stripped=true，不含文件名', () async {
    final img.Image im = img.Image(width: 8, height: 8);
    final Uint8List jpeg = Uint8List.fromList(img.encodeJpg(im, quality: 85));
    const String secretName = '家庭旅行-张伟的秘密照片-20260701.jpg';
    final String cbox = writeObj('audit_photo.jpg', jpeg);
    final Entry e = _entry(secretName, EntryKind.image, jpeg.length, jpeg);
    final List<_AuditRecord> logs = <_AuditRecord>[];
    Future<void> capture(String type, {String detail = ''}) async {
      logs.add(_AuditRecord(type, detail));
    }

    final ExportOutcome out = await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: _MemorySink(),
      stripExif: true,
      auditLog: capture,
    );
    expect(out.exifStripped, isTrue);
    expect(logs.length, 1);
    final _AuditRecord rec = logs.single;
    expect(rec.type, 'op_export_plain');
    expect(
      rec.detail,
      exportAuditDetail(
        entryId: e.id,
        bytesWritten: out.bytesWritten,
        exifStripped: true,
      ),
    );
    expect(rec.detail, contains('exif_stripped=true'));
    for (final String forbidden in <String>[
      secretName,
      '家庭旅行',
      '张伟',
      '秘密照片',
      '20260701',
      '.jpg',
      tmp.path,
    ]) {
      expect(
        rec.detail.contains(forbidden),
        isFalse,
        reason: 'detail 泄露了敏感内容 "$forbidden"：${rec.detail}',
      );
    }
  });

  test('非 JPEG 回退导出的日志带固定 warning 码且不含文件名', () async {
    final img.Image im = img.Image(width: 6, height: 6);
    final Uint8List png = Uint8List.fromList(img.encodePng(im));
    const String secretName = '身份证扫描件-张伟.png';
    final String cbox = writeObj('audit_png.png', png);
    final Entry e = _entry(secretName, EntryKind.image, png.length, png);
    final List<_AuditRecord> logs = <_AuditRecord>[];
    Future<void> capture(String type, {String detail = ''}) async {
      logs.add(_AuditRecord(type, detail));
    }

    final ExportOutcome out = await exportEntry(
      entry: e,
      core: core,
      handle: handle,
      cboxPath: cbox,
      sink: _MemorySink(),
      stripExif: true,
      auditLog: capture,
    );
    expect(out.warning, isNotNull);
    final _AuditRecord rec = logs.single;
    expect(
      rec.detail,
      exportAuditDetail(
        entryId: e.id,
        bytesWritten: png.length,
        exifStripped: false,
        formatWarning: true,
      ),
    );
    expect(rec.detail, contains('exif_stripped=false'));
    expect(rec.detail, contains('warning=exif_unsupported'));
    expect(rec.detail.contains('身份证'), isFalse);
    expect(rec.detail.contains('张伟'), isFalse);
    expect(rec.detail.contains('.png'), isFalse);
    expect(rec.detail.contains(tmp.path), isFalse);
  });
}
