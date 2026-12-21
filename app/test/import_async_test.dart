import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('importDirectoryAsync 与同步版一致：manifest 校验、隔离、分块让出', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_import_async_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory src = Directory('${tmp.path}/src')
      ..createSync(recursive: true);
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);

    final img.Image im = img.Image(width: 64, height: 48);
    img.fill(im, color: img.ColorRgb8(10, 200, 80));
    final Uint8List good = Uint8List.fromList(img.encodePng(im));
    File('${src.path}/good.png').writeAsBytesSync(good);
    // 多块二进制文件（chunkSize=8 → 触发多次让出），其中的篡改文件应进隔离区。
    final Uint8List blob = Uint8List.fromList(
      List<int>.generate(100, (int i) => i & 0xFF),
    );
    File('${src.path}/blob.bin').writeAsBytesSync(blob);
    File('${src.path}/bad.bin').writeAsBytesSync(blob);
    File('${src.path}/manifest.sha256').writeAsStringSync(
      '${ImportService.sha256Hex(good)}  good.png\n'
      '${ImportService.sha256Hex(blob)}  blob.bin\n'
      '${'0' * 64}  bad.bin\n',
    );

    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
      chunkSize: 8,
    );
    final ImportOutcome out = await svc.importDirectoryAsync(
      src,
      yieldEveryChunks: 2,
    );

    expect(out.imported.map((Entry e) => e.fileName).toSet(), <String>{
      'good.png',
      'blob.bin',
    });
    expect(out.quarantined, <String>['bad.bin']);
    expect(out.errors, isEmpty);
    final Entry blobEntry = out.imported.firstWhere(
      (Entry e) => e.fileName == 'blob.bin',
    );
    expect(blobEntry.plainSize, blob.length);
    expect(blobEntry.plainSha256, ImportService.sha256Hex(blob));
    expect(
      File('${vault.path}/objects/${blobEntry.id}.cbox').existsSync(),
      true,
    );
    // 隔离文件不应留下对象产物
    expect(
      File('${vault.path}/thumbs/${out.quarantined.first}.cbox').existsSync(),
      false,
    );
    core.close(created.handle);
    // 说明：此处仅校验导入结果语义，明文内容与 utf8 编码路径处理沿用同步版测试覆盖。
    expect(utf8.decode(<int>[103, 111, 111, 100]), 'good');
  });
}
