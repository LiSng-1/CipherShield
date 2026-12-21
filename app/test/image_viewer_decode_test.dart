import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/overlays/image_viewer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Entry _entry(String id, EntryKind kind, {int width = 0, int height = 0}) =>
    Entry(
      id: id,
      kind: kind,
      fileName: '$id.${kind.name}',
      plainSize: 16,
      plainSha256: 'sha-$id',
      takenAt: 1000,
      importedAt: 1000,
      objSalt: '',
      width: width,
      height: height,
    );

Directory _vaultDir() => isolatedVaultRoot;

Future<(ProviderContainer, List<Entry>)> _setupLibrary(
  WidgetTester tester, {
  int width = 80,
  int height = 60,
  int metadataWidth = 0,
  int metadataHeight = 0,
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
  final img.Image im = img.Image(width: width, height: height);
  img.fill(im, color: img.ColorRgb8(60, 130, 210));
  final Entry entry = svc.importBytes(
    'photo.png',
    Uint8List.fromList(img.encodePng(im)),
  );
  if (metadataWidth > 0 && metadataHeight > 0) {
    // 模拟“原图元数据很大”的条目（实际字节仍很小，测试不分配大图）。
    entry
      ..width = metadataWidth
      ..height = metadataHeight;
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
  await container.read(libraryProvider.notifier).addImported(<Entry>[entry]);
  return (container, <Entry>[entry]);
}

void main() {
  // 每个用例独立的测试库目录（support/isolated_vault_dir.dart），用完清理。
  setUp(() => startIsolatedVault('image_viewer_decode'));

  tearDown(endIsolatedVault);
  group('混合条目筛选（纯 helper）', () {
    final List<Entry> mixed = <Entry>[
      _entry('img-a', EntryKind.image, width: 80, height: 60),
      _entry('vid-b', EntryKind.video),
      _entry('file-c', EntryKind.file),
      _entry('img-d', EntryKind.image, width: 80, height: 60),
      _entry('img-e', EntryKind.image, width: 80, height: 60),
    ];

    test('图片查看器：只保留图片并重算当前条目下标', () {
      final ({List<Entry> entries, int index})? sel = selectViewerEntries(
        mixed,
        3,
        EntryKind.image,
      );
      expect(sel, isNotNull);
      expect(sel!.entries.map((Entry e) => e.id), <String>[
        'img-a',
        'img-d',
        'img-e',
      ]);
      expect(sel.index, 1);
      // 输入列表不被修改，仍保留视频/文件。
      expect(mixed.map((Entry e) => e.id), <String>[
        'img-a',
        'vid-b',
        'file-c',
        'img-d',
        'img-e',
      ]);
      // 第一张图片下标 0。
      expect(selectViewerEntries(mixed, 0, EntryKind.image)!.index, 0);
      // 最后一张图片。
      final ({List<Entry> entries, int index})? last = selectViewerEntries(
        mixed,
        4,
        EntryKind.image,
      );
      expect(last!.index, 2);
    });

    test('视频：只保留视频条目并重算下标', () {
      final List<Entry> videos = <Entry>[
        mixed[0],
        mixed[1],
        _entry('vid-x', EntryKind.video),
        mixed[3],
      ];
      final ({List<Entry> entries, int index})? sel = selectViewerEntries(
        videos,
        2,
        EntryKind.video,
      );
      expect(sel!.entries.map((Entry e) => e.id), <String>['vid-b', 'vid-x']);
      expect(sel.index, 1);
    });

    test('初始下标不是目标类型时退化到之前最近的同类；无同类返回 null', () {
      // 下标 2 是文件：落到之前的图片 img-a。
      final ({List<Entry> entries, int index})? fallback = selectViewerEntries(
        mixed,
        2,
        EntryKind.image,
      );
      expect(fallback!.entries.map((Entry e) => e.id), <String>[
        'img-a',
        'img-d',
        'img-e',
      ]);
      expect(fallback.index, 0);
      // 下标 1 是视频，找之前的图片 → img-a。
      expect(selectViewerEntries(mixed, 1, EntryKind.image)!.index, 0);
      // 只有图片没有视频。
      final List<Entry> imagesOnly = <Entry>[mixed[0], mixed[3]];
      expect(selectViewerEntries(imagesOnly, 0, EntryKind.video), isNull);
      expect(selectViewerEntries(const <Entry>[], 0, EntryKind.image), isNull);
    });
  });

  group('查看器解码尺寸（纯函数）', () {
    test('1080×24000 长截图：同时受高度与像素预算限制，比例保持', () {
      final ({int width, int height})? t = viewerDecodeTargetSize(
        sourceWidth: 1080,
        sourceHeight: 24000,
        maxWidth: 1000,
        maxHeight: 2000,
      );
      expect(t, isNotNull);
      expect(t!.width, 90);
      expect(t.height, 2000);
      expect(t.width * t.height, lessThanOrEqualTo(kViewerDecodeMaxPixels));
      expect(
        t.width / t.height,
        closeTo(1080 / 24000, 0.0005),
        reason: '长图必须保持宽高比，不能只限宽或拉伸',
      );
      // 不传 cacheHeight 的旧行为会把 1080×24000 解成约 1000×22222（约 89MB RGBA）。
      expect(t.height, lessThan(24000));
    });

    test('横图受宽度限制并保持比例；竖图受高度限制', () {
      final ({int width, int height})? wide = viewerDecodeTargetSize(
        sourceWidth: 4000,
        sourceHeight: 3000,
        maxWidth: 1000,
        maxHeight: 2000,
      );
      expect(<int>[wide!.width, wide.height], <int>[1000, 750]);

      final ({int width, int height})? tall = viewerDecodeTargetSize(
        sourceWidth: 3000,
        sourceHeight: 4000,
        maxWidth: 1000,
        maxHeight: 2000,
      );
      expect(<int>[tall!.width, tall.height], <int>[1000, 1333]);
    });

    test('总像素预算比宽高框更紧时按预算等比缩小', () {
      final ({int width, int height})? t = viewerDecodeTargetSize(
        sourceWidth: 4000,
        sourceHeight: 3000,
        maxWidth: 10000,
        maxHeight: 10000,
        maxPixels: 1000000,
      );
      expect(t, isNotNull);
      expect(t!.width * t.height, lessThanOrEqualTo(1000000));
      expect(t.width / t.height, closeTo(4000 / 3000, 0.002));

      // 普通 1080×2400 照片默认预算下也受限（4MP）。
      final ({int width, int height})? photo = viewerDecodeTargetSize(
        sourceWidth: 1080,
        sourceHeight: 2400,
        maxWidth: 1350,
        maxHeight: 3000,
      );
      expect(photo, isNotNull);
      expect(
        photo!.width * photo.height,
        lessThanOrEqualTo(kViewerDecodeMaxPixels),
      );
      expect(photo.width / photo.height, closeTo(1080 / 2400, 0.002));
    });

    test('缺少宽高信息返回 null，由调用方走包围盒兜底', () {
      expect(
        viewerDecodeTargetSize(
          sourceWidth: 0,
          sourceHeight: 0,
          maxWidth: 1000,
          maxHeight: 2000,
        ),
        isNull,
      );
      expect(
        viewerDecodeTargetSize(
          sourceWidth: 1080,
          sourceHeight: 0,
          maxWidth: 1000,
          maxHeight: 2000,
        ),
        isNull,
      );
      expect(
        viewerDecodeTargetSize(
          sourceWidth: 1080,
          sourceHeight: 2400,
          maxWidth: 0,
          maxHeight: 2000,
        ),
        isNull,
      );
    });

    test('小图沿用屏宽×dpr×1.25 的宽度约定（1000），高度按比例给出', () {
      final ({int width, int height})? t = viewerDecodeTargetSize(
        sourceWidth: 80,
        sourceHeight: 60,
        maxWidth: 1000,
        maxHeight: 2000,
      );
      expect(t!.width, 1000, reason: '保持现有解码宽度断言 1000 的行为');
      expect(t.height, 750);
      // 请求值可大于原图，实际解码由 ResizeImage(allowUpscaling=false) 钳制回 80×60。
      final ImageProvider<Object> provider = viewerDecodeProvider(
        Uint8List.fromList(<int>[1, 2, 3]),
        t,
      );
      expect(provider, isA<ResizeImage>());
      final ResizeImage resize = provider as ResizeImage;
      expect(resize.width, 1000);
      expect(resize.height, 750);
      expect(resize.policy, ResizeImagePolicy.fit);
      expect(resize.allowUpscaling, isFalse);
    });
  });

  group('查看器条目过滤接线', () {
    testWidgets('openImageViewer 传入混合列表：覆盖层只收到图片且初始下标映射正确', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final List<Entry> mixed = <Entry>[
        _entry('img-a', EntryKind.image, width: 80, height: 60),
        _entry('vid-b', EntryKind.video),
        _entry('img-c', EntryKind.image, width: 80, height: 60),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => Center(
                  child: TextButton(
                    onPressed: () => openImageViewer(context, mixed, 2),
                    child: const Text('打开查看器'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开查看器'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final ImageViewerOverlay overlay = tester.widget<ImageViewerOverlay>(
        find.byType(ImageViewerOverlay),
      );
      expect(overlay.entries.map((Entry e) => e.id), <String>[
        'img-a',
        'img-c',
      ]);
      expect(
        overlay.entries.every((Entry e) => e.kind == EntryKind.image),
        isTrue,
      );
      expect(overlay.initialIndex, 1);
      // 筛选后共 2 张，当前是第 2 张（原下标 2，重映射后 1）。
      expect(find.textContaining('2/2 ·'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('直接构造 ImageViewerOverlay 传入混合列表：内部同样过滤且不崩溃', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final List<Entry> mixed = <Entry>[
        _entry('vid-a', EntryKind.video),
        _entry('img-b', EntryKind.image, width: 80, height: 60),
        _entry('file-c', EntryKind.file),
        _entry('img-d', EntryKind.image, width: 80, height: 60),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ImageViewerOverlay(entries: mixed, initialIndex: 3),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('2/2 ·'), findsOneWidget);
      expect(find.text('img-d.image'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('没有图片条目时不打开空查看器、直接构造也不崩溃', (WidgetTester tester) async {
      final List<Entry> noImages = <Entry>[
        _entry('vid-a', EntryKind.video),
        _entry('file-b', EntryKind.file),
      ];
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => Center(
                  child: TextButton(
                    onPressed: () => openImageViewer(context, noImages, 0),
                    child: const Text('打开'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pump();
      expect(find.byType(ImageViewerOverlay), findsNothing);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ImageViewerOverlay(entries: noImages, initialIndex: 0),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('没有可查看的图片'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('查看器解码参数接线', () {
    testWidgets('长截图元数据：Image 解码框同时传宽高并按 fit 等比解码（height 受限）', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      // 实际字节是 80×60 小图，元数据写成 1080×24000（不分配大图）。
      final (
        ProviderContainer container,
        List<Entry> entries,
      ) = await _setupLibrary(
        tester,
        metadataWidth: 1080,
        metadataHeight: 24000,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ImageViewerOverlay(entries: entries, initialIndex: 0),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final Image image = tester.widget<Image>(find.byType(Image));
      expect(image.image, isA<ResizeImage>());
      final ResizeImage resize = image.image as ResizeImage;
      expect(resize.width, 90);
      expect(resize.height, 2000);
      expect(resize.policy, ResizeImagePolicy.fit);
      expect(resize.allowUpscaling, isFalse);
      expect(
        resize.width! * resize.height!,
        lessThanOrEqualTo(kViewerDecodeMaxPixels),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('条目缺少宽高信息：退回屏幕包围盒兜底（仍同时限宽高、保持 fit）', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (ProviderContainer container, List<Entry> entries) =
          await _setupLibrary(tester);
      final Entry entry = entries.single;
      expect(<int>[entry.width, entry.height], <int>[80, 60]);
      // 清空尺寸元数据，模拟旧索引/导入失败缺少宽高的条目。
      entry
        ..width = 0
        ..height = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ImageViewerOverlay(entries: entries, initialIndex: 0),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final Image image = tester.widget<Image>(find.byType(Image));
      final ResizeImage resize = image.image as ResizeImage;
      // 屏幕 400×800 逻辑 @2x ×1.25 → 1000×2000 包围盒。
      expect(resize.width, 1000);
      expect(resize.height, 2000);
      expect(resize.policy, ResizeImagePolicy.fit);
      expect(resize.allowUpscaling, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('有尺寸的普通小图：解码宽度仍为 1000（不回归现有断言）', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final (ProviderContainer container, List<Entry> entries) =
          await _setupLibrary(tester);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ImageViewerOverlay(entries: entries, initialIndex: 0),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final Image image = tester.widget<Image>(find.byType(Image));
      final ResizeImage resize = image.image as ResizeImage;
      expect(resize.width, 1000);
      expect(resize.height, 750);
      expect(resize.policy, ResizeImagePolicy.fit);
      expect(image.filterQuality, FilterQuality.low);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
