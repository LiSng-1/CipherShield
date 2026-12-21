import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/overlays/image_viewer.dart';
import 'package:cipher_shield/ui/widgets/async_thumb.dart';
import 'package:cipher_shield/ui/widgets/preview_veil.dart';
import 'package:cipher_shield/ui/widgets/veiled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

/// 预览遮挡三档接线（C11）：
/// ① 网格缩略图 CbxThumb 三档渲染（mosaic=解码端马赛克 16/none、blur=128+σ、off=现状）；
/// ② 查看器按住显形/松开复原；
/// ③ veil=off 全部现状回归（含 legacy `blur: true` 兼容映射）。
Directory _vaultDir() => isolatedVaultRoot;

Future<(ProviderContainer, List<Entry>)> _setupLibrary(
  WidgetTester tester, {
  int images = 2,
}) async {
  final Directory dir = _vaultDir()..createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  final ImportService svc = ImportService(
    core: core,
    vaultDir: dir.path,
    handle: created.handle,
  );
  final List<Entry> entries = <Entry>[];
  for (int i = 0; i < images; i++) {
    final img.Image im = img.Image(width: 80, height: 60);
    img.fill(im, color: img.ColorRgb8(30 + i * 80, 100, 200));
    entries.add(
      svc.importBytes('photo$i.png', Uint8List.fromList(img.encodePng(im))),
    );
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

/// 等待缩略图字节进入内存缓存后渲染 CbxThumb。
Future<void> _pumpThumb(
  WidgetTester tester,
  ProviderContainer container,
  Entry entry,
  Widget thumb,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(body: SizedBox(width: 100, height: 100, child: thumb)),
      ),
    ),
  );
  final LibraryController lib = container.read(libraryProvider.notifier);
  for (int i = 0; i < 100 && lib.peekThumb(entry) == null; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(lib.peekThumb(entry), isNotNull, reason: '缩略图应已解出');
  await tester.pump();
}

Image _imageOf(WidgetTester tester) => tester.widget<Image>(find.byType(Image));

int? _decodeWidthOf(WidgetTester tester) =>
    (_imageOf(tester).image as ResizeImage).width;

void main() {
  setUp(() {
    startIsolatedVault('preview_veil');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  testWidgets('① CbxThumb veil=mosaic：解码端马赛克（cacheWidth 16 + none）', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(
        entry: entries.first,
        veil: PreviewVeilMode.mosaic,
        cacheWidth: 300,
      ),
    );
    expect(_decodeWidthOf(tester), 16, reason: '马赛克必须把解码宽度降到 16');
    expect(_imageOf(tester).filterQuality, FilterQuality.none);
    expect(
      find.byType(ImageFiltered),
      findsNothing,
      reason: '马赛克走解码端，不得包 ImageFilter',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('① CbxThumb veil=mosaicSoft：软边解码端马赛克（16 + low）', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(
        entry: entries.first,
        veil: PreviewVeilMode.mosaicSoft,
        cacheWidth: 300,
      ),
    );
    expect(_decodeWidthOf(tester), 16, reason: '软边马赛克同样降到 16');
    expect(_imageOf(tester).filterQuality, FilterQuality.low);
    expect(find.byType(ImageFiltered), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('① CbxThumb veil=block：色块化（10 + none）', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(
        entry: entries.first,
        veil: PreviewVeilMode.block,
        cacheWidth: 300,
      ),
    );
    expect(_decodeWidthOf(tester), 10, reason: '色块化降到更小的 10');
    expect(_imageOf(tester).filterQuality, FilterQuality.none);
    expect(find.byType(ImageFiltered), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('① CbxThumb veil=smear：走一次性后处理遮挡，不包 ImageFilter', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(
        entry: entries.first,
        veil: PreviewVeilMode.smear,
        cacheWidth: 300,
      ),
    );
    expect(find.byType(PreviewVeiledImage), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(
      find.byType(ImageFiltered),
      findsNothing,
      reason: '涂抹走后处理，不包 ImageFilter',
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('① CbxThumb veil=blur：小纹理 128 + σ 模糊', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(
        entry: entries.first,
        veil: PreviewVeilMode.blur,
        cacheWidth: 300,
      ),
    );
    expect(_decodeWidthOf(tester), 128, reason: '模糊档先把纹理降到 128');
    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('① CbxThumb veil=off：与现状完全一致（原 cacheWidth、无遮挡）', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(entry: entries.first, cacheWidth: 300),
    );
    expect(_decodeWidthOf(tester), 300, reason: 'off 时保持调用点 cacheWidth 现状');
    expect(_imageOf(tester).filterQuality, FilterQuality.low);
    expect(find.byType(ImageFiltered), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('③ legacy `blur: true` 兼容映射到 blur 档（不破坏旧调用）', (
    WidgetTester tester,
  ) async {
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester);
    await _pumpThumb(
      tester,
      container,
      entries.first,
      CbxThumb(entry: entries.first, blur: true, blurSigma: 10),
    );
    expect(_decodeWidthOf(tester), 128);
    expect(find.byType(ImageFiltered), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('② 查看器 veil=mosaic：点开清晰（点开不马赛克），长按=操作面板', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester, images: 1);
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.previewVeilMode = 'mosaic');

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

    // 防预览遮挡只作用于列表缩略图：点开内容不做马赛克，清晰原图正常解码。
    expect(_decodeWidthOf(tester), 1000, reason: '点开清晰，不做降采样遮挡');
    expect(_imageOf(tester).filterQuality, FilterQuality.low);
    expect(find.byType(ImageFiltered), findsNothing, reason: '点开不遮挡');

    // 长按 = 操作面板（点开无遮挡，无需显形）。
    final Offset center = tester.getCenter(find.byType(ImageViewerOverlay));
    final TestGesture gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('移入回收站'), findsOneWidget, reason: '点开清晰，长按打开操作面板');
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('② 查看器各档点开清晰：不遮挡、占满视口（点开不马赛克）', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester, images: 1);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ImageViewerOverlay(entries: entries, initialIndex: 0),
        ),
      ),
    );
    await tester.pump();

    for (final PreviewVeilMode mode in <PreviewVeilMode>[
      PreviewVeilMode.mosaic,
      PreviewVeilMode.mosaicSoft,
      PreviewVeilMode.block,
      PreviewVeilMode.blur,
    ]) {
      await container
          .read(settingsProvider.notifier)
          .set(
            (AppSettings s) => s.previewVeilMode = previewVeilModeToJson(mode),
          );
      await tester.pump();
      // 点开内容恒清晰：正常解码宽度（1000），不按档位降采样、不遮挡。
      expect(
        _decodeWidthOf(tester),
        1000,
        reason: '${mode.name} 点开仍清晰，不做降采样遮挡',
      );
      expect(
        find.byType(ImageFiltered),
        findsNothing,
        reason: '${mode.name} 点开不遮挡',
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('② 查看器 veil=blur：点开清晰（点开不马赛克），长按=操作面板', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester, images: 1);
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.previewVeilMode = 'blur');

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

    // 点开内容不做模糊：清晰原图正常解码，无 ImageFilter。
    expect(_decodeWidthOf(tester), 1000, reason: '点开清晰，不做小纹理模糊');
    expect(find.byType(ImageFiltered), findsNothing, reason: '点开不模糊');

    // 长按 = 操作面板。
    final Offset center = tester.getCenter(find.byType(ImageViewerOverlay));
    final TestGesture gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('移入回收站'), findsOneWidget, reason: '点开清晰，长按打开操作面板');
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('③ 查看器 veil=off 现状回归：无遮挡，长按仍打开操作面板', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final (ProviderContainer container, List<Entry> entries) =
        await _setupLibrary(tester, images: 1);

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

    // 现状渲染：正常解码宽度、无模糊、无降采样遮挡。
    expect(_decodeWidthOf(tester), 1000);
    expect(_imageOf(tester).filterQuality, FilterQuality.low);
    expect(find.byType(ImageFiltered), findsNothing);

    // 长按 = 操作面板（E9 现状语义不回归）。
    final Offset center = tester.getCenter(find.byType(ImageViewerOverlay));
    final TestGesture gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('移入回收站'), findsOneWidget, reason: 'veil=off 长按仍应打开操作面板');
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
  });
}
