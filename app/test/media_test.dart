import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/media_actions.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _png(int r, int g, int b, {int w = 40, int h = 40}) {
  final img.Image im = img.Image(width: w, height: h);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      im.setPixelRgb(x, y, (r + x) % 256, (g + y) % 256, b);
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

Entry _e(
  String id, {
  String sha = '',
  String? phash,
  int size = 10,
  String name = 'a.png',
}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  plainSize: size,
  plainSha256: sha,
  takenAt: 0,
  importedAt: 0,
  objSalt: '',
  phash: phash,
);

void main() {
  test('phash: identical same, different differs, hamming distance', () {
    final Uint8List a = _png(10, 100, 200);
    final Uint8List b = _png(200, 20, 30);
    final String? ha = computePhash(a);
    final String? hb = computePhash(b);
    expect(ha, isNotNull);
    expect(ha!.length, 16);
    expect(computePhash(a), ha);
    expect(hb, isNot(ha));
    expect(hammingDistanceHex(ha, ha), 0);
    expect(hammingDistanceHex('ff00', 'f000'), 4);
    expect(hammingDistanceHex('ff', 'fff'), 999);
    expect(computePhash(null), isNull);
  });

  test('exact duplicate grouping', () {
    final List<Entry> list = <Entry>[
      _e('ent-1', sha: 'aa'),
      _e('ent-2', sha: 'bb'),
      _e('ent-3', sha: 'aa'),
      _e('ent-4', sha: 'cc'),
      _e('ent-5', sha: 'bb'),
      _e('ent-6', sha: 'bb'),
    ];
    final List<List<Entry>> g = groupExactDuplicates(list);
    expect(g.length, 2);
    expect(g.map((x) => x.length).toList()..sort(), <int>[2, 3]);
    expect(
      g
          .expand((x) => x)
          .every((e) => e.plainSha256 == 'aa' || e.plainSha256 == 'bb'),
      true,
    );
  });

  test('similar grouping with unique group identities and threshold', () {
    final Uint8List a = _png(10, 100, 200);
    final String ha = computePhash(a)!;
    final List<Entry> list = <Entry>[
      _e('ent-1', sha: '1', phash: ha),
      _e('ent-2', sha: '2', phash: ha), // same phash
      _e('ent-3', sha: '3', phash: '0' * 16), // far away
      _e('ent-4', sha: '4', phash: ha),
      _e('ent-5', sha: '5', phash: null), // skipped
    ];
    final List<List<Entry>> g = groupSimilarImages(list, maxDistance: 10);
    expect(g.length, 1);
    expect(g.single.map((e) => e.id).toList(), <String>[
      'ent-1',
      'ent-2',
      'ent-4',
    ]);
  });

  test('previewText validates utf8 and size', () {
    expect(
      previewText(Uint8List.fromList(utf8.encode('hello 世界'))),
      'hello 世界',
    );
    expect(previewText(Uint8List.fromList(<int>[0xff, 0xfe, 0xfd])), isNull);
    expect(previewText(Uint8List.fromList(<int>[65, 0, 66])), isNull);
    expect(
      previewText(Uint8List.fromList(List<int>.filled(20, 65)), maxBytes: 10),
      isNull,
    );
  });

  test(
    'writeExport strips EXIF by re-encoding images and dedupes names',
    () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'cbx_export_test',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final Uint8List png = _png(5, 50, 90);
      final Entry e = _e('ent-1', name: 'photo.png');
      final String p1 = writeExport(
        entry: e,
        bytes: png,
        stripExif: true,
        dir: dir,
      );
      expect(p1.endsWith('photo.jpg'), true);
      final Uint8List out = File(p1).readAsBytesSync();
      expect(out[0], 0xFF);
      expect(out[1], 0xD8); // JPEG
      expect(img.decodeImage(out), isNotNull);
      final String p2 = writeExport(
        entry: e,
        bytes: png,
        stripExif: true,
        dir: dir,
      );
      expect(p2.endsWith('photo (1).jpg'), true);
      // 非图片不重编码
      final Entry f = Entry(
        id: 'ent-2',
        kind: EntryKind.file,
        fileName: 'a.txt',
        plainSize: 3,
        plainSha256: 'x',
        takenAt: 0,
        importedAt: 0,
        objSalt: '',
      );
      final String p3 = writeExport(
        entry: f,
        bytes: Uint8List.fromList(<int>[1, 2, 3]),
        stripExif: true,
        dir: dir,
      );
      expect(File(p3).readAsBytesSync(), <int>[1, 2, 3]);
    },
  );

  test('loopback proxy serves full and ranged decrypted video bytes over 127.0.0.1', () async {
    final Directory tmp = Directory.systemTemp.createTempSync('cbx_lo_test');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final Uint8List plain = Uint8List.fromList(
      List<int>.generate(1_500_000, (i) => (i * 7) % 251),
    );
    final Uint8List cipher = core.encryptBytes(created.handle, 'v.mp4', plain);
    final File obj = File('${tmp.path}/obj.cbox')..writeAsBytesSync(cipher);
    final ({int port, String token}) lb = core.loopbackStart(
      created.handle,
      obj.path,
      mime: 'video/mp4',
    );
    expect(lb.port, greaterThan(0));
    expect(lb.token.length, 32);

    final HttpClient client = HttpClient();
    final HttpClientRequest req = await client.getUrl(
      Uri.parse('http://127.0.0.1:${lb.port}/${lb.token}'),
    );
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=500000-500999');
    final HttpClientResponse resp = await req.close();
    expect(resp.statusCode, 206);
    expect(resp.headers.contentType?.mimeType, 'video/mp4');
    expect(resp.headers.value('content-range'), 'bytes 500000-500999/1500000');
    final List<int> got = <int>[];
    await for (final List<int> c in resp) {
      got.addAll(c);
    }
    expect(got, plain.sublist(500000, 501000));

    final HttpClientResponse full = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:${lb.port}/${lb.token}'),
    )).close();
    final List<int> all = <int>[];
    await for (final List<int> c in full) {
      all.addAll(c);
    }
    expect(full.statusCode, 200);
    expect(all.length, plain.length);
    expect(all[123456], plain[123456]);

    // 错误 token 403
    final HttpClientResponse bad = await (await client.getUrl(
      Uri.parse('http://127.0.0.1:${lb.port}/deadbeef'),
    )).close();
    expect(bad.statusCode, 403);
    await bad.drain<void>();

    core.loopbackStop(lb.port);
    client.close(force: true);
    core.close(created.handle);
  });
}
