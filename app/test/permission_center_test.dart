import 'package:cipher_shield/bridge/permission_bridge.dart';
import 'package:cipher_shield/ui/pages/permission_center_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('cbx/permissions');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('PermissionStatusSnapshot.fromMap', () {
    test('完整解析与缺省兜底', () {
      final PermissionStatusSnapshot s = PermissionStatusSnapshot.fromMap(
        <String, Object?>{
          'sdkInt': 35,
          'notificationsRuntime': true,
          'notificationsGranted': true,
          'legacyStorageApplicable': false,
          'legacyStorageGranted': false,
          'mediaVolumeControlGranted': true,
        },
      );
      expect(s.sdkInt, 35);
      expect(s.notificationsRuntime, isTrue);
      expect(s.notificationsGranted, isTrue);
      expect(s.legacyStorageApplicable, isFalse);
      expect(s.mediaVolumeControlGranted, isTrue);
      const PermissionStatusSnapshot fallback = PermissionStatusSnapshot();
      expect(fallback.sdkInt, 0);
      expect(fallback.notificationsGranted, isFalse);
      expect(fallback.legacyStorageGranted, isTrue);
      expect(PermissionStatusSnapshot.fromMap('bad').sdkInt, 0);
    });
  });

  test('PermissionBridge 只调用对应方法并解析结果', () async {
    final List<String> calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'status':
          return <String, Object?>{
            'sdkInt': 35,
            'notificationsRuntime': true,
            'notificationsGranted': false,
            'legacyStorageApplicable': false,
            'legacyStorageGranted': true,
            'mediaVolumeControlGranted': true,
          };
        case 'requestNotifications':
          return true;
        case 'openAppDetails':
          return true;
        case 'openAppPermissionSettings':
          return true;
        default:
          return false;
      }
    });
    final PermissionBridge b = PermissionBridge.instance;
    final PermissionStatusSnapshot s = await b.status();
    expect(s.notificationsRuntime, isTrue);
    expect(s.notificationsGranted, isFalse);
    expect(await b.requestNotifications(), isTrue);
    expect(await b.openAppDetails(), isTrue);
    expect(await b.openAppPermissionSettings(), isTrue);
    expect(await b.openNotificationSettings(), isFalse);
    expect(calls, <String>[
      'status',
      'requestNotifications',
      'openAppDetails',
      'openAppPermissionSettings',
      'openNotificationSettings',
    ]);
  });

  testWidgets('权限中心列出说明；点击才请求，拒绝后引导系统设置', (WidgetTester tester) async {
    bool granted = false;
    int requests = 0;
    int permissionSettingsOpened = 0;
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{
            'sdkInt': 35,
            'notificationsRuntime': true,
            'notificationsGranted': granted,
            'legacyStorageApplicable': false,
            'legacyStorageGranted': true,
            'mediaVolumeControlGranted': true,
          };
        case 'requestNotifications':
          requests++;
          return false;
        case 'openAppPermissionSettings':
          permissionSettingsOpened++;
          return true;
        default:
          return true;
      }
    });
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: PermissionCenterPage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('通知权限'), findsOneWidget);
    expect(find.text('未允许'), findsOneWidget);
    expect(find.text('去开启'), findsOneWidget);
    expect(find.text('应用权限管理（系统）'), findsOneWidget);
    // 进入页面本身不自动弹权限请求。
    expect(requests, 0);
    final Finder scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('permission.system.clipboard')),
      300,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    expect(find.text('剪贴板（读取 / 写入）'), findsOneWidget);
    expect(find.text('媒体音量控制'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('permission.system.clipboard')));
    await tester.pumpAndSettle();
    expect(permissionSettingsOpened, 1);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('permission.action.通知权限')),
      -300,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('permission.action.通知权限')));
    await tester.pumpAndSettle();
    expect(requests, 1);
    // 第一次拒绝后不反复弹窗，按钮改为进入系统通知设置。
    expect(find.text('打开通知设置'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('permission.action.通知权限')));
    await tester.pumpAndSettle();
    expect(requests, 1);
  });
}
