import 'package:cipher_shield/bridge/security_posture_bridge.dart';
import 'package:cipher_shield/ui/widgets/root_risk_notice.dart';
import 'package:cipher_shield/ui/widgets/tamper_warning_banner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('TamperWarningBanner（顶部告警条）', () {
    testWidgets('显示提醒文字并支持关闭', (WidgetTester tester) async {
      bool dismissed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TamperWarningBanner(
              message: '环境提示（env:root）：检测到可疑环境特征',
              onDismiss: () => dismissed = true,
            ),
          ),
        ),
      );
      expect(find.textContaining('检测到可疑环境特征'), findsOneWidget);
      expect(find.byKey(const ValueKey('tamperWarning.dismiss')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tamperWarning.dismiss')));
      await tester.pump();
      expect(dismissed, isTrue);
    });

    testWidgets('关闭后随 notifier 置空而消失（下次冷启动仍会再提醒）', (
      WidgetTester tester,
    ) async {
      final ValueNotifier<String?> warning = ValueNotifier<String?>('环境提示 x');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<String?>(
              valueListenable: warning,
              builder: (BuildContext _, String? v, Widget? _) {
                if (v == null) return const SizedBox.shrink();
                return TamperWarningBanner(
                  message: v,
                  onDismiss: () => warning.value = null,
                );
              },
            ),
          ),
        ),
      );
      expect(find.textContaining('环境提示 x'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tamperWarning.dismiss')));
      await tester.pump();
      expect(warning.value, isNull);
      expect(find.textContaining('环境提示 x'), findsNothing);
    });
  });

  group('RootRiskNotice（锁屏环境提示）', () {
    testWidgets('root 命中：常驻显示且无任何关闭交互', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RootRiskNotice(
              posture: const DevicePosture(
                available: true,
                rootSuspected: true,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('lock.rootWarning')), findsOneWidget);
      expect(find.textContaining('不保证 100% 准确'), findsOneWidget);
      // 不可关闭：无关闭按钮、无可点击手势（只读提醒）。
      expect(find.byKey(const ValueKey('tamperWarning.dismiss')), findsNothing);
      expect(find.byType(IconButton), findsNothing);
    });

    testWidgets('未命中/不可用：低调提示同样不可关闭', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RootRiskNotice(
              posture: const DevicePosture(
                available: true,
                rootSuspected: false,
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('lock.rootCaution')), findsOneWidget);
      expect(find.byType(IconButton), findsNothing);
    });
  });
}
