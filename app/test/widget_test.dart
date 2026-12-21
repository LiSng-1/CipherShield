import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:cipher_shield/ui/overlays/image_viewer.dart';
import 'package:cipher_shield/ui/widgets/change_password_sheet.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

import 'support/isolated_vault_dir.dart';

Directory _vaultDir() => isolatedVaultRoot;

Future<void> _settle(WidgetTester tester, {int ms = 120}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump();
  // 诱饵库/真实库的解锁现在包含真实文件 IO（在 fake-async 测试里必须通过 runAsync
  // 推进），同时还要等待 190ms Tab 动效/底部导航收敛；逐步推进而不是只等一次。
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 8));
  while (tester.binding.hasScheduledFrame &&
      DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

void main() {
  setUp(() {
    startIsolatedVault('widget');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  testWidgets('fresh start -> setup wizard 3 steps -> create vault -> shell', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await _settle(tester);
    expect(find.text('设置主密码'), findsOneWidget);

    // 秘密输入框走 SecretField（手机原生输入法）；测试环境 ImeGuard 放行
    await tester.enterText(
      find.byKey(const ValueKey('secret.setup.pw')),
      'initial-pass-123',
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('secret.setup.pw2')),
      'initial-pass-123',
    );
    await tester.pump();
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('保存恢复密钥'), findsOneWidget);
    // recovery key from Rust CSPRNG: 8 groups of 8 hex
    expect(
      find.textContaining(RegExp(r'^[0-9A-F]{8}(-[0-9A-F]{8}){7}$')),
      findsOneWidget,
    );

    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.ensureVisible(find.text('下一步'));
    await tester.tap(find.text('下一步'));
    await tester.pumpAndSettle();
    expect(find.text('密钥派生强度'), findsOneWidget);

    // 选低配档（测试提速），完成创建 → 真实 Argon2id + vault.meta 落盘
    await tester.tap(find.text('低配档'));
    await tester.pump();
    await tester.tap(find.text('完成创建'));
    await _settle(tester, ms: 400);
    expect(find.text('图片'), findsWidgets);
    expect(File('${_vaultDir().path}/vault.meta').existsSync(), isTrue);
    final String meta = File('${_vaultDir().path}/vault.meta')
        .readAsStringSync();
    expect(meta, contains('recovery_slot'));
    expect(meta, isNot(contains('initial-pass-123')));
  });

  testWidgets(
    'seeded vault: wrong password stays locked, correct unlocks; change password; lock tile re-locks',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      // 预置一个低档位真实保险箱（密码 abcdefghij）
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      expect(find.text('输入主密码'), findsOneWidget);

      // 输入错误密码（SecretField + 原生输入法通道）
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'xxxxxxxxxx',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 300);
      expect(find.text('密码错误'), findsOneWidget);

      // 输入正确密码
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 400);
      expect(find.text('图片'), findsWidgets);

      // 设置 Tab -> 修改主密码（App 内改密；公开类 ChangePasswordSheet，独有成果移植）
      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      expect(find.text('外观'), findsOneWidget);
      // 设置已改为分类二级页：「修改主密码」在「安全」页。
      await tester.tap(find.text('安全').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('修改主密码'));
      await tester.tap(find.text('修改主密码'));
      await tester.pumpAndSettle();
      expect(find.byType(ChangePasswordSheet), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('secret.change.old')),
        'wrongwrong1',
      );
      await tester.enterText(
        find.byKey(const ValueKey('secret.change.new')),
        'newpassword1',
      );
      await tester.enterText(
        find.byKey(const ValueKey('secret.change.confirm')),
        'newpassword1',
      );
      await tester.pump();
      await tester.tap(find.text('确认修改'));
      await _settle(tester, ms: 300);
      expect(find.text('原密码错误'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('secret.change.old')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('确认修改'));
      await _settle(tester, ms: 300);
      expect(find.text('主密码已修改'), findsOneWidget);
      // 弹层已关闭，设置入口仍在
      expect(find.byType(ChangePasswordSheet), findsNothing);
      expect(find.text('修改主密码'), findsOneWidget);

      // 立即锁定 -> 回到锁屏
      await tester.ensureVisible(find.text('立即锁定'));
      await tester.tap(find.text('立即锁定'));
      await tester.pumpAndSettle();
      expect(find.text('输入主密码'), findsOneWidget);
    },
  );

  testWidgets(
    'lock page has no passwordless biometric entry; recovery link navigates',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      expect(find.byIcon(Icons.fingerprint), findsNothing);
      await tester.ensureVisible(find.text('用恢复密钥恢复'));
      await tester.tap(find.text('用恢复密钥恢复'));
      await tester.pumpAndSettle();
      expect(find.text('恢复密钥恢复'), findsOneWidget);
    },
  );

  testWidgets(
    'shell: sheets (ViewScope) + albums overlay open without assertion',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 400);
      expect(find.text('图片'), findsWidgets);

      // 导入弹层（showDsSheet 依赖 ViewScope）
      await tester.tap(find.text('导入数据'));
      await tester.pumpAndSettle();
      expect(find.text('选择照片/视频（推荐）'), findsOneWidget);
      expect(find.text('扫描导入目录'), findsOneWidget);
      expect(find.text('选择系统文件夹（SAF）'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // 相簿总览 -> 新建相簿 -> 册内视图
      await tester.tap(find.text('相簿'));
      await tester.pumpAndSettle();
      expect(find.text('还没有相簿'), findsOneWidget);
      await tester.tap(find.text('新建相簿').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(g.GlassTextField).last, '测试相簿');
      await tester.tap(find.text('创建'));
      await tester.pumpAndSettle();
      expect(find.text('测试相簿'), findsOneWidget);

      await tester.tap(find.text('测试相簿'));
      await tester.pumpAndSettle();
      expect(find.textContaining('相簿 › 测试相簿'), findsOneWidget);
      expect(find.text('相簿里还没有内容'), findsOneWidget);
    },
  );

  testWidgets('sort sheet (C5) and smart album page (C8) work', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('secret.lock')),
      'abcdefghij',
    );
    await tester.pump();
    await tester.tap(find.text('解锁'));
    await _settle(tester, ms: 400);
    expect(find.text('图片'), findsWidgets);

    // C5 排序面板
    await tester.tap(find.byIcon(Icons.sort_rounded));
    await tester.pumpAndSettle();
    // 顶部命令条本身也有“排序”胶囊按钮，这里以弹层独有的“字段”标题判断开关。
    expect(find.text('字段'), findsOneWidget);
    await tester.tap(find.text('名称'));
    await tester.pumpAndSettle();
    expect(find.text('字段'), findsNothing);

    await tester.tap(find.byIcon(Icons.sort_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('升序'));
    await tester.pumpAndSettle();
    expect(find.text('字段'), findsNothing);

    // C8 智能相簿
    await tester.tap(find.text('相簿'));
    await tester.pumpAndSettle();
    expect(find.text('智能相簿'), findsOneWidget);
    expect(find.text('最近30天'), findsOneWidget);
    await tester.tap(find.text('截图'));
    await tester.pumpAndSettle();
    expect(find.text('智能相簿 · 截图'), findsOneWidget);
    expect(find.text('没有匹配的条目'), findsOneWidget);
  });

  testWidgets(
    'media grid is lazily built: 40 entries only build visible tiles',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      final int now = DateTime.now().millisecondsSinceEpoch;
      final List<Entry> entries = <Entry>[
        for (int i = 0; i < 40; i++)
          Entry(
            id: 'ent-$i',
            kind: EntryKind.image,
            fileName: 'img-$i.jpg',
            plainSize: 1000,
            plainSha256: 'sha-$i',
            takenAt: now - i * 1000,
            importedAt: now,
            objSalt: '',
          ),
      ];
      final Uint8List plain = Uint8List.fromList(
        utf8.encode(jsonEncode(VaultIndex(entries: entries).toJson())),
      );
      File('${dir.path}/index.enc')
          .writeAsBytesSync(core.encryptIndex(created.handle, plain));
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
      core.close(created.handle);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 400);
      expect(find.textContaining('40 项 ·'), findsOneWidget);
      // 无缩略图条目用 image_outlined 占位图标；旧实现（整列 shrinkWrap GridView）
      // 会一次挂起全部 40 格，sliver 懒构建只挂载视口附近的一屏左右。
      final int builtTiles = find
          .byIcon(Icons.image_outlined)
          .evaluate()
          .length;
      expect(builtTiles, greaterThan(0));
      expect(builtTiles, lessThan(40));

      // 向下滚动时顶部标题/搜索/分类分段隐藏（最终只留底部 Tab）。
      expect(find.textContaining('搜索图片文件名'), findsOneWidget);
      final Finder grid = find.byType(CustomScrollView).first;
      await tester.drag(grid, const Offset(0, -420));
      await tester.pumpAndSettle();
      expect(find.textContaining('搜索图片文件名'), findsNothing);
      expect(find.byIcon(Icons.sort_rounded), findsNothing);
      // 回到顶部时顶部区域恢复。
      await tester.drag(grid, const Offset(0, 420));
      await tester.pumpAndSettle();
      expect(find.textContaining('搜索图片文件名'), findsOneWidget);
    },
  );

  testWidgets(
    'image viewer: top chrome overlay does not block tap/double-tap gestures',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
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

      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(libraryProvider);
      // 解锁现在会先经过一次异步 Keystore 完整性校验；testWidgets 的 FakeAsync
      // 下需要 runAsync 让平台通道的消息完成。
      final bool? unlocked = await tester.runAsync<bool>(
        () => container
            .read(vaultControllerProvider.notifier)
            .unlock('abcdefghij'),
      );
      expect(unlocked, isTrue);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await container.read(libraryProvider.notifier).addImported(<Entry>[
        entry,
      ]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ImageViewerOverlay(entries: <Entry>[entry], initialIndex: 0),
          ),
        ),
      );
      await tester.pump();
      final Finder chromeOpacity = find.ancestor(
        of: find.textContaining('1/1 ·'),
        matching: find.byType(AnimatedOpacity),
      );
      expect(tester.widget<AnimatedOpacity>(chromeOpacity.first).opacity, 1.0);

      final Offset center = tester.getCenter(find.byType(ImageViewerOverlay));
      // 单击：等双击超时后 onTap 才派发，再走完 140ms chrome 淡出。
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<AnimatedOpacity>(chromeOpacity.first).opacity, 0.0);

      // 双击放大到 2.5x：检查缩放矩阵生效（旧实现被全屏渐变层挡住时为 1x）。
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
      final Iterable<Transform> transforms = tester.widgetList<Transform>(
        find.byType(Transform),
      );
      expect(
        transforms.any((Transform t) => t.transform.getMaxScaleOnAxis() > 1.5),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'settings numeric value opens an option sheet instead of cycling',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 400);

      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      // 设置首页新增：安全状态评分卡 + 运行内存卡。
      expect(find.text('安全状态'), findsOneWidget);
      expect(find.text('运行内存'), findsOneWidget);
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      expect(find.text('3 列'), findsOneWidget);
      await tester.tap(find.text('网格列数'));
      await tester.pumpAndSettle();
      // 弹层明确列出全部候选（当前项带勾），不是点击即轮询。
      expect(find.text('2 列'), findsOneWidget);
      expect(find.text('3 列'), findsNWidgets(2));
      expect(find.text('4 列'), findsOneWidget);
      await tester.tap(find.text('4 列'));
      await tester.pumpAndSettle();
      expect(find.text('4 列'), findsOneWidget);

      // 液态玻璃档位：轻量（默认）/完整 可在外观页切换，并写回设置。
      expect(find.text('液态玻璃'), findsOneWidget);
      expect(find.text('轻量'), findsOneWidget);
      await tester.tap(find.text('液态玻璃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完整').last);
      await tester.pumpAndSettle();
      final ProviderContainer settings = ProviderScope.containerOf(
        tester.element(find.text('液态玻璃')),
      );
      expect(settings.read(settingsProvider).glassStyle, 'full');
      expect(find.text('完整'), findsOneWidget);
      await tester.tap(find.text('液态玻璃'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('轻量').last);
      await tester.pumpAndSettle();
      expect(settings.read(settingsProvider).glassStyle, 'lite');
    },
  );

  testWidgets(
    'selection mode uses compact batch bar without overflow at 360dp',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      final int now = DateTime.now().millisecondsSinceEpoch;
      final List<Entry> entries = <Entry>[
        for (int i = 0; i < 12; i++)
          Entry(
            id: 'ent-$i',
            kind: EntryKind.image,
            fileName: 'img-$i.jpg',
            plainSize: 1000,
            plainSha256: 'sha-$i',
            takenAt: now - i * 1000,
            importedAt: now,
            objSalt: '',
          ),
      ];
      final Uint8List plain = Uint8List.fromList(
        utf8.encode(jsonEncode(VaultIndex(entries: entries).toJson())),
      );
      File('${dir.path}/index.enc')
          .writeAsBytesSync(core.encryptIndex(created.handle, plain));
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
      core.close(created.handle);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      await _settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 400);
      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      expect(find.text('已选 0 项'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.image_outlined).first);
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      expect(find.text('收藏'), findsWidgets);
      expect(find.text('移入回收站'), findsWidgets);
      expect(find.text('退出'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tab switch animation keeps tab state (search text survives)', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Directory dir = _vaultDir()..createSync(recursive: true);
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    core.close(created.handle);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

    await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
    await _settle(tester);
    await tester.enterText(
      find.byKey(const ValueKey('secret.lock')),
      'abcdefghij',
    );
    await tester.pump();
    await tester.tap(find.text('解锁'));
    await _settle(tester, ms: 400);

    await tester.enterText(find.byType(g.GlassTextField).first, 'keep-me');
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'keep-me',
    );
    await tester.tap(find.text('视频').last, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // 叠加淡化过渡：旧页淡出、新页淡入，两页同在；无纯背景 scrim（消除闪烁）。
    expect(find.textContaining('搜索图片文件名'), findsOneWidget);
    expect(find.textContaining('搜索视频文件名'), findsOneWidget);
    expect(find.byKey(const ValueKey('tab.scrim')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.textContaining('搜索视频文件名'), findsOneWidget);
    expect(find.textContaining('搜索图片文件名'), findsNothing);
    expect(find.byKey(const ValueKey('tab.scrim')), findsNothing);

    await tester.tap(find.text('图片').last, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('tab.scrim')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.textContaining('搜索图片文件名'), findsOneWidget);
    expect(find.textContaining('搜索视频文件名'), findsNothing);
    // 搜索文本保留（tab 状态在切换动画中不被卸载重建）。
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'keep-me',
    );

    // 减少动效：仍为淡化过渡（无 scrim），状态保持。
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.text('图片').last),
    );
    container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.reduceMotion = true);
    await tester.pump();
    await tester.tap(find.text('视频').last, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(find.byKey(const ValueKey('tab.scrim')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.textContaining('搜索视频文件名'), findsOneWidget);
    expect(find.byKey(const ValueKey('tab.scrim')), findsNothing);
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.reduceMotion = false);
    await tester.pump();
  });

  testWidgets(
    'window security: lock stays FLAG_SECURE + overlay shielded even when screenshot protection is off',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      final List<bool> secureCalls = <bool>[];
      final List<bool> sensitiveCalls = <bool>[];
      final TestDefaultBinaryMessenger messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(const MethodChannel('cbx/security'), (
        MethodCall call,
      ) async {
        final Map<Object?, Object?> args =
            (call.arguments as Map?)?.cast<Object?, Object?>() ??
            <Object?, Object?>{};
        switch (call.method) {
          case 'setSecure':
            secureCalls.add(args['enabled'] == true);
            return true;
          case 'setSensitiveWindow':
            sensitiveCalls.add(args['enabled'] == true);
            return true;
          case 'hasMetaTagKey':
            return false;
          case 'signMetaTag':
            return 'ks-hmac-sha256:v1:integration-fake';
          default:
            throw MissingPluginException();
        }
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          const MethodChannel('cbx/security'),
          null,
        ),
      );

      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      // 用户关闭“截屏保护”：业务壳允许截屏，解锁前页面仍必须强制安全。
      await container
          .read(settingsProvider.notifier)
          .set((AppSettings s) => s.screenshotProtection = false);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CipherShieldApp(),
        ),
      );
      await _settle(tester);
      expect(find.text('欢迎回来'), findsOneWidget);
      expect(secureCalls.last, isTrue);
      expect(sensitiveCalls.last, isTrue);

      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 350);
      expect(find.text('图片'), findsWidgets);
      // 进入业务壳：撤掉 FLAG_SECURE，也释放防遮挡触摸/隐藏悬浮窗。
      expect(secureCalls.last, isFalse);
      expect(sensitiveCalls.last, isFalse);

      // 旧库首次成功解锁补签 meta_tag，tag 由模拟原生的返回值写入。
      final Map<String, dynamic> meta = (jsonDecode(
        File('${dir.path}/vault.meta').readAsStringSync(),
      ) as Map).cast<String, dynamic>();
      expect(
        VaultMetaIntegrityService.readTag(jsonEncode(meta)),
        'ks-hmac-sha256:v1:integration-fake',
      );
      final VaultState vault = container.read(vaultControllerProvider);
      if (vault.handle != null) {
        container.read(vaultControllerProvider.notifier).lock();
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'duress decoy: independent vault import entry + rich settings without sensitive controls',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = _vaultDir()..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault(
        'main-password-123',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      final String withDuress = core.setDuress(
        created.metaJson,
        'duress-pass-123',
      );
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(withDuress);

      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CipherShieldApp(),
        ),
      );
      await _settle(tester);
      expect(find.text('欢迎回来'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('secret.lock')),
        'duress-pass-123',
      );
      await tester.pump();
      await tester.ensureVisible(find.text('解锁'));
      await tester.tap(find.text('解锁'));
      await _settle(tester, ms: 350);
      expect(container.read(vaultControllerProvider).phase, VaultPhase.decoy);
      // 诱饵库是独立的加密保险箱，有会话句柄，可正常导入。
      expect(container.read(vaultControllerProvider).handle, isNotNull);
      expect(find.text('导入数据'), findsOneWidget);

      await tester.tap(find.text('设置').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings.decoy')), findsOneWidget);
      expect(find.text('外观'), findsOneWidget);
      expect(find.text('安全'), findsOneWidget);
      expect(find.text('播放与查看器'), findsOneWidget);
      expect(find.text('数据'), findsOneWidget);
      expect(find.text('立即锁定'), findsOneWidget);
      expect(find.text('关于'), findsOneWidget);
      // 设置保持丰富，但真实凭据/真实数据等敏感项必须不可见。
      await tester.tap(find.text('安全'));
      await tester.pumpAndSettle();
      expect(find.text('修改主密码'), findsNothing);
      expect(find.text('胁迫密码'), findsNothing);
      expect(find.text('连续失败自毁'), findsNothing);
      expect(find.text('入侵与安全记录'), findsNothing);
      expect(find.text('伪装壳'), findsNothing);
      expect(find.text('自动锁定'), findsOneWidget);
      expect(find.text('截屏保护'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('数据'));
      await tester.pumpAndSettle();
      expect(find.text('整库备份（CBBX）'), findsNothing);
      expect(find.text('存储分析'), findsOneWidget);
      expect(find.text('回收站保留期'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // 诱饵态立即锁定：关闭诱饵会话，回到真实锁屏。
      await tester.tap(find.byKey(const ValueKey('decoy.lockNow')));
      await _settle(tester);
      expect(container.read(vaultControllerProvider).phase, VaultPhase.locked);
      expect(find.text('欢迎回来'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
