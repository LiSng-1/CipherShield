import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/pages/image_editor_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

Uint8List _testImage() {
  final img.Image im = img.Image(width: 120, height: 80);
  for (int y = 0; y < 80; y++) {
    for (int x = 0; x < 120; x++) {
      im.setPixelRgba(x, y, 30 + x * 2, 60 + y * 2, 190, 255);
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

Entry _entry(Uint8List bytes, {String name = 'photo.png'}) => Entry(
  id: 'ent-editor-source',
  kind: EntryKind.image,
  fileName: name,
  plainSize: bytes.length,
  plainSha256: 'source-sha',
  takenAt: 1000,
  importedAt: 1000,
  objSalt: '',
);

Future<void> _waitUntil(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 400,
  String reason = 'condition',
}) async {
  for (int i = 0; i < attempts; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 16));
    if (condition()) return;
  }
  fail('等待超时：$reason');
}

void main() {
  setUp(() => startIsolatedVault('image_editor_page'));

  tearDown(endIsolatedVault);

  testWidgets('编辑器：加载预览、旋转撤销/重做、滤镜、裁剪、涂鸦与放弃确认', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Uint8List bytes = _testImage();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ImageEditorPage(entry: _entry(bytes), originalBytes: bytes),
        ),
      ),
    );
    await _waitUntil(
      tester,
      () => find
          .byKey(const ValueKey<String>('editor.image'))
          .evaluate()
          .isNotEmpty,
      reason: '初始预览',
    );
    for (final String label in <String>['调整', '滤镜', '裁剪', '涂鸦', '旋转']) {
      expect(find.text(label), findsWidgets);
    }
    final Finder undo = find.byKey(const ValueKey<String>('editor.undo'));
    final Finder redo = find.byKey(const ValueKey<String>('editor.redo'));
    final Finder save = find.byKey(const ValueKey<String>('editor.save'));
    expect(tester.widget<IconButton>(undo).onPressed, isNull);
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    // 旋转并等待后台预览完成；撤销/重做可用。
    await tester.tap(
      find.byKey(const ValueKey<String>('editor.tool.transform')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('editor.transform.rotateRight')),
    );
    await tester.pump();
    await _waitUntil(
      tester,
      () =>
          tester.widget<IconButton>(undo).onPressed != null &&
          tester.widget<FilledButton>(save).onPressed != null,
      reason: '旋转预览',
    );
    await tester.tap(undo);
    await tester.pump();
    expect(tester.widget<IconButton>(undo).onPressed, isNull);
    expect(tester.widget<IconButton>(redo).onPressed, isNotNull);
    await tester.tap(redo);
    await tester.pump();
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);

    // 滤镜切换立即反映在预览层并写入历史。
    await tester.tap(find.byKey(const ValueKey<String>('editor.tool.filter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('editor.filter.mono')));
    await tester.pump();
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);

    // 裁剪：选 1:1 比例并应用，返回主工具区且产生新历史节点。
    await tester.tap(find.byKey(const ValueKey<String>('editor.tool.crop')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('editor.crop.canvas')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('editor.crop.ratio.1:1')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('editor.crop.apply')));
    await tester.pump();
    await _waitUntil(
      tester,
      () =>
          find
              .byKey(const ValueKey<String>('editor.crop.canvas'))
              .evaluate()
              .isEmpty &&
          tester.widget<FilledButton>(save).onPressed != null,
      reason: '裁剪预览',
    );

    // 涂鸦：拖动完成一笔，渲染完成前禁用保存，完成后恢复。
    await tester.tap(find.byKey(const ValueKey<String>('editor.tool.draw')));
    await tester.pump();
    final Finder canvas = find.byKey(
      const ValueKey<String>('editor.draw.canvas'),
    );
    expect(canvas, findsOneWidget);
    final Offset center = tester.getCenter(canvas);
    await tester.dragFrom(center - const Offset(30, 15), const Offset(60, 30));
    await _waitUntil(
      tester,
      () =>
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          tester.widget<IconButton>(undo).onPressed != null &&
          tester.widget<FilledButton>(save).onPressed != null,
      reason: '涂鸦预览',
    );

    // 有未保存修改时返回需确认；可继续编辑。
    await tester.tap(find.byKey(const ValueKey<String>('editor.back')));
    await tester.pumpAndSettle();
    expect(find.text('放弃此次编辑？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(ImageEditorPage), findsOneWidget);
  });

  testWidgets('编辑器保存：生成新的加密副本并保留原图与相簿归属', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Directory dir = isolatedVaultRoot;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);

    final Uint8List sourceBytes = _testImage();
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: dir.path,
      handle: created.handle,
    );
    final Entry source = svc.importBytes('photo.png', sourceBytes)
      ..favorite = true
      ..note = 'keep-note'
      ..albumIds.add('alb-keep');
    final Uint8List plain = svc.readObject(source);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(libraryProvider);
    final bool? unlocked = await tester.runAsync<bool>(
      () =>
          container.read(vaultControllerProvider.notifier).unlock('abcdefghij'),
    );
    expect(unlocked, isTrue);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await container.read(libraryProvider.notifier).addImported(<Entry>[source]);

    Entry? edited;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: TextButton(
                  onPressed: () async {
                    edited = await openImageEditor(
                      context,
                      entry: source,
                      bytes: plain,
                    );
                  },
                  child: const Text('打开编辑器'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开编辑器'));
    // 编辑器加载态含不确定进度环，不能 pumpAndSettle；只推进路由入场动画。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await _waitUntil(
      tester,
      () => find
          .byKey(const ValueKey<String>('editor.image'))
          .evaluate()
          .isNotEmpty,
      reason: '打开编辑器预览',
    );

    // 施加旋转与黑白滤镜后保存。
    await tester.tap(
      find.byKey(const ValueKey<String>('editor.tool.transform')),
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('editor.transform.rotateRight')),
    );
    await tester.pump();
    await _waitUntil(
      tester,
      () =>
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          tester
                  .widget<FilledButton>(
                    find.byKey(const ValueKey<String>('editor.save')),
                  )
                  .onPressed !=
              null,
      reason: '旋转完成',
    );
    await tester.tap(find.byKey(const ValueKey<String>('editor.tool.filter')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('editor.filter.mono')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('editor.save')));
    await tester.pump();
    await _waitUntil(
      tester,
      () => edited != null,
      attempts: 1200,
      reason: '保存编辑副本',
    );
    await tester.pumpAndSettle();
    expect(edited, isNotNull);
    expect(edited!.fileName, 'photo_edited.png');
    expect(edited!.favorite, isTrue);
    expect(edited!.note, 'keep-note');
    expect(edited!.albumIds, <String>['alb-keep']);
    expect(edited!.id, isNot(source.id));
    final List<Entry> entries = container.read(libraryProvider).entries;
    expect(
      entries.map((Entry e) => e.id),
      containsAll(<String>[source.id, edited!.id]),
    );

    final LibraryController lib = container.read(libraryProvider.notifier);
    final Uint8List? originalAfter = lib.readObject(source);
    final Uint8List? editedAfter = lib.readObject(edited!);
    expect(originalAfter, sourceBytes, reason: '原图加密对象不应被覆盖');
    expect(editedAfter, isNotNull);
    expect(editedAfter, isNot(sourceBytes));
    final img.Image editedImage = img.decodePng(editedAfter!)!;
    expect(<int>[editedImage.width, editedImage.height], <int>[80, 120]);
    final img.Pixel p = editedImage.getPixel(20, 30);
    expect((p.r - p.g).abs(), lessThanOrEqualTo(1));
    expect((p.g - p.b).abs(), lessThanOrEqualTo(1));
    expect(edited!.thumbRef, isNotNull);
  });
}
