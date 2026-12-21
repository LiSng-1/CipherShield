import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/ui/widgets/duress_password_sheet.dart';
import 'package:cipher_shield/ui/widgets/security_settings_section.dart';
import 'package:cipher_shield/ui/widgets/settings_sheet.dart';
import 'package:cipher_shield/ui/pages/settings_pages.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('胁迫密码输入校验', () {
    test('最低 8 个 Unicode 码点，中文按字符计', () {
      expect(validateDuressPassword(password: '', confirm: ''), '请输入胁迫密码');
      expect(
        validateDuressPassword(password: 'a' * 7, confirm: 'a' * 7),
        '胁迫密码至少 8 位',
      );
      expect(
        validateDuressPassword(password: '密' * 8, confirm: '密' * 8),
        isNull,
      );
      expect(
        validateDuressPassword(password: 'a' * 8, confirm: 'b' * 8),
        '两次输入的胁迫密码不一致',
      );
      expect(
        validateDuressPassword(password: 'duress-pass', confirm: 'duress-pass'),
        isNull,
      );
    });
  });

  testWidgets('解锁失败延迟：统一设置弹层中可自定义毫秒并保存；非法输入不写入', (WidgetTester tester) async {
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: TextButton(
                  key: const ValueKey('open.delay'),
                  onPressed: () => showSettingsBottomSheet<void>(
                    context: context,
                    builder: (_) => const UnlockDelaySheet(),
                  ),
                  child: const Text('打开延迟设置'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open.delay')));
    await tester.pumpAndSettle();
    expect(find.text('解锁失败延迟'), findsOneWidget);
    expect(find.text('自定义基础延迟（毫秒）'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);

    // 超界：不写入、弹层保留并显示错误。
    await tester.enterText(
      find.byKey(const ValueKey('setting.unlockDelay.input')),
      '60001',
    );
    await tester.tap(find.byKey(const ValueKey('setting.unlockDelay.save')));
    await tester.pump();
    expect(find.text('请输入 0–60000 的整数（毫秒）'), findsOneWidget);
    expect(container.read(settingsProvider).unlockFailDelayMs, 0);
    expect(find.text('保存自定义延迟'), findsOneWidget);

    // 任意毫秒值 750 保存成功并回写 AppSettings。
    await tester.enterText(
      find.byKey(const ValueKey('setting.unlockDelay.input')),
      '750',
    );
    await tester.tap(find.byKey(const ValueKey('setting.unlockDelay.save')));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).unlockFailDelayMs, 750);
    expect(find.text('自定义基础延迟（毫秒）'), findsNothing);

    // 已有预设仍可一键选择，且走同一弹层。
    await tester.tap(find.byKey(const ValueKey('open.delay')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 秒'));
    await tester.pumpAndSettle();
    expect(container.read(settingsProvider).unlockFailDelayMs, 1000);
    expect(find.text('自定义基础延迟（毫秒）'), findsNothing);
  });

  test('AppSettings 序列化对异常解锁延迟值做安全钳制', () {
    expect(
      AppSettings.fromJson(<String, dynamic>{'unlockFailDelayMs': 999999})
          .unlockFailDelayMs,
      60000,
    );
    expect(
      AppSettings.fromJson(<String, dynamic>{'unlockFailDelayMs': -3})
          .unlockFailDelayMs,
      0,
    );
    expect(
      AppSettings.fromJson(<String, dynamic>{'unlockFailDelayMs': 750})
          .unlockFailDelayMs,
      750,
    );
  });

  testWidgets('设置页：已补入口的网格/播放/数据设置可见且不再有点击占位项', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);

    Future<void> pumpPage(Widget page) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: page),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpPage(const AppearanceSettingsPage());
    expect(find.text('网格圆角'), findsOneWidget);
    expect(find.text('网格间距'), findsOneWidget);

    await pumpPage(const PlaybackSettingsPage());
    expect(find.text('快进 / 快退步长'), findsOneWidget);
    expect(find.text('静音启动'), findsOneWidget);
    expect(find.text('记住播放亮度'), findsOneWidget);
    expect(find.text('底部胶片条'), findsOneWidget);
    expect(find.text('双击缩放倍率'), findsOneWidget);

    await pumpPage(const DataSettingsPage());
    expect(find.text('导入明文数据'), findsNothing);
    expect(find.text('大文件筛选阈值'), findsOneWidget);
    expect(find.text('回收站保留期'), findsOneWidget);
    expect(find.textContaining('到期自动清理'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
