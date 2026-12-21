import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/smart_albums.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/overlays/image_viewer.dart';
import 'package:cipher_shield/ui/pages/album_detail_page.dart';
import 'package:cipher_shield/ui/pages/smart_album_page.dart';
import 'package:cipher_shield/ui/widgets/async_thumb.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _pngBytes() {
  final img.Image im = img.Image(width: 80, height: 60);
  img.fill(im, color: img.ColorRgb8(60, 130, 210));
  return Uint8List.fromList(img.encodePng(im));
}

Directory _vaultDir() => isolatedVaultRoot;

/// 在同一保险库里导入图片/视频/文件混合条目（扩展名决定 kind；字节用有效小图，
/// 避免缩略图/解码路径的无关干扰），并写入递增的 takenAt 以固定排序。
Future<(ProviderContainer, List<Entry>)> _setupMixedLibrary(
  WidgetTester tester, {
  required List<String> names,
  required List<int> takenAt,
}) async {
  final Directory dir = _vaultDir();
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  final ImportService svc = ImportService(
    core: core,
    vaultDir: dir.path,
    handle: created.handle,
  );
  final Uint8List bytes = _pngBytes();
  final List<Entry> entries = <Entry>[];
  for (int i = 0; i < names.length; i++) {
    final Entry e = svc.importBytes(names[i], bytes);
    e.takenAt = takenAt[i];
    entries.add(e);
  }
  core.close(created.handle);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

  final ProviderContainer container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(libraryProvider);
  final bool? unlocked = await tester.runAsync<bool>(
    () => container.read(vaultControllerProvider.notifier).unlock('abcdefghij'),
  );
  expect(unlocked, isTrue);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  await container.read(libraryProvider.notifier).addImported(entries);
  return (container, entries);
}

Finder _thumbOf(Entry e) =>
    find.byWidgetPredicate((Widget w) => w is CbxThumb && w.entry.id == e.id);

void main() {
  // 每个用例独立的测试库目录（support/isolated_vault_dir.dart），用完清理。
  setUp(() => startIsolatedVault('image_viewer_mixed'));

  tearDown(endIsolatedVault);
  testWidgets('相簿详情：点击图片只把图片序列交给查看器，筛选后初始下标正确', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (
      ProviderContainer container,
      List<Entry> entries,
    ) = await _setupMixedLibrary(
      tester,
      names: <String>['a.png', 'clip.mp4', 'note.txt', 'b.png'],
      takenAt: <int>[4000, 3000, 2000, 1000],
    );
    expect(entries.map((Entry e) => e.kind).toList(), <EntryKind>[
      EntryKind.image,
      EntryKind.video,
      EntryKind.file,
      EntryKind.image,
    ]);
    final LibraryController ctl = container.read(libraryProvider.notifier);
    final Album album = await ctl.createAlbum(
      '混合相簿',
      addEntryIds: entries.map((Entry e) => e.id).toList(),
    );
    // 册内顺序按 takenAt 倒序：a.png(img)、clip.mp4、note.txt、b.png(img@下标3)。
    expect(ctl.albumEntries(album.id).map((Entry e) => e.id).toList(), <String>[
      entries[0].id,
      entries[1].id,
      entries[2].id,
      entries[3].id,
    ]);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: AlbumDetailPage(albumId: album.id)),
      ),
    );
    await tester.pump();
    final Finder target = _thumbOf(entries[3]);
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final ImageViewerOverlay overlay = tester.widget<ImageViewerOverlay>(
      find.byType(ImageViewerOverlay),
    );
    expect(overlay.entries.map((Entry e) => e.id).toList(), <String>[
      entries[0].id,
      entries[3].id,
    ], reason: '视频/文件条目不得进入图片查看器序列');
    expect(
      overlay.entries.every((Entry e) => e.kind == EntryKind.image),
      isTrue,
    );
    expect(overlay.initialIndex, 1, reason: '原下标 3 → 图片序列下标 1');
    expect(find.textContaining('2/2 ·'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('智能相簿：点击图片只把图片序列交给查看器，筛选后初始下标正确', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (
      ProviderContainer container,
      List<Entry> entries,
    ) = await _setupMixedLibrary(
      tester,
      names: <String>[
        'Screenshot_a.png',
        'Screenshot_b.mp4',
        'Screenshot_c.txt',
        'Screenshot_d.png',
      ],
      takenAt: <int>[4000, 3000, 2000, 1000],
    );
    expect(entries.map((Entry e) => e.kind).toList(), <EntryKind>[
      EntryKind.image,
      EntryKind.video,
      EntryKind.file,
      EntryKind.image,
    ]);
    // 截图智能相簿按文件名筛选、按 takenAt 倒序：a、clip、note、d（下标 3）。
    final List<Entry> filtered = filterSmartAlbum(
      container.read(libraryProvider).active,
      SmartAlbumKind.screenshots,
    );
    expect(filtered.map((Entry e) => e.id).toList(), <String>[
      entries[0].id,
      entries[1].id,
      entries[2].id,
      entries[3].id,
    ]);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: SmartAlbumPage(kind: SmartAlbumKind.screenshots),
        ),
      ),
    );
    await tester.pump();
    final Finder target = _thumbOf(entries[3]);
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final ImageViewerOverlay overlay = tester.widget<ImageViewerOverlay>(
      find.byType(ImageViewerOverlay),
    );
    expect(overlay.entries.map((Entry e) => e.id).toList(), <String>[
      entries[0].id,
      entries[3].id,
    ], reason: '视频/文件条目不得进入图片查看器序列');
    expect(
      overlay.entries.every((Entry e) => e.kind == EntryKind.image),
      isTrue,
    );
    expect(overlay.initialIndex, 1, reason: '原下标 3 → 图片序列下标 1');
    expect(find.textContaining('2/2 ·'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
