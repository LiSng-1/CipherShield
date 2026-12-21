import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/saf_import.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('models roundtrip', () {
    final Entry e = Entry(
      id: 'ent-1',
      kind: EntryKind.image,
      fileName: 'a.png',
      plainSize: 10,
      plainSha256: 'aa',
      takenAt: 1,
      importedAt: 2,
      favorite: true,
      inbox: true,
      albumIds: <String>['alb-1'],
      objSalt: '',
      width: 64,
      height: 48,
      thumbRef: 'ent-1',
    );
    final VaultIndex idx = VaultIndex(
      entries: <Entry>[e],
      albums: <Album>[Album(id: 'alb-1', name: '旅行')],
    );
    final VaultIndex back = VaultIndex.fromJson(
      jsonDecode(jsonEncode(idx.toJson())) as Map<String, dynamic>,
    );
    expect(back.entries.single.fileName, 'a.png');
    expect(back.entries.single.favorite, true);
    expect(back.entries.single.albumIds, <String>['alb-1']);
    expect(back.albums.single.name, '旅行');
  });

  test('index encrypt/decrypt via FFI with wrong handle rejected', () {
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final Uint8List plain = Uint8List.fromList(
      utf8.encode('{"schema":1,"entries":[],"albums":[]}'),
    );
    final Uint8List enc = core.encryptIndex(created.handle, plain);
    expect(utf8.decode(enc.sublist(0, 4)), 'CBXI');
    expect(core.decryptIndex(created.handle, enc), plain);
    expect(
      () => core.decryptIndex(created.handle + 999, enc),
      throwsA(isA<CbxException>()),
    );
    core.close(created.handle);
  });

  test('import pipeline: encrypt object, thumbnail, manifest verify, quarantine', () {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_import_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory src = Directory('${tmp.path}/src')
      ..createSync(recursive: true);
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);

    // 生成两张测试 PNG（其中一张篡改 manifest 哈希）
    final img.Image im1 = img.Image(width: 100, height: 60);
    img.fill(im1, color: img.ColorRgb8(30, 120, 220));
    final Uint8List b1 = Uint8List.fromList(img.encodePng(im1));
    final img.Image im2 = img.Image(width: 40, height: 30);
    img.fill(im2, color: img.ColorRgb8(220, 60, 30));
    final Uint8List b2 = Uint8List.fromList(img.encodePng(im2));
    File('${src.path}/a.png').writeAsBytesSync(b1);
    Directory('${src.path}/sub').createSync();
    File('${src.path}/sub/b.png').writeAsBytesSync(b2);
    File('${src.path}/note.txt').writeAsStringSync('hello cipher');
    final String good = ImportService.sha256Hex(b1);
    File('${src.path}/manifest.sha256').writeAsStringSync(
      '$good  a.png\n${'0' * 64}  sub/b.png\n${ImportService.sha256Hex(Uint8List.fromList(utf8.encode('hello cipher')))}  note.txt\n',
    );

    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
    );
    final ImportOutcome out = svc.importDirectory(src);

    expect(out.imported.length, 2); // a.png + note.txt
    expect(out.quarantined, <String>['sub/b.png']);
    final Entry imgEntry = out.imported.firstWhere(
      (e) => e.kind == EntryKind.image,
    );
    expect(imgEntry.width, 100);
    expect(imgEntry.height, 60);
    expect(imgEntry.inbox, true);
    expect(imgEntry.thumbRef, isNotNull);
    expect(imgEntry.plainSha256, good);
    // 对象密文可解密回原文
    expect(svc.readObject(imgEntry), b1);
    // 缩略图为合法图片字节
    final Uint8List? thumb = svc.readThumb(imgEntry);
    expect(thumb, isNotNull);
    expect(img.decodeImage(thumb!), isNotNull);
    // 明文不以明文形式出现在对象文件中
    final Uint8List objCipher = File(
      '${vault.path}/objects/${imgEntry.id}.cbox',
    ).readAsBytesSync();
    expect(String.fromCharCodes(objCipher.sublist(0, 4)), 'CBOX');
    expect(utf8.decode(objCipher, allowMalformed: true).contains('PNG'), false);

    final Entry fileEntry = out.imported.firstWhere(
      (e) => e.kind == EntryKind.file,
    );
    expect(fileEntry.fileName, 'note.txt');
    expect(utf8.decode(svc.readObject(fileEntry)), 'hello cipher');
    core.close(created.handle);
  });

  test('kind classification and sha256', () {
    expect(ImportService.kindOf('a.JPG'), EntryKind.image);
    expect(ImportService.kindOf('movie.mp4'), EntryKind.video);
    expect(ImportService.kindOf('doc.pdf'), EntryKind.file);
    expect(
      ImportService.sha256Hex(Uint8List.fromList(<int>[])),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
  });

  test('SAF tree import: manifest verify + quarantine + progress', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('cbx_saf_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);
    final img.Image im = img.Image(width: 20, height: 10);
    img.fill(im, color: img.ColorRgb8(1, 2, 3));
    final Uint8List good = Uint8List.fromList(img.encodePng(im));
    final Uint8List bad = Uint8List.fromList(<int>[1, 2, 3, 4]);
    final String goodHash = ImportService.sha256Hex(good);
    final Map<String, Uint8List> files = <String, Uint8List>{
      'content://tree/manifest': Uint8List.fromList(
        utf8.encode('$goodHash  ok/a\n${'0' * 64}  bad.png\n'),
      ),
      'content://tree/a': good,
      'content://tree/b': bad,
    };
    final List<SafEntry> entries = <SafEntry>[
      SafEntry(
        path: 'manifest.sha256',
        uri: 'content://tree/manifest',
        size: 100,
      ),
      SafEntry(path: 'ok/a', uri: 'content://tree/a', size: good.length),
      SafEntry(path: 'bad.png', uri: 'content://tree/b', size: bad.length),
    ];
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
    );
    int lastDone = 0;
    final ImportOutcome out = await importSafTree(
      service: svc,
      entries: entries,
      readFile: (uri) async => files[uri]!,
      onProgress: (done, total) => lastDone = done,
    );
    expect(out.imported.length, 1);
    expect(out.quarantined, <String>['bad.png']);
    expect(out.imported.single.relPath, 'ok/a');
    expect(lastDone, 2);
    core.close(created.handle);
  });
}
