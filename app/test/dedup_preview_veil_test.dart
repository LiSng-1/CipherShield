import 'dart:async';
import 'dart:typed_data';

import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/ui/pages/dedup_page.dart';
import 'package:cipher_shield/ui/widgets/async_thumb.dart';
import 'package:cipher_shield/ui/widgets/preview_veil.dart';
import 'package:cipher_shield/ui/widgets/veiled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _png(int seed) {
  final img.Image im = img.Image(width: 8, height: 8);
  img.fill(
    im,
    color: img.ColorRgb8(
      (seed * 37) % 256,
      (seed * 71) % 256,
      (seed * 113) % 256,
    ),
  );
  return Uint8List.fromList(img.encodePng(im));
}

Entry _entry(String id, String sha) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: '$id.png',
  plainSize: 8,
  plainSha256: sha,
  takenAt: 0,
  importedAt: 0,
  objSalt: 'salt',
  thumbRef: 't-$id',
);

/// 假库：缩略图可同步命中，或保持未命中（loadThumb 不完成）以验证占位。
class _FakeLibrary extends LibraryController {
  _FakeLibrary(this.entries, this.thumb);

  final List<Entry> entries;
  final Uint8List? thumb;
  final Completer<Uint8List?> never = Completer<Uint8List?>();

  @override
  LibraryState build() => LibraryState(loaded: true, entries: entries);

  @override
  Uint8List? peekThumb(Entry e) => thumb;

  @override
  Uint8List? readThumb(Entry e) => thumb;

  @override
  Future<Uint8List?> loadThumb(Entry e) => never.future;
}

void main() {
  testWidgets('查重页缩略图统一走 CbxThumb/PreviewVeiledImage 并跟随当前遮挡档位', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    // 内容完全重复的两条 → 同属一个查重分组，缩略图各有 Entry。
    final Entry a = _entry('a', 'same-sha');
    final Entry b = _entry('b', 'same-sha');
    final Uint8List thumb = _png(1);
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b], thumb);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.previewVeilMode = 'smear');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DedupPage()),
      ),
    );
    await tester.pump();

    // 数据仍是查重分组里的两个 Entry，缩略图委托给统一遮挡组件。
    expect(find.text('发现 1 组，已默认勾选每组除保留项外的条目'), findsOneWidget);
    expect(find.byType(CbxThumb), findsNWidgets(2));
    for (final CbxThumb t in tester.widgetList<CbxThumb>(
      find.byType(CbxThumb),
    )) {
      expect(t.veil, PreviewVeilMode.smear);
      expect(t.entry.kind, EntryKind.image);
      expect(t.entry.id, anyOf('a', 'b'));
    }
    expect(find.byType(PreviewVeiledImage), findsNWidgets(2));
    for (final PreviewVeiledImage v in tester.widgetList<PreviewVeiledImage>(
      find.byType(PreviewVeiledImage),
    )) {
      expect(v.veil, PreviewVeilMode.smear);
    }
    // 最近一次解码必须是 smear 的小纹理基准 48，而非清晰原尺寸；nearest 放大。
    List<Image> images() =>
        tester.widgetList<Image>(find.byType(Image)).toList();
    expect(images().length, 2);
    for (final Image image in images()) {
      expect(image.image, isA<ResizeImage>());
      expect((image.image as ResizeImage).width, 48);
      expect(image.filterQuality, FilterQuality.none);
    }
    // 尺寸保持 46×46。
    expect(tester.getSize(find.byType(CbxThumb).first), const Size(46, 46));
    expect(tester.getSize(find.byType(CbxThumb).last), const Size(46, 46));

    // 切到零成本档：不重新加载字节，直接按新档解码端降采样。
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.previewVeilMode = 'mosaic');
    await tester.pump();
    expect(find.byType(CbxThumb), findsNWidgets(2));
    for (final CbxThumb t in tester.widgetList<CbxThumb>(
      find.byType(CbxThumb),
    )) {
      expect(t.veil, PreviewVeilMode.mosaic);
    }
    expect(images().length, 2);
    for (final Image image in images()) {
      expect((image.image as ResizeImage).width, 16);
      expect(image.filterQuality, FilterQuality.none);
    }
    expect(find.byType(ImageFiltered), findsNothing);

    // 切到 blur：小纹理基准 128 + 高斯模糊。
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.previewVeilMode = 'blur');
    await tester.pump();
    for (final Image image in images()) {
      expect((image.image as ResizeImage).width, 128);
    }
    expect(find.byType(ImageFiltered), findsNWidgets(2));

    // 切到 off：保持原清晰解码（无 cacheWidth、low 插值），仍经同一组件。
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.previewVeilMode = 'off');
    await tester.pump();
    expect(find.byType(PreviewVeiledImage), findsNWidgets(2));
    for (final Image image in images()) {
      expect(image.image, isA<MemoryImage>());
      expect((image.image as MemoryImage).bytes, same(thumb));
      expect(image.filterQuality, FilterQuality.low);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('查重页缩略图未命中时保持原占位（46×46 文件图标）', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final Entry a = _entry('a', 'same-sha');
    final Entry b = _entry('b', 'same-sha');
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b], null);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: DedupPage()),
      ),
    );
    await tester.pump();

    expect(find.byType(CbxThumb), findsNWidgets(2));
    expect(find.byType(Image), findsNothing, reason: '未命中时不得直接显示清晰图');
    expect(find.byIcon(Icons.insert_drive_file_outlined), findsNWidgets(2));
    expect(tester.getSize(find.byType(CbxThumb).first), const Size(46, 46));
    expect(tester.getSize(find.byType(CbxThumb).last), const Size(46, 46));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
