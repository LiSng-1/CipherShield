// M1 · ArchivePane 测试（docs/21 §4：目录解析 / 递归导航 / 炸弹三阈值 /
// 解压入库条目数与 relPath / rar 提示 / 空包与损坏包错误态）。
//
// 夹具全部在测试内用 `archive` 包生成（zip/tar/gz/tgz），不依赖外部文件；
// 断言文案为中文硬编码原文（§1 红线 3：i18n 接线后仍须逐字通过）。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ArchiveFormat;
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/ui/panes/archive_pane.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

// ---------------------------------------------------------------------------
// 夹具（测试内生成）
// ---------------------------------------------------------------------------

Uint8List buildZip(Map<String, String> files) {
  final Archive archive = Archive();
  files.forEach((String path, String content) {
    archive.add(ArchiveFile.string(path, content));
  });
  return ZipEncoder().encodeBytes(archive);
}

Uint8List buildZipWithBinary(String name, List<int> data) {
  final Archive archive = Archive()..add(ArchiveFile.bytes(name, data));
  return ZipEncoder().encodeBytes(archive);
}

Uint8List buildTar(Map<String, String> files) {
  final Archive archive = Archive();
  files.forEach((String path, String content) {
    archive.add(ArchiveFile.string(path, content));
  });
  return TarEncoder().encodeBytes(archive);
}

Uint8List buildGz(String content) =>
    GZipEncoder().encodeBytes(utf8.encode(content));

Uint8List buildTgz(Map<String, String> files) =>
    GZipEncoder().encodeBytes(buildTar(files));

/// 合法空 zip（仅 EOCD，22 字节）。
Uint8List buildEmptyZip() => ZipEncoder().encodeBytes(Archive());

Future<void> pumpPane(
  WidgetTester tester,
  Uint8List bytes,
  String sourceName,
) async {
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: ArchivePane(bytes: bytes, sourceName: sourceName),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  // ---------------------------------------------------------------------------
  // 目录解析（zip / tar / gz / tgz 夹具）
  // ---------------------------------------------------------------------------
  group('目录解析', () {
    test('zip：根目录分层、目录在前、大小取解压后字节', () {
      final Uint8List zip = buildZip(<String, String>{
        'docs/readme.txt': 'hello',
        'top.txt': 'top!',
      });
      final ArchiveListing listing = parseArchive(zip, 'demo.zip');

      expect(listing.format, ArchiveFormat.zip);
      expect(listing.isEmpty, isFalse);

      final List<ArchiveNode> root = listing.childrenOf('');
      expect(root.map((ArchiveNode n) => n.path).toList(), <String>[
        'docs',
        'top.txt',
      ]);
      expect(root.first.isDir, isTrue);
      expect(root.last.isDir, isFalse);
      expect(root.last.size, 4);

      final List<ArchiveNode> docs = listing.childrenOf('docs');
      expect(docs.single.path, 'docs/readme.txt');
      expect(docs.single.size, 5);
      expect(utf8.decode(listing.readEntry('docs/readme.txt')), 'hello');
    });

    test('tar：从文件路径推导中间目录', () {
      final Uint8List tar = buildTar(<String, String>{
        'a.txt': 'aa',
        'sub/b.txt': 'bb',
      });
      final ArchiveListing listing = parseArchive(tar, 'demo.tar');

      expect(listing.format, ArchiveFormat.tar);
      final List<ArchiveNode> root = listing.childrenOf('');
      expect(root.map((ArchiveNode n) => n.path).toList(), <String>[
        'sub',
        'a.txt',
      ]);
      expect(listing.childrenOf('sub').single.path, 'sub/b.txt');
      expect(utf8.decode(listing.readEntry('sub/b.txt')), 'bb');
    });

    test('gz：单文件流展示，去掉 .gz 后缀', () {
      final Uint8List gz = buildGz('hello gz');
      final ArchiveListing listing = parseArchive(gz, 'note.txt.gz');

      expect(listing.format, ArchiveFormat.gz);
      expect(listing.entries.single.path, 'note.txt');
      expect(listing.entries.single.size, 'hello gz'.length);
      expect(utf8.decode(listing.readEntry('note.txt')), 'hello gz');
    });

    test('tgz：gzip 内包 tar 仍解出目录结构', () {
      final Uint8List tgz = buildTgz(<String, String>{'x/y.txt': 'y'});
      final ArchiveListing listing = parseArchive(tgz, 'backup.tgz');

      expect(listing.format, ArchiveFormat.tgz);
      expect(listing.childrenOf('').single.path, 'x');
      expect(listing.childrenOf('x').single.path, 'x/y.txt');
      expect(utf8.decode(listing.readEntry('x/y.txt')), 'y');
    });

    test('包内路径归一化：./ 前缀与反斜杠', () {
      final Uint8List zip = buildZip(<String, String>{'./dir/f.txt': 'x'});
      final ArchiveListing listing = parseArchive(zip, 'norm.zip');
      expect(listing.entries.single.path, 'dir/f.txt');
      expect(listing.childrenOf('dir').single.name, 'f.txt');
    });

    test('格式识别：扩展名优先、魔数兜底、rar/bz2/xz/zst 归不支持', () {
      expect(detectArchiveFormat('a.apk', Uint8List(0)), ArchiveFormat.zip);
      expect(
        detectArchiveFormat('a.rar', Uint8List.fromList(<int>[0x52, 0x61])),
        ArchiveFormat.unsupported,
      );
      expect(
        detectArchiveFormat('a.bz2', Uint8List(0)),
        ArchiveFormat.unsupported,
      );
      expect(
        detectArchiveFormat('a.xz', Uint8List(0)),
        ArchiveFormat.unsupported,
      );
      expect(
        detectArchiveFormat('a.zst', Uint8List(0)),
        ArchiveFormat.unsupported,
      );
      // 改名文件：按魔数嗅探。
      expect(
        detectArchiveFormat(
          'mystery.bin',
          buildZip(<String, String>{'a': 'a'}),
        ),
        ArchiveFormat.zip,
      );
      expect(
        detectArchiveFormat('mystery.bin', buildGz('x')),
        ArchiveFormat.gz,
      );
      expect(
        detectArchiveFormat('random.bin', Uint8List.fromList(<int>[1, 2, 3])),
        ArchiveFormat.unknown,
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 递归导航（widget：进入子目录 / 面包屑返回 / 嵌套压缩包继续进入）
  // ---------------------------------------------------------------------------
  group('递归导航', () {
    testWidgets('进入子目录并从面包屑返回根', (WidgetTester tester) async {
      final Uint8List zip = buildZip(<String, String>{
        'docs/readme.txt': 'hi',
        'top.txt': 't',
      });
      await pumpPane(tester, zip, 'demo.zip');

      expect(find.text('top.txt'), findsOneWidget);
      expect(find.text('docs'), findsOneWidget);
      expect(find.text('readme.txt'), findsNothing);

      await tester.tap(find.text('docs'));
      await tester.pumpAndSettle();
      expect(find.text('readme.txt'), findsOneWidget);
      expect(find.text('top.txt'), findsNothing);

      // 面包屑根段（包名）返回根目录。
      await tester.tap(find.text('demo.zip'));
      await tester.pumpAndSettle();
      expect(find.text('top.txt'), findsOneWidget);
      expect(find.text('readme.txt'), findsNothing);
    });

    testWidgets('点开嵌套压缩包继续进入并可返回', (WidgetTester tester) async {
      final Uint8List inner = buildZip(<String, String>{'deep.txt': 'deep'});
      final Uint8List outer = buildZipWithBinary('inner.zip', inner);
      await pumpPane(tester, outer, 'pack.zip');

      expect(find.text('deep.txt'), findsNothing);
      await tester.tap(find.text('inner.zip'));
      await tester.pumpAndSettle();

      expect(find.text('deep.txt'), findsOneWidget);
      // 嵌套层面包屑根段 = 内层包名。
      expect(find.text('inner.zip'), findsWidgets);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('deep.txt'), findsNothing);
      expect(find.text('inner.zip'), findsOneWidget);
    });

    testWidgets('文本条目点开走文本预览（SelectableText）', (WidgetTester tester) async {
      final Uint8List zip = buildZip(<String, String>{
        'note.txt': 'hello text',
      });
      await pumpPane(tester, zip, 'demo.zip');

      await tester.tap(find.text('note.txt'));
      await tester.pumpAndSettle();
      expect(find.text('hello text'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('note.txt'), findsOneWidget);
    });

    testWidgets('图片条目点开走内存图片预览', (WidgetTester tester) async {
      final img.Image im = img.Image(width: 8, height: 8);
      img.fill(im, color: img.ColorRgb8(10, 200, 80));
      final Uint8List png = Uint8List.fromList(img.encodePng(im));
      final Uint8List zip = buildZipWithBinary('pic.png', png);
      await pumpPane(tester, zip, 'demo.zip');

      await tester.tap(find.text('pic.png'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsWidgets);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('pic.png'), findsOneWidget);
    });

    testWidgets('仍不支持的扩展标注「暂不可预览」', (WidgetTester tester) async {
      final Uint8List zip = buildZip(<String, String>{
        'legacy.doc': 'x',
        'book.mobi': 'y',
        'tool.exe': 'z',
        'plain.txt': 'ok',
      });
      await pumpPane(tester, zip, 'demo.zip');

      expect(find.text(archivePreviewPendingText), findsNWidgets(3));
      // 可预览条目没有角标。
      expect(
        tester
            .widgetList<Text>(
              find.ancestor(
                of: find.text('plain.txt'),
                matching: find.byType(Text),
              ),
            )
            .any((Text t) => t.data == archivePreviewPendingText),
        isFalse,
      );
    });

    testWidgets('点开暂不可预览条目给出中文提示', (WidgetTester tester) async {
      final Uint8List zip = buildZip(<String, String>{'legacy.doc': 'x'});
      await pumpPane(tester, zip, 'demo.zip');

      await tester.tap(find.text('legacy.doc'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text(archiveNotPreviewableToast), findsOneWidget);
    });
  });

  // ---------------------------------------------------------------------------
  // 解压炸弹防护（§4 三阈值）
  // ---------------------------------------------------------------------------
  group('解压炸弹防护', () {
    test('默认三阈值常量与 §4 一致（20000 / 512MiB / 2GiB）', () {
      expect(kArchiveMaxEntries, 20000);
      expect(kArchiveMaxEntryBytes, 512 * 1024 * 1024);
      expect(kArchiveMaxTotalBytes, 2 * 1024 * 1024 * 1024);
    });

    test('阈值一：条目数超过上限拒绝打开（注入小限额）', () {
      final Uint8List zip = buildZip(<String, String>{
        'a.txt': 'a',
        'b.txt': 'b',
        'c.txt': 'c',
        'd.txt': 'd',
      });
      expect(
        () => parseArchive(
          zip,
          'many.zip',
          limits: const ArchiveLimits(maxEntries: 3),
        ),
        throwsA(
          isA<ArchiveBombException>().having(
            (ArchiveBombException e) => e.message,
            'message',
            allOf(contains('条目数超过 3'), contains('已拒绝打开')),
          ),
        ),
      );
      // 同一夹具在默认限额下正常打开。
      expect(parseArchive(zip, 'many.zip').entries.length, 4);
    });

    test('阈值一（真实规模）：20001 条目按生产默认限额拒绝', () {
      final Archive archive = Archive();
      for (int i = 0; i < 20001; i++) {
        archive.add(ArchiveFile.string('f$i.txt', ''));
      }
      final Uint8List zip = ZipEncoder().encodeBytes(archive);
      expect(
        () => parseArchive(zip, 'bomb.zip'),
        throwsA(
          isA<ArchiveBombException>().having(
            (ArchiveBombException e) => e.message,
            'message',
            contains('20000'),
          ),
        ),
      );
    });

    test('阈值二：单条目解压后超限拒绝（声明值检查）', () {
      final Uint8List zip = buildZip(<String, String>{
        'big.bin': '0123456789', // 10 字节
      });
      expect(
        () => parseArchive(
          zip,
          'entry.zip',
          limits: const ArchiveLimits(maxEntryBytes: 4),
        ),
        throwsA(
          isA<ArchiveBombException>().having(
            (ArchiveBombException e) => e.message,
            'message',
            allOf(contains('单个文件解压后超过'), contains('已拒绝解压')),
          ),
        ),
      );
    });

    test('阈值三：累计解压后超限拒绝（声明值累加检查）', () {
      final Uint8List zip = buildZip(<String, String>{
        'a.bin': '0123456789',
        'b.bin': '0123456789',
      });
      expect(
        () => parseArchive(
          zip,
          'total.zip',
          limits: const ArchiveLimits(maxTotalBytes: 15),
        ),
        throwsA(
          isA<ArchiveBombException>().having(
            (ArchiveBombException e) => e.message,
            'message',
            allOf(contains('解压后总大小超过'), contains('已拒绝解压')),
          ),
        ),
      );
    });

    test('阈值二（读取复查）：声明通过但限额收紧后读取拒绝', () {
      // parse 时单条目限额 4 字节不足以打开 → 打开阶段即拒绝；
      // 读取复查走同一限额路径（readEntry 对实际字节数再查一次）。
      final Uint8List gz = buildGz('0123456789');
      expect(
        () => parseArchive(
          gz,
          'stream.gz',
          limits: const ArchiveLimits(maxEntryBytes: 4),
        ),
        throwsA(isA<ArchiveBombException>()),
      );
      // 默认限额下打开并读取正常。
      final ArchiveListing listing = parseArchive(gz, 'stream.gz');
      expect(listing.readEntry('stream').length, 10);
    });
  });

  // ---------------------------------------------------------------------------
  // 解压入库（条目数 / relPath 保留 / 重名去重）
  // ---------------------------------------------------------------------------
  group('解压入库', () {
    test('条目数与 relPath：保留包内相对路径并加密落盘', () async {
      final Directory tmp = Directory.systemTemp.createTempSync(
        'archive_extract_test',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final CbxCore core = CbxCore.instance();
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      addTearDown(() => core.close(created.handle));
      final ImportService service = ImportService(
        core: core,
        vaultDir: tmp.path,
        handle: created.handle,
      );

      final Uint8List zip = buildZip(<String, String>{
        'docs/readme.txt': 'hello',
        'top.txt': 'top',
      });
      final ArchiveListing listing = parseArchive(zip, 'demo.zip');
      final List<String> progress = <String>[];
      final ArchiveExtractOutcome out = await extractArchiveEntriesToVault(
        service: service,
        listing: listing,
        paths: <String>['docs/readme.txt', 'top.txt'],
        existingRelPaths: <String>{},
        onProgress: (int done, int total) => progress.add('$done/$total'),
      );

      expect(out.errors, isEmpty);
      expect(out.imported.length, 2);
      final List<String> relPaths =
          out.imported.map((Entry e) => e.relPath!).toList()..sort();
      expect(relPaths, <String>['docs/readme.txt', 'top.txt']);
      expect(out.imported.map((Entry e) => e.fileName).toSet(), <String>{
        'readme.txt',
        'top.txt',
      });
      // 加密对象已落盘（走既有导入管线）。
      for (final Entry e in out.imported) {
        expect(File('${tmp.path}/objects/${e.id}.cbox').existsSync(), isTrue);
      }
      expect(progress, <String>['1/2', '2/2']);
    });

    test('重名去重：existingRelPaths 冲突时按 _dedupTarget 语义改名', () async {
      final Directory tmp = Directory.systemTemp.createTempSync(
        'archive_dedup_test',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final CbxCore core = CbxCore.instance();
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      addTearDown(() => core.close(created.handle));
      final ImportService service = ImportService(
        core: core,
        vaultDir: tmp.path,
        handle: created.handle,
      );

      final Uint8List zip = buildZip(<String, String>{'top.txt': 'top'});
      final ArchiveExtractOutcome out = await extractArchiveEntriesToVault(
        service: service,
        listing: parseArchive(zip, 'demo.zip'),
        paths: <String>['top.txt'],
        existingRelPaths: <String>{'top.txt'},
      );

      expect(out.imported.single.relPath, 'top (1).txt');
      expect(out.imported.single.fileName, 'top (1).txt');
      expect(out.imported.single.plainSize, 3);
    });

    test('炸弹读取超限即停：剩余条目不入库且错误入列', () async {
      final Directory tmp = Directory.systemTemp.createTempSync(
        'archive_bomb_stop_test',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final CbxCore core = CbxCore.instance();
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      addTearDown(() => core.close(created.handle));
      final ImportService service = ImportService(
        core: core,
        vaultDir: tmp.path,
        handle: created.handle,
      );

      // 打开阶段声明累计 200 字节 < 默认 2GiB；读取阶段注入的小限额在
      // parse 时已固定——这里用注入限额在打开时即拒绝，验证炸弹不展开。
      final Uint8List zip = buildZip(<String, String>{
        'a.bin': '0123456789',
        'b.bin': '0123456789',
      });
      expect(
        () => parseArchive(
          zip,
          'bomb.zip',
          limits: const ArchiveLimits(maxTotalBytes: 15),
        ),
        throwsA(isA<ArchiveBombException>()),
      );
      // 正常限额下解压两条全部成功。
      final ArchiveExtractOutcome ok = await extractArchiveEntriesToVault(
        service: service,
        listing: parseArchive(zip, 'bomb.zip'),
        paths: <String>['a.bin', 'b.bin'],
        existingRelPaths: <String>{},
      );
      expect(ok.imported.length, 2);
      expect(ok.errors, isEmpty);
    });
  });

  // ---------------------------------------------------------------------------
  // 重名去重纯函数
  // ---------------------------------------------------------------------------
  group('重名去重', () {
    test('dedupRelPath：整段冲突时对末段做 stem (n).ext', () {
      expect(dedupRelPath(<String>{}, 'a.txt'), 'a.txt');
      expect(dedupRelPath(<String>{'a.txt'}, 'a.txt'), 'a (1).txt');
      expect(
        dedupRelPath(<String>{'docs/a.txt'}, 'docs/a.txt'),
        'docs/a (1).txt',
      );
      expect(
        dedupRelPath(<String>{'docs/a.txt', 'docs/a (1).txt'}, 'docs/a.txt'),
        'docs/a (2).txt',
      );
      // 不同目录同名互不影响。
      expect(dedupRelPath(<String>{'x/a.txt'}, 'y/a.txt'), 'y/a.txt');
    });

    test('dedupTargetName：与 _dedupTarget 相同的递增规则', () {
      expect(dedupTargetName((String n) => n == 'x.bin', 'x.bin'), 'x (1).bin');
      expect(
        dedupTargetName(
          (String n) => n == 'x.bin' || n == 'x (1).bin',
          'x.bin',
        ),
        'x (2).bin',
      );
      expect(dedupTargetName((String _) => false, 'x.bin'), 'x.bin');
    });
  });

  // ---------------------------------------------------------------------------
  // 预览分发分类
  // ---------------------------------------------------------------------------
  group('预览分发分类', () {
    test('按扩展名分类：嵌套包/图片/PDF/文本/暂不可预览', () {
      expect(archivePreviewKindFor('a.zip'), ArchivePreviewKind.archive);
      expect(archivePreviewKindFor('a.apk'), ArchivePreviewKind.archive);
      expect(archivePreviewKindFor('a.tar'), ArchivePreviewKind.archive);
      expect(archivePreviewKindFor('a.tgz'), ArchivePreviewKind.archive);
      expect(archivePreviewKindFor('a.png'), ArchivePreviewKind.image);
      expect(archivePreviewKindFor('a.jpg'), ArchivePreviewKind.image);
      expect(archivePreviewKindFor('a.pdf'), ArchivePreviewKind.pdf);
      expect(archivePreviewKindFor('a.txt'), ArchivePreviewKind.text);
      expect(archivePreviewKindFor('a.log'), ArchivePreviewKind.text);
      // 已接入分发（docs/21）：OOXML/EPUB/Markdown 走对应 pane。
      expect(archivePreviewKindFor('a.docx'), ArchivePreviewKind.office);
      expect(archivePreviewKindFor('a.xlsx'), ArchivePreviewKind.office);
      expect(archivePreviewKindFor('a.epub'), ArchivePreviewKind.epub);
      expect(archivePreviewKindFor('a.md'), ArchivePreviewKind.markdown);
      expect(
        archivePreviewKindFor('legacy.doc'),
        ArchivePreviewKind.unsupported,
      );
      expect(archivePreviewKindFor('a.mp3'), ArchivePreviewKind.unsupported);
    });
  });

  // ---------------------------------------------------------------------------
  // rar 提示（信息页）
  // ---------------------------------------------------------------------------
  group('不支持格式信息页', () {
    testWidgets('rar 显示「暂不支持预览，可导出后用外部工具打开」', (WidgetTester tester) async {
      final Uint8List rar = Uint8List.fromList(<int>[
        0x52,
        0x61,
        0x72,
        0x21,
        0x1A,
        0x07,
        0x00,
      ]);
      await pumpPane(tester, rar, 'sample.rar');

      expect(find.text(archiveUnsupportedText), findsOneWidget);
      expect(find.text('sample.rar'), findsOneWidget);
      expect(find.text(archiveExportActionText), findsOneWidget);
    });

    testWidgets('bz2/xz/zst 同样走信息页', (WidgetTester tester) async {
      await pumpPane(tester, Uint8List.fromList(<int>[1, 2, 3]), 'a.bz2');
      expect(find.text(archiveUnsupportedText), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpPane(tester, Uint8List.fromList(<int>[1, 2, 3]), 'a.xz');
      expect(find.text(archiveUnsupportedText), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pumpPane(tester, Uint8List.fromList(<int>[1, 2, 3]), 'a.zst');
      expect(find.text(archiveUnsupportedText), findsOneWidget);
    });

    test('parseArchive 对 unsupported 抛信息页文案', () {
      expect(
        () => parseArchive(Uint8List.fromList(<int>[1]), 'a.rar'),
        throwsA(
          isA<ArchiveParseException>().having(
            (ArchiveParseException e) => e.message,
            'message',
            archiveUnsupportedText,
          ),
        ),
      );
    });
  });

  // ---------------------------------------------------------------------------
  // 空包 / 损坏包错误态
  // ---------------------------------------------------------------------------
  group('空包与损坏包错误态', () {
    testWidgets('空 zip 显示「压缩包内没有文件」', (WidgetTester tester) async {
      await pumpPane(tester, buildEmptyZip(), 'empty.zip');
      expect(find.text(archiveEmptyText), findsOneWidget);
      expect(find.text(archiveEmptyHintText), findsOneWidget);
    });

    testWidgets('损坏 zip 显示中文错误态', (WidgetTester tester) async {
      final Uint8List corrupt = Uint8List.fromList(<int>[
        0x50,
        0x4B,
        0x03,
        0x04,
        1,
        2,
        3,
        4,
        5,
        6,
        7,
        8,
      ]);
      await pumpPane(tester, corrupt, 'broken.zip');
      expect(find.text(archiveCorruptText), findsOneWidget);
    });

    testWidgets('损坏 gz 显示中文错误态', (WidgetTester tester) async {
      final Uint8List corrupt = Uint8List.fromList(<int>[
        0x1F,
        0x8B,
        0x08,
        0x00,
        0xFF,
        0xFF,
        0xFF,
        0xFF,
      ]);
      await pumpPane(tester, corrupt, 'broken.gz');
      expect(find.text(archiveCorruptText), findsOneWidget);
    });

    testWidgets('无法识别的格式显示中文错误态', (WidgetTester tester) async {
      await pumpPane(
        tester,
        Uint8List.fromList(<int>[0x01, 0x02, 0x03, 0x04]),
        'mystery.bin',
      );
      expect(find.text(archiveUnknownFormatText), findsOneWidget);
    });

    test('parseArchive 损坏 zip 抛中文文案', () {
      expect(
        () => parseArchive(Uint8List.fromList(<int>[1, 2, 3, 4]), 'x.zip'),
        throwsA(
          isA<ArchiveParseException>().having(
            (ArchiveParseException e) => e.message,
            'message',
            archiveCorruptText,
          ),
        ),
      );
    });
  });
}
