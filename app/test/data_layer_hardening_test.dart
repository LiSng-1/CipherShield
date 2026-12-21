import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/saf_import.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/data/veil_cache.dart';
import 'package:cipher_shield/security/secure_erase.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';
import 'package:image/image.dart' as img;

/// 数据层加固回归（审查 P1/P2）：
/// ① index.enc 读取/解密/解析失败必须是显式失败态，禁止任何写回覆盖原索引；
/// ② 锁定/切库（_onVault 非解锁分支）清空缩略图/遮挡缓存，过期异步加载不得写回 state；
/// ③ purge 先持久化新索引再销毁对象，并如实报告 SecureErase 失败；
/// ④ SAF manifest 按 UTF-8 严格解码，读取/解析失败 fail-closed 全部隔离。

Directory _vaultDir() => isolatedVaultRoot;

Directory _decoyDir() => Directory('${isolatedVaultRoot.path}_decoy');

Entry _entry(String id) => Entry(
  id: id,
  kind: EntryKind.file,
  fileName: '$id.txt',
  plainSize: 16,
  plainSha256: 'sha-$id',
  takenAt: 1000,
  importedAt: 1000,
  objSalt: 'salt-$id',
);

Uint8List _png([int r = 10, int g = 120, int b = 220]) {
  final img.Image im = img.Image(width: 48, height: 32);
  img.fill(im, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(im));
}

/// 在桌面测试库路径创建真实库并解锁，等待 LibraryController 完成首次加载。
Future<ProviderContainer> _unlockFresh() async {
  final Directory dir = _vaultDir()..createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
  core.close(created.handle);
  final ProviderContainer container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(libraryProvider);
  final bool ok = await container
      .read(vaultControllerProvider.notifier)
      .unlock('abcdefghij');
  expect(ok, isTrue);
  await Future<void>.delayed(const Duration(milliseconds: 150));
  return container;
}

/// 用当前会话句柄导入一张真实图片，返回带缩略图的条目（对象/缩略图已写盘）。
Entry _importImageEntry(
  LibraryController lib,
  String fileName, {
  Uint8List? bytes,
}) {
  final CbxCore core = CbxCore.instance();
  final ImportService svc = ImportService(
    core: core,
    vaultDir: _vaultDir().path,
    handle: lib.currentHandle!,
  );
  return svc.importBytes(fileName, bytes ?? _png());
}

class _FakeChunkSource implements ChunkSource {
  _FakeChunkSource(this.files);
  final Map<String, Uint8List> files;
  final List<String> opened = <String>[];

  @override
  Future<int> open(String uri) async {
    opened.add(uri);
    return uri.hashCode;
  }

  @override
  Future<Uint8List> read(int handle, int maxBytes) async => Uint8List(0);

  @override
  Future<void> close(int handle) async {}
}

void main() {
  setUp(() {
    startIsolatedVault('data_layer');
    for (final Directory d in <Directory>[_vaultDir(), _decoyDir()]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    veilCache.clear();
  });

  tearDown(() {
    endIsolatedVault();
    veilCache.clear();
    for (final Directory d in <Directory>[_vaultDir(), _decoyDir()]) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
  });

  group('① 索引加载失败必须显式失败且禁止写回', () {
    test('index.enc 无法解密 → loadFailed；所有写入口抛错且原索引字节不变', () async {
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
      core.close(created.handle);
      final File index = File('${dir.path}/index.enc');
      final Uint8List corrupt = Uint8List.fromList(
        <int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
      );
      index.writeAsBytesSync(corrupt);

      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(libraryProvider);
      expect(
        await container
            .read(vaultControllerProvider.notifier)
            .unlock('abcdefghij'),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));

      LibraryState st = container.read(libraryProvider);
      expect(st.loadFailed, isTrue, reason: '解密失败必须是显式失败态');
      expect(st.loaded, isFalse, reason: '失败态不得被当成已加载的空库');
      expect(st.writable, isFalse);
      expect(st.error, isNotNull);
      expect(st.entries, isEmpty);

      final LibraryController lib = container.read(libraryProvider.notifier);
      await expectLater(
        lib.addImported(<Entry>[_entry('new-1')]),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.toggleFavorite('whatever'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.renameEntry('whatever', 'x'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.moveToRecycle(<String>['whatever']),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.createAlbum('相簿'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.renameAlbum('alb-x', '新名字'),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.persistCurrent(),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        lib.purge(<String>['whatever']),
        throwsA(isA<StateError>()),
      );
      // 到期自动清理同样不得对失败态做任何写回。
      expect(await lib.purgeExpiredRecycle(), 0);

      expect(
        index.readAsBytesSync(),
        corrupt,
        reason: '失败态下 index.enc 原字节绝不能被空索引覆盖',
      );
      st = container.read(libraryProvider);
      expect(st.loadFailed, isTrue);
      expect(st.entries, isEmpty);
    });

    test('index.enc 能解密但 JSON 非法 → 同样是 loadFailed，不冒充空库', () async {
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
      // 合法密文 + 非法明文 JSON：走解密成功后解析失败的路径。
      final Uint8List notJson = Uint8List.fromList(utf8.encode('{not-json'));
      final Uint8List cipher = core.encryptIndex(created.handle, notJson);
      core.close(created.handle);
      File('${dir.path}/index.enc').writeAsBytesSync(cipher);

      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(libraryProvider);
      expect(
        await container
            .read(vaultControllerProvider.notifier)
            .unlock('abcdefghij'),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));

      final LibraryState st = container.read(libraryProvider);
      expect(st.loadFailed, isTrue);
      expect(st.loaded, isFalse);
      expect(st.error, isNotNull);
      final LibraryController lib = container.read(libraryProvider.notifier);
      await expectLater(
        lib.addImported(<Entry>[_entry('new-2')]),
        throwsA(isA<StateError>()),
      );
      expect(File('${dir.path}/index.enc').readAsBytesSync(), cipher);
    });
  });

  group('② 锁定/切库清理缓存 + 异步加载 epoch 防御', () {
    test('锁定后旧 _loadAsync 完成不得把条目写回 state', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      await lib.addImported(<Entry>[_entry('persisted-1')]);
      expect(
        container.read(libraryProvider).entries.map((Entry e) => e.id),
        <String>['persisted-1'],
      );

      final VaultController vc = container.read(
        vaultControllerProvider.notifier,
      );
      vc.lock();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(container.read(libraryProvider).loaded, isFalse);

      // 解锁后不等待索引加载完成立即锁定：在途的旧加载完成时不得覆盖锁定态。
      expect(await vc.unlock('abcdefghij'), isTrue);
      vc.lock();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final LibraryState st = container.read(libraryProvider);
      expect(st.loaded, isFalse, reason: '锁定后旧加载完成必须被 epoch 丢弃');
      expect(st.loadFailed, isFalse);
      expect(st.entries, isEmpty);
    });

    test('_onVault 锁定分支清空缩略图与全局 veilCache', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      final Entry e = _importImageEntry(lib, 'locked.png');
      await lib.addImported(<Entry>[e]);
      expect(await lib.loadThumb(e), isNotNull);
      expect(lib.thumbCacheBytes, greaterThan(0));
      final String veilKey = '${e.id}|smear|128';
      veilCache.put(veilKey, Uint8List.fromList(<int>[1, 2, 3]));
      expect(veilCache.peek(veilKey), isNotNull);

      container.read(vaultControllerProvider.notifier).lock();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(lib.thumbCacheBytes, 0, reason: '锁定分支必须清空 ThumbCache');
      expect(lib.peekThumb(e), isNull);
      expect(veilCache.peek(veilKey), isNull, reason: '锁定分支必须 veilCache.clear()');
      expect(container.read(libraryProvider).loaded, isFalse);
    });

    test('purge 按条目 id 精确移除 ThumbCache 与 VeilCache（不误伤其它条目）', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      final Entry e = _importImageEntry(lib, 'purge-cache.png');
      await lib.addImported(<Entry>[e]);
      expect(await lib.loadThumb(e), isNotNull);
      expect(lib.thumbCacheBytes, greaterThan(0));
      veilCache.put('${e.id}|smear|128', Uint8List.fromList(<int>[1]));
      veilCache.put('${e.id}|halftone|256', Uint8List.fromList(<int>[2]));
      const String otherKey = 'ent-other|smear|128';
      veilCache.put(otherKey, Uint8List.fromList(<int>[3]));

      final LibraryPurgeResult res = await lib.purge(<String>[e.id]);
      expect(res.ok, isTrue);
      expect(res.removed, 1);
      expect(res.erasedObjects, 1);
      expect(res.erasedThumbs, 1);

      expect(lib.peekThumb(e), isNull);
      expect(lib.thumbCacheBytes, 0);
      expect(veilCache.peek('${e.id}|smear|128'), isNull);
      expect(veilCache.peek('${e.id}|halftone|256'), isNull);
      expect(veilCache.peek(otherKey), isNotNull, reason: '只移除被 purge 条目的缓存');
    });
  });

  group('③ purge 先持久化索引、后销毁对象，并报告 SecureErase 失败', () {
    test('索引写回失败 → purge 抛错中止，不销毁任何对象，条目仍在内存与磁盘', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      final Directory dir = _vaultDir();
      final Entry e = _importImageEntry(lib, 'keep.png');
      await lib.addImported(<Entry>[e]);
      final File obj = File('${dir.path}/objects/${e.id}.cbox');
      final File thumb = File('${dir.path}/thumbs/${e.thumbRef}.cbox');
      expect(obj.existsSync(), isTrue);
      expect(thumb.existsSync(), isTrue);

      // 用同名目录占住 index.enc：tmp rename 到 f.path 必然失败，模拟索引无法写回。
      final File index = File('${dir.path}/index.enc');
      index.deleteSync();
      Directory(index.path).createSync();

      bool erased = false;
      lib.eraseFile = (File f) async {
        erased = true;
        return const SecureEraseResult(files: 1, passes: 3);
      };

      await expectLater(
        lib.purge(<String>[e.id]),
        throwsA(isA<FileSystemException>()),
      );
      expect(erased, isFalse, reason: '索引写回失败时绝不能先销毁密文对象');
      expect(obj.existsSync(), isTrue, reason: '对象必须原封不动保留');
      expect(thumb.existsSync(), isTrue, reason: '缩略图必须原封不动保留');
      expect(
        container.read(libraryProvider).entries.map((Entry x) => x.id),
        contains(e.id),
        reason: '持久化失败后内存条目不得被移除（否则重启后复活成坏条目）',
      );
    });

    test('先落盘新索引再逐个销毁对象；SecureErase 失败如实进入结果且不伪装成功', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      final Directory dir = _vaultDir();
      final Entry e = _importImageEntry(lib, 'victim.png');
      await lib.addImported(<Entry>[e]);
      final int handle = lib.currentHandle!;
      final File index = File('${dir.path}/index.enc');
      final File obj = File('${dir.path}/objects/${e.id}.cbox');
      final File thumb = File('${dir.path}/thumbs/${e.thumbRef}.cbox');

      final List<String> erasedPaths = <String>[];
      bool indexAlreadyUpdated = false;
      lib.eraseFile = (File f) async {
        if (erasedPaths.isEmpty) {
          // 销毁第一个文件之前：磁盘上的加密索引必须已不含该条目。
          final Uint8List plain = CbxCore.instance().decryptIndex(
            handle,
            index.readAsBytesSync(),
          );
          final Map<String, dynamic> json =
              jsonDecode(utf8.decode(plain)) as Map<String, dynamic>;
          indexAlreadyUpdated = !(json['entries'] as List<dynamic>).any(
            (dynamic x) =>
                (x as Map<String, dynamic>)['id'] == e.id,
          );
        }
        erasedPaths.add(f.path);
        // 模拟 SecureErase 失败：对象留在磁盘上，结果必须报告失败。
        return SecureEraseResult(
          passes: 3,
          failures: <String>['${f.path}: simulated I/O error'],
        );
      };

      final LibraryPurgeResult res = await lib.purge(<String>[e.id]);
      expect(indexAlreadyUpdated, isTrue, reason: '必须先持久化新索引，再销毁任何对象');
      expect(res.ok, isFalse);
      expect(res.failures, isNotEmpty);
      expect(res.removed, 1);
      expect(res.erasedObjects, 0);
      expect(res.erasedThumbs, 0);
      expect(erasedPaths, containsAll(<String>[obj.path, thumb.path]));
      expect(container.read(libraryProvider).entries, isEmpty);
      expect(obj.existsSync(), isTrue, reason: '覆写失败的文件不应假装已删除');

      // 索引已移除：锁后重载不会复活成坏条目。
      final VaultController vc = container.read(
        vaultControllerProvider.notifier,
      );
      vc.lock();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(await vc.unlock('abcdefghij'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      final LibraryState st = container.read(libraryProvider);
      expect(st.loadFailed, isFalse);
      expect(st.entries, isEmpty);
    });

    test('成功路径：索引更新后对象与缩略图均被销毁，结果 ok', () async {
      final ProviderContainer container = await _unlockFresh();
      final LibraryController lib = container.read(libraryProvider.notifier);
      final Directory dir = _vaultDir();
      final Entry e = _importImageEntry(lib, 'gone.png');
      await lib.addImported(<Entry>[e]);
      final File obj = File('${dir.path}/objects/${e.id}.cbox');
      final File thumb = File('${dir.path}/thumbs/${e.thumbRef}.cbox');
      final List<String> erased = <String>[];
      lib.eraseFile = (File f) async {
        erased.add(f.path);
        if (await f.exists()) await f.delete();
        return const SecureEraseResult(files: 1, bytes: 12, passes: 3);
      };
      final LibraryPurgeResult res = await lib.purge(<String>[e.id]);
      expect(res.ok, isTrue);
      expect(res.failures, isEmpty);
      expect(res.removed, 1);
      expect(res.erasedObjects, 1);
      expect(res.erasedThumbs, 1);
      expect(erased, containsAll(<String>[obj.path, thumb.path]));
      expect(obj.existsSync(), isFalse);
      expect(thumb.existsSync(), isFalse);
      expect(container.read(libraryProvider).entries, isEmpty);
    });
  });

  group('④ SAF manifest UTF-8 解码与 fail-closed', () {
    late Directory tmp;
    late Directory vault;
    late CbxCore core;
    late int handle;
    late ImportService svc;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cbx_saf_manifest_');
      vault = Directory('${tmp.path}/vault')..createSync(recursive: true);
      core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      handle = created.handle;
      svc = ImportService(core: core, vaultDir: vault.path, handle: handle);
    });

    tearDown(() {
      core.close(handle);
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('清单按 UTF-8 严格解码：非 ASCII 路径校验通过入库、被篡改的仍隔离', () async {
      final Uint8List good = Uint8List.fromList(utf8.encode('照片内容'));
      final Uint8List bad = Uint8List.fromList(utf8.encode('被篡改内容'));
      final String goodHash = ImportService.sha256Hex(good);
      final Uint8List manifestBytes = Uint8List.fromList(
        utf8.encode('$goodHash  *旅行/照片/猫.txt\n${'0' * 64}  *旅行/bad.txt\n'),
      );
      final Map<String, Uint8List> files = <String, Uint8List>{
        'u:manifest': manifestBytes,
        'u:good': good,
        'u:bad': bad,
      };
      final ImportOutcome out = await importSafTree(
        service: svc,
        entries: <SafEntry>[
          SafEntry(
            path: 'manifest.sha256',
            uri: 'u:manifest',
            size: manifestBytes.length,
          ),
          SafEntry(path: '旅行/照片/猫.txt', uri: 'u:good', size: good.length),
          SafEntry(path: '旅行/bad.txt', uri: 'u:bad', size: bad.length),
        ],
        readFile: (String uri) async => files[uri]!,
      );
      expect(out.errors, isEmpty);
      expect(
        out.imported.map((Entry e) => e.relPath).toList(),
        <String>['旅行/照片/猫.txt'],
        reason: 'UTF-8 中文路径必须能命中清单（旧 Latin-1 解码会全部失配）',
      );
      expect(out.imported.single.fileName, '猫.txt');
      expect(out.quarantined, <String>['旅行/bad.txt']);
    });

    test('清单非 UTF-8：fail-closed 隔离全部文件，且不读取/入库任何数据文件', () async {
      final List<String> readUris = <String>[];
      final ImportOutcome out = await importSafTree(
        service: svc,
        entries: <SafEntry>[
          SafEntry(path: 'manifest.sha256', uri: 'u:manifest', size: 4),
          SafEntry(path: 'a.txt', uri: 'u:a', size: 3),
          SafEntry(path: '子目录/b.txt', uri: 'u:b', size: 3),
        ],
        readFile: (String uri) async {
          readUris.add(uri);
          if (uri == 'u:manifest') {
            return Uint8List.fromList(<int>[0xFF, 0xFE, 0x80, 0x00]);
          }
          return Uint8List.fromList(utf8.encode('data'));
        },
      );
      expect(
        readUris,
        <String>['u:manifest'],
        reason: '清单不可用时应全部隔离，不得读取并加密入库任何数据文件',
      );
      expect(out.imported, isEmpty);
      expect(out.quarantined, <String>['a.txt', '子目录/b.txt']);
      expect(out.errors, isNotEmpty);
      expect(out.errors.single, contains('manifest.sha256'));
      final Directory objects = Directory('${vault.path}/objects');
      if (objects.existsSync()) {
        expect(objects.listSync(), isEmpty);
      }
    });

    test('清单读取抛错：不得退化成“无清单”，全部隔离并记录错误', () async {
      final List<String> readUris = <String>[];
      final ImportOutcome out = await importSafTree(
        service: svc,
        entries: <SafEntry>[
          SafEntry(path: 'manifest.sha256', uri: 'u:manifest', size: 10),
          SafEntry(path: 'a.txt', uri: 'u:a', size: 3),
        ],
        readFile: (String uri) async {
          readUris.add(uri);
          if (uri == 'u:manifest') {
            throw const FileSystemException('permission denied');
          }
          return Uint8List.fromList(utf8.encode('data'));
        },
      );
      expect(readUris, <String>['u:manifest']);
      expect(out.imported, isEmpty);
      expect(out.quarantined, <String>['a.txt']);
      expect(out.errors, isNotEmpty);
      expect(out.errors.single, contains('manifest.sha256'));
    });

    test('空清单/仅注释清单：视为无有效校验条目，全部隔离', () async {
      for (final String content in <String>['', '   \n', '# 只有注释\n']) {
        final Uint8List manifestBytes = Uint8List.fromList(utf8.encode(content));
        final List<String> readUris = <String>[];
        final ImportOutcome out = await importSafTree(
          service: svc,
          entries: <SafEntry>[
            SafEntry(
              path: 'manifest.sha256',
              uri: 'u:manifest',
              size: manifestBytes.length,
            ),
            SafEntry(path: 'a.txt', uri: 'u:a', size: 3),
          ],
          readFile: (String uri) async {
            readUris.add(uri);
            if (uri == 'u:manifest') return manifestBytes;
            return Uint8List.fromList(utf8.encode('data'));
          },
        );
        expect(out.imported, isEmpty, reason: 'content=$content');
        expect(out.quarantined, <String>['a.txt'], reason: 'content=$content');
        expect(out.errors, isNotEmpty, reason: 'content=$content');
        expect(readUris, <String>['u:manifest'], reason: 'content=$content');
      }
    });

    test('流式路径同样 fail-closed：清单损坏时隔离全部文件且不打开任何数据源', () async {
      final _FakeChunkSource source = _FakeChunkSource(<String, Uint8List>{
        'u:a': Uint8List.fromList(utf8.encode('data')),
      });
      final ImportOutcome out = await importSafTree(
        service: svc,
        entries: <SafEntry>[
          SafEntry(path: 'manifest.sha256', uri: 'u:manifest', size: 2),
          SafEntry(path: 'a.bin', uri: 'u:a', size: 4),
        ],
        readFile: (String uri) async =>
            Uint8List.fromList(<int>[0xC3, 0x28]), // 非法 UTF-8
        chunks: source,
      );
      expect(source.opened, isEmpty);
      expect(out.imported, isEmpty);
      expect(out.quarantined, <String>['a.bin']);
      expect(out.errors, isNotEmpty);
    });

    test('流式路径：UTF-8 清单命中后流式入库并校验通过', () async {
      final Uint8List data = Uint8List.fromList(utf8.encode('streamed-content'));
      final String hash = ImportService.sha256Hex(data);
      final Uint8List manifestBytes = Uint8List.fromList(
        utf8.encode('$hash  *目录/文件.bin\n'),
      );
      final SafeChunkSourceForTest source = SafeChunkSourceForTest(
        <String, Uint8List>{'u:data': data},
      );
      final ImportOutcome out = await importSafTree(
        service: svc,
        entries: <SafEntry>[
          SafEntry(
            path: 'manifest.sha256',
            uri: 'u:manifest',
            size: manifestBytes.length,
          ),
          SafEntry(path: '目录/文件.bin', uri: 'u:data', size: data.length),
        ],
        readFile: (String uri) async => manifestBytes,
        chunks: source,
      );
      expect(out.errors, isEmpty);
      expect(out.quarantined, isEmpty);
      expect(out.imported.length, 1);
      expect(out.imported.single.relPath, '目录/文件.bin');
    });
  });
}

/// 可逐块读出数据的 ChunkSource（用于验证流式 SAF 路径）。
class SafeChunkSourceForTest implements ChunkSource {
  SafeChunkSourceForTest(this.files);
  final Map<String, Uint8List> files;
  final Map<int, (Uint8List, int)> _cursor = <int, (Uint8List, int)>{};
  int _next = 1;

  @override
  Future<int> open(String uri) async {
    final int h = _next++;
    _cursor[h] = (files[uri]!, 0);
    return h;
  }

  @override
  Future<Uint8List> read(int handle, int maxBytes) async {
    final (Uint8List data, int off) = _cursor[handle]!;
    if (off >= data.length) return Uint8List(0);
    final int end = (off + maxBytes).clamp(0, data.length);
    _cursor[handle] = (data, end);
    return Uint8List.sublistView(data, off, end);
  }

  @override
  Future<void> close(int handle) async {
    _cursor.remove(handle);
  }
}
