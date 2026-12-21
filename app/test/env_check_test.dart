import 'package:cipher_shield/bridge/env_check_bridge.dart';
import 'package:cipher_shield/ui/pages/env_check_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> _report({
  bool available = true,
  bool rootSuspected = false,
  List<Map<String, Object?>> items = const <Map<String, Object?>>[],
}) => <String, Object?>{
  'available': available,
  'rootSuspected': rootSuspected,
  'items': items,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel ch = MethodChannel('cbx/env_check');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(ch, null);
  });

  group('EnvCheckReport.fromChannel', () {
    test('正常报告解析与 hitCount 统计', () {
      final EnvCheckReport r = EnvCheckReport.fromChannel(
        _report(
          rootSuspected: true,
          items: <Map<String, Object?>>[
            <String, Object?>{
              'group': 'root',
              'id': 'path:/system/xbin/su',
              'label': 'root 可执行文件',
              'hit': true,
              'detail': '/system/xbin/su',
            },
            <String, Object?>{
              'group': 'system',
              'id': 'test-keys',
              'label': 'Build.TAGS 含 test-keys',
              'hit': false,
              'detail': 'release-keys',
            },
          ],
        ),
      );
      expect(r.available, isTrue);
      expect(r.rootSuspected, isTrue);
      expect(r.items.length, 2);
      expect(r.hitCount, 1);
      expect(r.items.first.detail, '/system/xbin/su');
    });

    test('异常格式（非 Map / 缺字段）安全降级', () {
      expect(EnvCheckReport.fromChannel(null).available, isFalse);
      expect(EnvCheckReport.fromChannel('x').items, isEmpty);
      final EnvCheckReport r = EnvCheckReport.fromChannel(
        <String, Object?>{'available': true},
      );
      expect(r.rootSuspected, isFalse);
      expect(r.hitCount, 0);
    });
  });

  group('EnvCheckBridge', () {
    test('原生报告透传', () async {
      messenger.setMockMethodCallHandler(ch, (MethodCall call) async {
        expect(call.method, 'checkEnvironment');
        return _report(
          rootSuspected: true,
          items: <Map<String, Object?>>[
            <String, Object?>{
              'group': 'manager',
              'id': 'pkg:com.topjohnwu.magisk',
              'label': '已安装：Magisk',
              'hit': true,
              'detail': 'com.topjohnwu.magisk',
            },
          ],
        );
      });
      final EnvCheckReport r = await EnvCheckBridge.instance
          .checkEnvironment();
      expect(r.available, isTrue);
      expect(r.hitCount, 1);
    });

    test('通道异常 → empty（不抛）', () async {
      messenger.setMockMethodCallHandler(ch, (MethodCall call) async {
        throw PlatformException(code: 'boom', message: 'x');
      });
      final EnvCheckReport r = await EnvCheckBridge.instance
          .checkEnvironment();
      expect(r.available, isFalse);
      expect(r.error, 'x');
    });
  });

  group('EnvCheckPage 渲染三态', () {
    Future<void> pumpPage(WidgetTester tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(home: EnvCheckPage()),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('命中：显示风险总结与命中项', (WidgetTester tester) async {
      messenger.setMockMethodCallHandler(ch, (MethodCall call) async {
        return _report(
          rootSuspected: true,
          items: <Map<String, Object?>>[
            <String, Object?>{
              'group': 'root',
              'id': 'a',
              'label': 'root 可执行文件',
              'hit': true,
              'detail': '/system/xbin/su',
            },
            <String, Object?>{
              'group': 'system',
              'id': 'b',
              'label': 'Build.TAGS 含 test-keys',
              'hit': false,
              'detail': '',
            },
          ],
        );
      });
      await pumpPage(tester);
      expect(find.textContaining('发现 1 项'), findsOneWidget);
      expect(find.textContaining('不保证 100% 准确'), findsWidgets);
      expect(find.text('命中'), findsOneWidget);
      expect(find.text('未命中'), findsOneWidget);
    });

    testWidgets('未命中：显示「未发现 root 迹象」且不称安全', (
      WidgetTester tester,
    ) async {
      messenger.setMockMethodCallHandler(
        ch,
        (MethodCall call) async => _report(),
      );
      await pumpPage(tester);
      expect(find.textContaining('未发现 root 迹象'), findsOneWidget);
      expect(find.textContaining('100% 安全'), findsNothing);
      expect(find.textContaining('设备安全'), findsNothing);
    });

    testWidgets('检测不可用：显示「暂时无法确认」，不显示安全', (
      WidgetTester tester,
    ) async {
      messenger.setMockMethodCallHandler(
        ch,
        (MethodCall call) async => _report(available: false),
      );
      await pumpPage(tester);
      expect(find.textContaining('暂时无法确认设备环境'), findsOneWidget);
      expect(find.textContaining('不代表设备安全'), findsOneWidget);
      expect(find.textContaining('100% 安全'), findsNothing);
    });
  });
}
