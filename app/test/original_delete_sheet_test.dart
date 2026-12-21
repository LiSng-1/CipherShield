import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/ui/pages/import_flow.dart';

/// 「导入后删除原文件」清理弹层的删除路径回归（bug：系统删除确认框未弹出）。
/// - 媒体系 URI（MediaStore 直连 / MediaProvider 文档 / DownloadProvider `msf:` 文档）
///   → 走 deleteMediaWithConsent 弹系统删除确认框；
/// - 非媒体 URI（无系统删除确认 API）→ 走 SAF 直接删除（deleteUri）；
/// - 用户在系统框点取消 → 「已保留」且不再绕过系统强删；
/// - 请求未能发起 → 回落直接删除，失败文案与「取消」明确区分。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel safChannel = MethodChannel('cbx/saf');
  const MethodChannel permChannel = MethodChannel('cbx/permissions');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    // 默认：Android 11+（无旧版存储权限需求）。
    messenger.setMockMethodCallHandler(
      permChannel,
      (MethodCall call) async => <String, Object?>{},
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(safChannel, null);
    messenger.setMockMethodCallHandler(permChannel, null);
  });

  Future<void> pumpSheet(WidgetTester tester, List<OriginalFile> files) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: OriginalDeleteSheet(files: files)),
      ),
    );
  }

  Future<void> tapDelete(WidgetTester tester) async {
    await tester.tap(find.text('删除原文件（1）'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'bug 场景：Photo Picker 代理 URI（content://media/picker/...）走系统删除确认',
    (WidgetTester tester) async {
      // picker 代理 URI 的 authority 同为 media，必须走 deleteMediaWithConsent
      // （原生侧先转回具体 ID URI 再弹系统确认框）；绝不能回落 deleteUri——
      // DocumentsContract.deleteDocument 与 ContentResolver.delete 对 picker URI
      // 分别报 "Unsupported call: android:deleteDocument" / "Volume picker not found"。
      final List<String> methods = <String>[];
      List<Object?>? seenUris;
      messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
        methods.add(call.method);
        seenUris = call.arguments['uris'] as List<Object?>?;
        return <String, Object?>{'approved': seenUris, 'status': 'approved'};
      });
      bool deleteCalled = false;
      await pumpSheet(tester, <OriginalFile>[
        OriginalFile(
          name: '1000000309.png',
          uri:
              'content://media/picker/0/com.android.providers.media.photopicker/media/1000000309',
          delete: () async {
            deleteCalled = true;
            return true;
          },
        ),
      ]);
      await tapDelete(tester);
      expect(methods, <String>['deleteMediaWithConsent']);
      expect(seenUris, <String>[
        'content://media/picker/0/com.android.providers.media.photopicker/media/1000000309',
      ]);
      expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
      expect(deleteCalled, isFalse);
    },
  );

  testWidgets('MediaStore URI 走 deleteMediaWithConsent，确认后计为已删除', (
    WidgetTester tester,
  ) async {
    final List<String> methods = <String>[];
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      methods.add(call.method);
      return <String, Object?>{
        'approved': <String>['content://media/external/video/media/1'],
        'status': 'approved',
      };
    });
    bool deleteCalled = false;
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'a.mp4',
        uri: 'content://media/external/video/media/1',
        delete: () async {
          deleteCalled = true;
          return true;
        },
      ),
    ]);
    await tapDelete(tester);
    expect(methods, <String>['deleteMediaWithConsent']);
    expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
    expect(deleteCalled, isFalse);
  });

  testWidgets(
    'bug 场景：MediaProvider 文档 URI（document/video:1000101920）也走系统删除确认',
    (WidgetTester tester) async {
      final List<String> methods = <String>[];
      List<Object?>? seenUris;
      messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
        methods.add(call.method);
        seenUris = call.arguments['uris'] as List<Object?>?;
        return <String, Object?>{'approved': seenUris, 'status': 'approved'};
      });
      bool deleteCalled = false;
      await pumpSheet(tester, <OriginalFile>[
        OriginalFile(
          name: '1000101920.mp4',
          uri: 'content://com.android.providers.media.documents/document/video%3A1000101920',
          delete: () async {
            deleteCalled = true;
            return true;
          },
        ),
      ]);
      await tapDelete(tester);
      expect(methods, <String>['deleteMediaWithConsent']);
      expect(seenUris, <String>[
        'content://com.android.providers.media.documents/document/video%3A1000101920',
      ]);
      expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
      expect(deleteCalled, isFalse);
    },
  );

  testWidgets('bug 场景：DownloadProvider msf: 文档（下载/QQ 目录 mp4）走系统删除确认', (
    WidgetTester tester,
  ) async {
    final List<String> methods = <String>[];
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      methods.add(call.method);
      return <String, Object?>{
        'approved': <String>[
          'content://com.android.providers.downloads.documents/document/msf%3A1000101920',
        ],
        'status': 'approved',
      };
    });
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: '1000101920.mp4',
        uri: 'content://com.android.providers.downloads.documents/document/msf%3A1000101920',
        delete: () async => fail('系统已确认删除，不应再走直接删除'),
      ),
    ]);
    await tapDelete(tester);
    expect(methods, <String>['deleteMediaWithConsent']);
    expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
  });

  testWidgets('非媒体 URI（无系统删除确认 API）走 SAF 直接删除 deleteUri', (
    WidgetTester tester,
  ) async {
    final List<String> methods = <String>[];
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      methods.add(call.method);
      return true; // deleteUri → 已删除
    });
    const String uri =
        'content://com.android.providers.downloads.documents/document/raw%3Adownload%2Fa.mp4';
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'a.mp4',
        uri: uri,
        delete: () => SafBridge.instance.deleteDocument(uri),
      ),
    ]);
    await tapDelete(tester);
    expect(methods, <String>['deleteUri']);
    expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
  });

  testWidgets('用户在系统删除框点取消 → 「已保留」，不再绕过系统直接删除', (WidgetTester tester) async {
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      return <String, Object?>{'approved': <String>[], 'status': 'cancelled'};
    });
    bool deleteCalled = false;
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'a.mp4',
        uri: 'content://media/external/video/media/1',
        delete: () async {
          deleteCalled = true;
          return true;
        },
      ),
    ]);
    await tapDelete(tester);
    expect(find.textContaining('选择保留'), findsOneWidget);
    expect(find.textContaining('未能删除 1 个'), findsOneWidget);
    expect(deleteCalled, isFalse);
  });

  testWidgets('请求未能发起 → 回落直接删除，失败文案区分「未能发起」', (WidgetTester tester) async {
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      throw PlatformException(code: 'consent_unavailable');
    });
    bool deleteCalled = false;
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'a.mp4',
        uri: 'content://media/external/video/media/1',
        delete: () async {
          deleteCalled = true;
          return false;
        },
      ),
    ]);
    await tapDelete(tester);
    expect(deleteCalled, isTrue);
    expect(find.textContaining('系统删除确认未能发起'), findsOneWidget);
    expect(find.textContaining('未能删除 1 个'), findsOneWidget);
  });

  testWidgets('请求未能发起但来源自身可删除 → 回落删除成功', (WidgetTester tester) async {
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      return <String, Object?>{'approved': <String>[], 'status': 'unavailable'};
    });
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'doc.txt',
        uri: 'content://com.example.readonly/document/1',
        delete: () async => true,
      ),
    ]);
    await tapDelete(tester);
    expect(find.textContaining('已删除 1 个原文件'), findsOneWidget);
    expect(find.textContaining('未能发起'), findsNothing);
  });

  testWidgets('媒体系取消 → 保留不强删；非媒体走 SAF 删除；文案区分「选择保留」', (
    WidgetTester tester,
  ) async {
    final List<String> methods = <String>[];
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      methods.add(call.method);
      return switch (call.method) {
        'deleteMediaWithConsent' => <String, Object?>{
          'approved': <String>[],
          'status': 'cancelled',
        },
        _ => false, // deleteUri → 删除失败
      };
    });
    const String docUri =
        'content://com.android.providers.downloads.documents/document/raw%3Adownload%2Fc.txt';
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'a.mp4',
        uri: 'content://media/external/video/media/1',
        delete: () async => fail('用户已选择保留，不应强删'),
      ),
      OriginalFile(
        name: 'c.txt',
        uri: docUri,
        delete: () => SafBridge.instance.deleteDocument(docUri),
      ),
    ]);
    await tester.tap(find.text('删除原文件（2）'));
    await tester.pumpAndSettle();
    expect(methods, <String>['deleteMediaWithConsent', 'deleteUri']);
    expect(find.textContaining('选择保留'), findsOneWidget);
    expect(find.textContaining('未能发起'), findsNothing);
    expect(find.textContaining('未能删除 2 个'), findsOneWidget);
  });

  testWidgets('系统确认返回但仅部分 URI 实际删除 → 已删的计成功，其余回落来源删除', (
    WidgetTester tester,
  ) async {
    const String uri1 =
        'content://media/picker/0/com.android.providers.media.photopicker/media/1';
    const String uri2 =
        'content://media/picker/0/com.android.providers.media.photopicker/media/2';
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      if (call.method == 'deleteMediaWithConsent') {
        // 原生侧转换 picker URI 后执行，并对真实消失的目标逐个核验。
        return <String, Object?>{
          'approved': <String>[uri1],
          'status': 'approved',
        };
      }
      return false;
    });
    final List<String> fallback = <String>[];
    await pumpSheet(tester, <OriginalFile>[
      OriginalFile(
        name: 'one.jpg',
        uri: uri1,
        delete: () async => fail('系统已确认并核验删除的 URI 不应再次删除'),
      ),
      OriginalFile(
        name: 'two.jpg',
        uri: uri2,
        delete: () async {
          fallback.add(uri2);
          return true;
        },
      ),
    ]);
    await tester.tap(find.text('删除原文件（2）'));
    await tester.pumpAndSettle();
    expect(fallback, <String>[uri2]);
    expect(find.textContaining('已删除 2 个原文件'), findsOneWidget);
  });
}
