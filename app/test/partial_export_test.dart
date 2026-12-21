import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/backup_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/partial_export.dart';
import 'package:flutter_test/flutter_test.dart';

String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

Entry _entry({
  required String id,
  required String fileName,
  required Uint8List payload,
  List<String> albumIds = const <String>[],
  String? thumbRef,
}) => Entry(
  id: id,
  kind: EntryKind.file,
  fileName: fileName,
  plainSize: payload.length,
  plainSha256: _sha256Hex(payload),
  takenAt: 1700000000000,
  importedAt: 1700000000000,
  albumIds: albumIds,
  objSalt: '',
  thumbRef: thumbRef,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('buildPartialIndex（过滤索引纯函数）', () {
    test('只保留选中条目；相簿按选中集过滤、coverId 越界置空；thumbRef 清空', () {
      final Entry a = _entry(
        id: 'a',
        fileName: 'a.txt',
        payload: Uint8List.fromList(<int>[1]),
        albumIds: <String>['al1'],
      );
      final List<Album> albums = <Album>[
        Album(id: 'al1', name: '相簿一', coverId: 'a'),
        Album(id: 'al2', name: '相簿二', coverId: 'b'),
        Album(id: 'al3', name: '空相簿', coverId: 'b'),
      ];
      final VaultIndex idx = buildPartialIndex(
        selected: <Entry>[a],
        albums: albums,
      );
      expect(idx.entries.map((Entry e) => e.id), <String>['a']);
      // al2/al3 不含选中条目，整簿剔除；al1 保留且 coverId='a' 仍有效。
      expect(idx.albums.map((Album x) => x.id), <String>['al1']);
      expect(idx.albums.first.coverId, 'a');
    });

    test('coverId 不在选中集时置空；thumbRef 不进部分索引', () {
      final Entry a = _entry(
        id: 'a',
        fileName: 'a.txt',
        payload: Uint8List.fromList(<int>[1]),
        albumIds: <String>['al1'],
        thumbRef: 'a',
      );
      final VaultIndex idx = buildPartialIndex(
        selected: <Entry>[a],
        albums: <Album>[Album(id: 'al1', name: 'x', coverId: 'b')],
      );
      expect(idx.albums.single.coverId, isNull);
      expect(idx.entries.single.thumbRef, isNull);
    });
  });

  group('exportPartialEncrypted（端到端：转加密导出 → 解包校验）', () {
    test('2 个条目独立密码包：内容/哈希一致、相簿过滤、错密码打不开', () async {
      final CbxCore core = CbxCore.instance();
      final Directory src = await Directory.systemTemp.createTemp('pe_src_');
      final Directory tmpOut = await Directory.systemTemp.createTemp('pe_out_');
      try {
        // 源保险箱（测试用低 KDF 参数加速）：写入两个对象明文。
        final ({String metaJson, int handle}) srcVault = core.createVault(
          'Source-Pw-12345678',
          mKib: 8192,
          t: 2,
          p: 1,
        );
        final Directory srcObjects = Directory('${src.path}/objects');
        await srcObjects.create(recursive: true);
        final Uint8List payloadA = Uint8List.fromList(
          utf8.encode('hello partial export'),
        );
        final Uint8List payloadB = Uint8List.fromList(
          List<int>.generate(300 * 1024, (int i) => i % 251),
        );
        Future<void> writeObj(String id, Uint8List data) async {
          final int s = core.streamEncryptBegin(
            srcVault.handle,
            '${srcObjects.path}/$id.cbox',
            '$id.bin',
          );
          for (int off = 0; off < data.length; off += 64 * 1024) {
            final int end = (off + 64 * 1024 < data.length)
                ? off + 64 * 1024
                : data.length;
            core.streamUpdate(s, Uint8List.sublistView(data, off, end));
          }
          core.streamFinish(s);
        }

        await writeObj('a', payloadA);
        await writeObj('b', payloadB);
        final Entry ea = _entry(
          id: 'a',
          fileName: 'a.bin',
          payload: payloadA,
          albumIds: <String>['al1'],
        );
        final Entry eb = _entry(
          id: 'b',
          fileName: 'b.bin',
          payload: payloadB,
          albumIds: <String>['al2'],
        );
        // 导出只选 a、b；相簿 al2 的 coverId 指向未选中的 'c'（不进包）。
        final File out = File('${tmpOut.path}/partial.cbbx');
        final PartialExportResult result = await exportPartialEncrypted(
          core: core,
          sourceHandle: srcVault.handle,
          vaultDir: src.path,
          selected: <Entry>[ea, eb],
          albums: <Album>[
            Album(id: 'al1', name: '相簿一', coverId: 'a'),
            Album(id: 'al2', name: '相簿二', coverId: 'c'),
          ],
          exportPassword: 'Export-Pw-12345678',
          output: out,
        );
        expect(result.fileCount, 2);
        expect(result.plainBytes, payloadA.length + payloadB.length);
        expect(out.existsSync(), isTrue);

        // 解包到独立目录（与密盾解密工具同格式）。
        final Directory restored = Directory('${tmpOut.path}/restored');
        await restored.create(recursive: true);
        await BackupService().restoreBackup(backup: out, vaultDir: restored);
        final String meta = File(
          '${restored.path}/vault.meta',
        ).readAsStringSync();
        // 导出密码可开、源主密码不可开（独立密钥隔离）。
        final int h = core.unlock(meta, 'Export-Pw-12345678');
        expect(
          () => core.unlock(meta, 'Source-Pw-12345678'),
          throwsA(isA<Object>()),
        );
        // 索引：只含选中 2 条；相簿 al1（成员 a）与 al2（成员 b）均保留，
        // al2 的 coverId 'c' 未选中 → 置空。
        final Uint8List idxPlain = core.decryptIndex(
          h,
          File('${restored.path}/index.enc').readAsBytesSync(),
        );
        final VaultIndex idx = VaultIndex.fromJson(
          jsonDecode(utf8.decode(idxPlain)) as Map<String, dynamic>,
        );
        expect(idx.entries.map((Entry e) => e.id).toSet(), <String>{'a', 'b'});
        expect(
          idx.albums.map((Album x) => x.id).toList()..sort(),
          <String>['al1', 'al2'],
        );
        expect(
          idx.albums.firstWhere((Album x) => x.id == 'al2').coverId,
          isNull,
        );
        expect(
          idx.entries.firstWhere((Entry e) => e.id == 'a').plainSha256,
          ea.plainSha256,
        );
        // 对象转加密后逐字节还原一致。
        Future<Uint8List> readAll(String id) async {
          final ({int stream, int size}) s = core.streamDecryptBegin(
            h,
            '${restored.path}/objects/$id.cbox',
          );
          final BytesBuilder out = BytesBuilder();
          while (true) {
            final Uint8List chunk = core.streamDecryptRead(s.stream, 64 * 1024);
            if (chunk.isEmpty) break;
            out.add(chunk);
          }
          core.streamClose(s.stream);
          return out.toBytes();
        }

        expect(await readAll('a'), payloadA);
        expect(await readAll('b'), payloadB);
        // 未选中的 c 不在包内。
        expect(File('${restored.path}/objects/c.cbox').existsSync(), isFalse);
        core.close(h);
        core.close(srcVault.handle);
      } finally {
        await src.delete(recursive: true);
        await tmpOut.delete(recursive: true);
      }
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('空选集直接拒绝', () async {
      final CbxCore core = CbxCore.instance();
      final Directory tmp = await Directory.systemTemp.createTemp('pe_empty_');
      try {
        final ({String metaJson, int handle}) v = core.createVault(
          'Source-Pw-12345678',
          mKib: 8192,
          t: 2,
          p: 1,
        );
        await expectLater(
          exportPartialEncrypted(
            core: core,
            sourceHandle: v.handle,
            vaultDir: tmp.path,
            selected: <Entry>[],
            albums: <Album>[],
            exportPassword: 'Export-Pw-12345678',
            output: File('${tmp.path}/x.cbbx'),
          ),
          throwsA(isA<PartialExportException>()),
        );
        core.close(v.handle);
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });
}
