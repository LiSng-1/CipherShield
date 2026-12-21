import 'package:cipher_shield/ui/theme/ds_tokens.dart';
import 'package:cipher_shield/ui/theme/page_transitions.dart';
import 'package:cipher_shield/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('动效 token 与页面转场时长符合设计', () {
    expect(DsMotion.tab, const Duration(milliseconds: 260));
    expect(DsMotion.routeIn, const Duration(milliseconds: 300));
    expect(DsMotion.routeOut, const Duration(milliseconds: 260));
    expect(DsMotion.viewerIn, const Duration(milliseconds: 240));
    expect(DsMotion.viewerOut, const Duration(milliseconds: 220));
    expect(DsMotion.pageTurn, const Duration(milliseconds: 280));
    const DsFadeThroughPageTransitionsBuilder b =
        DsFadeThroughPageTransitionsBuilder();
    expect(b.transitionDuration, DsMotion.routeIn);
    expect(b.reverseTransitionDuration, DsMotion.routeOut);
  });

  test('浅色/深色主题都为全部平台接入统一页面转场', () {
    for (final ThemeData theme in <ThemeData>[
      buildLightTheme(),
      buildDarkTheme(),
    ]) {
      final PageTransitionsTheme pt = theme.pageTransitionsTheme;
      for (final TargetPlatform p in TargetPlatform.values) {
        expect(
          pt.builders[p],
          isA<DsFadeThroughPageTransitionsBuilder>(),
          reason: '$p 应使用统一淡入淡出转场',
        );
      }
    }
  });

  testWidgets('二级页 push/pop 存在中间淡化态且最终完全显示/退出', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Builder(
          builder: (BuildContext context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const Scaffold(
                      body: Center(
                        child: Text('二级页', key: ValueKey<String>('second')),
                      ),
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey<String>('second')), findsOneWidget);
    final Iterable<Opacity> entering = tester.widgetList<Opacity>(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('second')),
        matching: find.byType(Opacity),
      ),
    );
    expect(
      entering.any((Opacity o) => o.opacity > 0.01 && o.opacity < 0.999),
      isTrue,
      reason: 'push 120ms 时应处于淡入中间态，而不是硬切',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('second')), findsOneWidget);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final Iterable<Opacity> leaving = tester.widgetList<Opacity>(
      find.ancestor(
        of: find.byKey(const ValueKey<String>('second')),
        matching: find.byType(Opacity),
      ),
    );
    expect(
      leaving.any((Opacity o) => o.opacity > 0.01 && o.opacity < 0.999),
      isTrue,
      reason: 'pop 100ms 时应处于淡出中间态，而不是硬切',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('second')), findsNothing);
  });
}
