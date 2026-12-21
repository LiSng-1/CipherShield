import 'package:cipher_shield/ui/widgets/ds_snack_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('带撤销的 SnackBar 不会常驻：超时自动消失，也可点关闭按钮立即关闭', (
    WidgetTester tester,
  ) async {
    int undone = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () {
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      buildDsSnackBar(
                        message: '已移入回收站 2 项',
                        action: SnackBarAction(
                          label: '撤销',
                          onPressed: () => undone++,
                        ),
                      ),
                    );
                },
                child: const Text('删除'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已移入回收站 2 项'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);

    // 有 action 也必须显式关闭常驻（Flutter 3.50 默认 action != null => persist）。
    final SnackBar bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.persist, isFalse);
    expect(bar.showCloseIcon, isTrue);
    expect(bar.duration, const Duration(seconds: 6));

    // 点击关闭按钮可立即收起。
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('已移入回收站 2 项'), findsNothing);

    // 再次显示后不操作，超过展示时长也会自动消失。
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('撤销'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('已移入回收站 2 项'), findsNothing);

    // 撤销按钮仍可用，并在点击后自动收起。
    await tester.tap(find.text('删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('已移入回收站 2 项'), findsNothing);
  });
}
