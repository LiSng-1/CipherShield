import 'dart:async';
import 'dart:typed_data';

import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/media_actions.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/ui/pages/dedup_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Entry _entry(
  String id, {
  String sha = '',
  String? phash,
  int takenAt = 0,
  int importedAt = 0,
  int width = 0,
  int height = 0,
  String name = 'a.png',
  String? relPath,
  List<String> albumIds = const <String>[],
}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  plainSize: 8,
  plainSha256: sha,
  takenAt: takenAt,
  importedAt: importedAt,
  objSalt: 'salt',
  phash: phash,
  width: width,
  height: height,
  relPath: relPath,
  albumIds: albumIds,
);

/// 假库：记录移入回收站 / 移出相簿的调用，用于验证一键清除走的删除链路。
class _FakeLibrary extends LibraryController {
  _FakeLibrary(this.entries);

  final List<Entry> entries;
  final List<String> recycledIds = <String>[];
  final List<String> albumRemovedIds = <String>[];

  @override
  LibraryState build() => LibraryState(loaded: true, entries: entries);

  @override
  Uint8List? peekThumb(Entry e) => null;

  @override
  Uint8List? readThumb(Entry e) => null;

  @override
  Future<Uint8List?> loadThumb(Entry e) => Completer<Uint8List?>().future;

  @override
  Future<void> moveToRecycle(List<String> ids) async {
    recycledIds.addAll(ids);
    state = LibraryState(
      loaded: true,
      entries: entries.map((Entry e) {
        if (ids.contains(e.id)) e.recycledAt = 1;
        return e;
      }).toList(),
      albums: state.albums,
    );
  }

  @override
  Future<void> removeFromAlbum(String albumId, List<String> entryIds) async {
    // 一键清除绝不能走"移出相簿"链路；记录以供断言。
    albumRemovedIds.addAll(entryIds);
  }
}

Widget _wrap(ProviderContainer container, Widget child) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: child),
    );

ProviderContainer _container(_FakeLibrary fake) {
  final ProviderContainer container = ProviderContainer(
    overrides: [libraryProvider.overrideWith(() => fake)],
  );
  return container;
}

void main() {
  group('保留策略（纯函数）', () {
    test('完全重复组：保留最早时间；takenAt=0 用导入时间', () {
      final Entry early = _entry('a', sha: 'x', takenAt: 1000);
      final Entry late = _entry('b', sha: 'x', takenAt: 2000);
      final Entry noTaken = _entry('c', sha: 'x', takenAt: 0, importedAt: 500);
      expect(pickExactKeeper(<Entry>[late, early]).id, 'a');
      // takenAt>0 与 takenAt==0 混合：统一口径 takenAt>0 优先，
      // c 的有效时间 = importedAt=500 早于 a 的 1000。
      expect(pickExactKeeper(<Entry>[early, late, noTaken]).id, 'c');
    });

    test('完全重复组：同时间保留路径字典序第一个', () {
      final Entry b = _entry('b', sha: 'x', takenAt: 1000, relPath: 'z/b.png');
      final Entry a = _entry('a', sha: 'x', takenAt: 1000, relPath: 'a/b.png');
      expect(pickExactKeeper(<Entry>[b, a]).id, 'a');
      // relPath 为 null 时回退 fileName 比较。
      final Entry n1 = _entry('n1', sha: 'x', takenAt: 1000, name: '1.png');
      final Entry n2 = _entry('n2', sha: 'x', takenAt: 1000, name: '2.png');
      expect(pickExactKeeper(<Entry>[n2, n1]).id, 'n1');
    });

    test('相似组：保留分辨率最高；同分辨率最早时间；再同按路径', () {
      final Entry low = _entry('low', sha: '1', width: 100, height: 100);
      final Entry high = _entry('high', sha: '2', width: 4000, height: 3000);
      expect(pickSimilarKeeper(<Entry>[low, high]).id, 'high');
      final Entry t1 = _entry(
        't1',
        sha: '3',
        width: 800,
        height: 600,
        takenAt: 2000,
      );
      final Entry t2 = _entry(
        't2',
        sha: '4',
        width: 800,
        height: 600,
        takenAt: 1000,
      );
      expect(pickSimilarKeeper(<Entry>[t1, t2]).id, 't2');
      final Entry p1 = _entry(
        'p1',
        sha: '5',
        width: 800,
        height: 600,
        takenAt: 1000,
        relPath: 'a.png',
      );
      final Entry p2 = _entry(
        'p2',
        sha: '6',
        width: 800,
        height: 600,
        takenAt: 1000,
        relPath: 'b.png',
      );
      expect(pickSimilarKeeper(<Entry>[p2, p1]).id, 'p1');
    });

    test('一键清除目标：排除保留项', () {
      final Entry a = _entry('a', sha: 'x');
      final Entry b = _entry('b', sha: 'x');
      final Entry c = _entry('c', sha: 'x');
      expect(
        bulkClearTargets(<Entry>[a, b, c], a).map((Entry e) => e.id).toList(),
        <String>['b', 'c'],
      );
      expect(bulkClearTargets(<Entry>[a, b], b).map((Entry e) => e.id), ['a']);
    });

    test('空组抛 ArgumentError', () {
      expect(() => pickExactKeeper(<Entry>[]), throwsArgumentError);
      expect(() => pickSimilarKeeper(<Entry>[]), throwsArgumentError);
    });
  });

  group('一键清除（查重页交互）', () {
    testWidgets('确认对话计数与保留策略；确认后移入回收站并保留最早项', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final Entry a = _entry('a', sha: 'dup', takenAt: 1000, name: 'early.png');
      final Entry b = _entry('b', sha: 'dup', takenAt: 2000, name: 'late.png');
      final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(container, const DedupPage()));
      await tester.pump();

      expect(find.text('发现 1 组，已默认勾选每组除保留项外的条目'), findsOneWidget);
      // 默认勾选：早(a) 为保留项、晚(b) 为将移除 → 一键计数 1 项。
      expect(find.text('一键清除重复（1 项）'), findsOneWidget);
      expect(find.text('将移除'), findsOneWidget);
      expect(find.text('保留'), findsOneWidget);

      await tester.tap(find.text('一键清除重复（1 项）'));
      await tester.pumpAndSettle();

      // 确认对话：数量、组数、保留策略、回收站可恢复提示。
      expect(find.text('一键清除重复'), findsOneWidget);
      expect(
        find.textContaining('将移入回收站 1 项（来自 1 组）'),
        findsOneWidget,
      );
      expect(find.textContaining('每组保留 1 项'), findsOneWidget);
      expect(find.textContaining('字节完全相同，时间最有意义'), findsOneWidget);
      expect(find.textContaining('可在回收站恢复'), findsOneWidget);
      expect(find.textContaining('不会被永久删除'), findsOneWidget);

      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();

      // 走回收站软删除：保留最早项 a，移除 b；绝不走"移出相簿"。
      expect(fake.recycledIds, <String>['b']);
      expect(fake.albumRemovedIds, isEmpty);
      expect(find.text('已将 1 项移入回收站'), findsOneWidget);
      expect(find.text('查看回收站'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('取消确认对话不删除任何条目', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final _FakeLibrary fake = _FakeLibrary(<Entry>[
        _entry('a', sha: 'dup', takenAt: 1000),
        _entry('b', sha: 'dup', takenAt: 2000),
      ]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(container, const DedupPage()));
      await tester.pump();
      await tester.tap(find.text('一键清除重复（1 项）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      expect(fake.recycledIds, isEmpty);
      expect(find.text('一键清除重复（1 项）'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('点「保留这个」切换保留项后，一键清除移除原保留项', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final Entry a = _entry('a', sha: 'dup', takenAt: 1000, name: 'early.png');
      final Entry b = _entry('b', sha: 'dup', takenAt: 2000, name: 'late.png');
      final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(container, const DedupPage()));
      await tester.pump();

      // b 是将移除项 → 点它的「保留这个」。
      await tester.tap(find.text('保留这个'));
      await tester.pump();
      expect(find.text('保留'), findsOneWidget);
      expect(find.text('将移除'), findsOneWidget);

      await tester.tap(find.text('一键清除重复（1 项）'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();

      expect(fake.recycledIds, <String>['a']);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('全选组 / 清空组与一键清除并存，可只清部分组', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final _FakeLibrary fake = _FakeLibrary(<Entry>[
        _entry('a1', sha: 'x1', takenAt: 1000),
        _entry('a2', sha: 'x1', takenAt: 2000),
        _entry('b1', sha: 'x2', takenAt: 1000),
        _entry('b2', sha: 'x2', takenAt: 3000),
      ]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(container, const DedupPage()));
      await tester.pump();

      expect(find.text('发现 2 组，已默认勾选每组除保留项外的条目'), findsOneWidget);
      expect(find.text('已选 2/2 组参与一键清除'), findsOneWidget);
      expect(find.text('一键清除重复（2 项）'), findsOneWidget);

      // 清空组选择 → 一键清除无目标。
      await tester.tap(find.text('清空组'));
      await tester.pump();
      expect(find.text('已选 0/2 组参与一键清除'), findsOneWidget);
      expect(find.text('无重复可清除'), findsOneWidget);

      // 全选组恢复。
      await tester.tap(find.text('全选组'));
      await tester.pump();
      expect(find.text('已选 2/2 组参与一键清除'), findsOneWidget);
      expect(find.text('一键清除重复（2 项）'), findsOneWidget);

      // 取消第 1 组的参与勾选（组头 checkbox 是页面第一个）→ 只清第 2 组。
      await tester.tap(find.byType(Checkbox).first);
      await tester.pump();
      expect(find.text('已选 1/2 组参与一键清除'), findsOneWidget);
      expect(find.text('一键清除重复（1 项）'), findsOneWidget);

      await tester.tap(find.text('一键清除重复（1 项）'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('将移入回收站 1 项（来自 1 组）'),
        findsOneWidget,
      );
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();

      // 第 2 组保留 b1（最早）、移除 b2；第 1 组不受影响。
      expect(fake.recycledIds, <String>['b2']);
      expect(fake.albumRemovedIds, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('相簿内查重：一键清除只作用于本相簿范围', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final _FakeLibrary fake = _FakeLibrary(<Entry>[
        _entry('a1', sha: 'in-album', takenAt: 1000, albumIds: <String>['al1']),
        _entry('a2', sha: 'in-album', takenAt: 2000, albumIds: <String>['al1']),
        _entry('b1', sha: 'out-album', takenAt: 1000),
        _entry('b2', sha: 'out-album', takenAt: 2000),
      ]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(
        _wrap(
          container,
          const DedupPage(albumId: 'al1', albumName: '旅行'),
        ),
      );
      await tester.pump();

      // 只有相簿内的 1 组（相簿外重复对不出现）。
      expect(find.text('相簿：旅行'), findsOneWidget);
      expect(find.text('发现 1 组，已默认勾选每组除保留项外的条目'), findsOneWidget);
      expect(find.byType(Checkbox), findsNWidgets(2)); // 组头 1 + 项 1

      await tester.tap(find.text('一键清除重复（1 项）'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('仅处理当前相簿范围内的条目'),
        findsOneWidget,
      );
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();

      // 只清相簿内条目（保留最早 a1），相簿外重复对不动，且不走移出相簿链路。
      expect(fake.recycledIds, <String>['a2']);
      expect(fake.albumRemovedIds, isEmpty);
      expect(fake.entries.where((Entry e) => e.id.startsWith('b')).every(
        (Entry e) => !e.recycled,
      ), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('逐项删除路径保持可用（不破坏既有功能）', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final _FakeLibrary fake = _FakeLibrary(<Entry>[
        _entry('a', sha: 'dup', takenAt: 1000),
        _entry('b', sha: 'dup', takenAt: 2000),
      ]);
      final ProviderContainer container = _container(fake);
      addTearDown(container.dispose);

      await tester.pumpWidget(_wrap(container, const DedupPage()));
      await tester.pump();

      // 默认已预填 b 为将移除 → 直接用既有「删除所选」按钮。
      expect(find.text('删除所选 1 项'), findsOneWidget);
      await tester.tap(find.text('删除所选 1 项'));
      await tester.pumpAndSettle();
      expect(fake.recycledIds, <String>['b']);
      expect(find.text('已移入回收站 1 项'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
