import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/pages/home_shell.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

import 'support/isolated_vault_dir.dart';

// ---------------------------------------------------------------------------
// 夹具
// ---------------------------------------------------------------------------

Entry _file(String id, String name, {String folderId = '', int takenAt = 1000, int size = 100}) =>
    Entry(
      id: id,
      kind: EntryKind.file,
      fileName: name,
      plainSize: size,
      plainSha256: 'sha-$id',
      takenAt: takenAt,
      importedAt: takenAt,
      objSalt: '',
      folderId: folderId,
    );

Entry _image(String id, String name, {int takenAt = 1000}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  plainSize: 64,
  plainSha256: 'sha-$id',
  takenAt: takenAt,
  importedAt: takenAt,
  objSalt: '',
);

/// 写入 vault.meta（可选预置 index.enc）到当前隔离库目录。
Future<void> _seedVault({VaultIndex? index}) async {
  final Directory dir = isolatedVaultRoot;
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
  if (index != null) {
    final Uint8List plain = Uint8List.fromList(
      utf8.encode(jsonEncode(index.toJson())),
    );
    final Uint8List cipher = core.encryptIndex(created.handle, plain);
    File('${dir.path}/index.enc').writeAsBytesSync(cipher);
  }
  core.close(created.handle);
}

/// 建库 + 解锁（纯数据测试用）。
Future<ProviderContainer> _unlockFreshVault({VaultIndex? index}) async {
  await _seedVault(index: index);
  final ProviderContainer container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(libraryProvider);
  final bool ok = await container
      .read(vaultControllerProvider.notifier)
      .unlock('abcdefghij');
  expect(ok, isTrue);
  // 等待库控制器随解锁异步加载索引
  await Future<void>.delayed(const Duration(milliseconds: 150));
  return container;
}

// ---------------------------------------------------------------------------
// 兼容往返：旧索引 → 新解析；新索引 → 旧解析（逐字复刻 M8 之前的解析逻辑）
// ---------------------------------------------------------------------------

/// M8 之前的 `Entry.fromJson` 语义（只读旧键；未知键直接忽略）。
Map<String, dynamic> _legacyEntry(Map<String, dynamic> j) => <String, dynamic>{
  'id': j['id'] as String,
  'kind': j['kind'] as String? ?? 'file',
  'fileName': j['fileName'] as String? ?? '',
  'relPath': j['relPath'] as String?,
  'plainSize': (j['plainSize'] as num?)?.toInt() ?? 0,
  'plainSha256': j['plainSha256'] as String? ?? '',
  'takenAt': (j['takenAt'] as num?)?.toInt() ?? 0,
  'importedAt': (j['importedAt'] as num?)?.toInt() ?? 0,
  'favorite': j['favorite'] as bool? ?? false,
  'inbox': j['inbox'] as bool? ?? false,
  'note': j['note'] as String? ?? '',
  'albumIds': (j['albumIds'] as List<dynamic>?)
      ?.map((e) => e.toString())
      .toList(),
  'objSalt': j['objSalt'] as String? ?? '',
  'recycledAt': (j['recycledAt'] as num?)?.toInt(),
};

/// M8 之前的 `VaultIndex.fromJson` 语义（无 folders）。
Map<String, dynamic> _legacyIndex(Map<String, dynamic> j) => <String, dynamic>{
  'entries': (j['entries'] as List<dynamic>? ?? <dynamic>[])
      .map((e) => _legacyEntry(e as Map<String, dynamic>))
      .toList(),
  'albums': (j['albums'] as List<dynamic>? ?? <dynamic>[]).length,
};

void main() {
  setUp(() => startIsolatedVault('folders'));

  tearDown(endIsolatedVault);

  group('数据模型与兼容往返', () {
    test('旧索引缺 folderId/folders → 根/空，不抛错', () {
      final Map<String, dynamic> legacyJson = <String, dynamic>{
        'schema': 1,
        'entries': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'ent-1',
            'kind': 'file',
            'fileName': 'a.txt',
            'plainSize': 3,
            'plainSha256': 'aa',
            'takenAt': 1,
            'importedAt': 2,
            'albumIds': <String>[],
            'objSalt': '',
          },
        ],
        'albums': <Map<String, dynamic>>[],
      };
      final VaultIndex idx = VaultIndex.fromJson(legacyJson);
      expect(idx.folders, isEmpty);
      expect(idx.entries.single.folderId, '');
      expect(idx.entries.single.fileName, 'a.txt');
    });

    test('新索引（folderId + folders）往返一致，且旧解析器读它不崩', () {
      final VaultIndex idx = VaultIndex(
        entries: <Entry>[_file('ent-1', 'a.txt', folderId: 'fld-1')],
        albums: <Album>[Album(id: 'alb-1', name: '旅行')],
        folders: <Folder>[
          Folder(id: 'fld-1', name: '工作', parentId: '', createdAt: 123),
        ],
      );
      final String written = jsonEncode(idx.toJson());
      final VaultIndex back = VaultIndex.fromJson(
        jsonDecode(written) as Map<String, dynamic>,
      );
      expect(back.entries.single.folderId, 'fld-1');
      expect(back.folders.single.id, 'fld-1');
      expect(back.folders.single.name, '工作');
      expect(back.folders.single.parentId, '');
      expect(back.folders.single.createdAt, 123);
      expect(back.toJson(), idx.toJson());

      // 旧版本解析逻辑（只认旧键）喂入新 JSON：必须不抛错且能读出全部旧字段
      // ——即 cbx_recover / 旧 App 读新索引的 Dart 侧等价验证。
      final Map<String, dynamic> legacy = _legacyIndex(
        jsonDecode(written) as Map<String, dynamic>,
      );
      expect((legacy['entries'] as List<dynamic>).length, 1);
      final Map<String, dynamic> legacyFirst =
          (legacy['entries'] as List<dynamic>).first as Map<String, dynamic>;
      expect(legacyFirst['id'], 'ent-1');
      expect(legacyFirst['fileName'], 'a.txt');
      expect(legacy['albums'], 1);

      // 未知字段确实被忽略（键存在但旧逻辑不读它）。
      final Map<String, dynamic> rawEntry =
          (jsonDecode(written)['entries'] as List<dynamic>).first
              as Map<String, dynamic>;
      expect(rawEntry.containsKey('folderId'), isTrue);
      expect(
        () => rawEntry['folderId'] as String?,
        returnsNormally,
      );
    });

    test('索引加密打包格式不变：CBXI 头 + 明文文件夹名不落盘', () async {
      final ProviderContainer c = await _unlockFreshVault();
      final LibraryController ctl = c.read(libraryProvider.notifier);
      await ctl.createFolder('机密目录名');
      final File idx = File('${isolatedVaultRoot.path}/index.enc');
      expect(idx.existsSync(), isTrue);
      final Uint8List raw = idx.readAsBytesSync();
      expect(String.fromCharCodes(raw.sublist(0, 4)), 'CBXI');
      expect(String.fromCharCodes(raw).contains('机密目录名'), isFalse);

      // 用会话句柄解密回读：folders 已加密落盘且能解析。
      final CbxCore core = CbxCore.instance();
      final Uint8List plain = core.decryptIndex(ctl.currentHandle!, raw);
      final VaultIndex onDisk = VaultIndex.fromJson(
        jsonDecode(utf8.decode(plain)) as Map<String, dynamic>,
      );
      expect(onDisk.folders.single.name, '机密目录名');
    });
  });

  group('文件夹 CRUD / 查询 / 面包屑', () {
    test('create/rename + entriesOfFolder/childFolders/folderPath', () async {
      final ProviderContainer c = await _unlockFreshVault();
      final LibraryController ctl = c.read(libraryProvider.notifier);
      await ctl.addImported(<Entry>[
        _file('ent-a', 'a.txt'),
        _file('ent-b', 'b.txt'),
        _image('ent-i', 'p.png'),
      ]);

      final Folder work = await ctl.createFolder('工作');
      expect(work.id, startsWith('fld-'));
      expect(work.name, '工作');
      expect(work.parentId, '');
      final Folder report = await ctl.createFolder('报告', parentId: work.id);
      expect(report.parentId, work.id);

      // 查询
      expect(ctl.childFolders('').map((Folder f) => f.id), <String>[work.id]);
      expect(
        ctl.childFolders(work.id).map((Folder f) => f.id),
        <String>[report.id],
      );
      expect(
        ctl.folderPath('').map((Folder f) => f.id),
        isEmpty,
      );
      expect(
        ctl.folderPath(report.id).map((Folder f) => f.name),
        <String>['工作', '报告'],
      );
      // 根目录只列 file 条目（图片不参与文件夹组织）
      expect(
        ctl.entriesOfFolder('').map((Entry e) => e.id).toSet(),
        <String>{'ent-a', 'ent-b'},
      );

      // 移动（多选 + 单个）：仅 file kind 归属文件夹
      await ctl.moveEntriesToFolder(<String>['ent-a', 'ent-i'], work.id);
      expect(
        ctl.entriesOfFolder(work.id).map((Entry e) => e.id),
        <String>['ent-a'],
      );
      expect(
        c
            .read(libraryProvider)
            .entries
            .firstWhere((Entry e) => e.id == 'ent-i')
            .folderId,
        '',
        reason: '图片不受文件夹影响，始终根目录',
      );
      await ctl.moveEntryToFolder('ent-b', report.id);
      expect(
        ctl.entriesOfFolder(report.id).map((Entry e) => e.id),
        <String>['ent-b'],
      );
      expect(ctl.entriesOfFolder(''), isEmpty);

      // 重命名不断链
      final String workId = work.id;
      await ctl.renameFolder(workId, '资料');
      expect(ctl.folderById(workId)!.name, '资料');
      expect(
        ctl.folderPath(report.id).map((Folder f) => f.name),
        <String>['资料', '报告'],
      );
      // 空名忽略
      await ctl.renameFolder(workId, '   ');
      expect(ctl.folderById(workId)!.name, '资料');

      // 删除空文件夹（报告已含条目，先单独建一个空的）
      final Folder tmp = await ctl.createFolder('临时', parentId: '');
      await ctl.deleteFolder(tmp.id);
      expect(ctl.folderById(tmp.id), isNull);
      // 内容仍在原处
      expect(
        ctl.entriesOfFolder(report.id).map((Entry e) => e.id),
        <String>['ent-b'],
      );
    });

    test('setFolderOfImports：导入默认目标 = 指定文件夹（仅 file kind）', () async {
      final ProviderContainer c = await _unlockFreshVault();
      final LibraryController ctl = c.read(libraryProvider.notifier);
      final Folder work = await ctl.createFolder('工作');

      final Entry file = _file('ent-f', 'a.txt');
      final Entry img = _image('ent-i', 'p.png');
      await ctl.setFolderOfImports(<Entry>[file, img], work.id);
      await ctl.addImported(<Entry>[file, img]);
      expect(file.folderId, work.id);
      expect(img.folderId, '');
      expect(
        ctl.entriesOfFolder(work.id).map((Entry e) => e.id),
        <String>['ent-f'],
      );

      // 未知目录 → 无操作；空目标 → 无操作
      final Entry f2 = _file('ent-f2', 'b.txt');
      await ctl.setFolderOfImports(<Entry>[f2], 'fld-none');
      expect(f2.folderId, '');
      final Entry f3 = _file('ent-f3', 'c.txt');
      await ctl.setFolderOfImports(<Entry>[f3], '');
      expect(f3.folderId, '');
    });
  });

  group('移动文件夹 / 删除（回收站语义）', () {
    test('moveFolder 改父级 + 防环（不能移入自身或子树）', () async {
      final ProviderContainer c = await _unlockFreshVault();
      final LibraryController ctl = c.read(libraryProvider.notifier);
      final Folder a = await ctl.createFolder('A');
      final Folder b = await ctl.createFolder('B', parentId: a.id);
      final Folder d = await ctl.createFolder('D', parentId: b.id);

      // D → 根
      await ctl.moveFolder(d.id, '');
      expect(ctl.folderById(d.id)!.parentId, '');
      expect(ctl.folderPath(d.id).map((Folder f) => f.name), <String>['D']);

      // A → D（D 已不在 A 子树内，合法）
      await ctl.moveFolder(a.id, d.id);
      expect(ctl.folderPath(a.id).map((Folder f) => f.name), <String>[
        'D',
        'A',
      ]);

      // 防环：D 现在是 A 的子树成员，把 D 移进 A 必须拒绝
      expect(
        () => ctl.moveFolder(d.id, a.id),
        throwsA(isA<StateError>()),
      );
      expect(
        () => ctl.moveFolder(d.id, d.id),
        throwsA(isA<StateError>()),
      );
      expect(
        () => ctl.moveFolder(d.id, 'fld-none'),
        throwsA(isA<StateError>()),
      );
      // 树保持原状
      expect(ctl.folderById(d.id)!.parentId, '');

      // 目标与当前父级相同 → 无操作不抛错
      await ctl.moveFolder(d.id, '');
      expect(ctl.folderById(d.id)!.parentId, '');
    });

    test('deleteFolder 非空：条目随入回收站、子树移除；恢复后回到根', () async {
      final ProviderContainer c = await _unlockFreshVault();
      final LibraryController ctl = c.read(libraryProvider.notifier);
      await ctl.addImported(<Entry>[
        _file('ent-a', 'a.txt'),
        _file('ent-b', 'b.txt'),
        _file('ent-c', 'c.txt'),
      ]);
      final Folder work = await ctl.createFolder('工作');
      final Folder sub = await ctl.createFolder('子', parentId: work.id);
      await ctl.moveEntriesToFolder(<String>['ent-b', 'ent-c'], work.id);
      await ctl.moveEntryToFolder('ent-c', sub.id);
      // ent-c 先入回收站（已在回收站的条目删除文件夹时保持原状）
      await ctl.moveToRecycle(<String>['ent-c']);

      await ctl.deleteFolder(work.id);

      expect(ctl.folderById(work.id), isNull);
      expect(ctl.folderById(sub.id), isNull);
      expect(ctl.folders, isEmpty);
      final LibraryState st = c.read(libraryProvider);
      expect(
        st.entries.firstWhere((Entry e) => e.id == 'ent-b').recycled,
        isTrue,
        reason: '非空删除：条目随入回收站（moveToRecycle 软删除语义）',
      );
      expect(
        st.entries.firstWhere((Entry e) => e.id == 'ent-c').recycled,
        isTrue,
      );
      expect(
        st.entries.firstWhere((Entry e) => e.id == 'ent-a').recycled,
        isFalse,
      );
      // 回收站条目仍在索引（可恢复），不是永久删除
      expect(st.entries.length, 3);

      // 恢复：folderId 指向已删除文件夹 → 解析回根目录，条目不“失踪”
      await ctl.restore(<String>['ent-b']);
      expect(
        ctl.entriesOfFolder('').map((Entry e) => e.id),
        contains('ent-b'),
      );
      expect(ctl.resolveFolderId(st.entries.firstWhere((e) => e.id == 'ent-b')), '');
    });
  });

  // -------------------------------------------------------------------------
  // UI：文件 Tab 文件夹导航 / 新建 / 重命名 / 批量移动 / 非空删除确认
  // -------------------------------------------------------------------------

  Future<void> settle(WidgetTester tester, {int ms = 120}) async {
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: ms)),
    );
    await tester.pump();
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 8));
    while (tester.binding.hasScheduledFrame &&
        DateTime.now().isBefore(deadline)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 16)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> unlockApp(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey('secret.lock')),
      'abcdefghij',
    );
    await tester.pump();
    await tester.tap(find.text('解锁'));
    await settle(tester, ms: 400);
    expect(find.text('图片'), findsWidgets);
  }

  Future<void> openFilesTab(WidgetTester tester) async {
    // 底部 Dock 的「文件」在树中最后（标题行的「文件」在前）。
    await tester.tap(find.text('文件').last);
    await settle(tester);
    expect(find.text('新建文件夹'), findsOneWidget);
  }

  /// SnackBar 自动消失计时器（4s）在 fake-async 下必须推进，否则收尾报
  /// “Timer is still pending”。
  Future<void> flushSnack(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  Future<void> pressBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<ProviderContainer> containerOf(WidgetTester tester) async =>
      ProviderScope.containerOf(tester.element(find.byType(HomeShell)));

  testWidgets('文件 Tab：新建文件夹 → 进入 → 面包屑回退 → 返回键上一级', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await _seedVault();

    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await settle(tester);
    await unlockApp(tester);
    await openFilesTab(tester);

    // 根面包屑：只有「根」
    expect(find.byKey(const ValueKey('files.crumb.0')), findsOneWidget);
    expect(find.byKey(const ValueKey('files.crumb.1')), findsNothing);

    // 新建文件夹（顶部命令条）
    await tester.tap(find.text('新建文件夹'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(g.GlassTextField).last,
      '工作资料',
    );
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    await flushSnack(tester);
    expect(find.text('工作资料'), findsOneWidget);
    expect(
      (await containerOf(tester)).read(libraryProvider).folders.single.name,
      '工作资料',
    );

    // 进入下一级：面包屑出现第 2 级 + 空文件夹态
    await tester.tap(find.text('工作资料'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files.crumb.1')), findsOneWidget);
    expect(find.text('此文件夹为空'), findsOneWidget);

    // 系统返回键 → 上一级（而不是退出应用）
    await pressBack(tester);
    expect(find.byKey(const ValueKey('files.crumb.1')), findsNothing);
    expect(find.text('此文件夹为空'), findsNothing);
    expect(find.text('工作资料'), findsOneWidget); // 根目录的文件夹卡

    // 面包屑「根」点击回退
    await tester.tap(find.text('工作资料'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files.crumb.1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('files.crumb.0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('files.crumb.1')), findsNothing);
    expect(find.text('此文件夹为空'), findsNothing);
  });

  testWidgets('文件 Tab：文件夹卡长按重命名 + 多选批量移动到文件夹', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await _seedVault(
      index: VaultIndex(
        entries: <Entry>[
          _file('ent-a', '总结.txt'),
          _file('ent-b', '报告.txt', folderId: 'fld-work'),
        ],
        folders: <Folder>[
          Folder(
            id: 'fld-work',
            name: '工作',
            parentId: '',
            createdAt: 1,
          ),
        ],
      ),
    );

    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await settle(tester);
    await unlockApp(tester);
    await openFilesTab(tester);

    // 文件夹卡在前、文件在后；子目录内容不在根列表
    expect(find.text('工作'), findsOneWidget);
    expect(find.text('1 个文件'), findsOneWidget);
    expect(find.text('总结.txt'), findsOneWidget);
    expect(find.text('报告.txt'), findsNothing);

    // 长按文件夹卡 → 重命名 / 移动到文件夹 / 删除文件夹
    await tester.longPress(
      find.byKey(const ValueKey('files.folder.fld-work')),
    );
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('移动到文件夹'), findsOneWidget);
    expect(find.text('删除文件夹'), findsOneWidget);

    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    expect(find.text('重命名文件夹'), findsOneWidget);
    await tester.enterText(find.byType(g.GlassTextField).last, '资料库');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await flushSnack(tester);
    expect(find.text('资料库'), findsOneWidget);
    expect(
      (await containerOf(tester)).read(libraryProvider).folders.single.name,
      '资料库',
    );

    // 多选批量：选中根目录的「总结.txt」→ 移动到文件夹
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('总结.txt'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(find.text('移动到文件夹'), findsOneWidget);

    await tester.tap(find.text('移动到文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('folder.pick.fld-work')));
    await tester.pumpAndSettle();
    await flushSnack(tester);

    final ProviderContainer container = await containerOf(tester);
    expect(
      container
          .read(libraryProvider)
          .entries
          .firstWhere((Entry e) => e.id == 'ent-a')
          .folderId,
      'fld-work',
    );
    // 根目录不再显示已移走的文件；进入文件夹后两个文件都在
    expect(find.text('总结.txt'), findsNothing);
    await tester.tap(find.text('资料库'));
    await tester.pumpAndSettle();
    expect(find.text('总结.txt'), findsOneWidget);
    expect(find.text('报告.txt'), findsOneWidget);
  });

  testWidgets('文件 Tab：删除非空文件夹需确认，确认后条目随入回收站', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await _seedVault(
      index: VaultIndex(
        entries: <Entry>[
          _file('ent-a', '总结.txt'),
          _file('ent-b', '报告.txt', folderId: 'fld-work'),
        ],
        folders: <Folder>[
          Folder(id: 'fld-work', name: '工作', parentId: '', createdAt: 1),
        ],
      ),
    );

    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await settle(tester);
    await unlockApp(tester);
    await openFilesTab(tester);
    expect(find.text('工作'), findsOneWidget);

    // 非空文件夹删除 → 确认弹层（说明条目随入回收站）
    await tester.longPress(
      find.byKey(const ValueKey('files.folder.fld-work')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除文件夹'));
    await tester.pumpAndSettle();
    expect(find.text('删除文件夹'), findsOneWidget);
    expect(find.textContaining('删除后其中的文件将移入回收站'), findsOneWidget);
    expect(
      find.textContaining('文件夹「工作」内有 1 个文件'),
      findsOneWidget,
    );

    // 取消：什么都不发生
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('工作'), findsOneWidget);
    ProviderContainer container = await containerOf(tester);
    expect(container.read(libraryProvider).folders.length, 1);
    expect(
      container
          .read(libraryProvider)
          .entries
          .firstWhere((Entry e) => e.id == 'ent-b')
          .recycled,
      isFalse,
    );

    // 确认删除：文件夹（子树）移除，条目进回收站（索引条目数不变）
    await tester.longPress(
      find.byKey(const ValueKey('files.folder.fld-work')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除文件夹'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await flushSnack(tester);

    expect(find.text('工作'), findsNothing);
    container = await containerOf(tester);
    final LibraryState st = container.read(libraryProvider);
    expect(st.folders, isEmpty);
    expect(st.entries.length, 2);
    expect(
      st.entries.firstWhere((Entry e) => e.id == 'ent-b').recycled,
      isTrue,
    );
    expect(
      st.entries.firstWhere((Entry e) => e.id == 'ent-a').recycled,
      isFalse,
    );
    expect(st.recycled.length, 1);
  });
}
