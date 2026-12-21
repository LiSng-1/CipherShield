import 'dart:ui' show FilterQuality, ImageFilter;

import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/ui/pages/settings_pages.dart';
import 'package:cipher_shield/ui/widgets/preview_veil.dart';
import 'package:cipher_shield/ui/widgets/settings_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 三档遮挡包裹层的统一渲染壳。
Widget veilHost(
  PreviewVeilMode mode, {
  double mosaicSize = 16,
  double blurSigma = 8,
}) {
  return MaterialApp(
    home: Scaffold(
      body: PreviewVeil(
        mode: mode,
        mosaicSize: mosaicSize,
        blurSigma: blurSigma,
        child: const SizedBox(width: 64, height: 64, child: Text('封面')),
      ),
    ),
  );
}

void main() {
  group('previewVeilModeFrom / previewVeilModeToJson', () {
    test('合法值解析到各档', () {
      expect(previewVeilModeFrom('off', true), PreviewVeilMode.off);
      expect(previewVeilModeFrom('mosaic', false), PreviewVeilMode.mosaic);
      expect(
        previewVeilModeFrom('mosaicSoft', false),
        PreviewVeilMode.mosaicSoft,
      );
      expect(previewVeilModeFrom('block', false), PreviewVeilMode.block);
      expect(previewVeilModeFrom('smear', false), PreviewVeilMode.smear);
      expect(previewVeilModeFrom('oil', false), PreviewVeilMode.oil);
      expect(previewVeilModeFrom('halftone', false), PreviewVeilMode.halftone);
      expect(previewVeilModeFrom('blur', false), PreviewVeilMode.blur);
    });

    test('null 时回退 legacy blurPreviews', () {
      expect(previewVeilModeFrom(null, true), PreviewVeilMode.blur);
      expect(previewVeilModeFrom(null, false), PreviewVeilMode.off);
    });

    test('非法值一律回 off，不再看 legacy', () {
      expect(previewVeilModeFrom('frosted', true), PreviewVeilMode.off);
      expect(previewVeilModeFrom('', true), PreviewVeilMode.off);
      expect(previewVeilModeFrom('Blur2', false), PreviewVeilMode.off);
    });

    test('toJson 与解析互逆', () {
      expect(previewVeilModeToJson(PreviewVeilMode.off), 'off');
      expect(previewVeilModeToJson(PreviewVeilMode.mosaic), 'mosaic');
      expect(previewVeilModeToJson(PreviewVeilMode.mosaicSoft), 'mosaicSoft');
      expect(previewVeilModeToJson(PreviewVeilMode.block), 'block');
      expect(previewVeilModeToJson(PreviewVeilMode.smear), 'smear');
      expect(previewVeilModeToJson(PreviewVeilMode.oil), 'oil');
      expect(previewVeilModeToJson(PreviewVeilMode.halftone), 'halftone');
      expect(previewVeilModeToJson(PreviewVeilMode.blur), 'blur');
      for (final PreviewVeilMode m in PreviewVeilMode.values) {
        expect(previewVeilModeFrom(previewVeilModeToJson(m), false), m);
      }
    });
  });

  group('AppSettings 兼容', () {
    test('fromJson 缺失 previewVeilMode 时按 legacy blurPreviews 回退', () {
      expect(
        AppSettings.fromJson(<String, dynamic>{'blurPreviews': true})
            .previewVeilMode,
        'blur',
      );
      expect(
        AppSettings.fromJson(<String, dynamic>{'blurPreviews': false})
            .previewVeilMode,
        'off',
      );
    });

    test('显式 previewVeilMode 优先于 legacy blurPreviews', () {
      expect(
        AppSettings.fromJson(<String, dynamic>{
          'previewVeilMode': 'mosaic',
          'blurPreviews': true,
        }).previewVeilMode,
        'mosaic',
      );
      expect(
        AppSettings.fromJson(<String, dynamic>{
          'previewVeilMode': 'off',
          'blurPreviews': true,
        }).previewVeilMode,
        'off',
      );
    });

    test('非法 previewVeilMode 回 off；roundtrip 保留新旧两个字段', () {
      final AppSettings s = AppSettings.fromJson(<String, dynamic>{
        'previewVeilMode': 'oops',
        'blurPreviews': true,
      });
      expect(s.previewVeilMode, 'off');
      // blurPreviews 作为 legacy 字段仍随 toJson 保留，避免旧版本丢字段。
      expect(s.toJson()['blurPreviews'], true);
      final AppSettings b = AppSettings.fromJson(
        (AppSettings(previewVeilMode: 'mosaic', blurPreviews: true)).toJson(),
      );
      expect(b.previewVeilMode, 'mosaic');
      expect(b.blurPreviews, true);
    });
  });

  group('PreviewVeil 渲染', () {
    testWidgets('off：child 原样，无遮挡层', (WidgetTester tester) async {
      await tester.pumpWidget(veilHost(PreviewVeilMode.off));
      expect(find.text('封面'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(ImageFiltered),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(Transform),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('blur：ImageFilter 高斯模糊包裹 child', (WidgetTester tester) async {
      await tester.pumpWidget(veilHost(PreviewVeilMode.blur, blurSigma: 6));
      final Finder filtered = find.descendant(
        of: find.byType(PreviewVeil),
        matching: find.byType(ImageFiltered),
      );
      expect(filtered, findsOneWidget);
      final ImageFiltered w = tester.widget<ImageFiltered>(filtered);
      expect(w.imageFilter, isA<ImageFilter>());
      expect(find.text('封面'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mosaic：RepaintBoundary + 放大/缩小 Transform，不崩', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(veilHost(PreviewVeilMode.mosaic, mosaicSize: 12));
      expect(find.text('封面'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      final Finder transforms = find.descendant(
        of: find.byType(PreviewVeil),
        matching: find.byType(Transform),
      );
      expect(transforms, findsNWidgets(2));
      // 外层缩小还原、内层放大；均以 nearest 采样保证像素块硬边缘。
      final List<Transform> ts = tester
          .widgetList<Transform>(transforms)
          .toList();
      expect(ts[0].transform.storage[0], closeTo(1 / 12, 1e-6));
      expect(ts[1].transform.storage[0], closeTo(12, 1e-6));
      for (final Transform t in ts) {
        expect(t.filterQuality, FilterQuality.none);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('mosaicSoft：软边放大用 low 插值', (WidgetTester tester) async {
      await tester.pumpWidget(
        veilHost(PreviewVeilMode.mosaicSoft, mosaicSize: 12),
      );
      final Finder transforms = find.descendant(
        of: find.byType(PreviewVeil),
        matching: find.byType(Transform),
      );
      expect(transforms, findsNWidgets(2));
      for (final Transform t in tester.widgetList<Transform>(transforms)) {
        expect(t.filterQuality, FilterQuality.low);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('后处理档对非图片 child 退化为块状缩放遮挡', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(veilHost(PreviewVeilMode.smear, mosaicSize: 12));
      expect(find.text('封面'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(RepaintBoundary),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(PreviewVeil),
          matching: find.byType(Transform),
        ),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('设置页「预览遮挡」三档选择器', () {
    const Key veilTileKey = ValueKey('security.previewVeil');

    Finder option(String label) => find.descendant(
      of: find.byType(SettingOptionTile),
      matching: find.text(label),
    );

    testWidgets('可切换三档并持久化', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: const SecuritySettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      // 初始 off：入口、副文案与值文本可见。
      expect(find.byKey(veilTileKey), findsOneWidget);
      expect(find.text('预览遮挡'), findsOneWidget);
      expect(find.text('遮挡缩略图内容防肩窥；截图防泄由截屏保护（FLAG_SECURE）负责'), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(veilTileKey), matching: find.text('关闭')),
        findsOneWidget,
      );
      expect(container.read(settingsProvider).previewVeilMode, 'off');

      // 切到马赛克（推荐）。
      await tester.tap(find.byKey(veilTileKey));
      await tester.pumpAndSettle();
      expect(option('马赛克（推荐）'), findsOneWidget);
      expect(option('高斯模糊'), findsOneWidget);
      expect(option('关闭'), findsOneWidget);
      await tester.tap(option('马赛克（推荐）'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).previewVeilMode, 'mosaic');
      expect(
        find.descendant(
          of: find.byKey(veilTileKey),
          matching: find.text('马赛克'),
        ),
        findsOneWidget,
      );

      // 切到高斯模糊。
      await tester.tap(find.byKey(veilTileKey));
      await tester.pumpAndSettle();
      await tester.tap(option('高斯模糊'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).previewVeilMode, 'blur');
      expect(
        find.descendant(
          of: find.byKey(veilTileKey),
          matching: find.text('高斯模糊'),
        ),
        findsOneWidget,
      );

      // 切回关闭。
      await tester.tap(find.byKey(veilTileKey));
      await tester.pumpAndSettle();
      await tester.tap(option('关闭'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).previewVeilMode, 'off');

      // 持久化：toJson 往返保留三档值，legacy blurPreviews 字段也不丢。
      final AppSettings saved = container.read(settingsProvider);
      expect(saved.toJson()['previewVeilMode'], 'off');
      final AppSettings reloaded = AppSettings.fromJson(saved.toJson());
      expect(reloaded.previewVeilMode, 'off');
      expect(reloaded.toJson().containsKey('blurPreviews'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('可切换涂抹/软边/色块等新档并持久化', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: const SecuritySettingsPage()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(veilTileKey));
      await tester.pumpAndSettle();
      expect(option('软边马赛克'), findsOneWidget);
      expect(option('色块化'), findsOneWidget);
      expect(option('涂抹'), findsOneWidget);
      expect(option('油画'), findsOneWidget);
      expect(option('半色调'), findsOneWidget);

      await tester.tap(option('涂抹'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).previewVeilMode, 'smear');

      await tester.tap(find.byKey(veilTileKey));
      await tester.pumpAndSettle();
      await tester.tap(option('软边马赛克'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).previewVeilMode, 'mosaicSoft');

      final AppSettings saved = container.read(settingsProvider);
      expect(saved.toJson()['previewVeilMode'], 'mosaicSoft');
      expect(tester.takeException(), isNull);
    });
  });
}
