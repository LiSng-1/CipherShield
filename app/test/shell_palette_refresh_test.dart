import 'dart:async';
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/ui/pages/home_shell.dart';
import 'package:cipher_shield/ui/theme/ds_tokens.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;
import 'package:material_ui/material_ui.dart';

/// 回归：深色时间表到点自动切换（DsColors.apply → revision 自增）时，静态读取
/// DsColors 的界面必须随新色板刷新，且不能重置页面/导航状态。
/// - 主壳 4 个 Tab（含 Offstage 的非活动 Tab）在 revision 变化后重建；
/// - MaterialApp 内的压栈路由（不 watch settingsProvider、不依赖 Theme.of）也刷新，
///   导航栈与页面内部状态保留（PaletteRebuildScope 原地 rebuild，不重建 Navigator）。
Directory _vaultDir() => isolatedVaultRoot;

/// 推进若干帧：先让 DsColors.apply 的帧后回调推进 revision，再让微任务标脏后的
/// 下一帧完成重建。
Future<void> _applyBrightness(WidgetTester tester, Brightness brightness) async {
  DsColors.apply(brightness);
  for (int i = 0; i < 4; i++) {
    await tester.pump();
  }
}

Future<void> _pumpUntilBuilt(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

Future<void> _settle(WidgetTester tester, {int ms = 120}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump();
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 8));
  while (tester.binding.hasScheduledFrame &&
      DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

/// 不依赖 Theme.of / settingsProvider 的探测页：只静态读取 DsColors；
/// 带一个自增计数用于验证色板刷新不会重建 State。
class _PaletteProbePage extends StatefulWidget {
  const _PaletteProbePage();

  @override
  State<_PaletteProbePage> createState() => _PaletteProbePageState();
}

class _PaletteProbePageState extends State<_PaletteProbePage> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text('色板探测', style: TextStyle(color: DsColors.textSecondary)),
            Text('计数 $_count'),
            TextButton(
              onPressed: () => setState(() => _count++),
              child: const Text('加一'),
            ),
          ],
        ),
      ),
    );
  }
}

Color? _probeColor(WidgetTester tester) => tester
    .widget<Text>(find.text('色板探测', skipOffstage: false))
    .style
    ?.color;

Future<void> _seedVaultAndUnlock(WidgetTester tester) async {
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
  expect(find.byType(HomeShell), findsOneWidget);
}

void main() {
  setUp(() {
    startIsolatedVault('shell_palette');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });
  tearDown(() {
    endIsolatedVault();
  });

  testWidgets('PaletteRebuildScope：压栈路由随色板刷新，状态与导航栈保留', (
    WidgetTester tester,
  ) async {
    await _applyBrightness(tester, Brightness.light);

    await tester.pumpWidget(
      MaterialApp(
        builder: (BuildContext context, Widget? child) =>
            PaletteRebuildScope(child: child ?? const SizedBox.shrink()),
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const _PaletteProbePage(),
                  ),
                ),
                child: const Text('打开探测页'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开探测页'));
    await tester.pumpAndSettle();
    expect(find.byType(_PaletteProbePage), findsOneWidget);
    expect(_probeColor(tester), DsPalette.light.textSecondary);

    // 页面内部状态：计数 +1。
    await tester.tap(find.text('加一'));
    await tester.pump();
    expect(find.text('计数 1'), findsOneWidget);
    final NavigatorState nav = Navigator.of(
      tester.element(find.byType(_PaletteProbePage)),
    );
    final Element probeElement = tester.element(
      find.byType(_PaletteProbePage),
    );
    expect(nav.canPop(), isTrue);

    // 切到深色（等效于时间表到点）：页面 build 不依赖 Theme.of，仅靠本 Widget
    // 监听 revision 让整棵 Navigator 子树原地 rebuild 才能刷新静态色板。
    await _applyBrightness(tester, Brightness.dark);
    expect(DsColors.isDark, isTrue);
    expect(_probeColor(tester), DsPalette.dark.textSecondary);
    // 同一个 Element（State 未重建）、计数保留、仍在压栈页上（导航栈保留）。
    expect(tester.element(find.byType(_PaletteProbePage)), same(probeElement));
    expect(find.text('计数 1'), findsOneWidget);
    expect(nav.canPop(), isTrue);
    expect(find.text('打开探测页'), findsNothing);

    // 再切回浅色，仍能刷新。
    await _applyBrightness(tester, Brightness.light);
    expect(_probeColor(tester), DsPalette.light.textSecondary);
    expect(find.text('计数 1'), findsOneWidget);

    expect(nav.maybePop(), completes);
    await tester.pumpAndSettle();
    expect(find.text('打开探测页'), findsOneWidget);
    expect(find.byType(_PaletteProbePage), findsNothing);
  });

  testWidgets('主壳 4 个 Tab 在色板变化后重建（非活动 Tab 也刷新，搜索状态保留）', (
    WidgetTester tester,
  ) async {
    await _applyBrightness(tester, Brightness.light);
    await _seedVaultAndUnlock(tester);

    // 在图片 Tab 搜索框留一段文本，验证色板重建不会重置 Tab 状态。
    await tester.enterText(find.byType(g.GlassTextField).first, 'keep-me');
    await tester.pump();

    Color? settingsSubtitleColor() => tester
        .widget<Text>(find.textContaining('AES-256-GCM', skipOffstage: false))
        .style
        ?.color;

    // 初始浅色：Offstage 的设置 Tab 也按浅色色板构建（实际显示其文案颜色）。
    expect(DsColors.isDark, isFalse);
    expect(settingsSubtitleColor(), DsPalette.light.textSecondary);

    // 切换主题（与深色时间表到点自动切换走同一条 DsColors.apply → revision 链路）。
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(HomeShell)),
    );
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.themeMode = 'dark');
    await _pumpUntilBuilt(tester);

    expect(DsColors.isDark, isTrue);
    // 非活动的设置 Tab 已按深色色板重建（修复前这里仍是浅色的旧色值）。
    expect(settingsSubtitleColor(), DsPalette.dark.textSecondary);
    // Tab 的 Element/State 未重建：搜索框内容保留。
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'keep-me',
    );

    // 再切回浅色同样刷新。
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.themeMode = 'light');
    await _pumpUntilBuilt(tester);
    expect(DsColors.isDark, isFalse);
    expect(settingsSubtitleColor(), DsPalette.light.textSecondary);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'keep-me',
    );
  });

  testWidgets('真实 App 内压栈页面在主题切换后刷新静态色板且不丢状态/导航栈', (
    WidgetTester tester,
  ) async {
    await _applyBrightness(tester, Brightness.light);
    await _seedVaultAndUnlock(tester);

    // 从主壳 push 一个不 watch settingsProvider、也不依赖 Theme.of 的页面。
    final BuildContext shellContext = tester.element(find.byType(HomeShell));
    final NavigatorState nav = Navigator.of(shellContext);
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => const _PaletteProbePage()),
      ),
    );
    await _settle(tester);
    expect(find.byType(_PaletteProbePage), findsOneWidget);
    expect(_probeColor(tester), DsPalette.light.textSecondary);

    await tester.tap(find.text('加一'));
    await tester.pump();
    expect(find.text('计数 1'), findsOneWidget);

    final ProviderContainer container = ProviderScope.containerOf(shellContext);
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.themeMode = 'dark');
    await _pumpUntilBuilt(tester);

    expect(DsColors.isDark, isTrue);
    expect(_probeColor(tester), DsPalette.dark.textSecondary);
    expect(find.text('计数 1'), findsOneWidget);
    // Navigator 未被重建：仍是同一个 NavigatorState、仍在探测页上。
    expect(nav.canPop(), isTrue);
    expect(
      Navigator.of(tester.element(find.byType(_PaletteProbePage))),
      same(nav),
    );
    expect(find.byType(HomeShell), findsNothing); // 被探测页覆盖（Offstage）

    // 收尾：恢复浅色主题并弹出探测页，返回主壳。
    await container
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.themeMode = 'light');
    await _pumpUntilBuilt(tester);
    expect(_probeColor(tester), DsPalette.light.textSecondary);
    nav.pop();
    await _settle(tester);
    expect(find.byType(HomeShell), findsOneWidget);
  });
}
