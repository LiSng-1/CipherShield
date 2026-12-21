import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/widgets/async_thumb.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

Directory _vaultDir() => isolatedVaultRoot;

void main() {
  setUp(() {
    startIsolatedVault('async_thumb');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  testWidgets('CbxThumb 首帧占位、异步解密后就地显示图片', (WidgetTester tester) async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final img.Image im = img.Image(width: 120, height: 90);
    img.fill(im, color: img.ColorRgb8(40, 120, 220));
    final ImportService svc = ImportService(
      core: core,
      vaultDir: dir.path,
      handle: created.handle,
    );
    final Entry entry = svc.importBytes(
      'photo.png',
      Uint8List.fromList(img.encodePng(im)),
    );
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
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await container.read(libraryProvider.notifier).addImported(<Entry>[entry]);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 100,
              height: 100,
              child: CbxThumb(entry: entry),
            ),
          ),
        ),
      ),
    );
    // 首帧只读缓存（未命中）→ 占位图标，不做同步文件读/解密。
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    expect(find.byType(Image), findsNothing);

    final LibraryController lib = container.read(libraryProvider.notifier);
    for (int i = 0; i < 100 && lib.peekThumb(entry) == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pump();
    expect(lib.peekThumb(entry), isNotNull);
    expect(find.byType(Image), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('loadThumb 合并并发请求并命中内存缓存', () async {
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final img.Image im = img.Image(width: 64, height: 64);
    img.fill(im, color: img.ColorRgb8(20, 80, 160));
    final ImportService svc = ImportService(
      core: core,
      vaultDir: dir.path,
      handle: created.handle,
    );
    final Entry entry = svc.importBytes(
      'a.png',
      Uint8List.fromList(img.encodePng(im)),
    );
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(libraryProvider);
    final bool unlocked = await container
        .read(vaultControllerProvider.notifier)
        .unlock('abcdefghij');
    expect(unlocked, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await container.read(libraryProvider.notifier).addImported(<Entry>[entry]);
    final LibraryController lib = container.read(libraryProvider.notifier);
    expect(lib.peekThumb(entry), isNull);
    final Future<Uint8List?> a = lib.loadThumb(entry);
    final Future<Uint8List?> b = lib.loadThumb(entry);
    expect(identical(a, b), isTrue, reason: '同一条目并发加载必须合并');
    final Uint8List bytes = (await a)!;
    expect(identical(lib.peekThumb(entry), bytes), isTrue);
    final Future<Uint8List?> c = lib.loadThumb(entry);
    expect(await c, same(bytes));
  });
}
