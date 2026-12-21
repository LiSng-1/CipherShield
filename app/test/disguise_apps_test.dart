import 'package:cipher_shield/data/disguise_apps.g.dart';
import 'package:cipher_shield/ui/pages/disguise_page.dart';
import 'package:cipher_shield/ui/theme/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel security = MethodChannel('cbx/security');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(security, null));

  test('内置通用形象清单：306 项、id 连续唯一、label/packageName 唯一且去标识化、资源可加载',
      () async {
    expect(kDisguiseAppCount, 306);
    expect(kDisguiseApps, hasLength(306));
    // id 唯一、label 唯一、packageName 唯一。
    expect(
      kDisguiseApps.map((DisguiseAppOption a) => a.id).toSet(),
      hasLength(306),
    );
    expect(
      kDisguiseApps.map((DisguiseAppOption a) => a.label).toSet(),
      hasLength(306),
    );
    expect(
      kDisguiseApps.map((DisguiseAppOption a) => a.packageName).toSet(),
      hasLength(306),
    );
    // 合成占位包名格式：com.disguise.appNNN（不得是任何真实应用包名）。
    final RegExp synthetic = RegExp(r'^com\.disguise\.app\d{3}$');
    for (int i = 0; i < kDisguiseApps.length; i++) {
      final DisguiseAppOption a = kDisguiseApps[i];
      final String index = (i + 1).toString().padLeft(3, '0');
      // id 连续（app_001..app_306）且与列表顺序对应。
      expect(a.id, 'app_$index');
      // 包名合成格式且与顺序对应。
      expect(a.packageName, matches(synthetic));
      expect(a.packageName, 'com.disguise.app$index');
      // 图标资源路径格式且与顺序对应（NNN.webp）。
      expect(a.iconAsset, 'assets/disguise_apps/icons/$index.webp');
      expect(a.label, isNotEmpty);
      // 生成的图标资源全部可加载。
      final ByteData data = await rootBundle.load(a.iconAsset);
      expect(data.lengthInBytes, greaterThan(200));
    }
  });

  testWidgets('伪装壳：搜索形象 → 预览弹窗 → 确认切换', (WidgetTester tester) async {
    final DisguiseAppOption option = kDisguiseApps.first;
    final List<Object?> disguiseCalls = <Object?>[];
    messenger.setMockMethodCallHandler(security, (MethodCall call) async {
      switch (call.method) {
        case 'getDisguise':
          return 'default';
        case 'setDisguise':
          disguiseCalls.add(call.arguments);
          return true;
        default:
          return null;
      }
    });

    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: buildLightTheme(), home: const DisguisePage()),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前使用'), findsOneWidget);
    expect(find.text('内置形象'), findsOneWidget);
    expect(find.text('306 / 306'), findsOneWidget);
    expect(find.text('默认与内置入口'), findsOneWidget);

    // 用合成包名片段搜索，只命中目标形象。
    await tester.enterText(
      find.byKey(const ValueKey('disguise.search')),
      option.packageName.substring('com.disguise.'.length),
    );
    await tester.pumpAndSettle();
    expect(find.text('搜索结果'), findsOneWidget);
    expect(
      find.byKey(ValueKey<String>('disguise.tile.${option.id}')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(ValueKey<String>('disguise.tile.${option.id}')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('disguise.preview')), findsOneWidget);
    expect(find.text('伪装壳预览'), findsOneWidget);
    expect(find.text(option.packageName), findsOneWidget);
    expect(find.text('使用此图标与名称'), findsOneWidget);
    expect(disguiseCalls, isEmpty, reason: '打开预览不应直接切换');

    await tester.tap(find.byKey(const ValueKey('disguise.preview.confirm')));
    await tester.pumpAndSettle();
    expect(disguiseCalls, hasLength(1));
    expect(
      (disguiseCalls.single as Map<Object?, Object?>)['id'],
      option.id,
    );
    expect(find.byKey(const ValueKey('disguise.preview')), findsNothing);
    // 切换成功后，当前卡片应更新为该形象的名称/包名。
    expect(find.text(option.label), findsWidgets);
    expect(find.text(option.packageName), findsOneWidget);
  });
}
