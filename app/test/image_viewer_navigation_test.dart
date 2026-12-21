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
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

Directory _vaultDir() => isolatedVaultRoot;

void main() {
  setUp(() => startIsolatedVault('image_viewer_nav'));

  tearDown(endIsolatedVault);

  testWidgets('查看器：箭头/内容区横滑/点按两侧翻页，边缘起手不抢系统返回', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    final ImportService svc = ImportService(
      core: core,
      vaultDir: dir.path,
      handle: created.handle,
    );
    final List<Entry> entries = <Entry>[];
    for (int i = 0; i < 2; i++) {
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
      () =>
          container.read(vaultControllerProvider.notifier).unlock('abcdefghij'),
    );
    expect(unlocked, isTrue);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await container.read(libraryProvider.notifier).addImported(entries);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: ImageViewerOverlay(entries: entries, initialIndex: 0),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('1/2 ·'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('viewer.next')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('viewer.edit')), findsOneWidget);

    // 箭头按钮（chrome 可见时）可靠翻页。
    await tester.tap(find.byKey(const ValueKey<String>('viewer.next')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2/2 ·'), findsOneWidget);

    // 收起 chrome 后，点按左侧 28% 区域翻回上一张。
    final Offset center = tester.getCenter(find.byType(ImageViewerOverlay));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey<String>('viewer.next')),
      findsNothing,
      reason: '单击画面中心应收起 chrome（箭头随之隐藏）',
    );
    await tester.tapAt(Offset(center.dx * 0.15, center.dy));
    // 单击需等双击超时（约 300ms）后才派发 onTapUp。
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('1/2 ·'), findsOneWidget);
    // 翻页后 onPageChanged 会重新显示 chrome（箭头恢复可见）。
    expect(find.byKey(const ValueKey<String>('viewer.next')), findsOneWidget);

    // 从内容区横滑可翻页（不再需要从系统边缘起手）。
    await tester.dragFrom(
      Offset(center.dx + 60, center.dy),
      const Offset(-140, 0),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('2/2 ·'), findsOneWidget);

    // 从屏幕边缘 guard 内起手横滑：本页不抢作翻页（留给系统返回）。
    final double w =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    await tester.dragFrom(Offset(w - 6, center.dy), const Offset(-160, 0));
    await tester.pumpAndSettle();
    expect(find.textContaining('2/2 ·'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
