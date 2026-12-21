import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/security/app_lock.dart';
import 'package:cipher_shield/security/ime_guard.dart';
import 'package:cipher_shield/ui/pages/backup_page.dart';
import 'package:cipher_shield/ui/widgets/secret_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 可暂停的 SAF 假宿主：
/// - `createDocument` 返回 [createResult] 的 future，模拟用户停留在系统保存选择器；
/// - `writeChunk` 首次调用时发出 [writeStarted]，随后等待 [allowWrite]，模拟写盘阶段；
/// - 同时记录调用时观察到的 [AppLockGuard.depth]，用于验证闸门边界。
class _GatedSafHost {
  final Completer<String?> createResult = Completer<String?>();
  final Completer<void> writeStarted = Completer<void>();
  final Completer<void> allowWrite = Completer<void>();
  final List<String> methods = <String>[];
  final BytesBuilder written = BytesBuilder(copy: false);
  final List<int> closedHandles = <int>[];
  final List<String> deletedUris = <String>[];
  int _nextHandle = 0;
  int? depthWhenCreateDocumentCalled;
  int? depthWhenWriteStarted;

  Future<Object?> handle(MethodCall call) async {
    methods.add(call.method);
    final Map<dynamic, dynamic> args =
        call.arguments as Map<dynamic, dynamic>;
    switch (call.method) {
      case 'createDocument':
        depthWhenCreateDocumentCalled = AppLockGuard.depth;
        return await createResult.future;
      case 'openWrite':
        return ++_nextHandle;
      case 'writeChunk':
        depthWhenWriteStarted = AppLockGuard.depth;
        if (!writeStarted.isCompleted) writeStarted.complete();
        await allowWrite.future;
        written.add(Uint8List.fromList(args['bytes'] as List<int>));
        return null;
      case 'closeWrite':
        closedHandles.add(args['handle'] as int);
        return null;
      case 'deleteUri':
        deletedUris.add(args['uri'] as String);
        return true;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel pathChannel = MethodChannel(
    'plugins.flutter.io/path_provider',
  );
  const MethodChannel safChannel = MethodChannel('cbx/saf');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory sup;
  final Uint8List payload = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);

  setUp(() {
    AppLockGuard.resetForTest();
    sup = Directory.systemTemp.createTempSync('cbx_backup_security_test');
    Directory('${sup.path}/vault').createSync(recursive: true);
    final Directory backups = Directory('${sup.path}/backups')
      ..createSync(recursive: true);
    File(
      '${backups.path}/cipher_shield_20260102_030405.cbbx',
    ).writeAsBytesSync(payload);
    messenger.setMockMethodCallHandler(pathChannel, (MethodCall call) async {
      if (call.method == 'getApplicationSupportDirectory') return sup.path;
      return null;
    });
  });

  tearDown(() {
    AppLockGuard.resetForTest();
    messenger.setMockMethodCallHandler(pathChannel, null);
    messenger.setMockMethodCallHandler(safChannel, null);
    try {
      if (sup.existsSync()) sup.deleteSync(recursive: true);
    } catch (_) {
      // Windows 测试宿主偶有句柄未释放，清理失败不影响断言结果。
    }
  });

  // 说明：同 backup_export_test.dart —— testWidgets 的 fake async 不推进
  // dart:io 异步，且玻璃按钮后台 Ticker 让 pumpAndSettle 无法等到无帧，
  // 因此用 runAsync 推进真实 IO，再固定步进渲染结果帧。
  Future<void> step(WidgetTester tester, {int rounds = 3}) async {
    for (int i = 0; i < rounds; i++) {
      await tester.runAsync<void>(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpUntil(
    WidgetTester tester,
    Finder finder, {
    int maxRounds = 80,
  }) async {
    for (int i = 0; i < maxRounds; i++) {
      if (finder.evaluate().isNotEmpty) return;
      await step(tester, rounds: 1);
    }
  }

  Future<void> pumpUntilGone(
    WidgetTester tester,
    Finder finder, {
    int maxRounds = 80,
  }) async {
    for (int i = 0; i < maxRounds; i++) {
      if (finder.evaluate().isEmpty) return;
      await step(tester, rounds: 1);
    }
  }

  Future<void> waitFor(
    WidgetTester tester,
    bool Function() condition, {
    int maxRounds = 80,
  }) async {
    for (int i = 0; i < maxRounds && !condition(); i++) {
      await step(tester, rounds: 1);
    }
  }

  Future<void> flushSnackBars(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 10));
  }

  Future<void> pumpBackupPage(
    WidgetTester tester, {
    Future<String> Function(String password)? exporter,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: BackupPage(unboundMetaExporter: exporter)),
      ),
    );
    await pumpUntil(
      tester,
      find.text('cipher_shield_20260102_030405.cbbx'),
    );
  }

  Finder passwordFieldFinder() => find.descendant(
    of: find.byType(SecretField),
    matching: find.byType(TextField),
  );

  testWidgets(
    '主密码确认弹窗使用 ImeGuard + SecretField 加固，确认后仍传递原密码',
    (WidgetTester tester) async {
      String? received;
      await pumpBackupPage(
        tester,
        exporter: (String pw) async {
          received = pw;
          // 捕获后立刻中断，避免在本用例里重复验证完整备份流程。
          throw StateError('stop-after-capture');
        },
      );
      await tester.tap(find.text('创建整库备份'));
      await pumpUntil(tester, find.text('验证主密码'));
      await step(tester, rounds: 1);

      // 结构：ImeGuard 直接包住 SecretField，弹窗内没有裸 TextField。
      expect(find.byType(ImeGuard), findsOneWidget);
      expect(find.byType(SecretField), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ImeGuard),
          matching: find.byType(SecretField),
        ),
        findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byType(SecretField),
          matching: find.byType(ImeGuard),
        ),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(passwordFieldFinder(), findsOneWidget);

      // SecretField 的输入面加固参数。
      final TextField field = tester.widget<TextField>(
        passwordFieldFinder(),
      );
      expect(field.obscureText, isTrue);
      expect(field.enableSuggestions, isFalse);
      expect(field.autocorrect, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.autofillHints, isNull);
      expect(field.enableInteractiveSelection, isFalse);
      expect(field.maxLines, 1);
      expect(
        field.focusNode?.hasFocus,
        isTrue,
        reason: '打开弹窗后主密码框应自动获得焦点（保留原 autofocus 体验）',
      );

      await tester.enterText(passwordFieldFinder(), 'TestPass2026Xy');
      await tester.tap(find.text('确认'));
      await pumpUntil(tester, find.textContaining('备份失败'));
      expect(received, 'TestPass2026Xy');
      // 弹窗退场动画结束后不再有标题（路由已弹出）。
      await pumpUntilGone(tester, find.text('验证主密码'));
      expect(find.text('验证主密码'), findsNothing);
    },
  );

  testWidgets('主密码弹窗：键盘完成键提交，继续走原确认逻辑', (
    WidgetTester tester,
  ) async {
    String? received;
    await pumpBackupPage(
      tester,
      exporter: (String pw) async {
        received = pw;
        throw StateError('stop-after-capture');
      },
    );
    await tester.tap(find.text('创建整库备份'));
    await pumpUntil(tester, find.text('验证主密码'));
    await step(tester, rounds: 1);
    await tester.enterText(passwordFieldFinder(), 'SubmitPass2026Ab');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(tester, find.textContaining('备份失败'));
    expect(received, 'SubmitPass2026Ab');
    await pumpUntilGone(tester, find.text('验证主密码'));
    expect(find.text('验证主密码'), findsNothing);
  });

  testWidgets('主密码弹窗：空密码确认与取消都不触发生成（保持原校验）', (
    WidgetTester tester,
  ) async {
    int calls = 0;
    await pumpBackupPage(
      tester,
      exporter: (String pw) async {
        calls++;
        return '{"v":1,"unbound":true}';
      },
    );

    // 空密码点确认：弹窗关闭，但不进入生成流程。
    await tester.tap(find.text('创建整库备份'));
    await pumpUntil(tester, find.text('验证主密码'));
    await step(tester, rounds: 1);
    await tester.tap(find.text('确认'));
    await pumpUntilGone(tester, find.text('验证主密码'));
    await step(tester, rounds: 3);
    expect(find.text('验证主密码'), findsNothing);
    expect(calls, 0);
    expect(find.textContaining('备份完成'), findsNothing);
    expect(find.textContaining('正在生成解绑备份'), findsNothing);

    // 输入后点取消：同样不触发生成。
    await tester.tap(find.text('创建整库备份'));
    await pumpUntil(tester, find.text('验证主密码'));
    await step(tester, rounds: 1);
    await tester.enterText(passwordFieldFinder(), 'ShouldNotBeUsed1');
    await tester.tap(find.text('取消'));
    await pumpUntilGone(tester, find.text('验证主密码'));
    await step(tester, rounds: 3);
    expect(find.text('验证主密码'), findsNothing);
    expect(calls, 0);
  });

  testWidgets(
    '导出：系统保存选择器挂起期间不持有闸门，拷贝阶段持有且只持有一次，结束释放',
    (WidgetTester tester) async {
      final _GatedSafHost host = _GatedSafHost();
      messenger.setMockMethodCallHandler(safChannel, host.handle);
      await pumpBackupPage(tester);

      await tester.tap(find.text('导出'));
      await waitFor(
        tester,
        () => host.methods.contains('createDocument'),
      );
      expect(host.methods, contains('createDocument'));
      // 用户停留在系统保存位置选择器：不得持有自动锁闸门。
      expect(host.depthWhenCreateDocumentCalled, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(
        AppLockGuard.inFlight,
        isFalse,
        reason: '选择器挂起期间闸门必须保持 false，自动锁定不能被延后',
      );
      expect(AppLockGuard.depth, 0);
      expect(host.methods, isNot(contains('openWrite')));
      expect(host.methods, isNot(contains('writeChunk')));

      // 选择器返回目标 → 开始写文件：只有此时才持有闸门。
      host.createResult.complete(
        'content://com.android.externalstorage.documents/document/'
        'primary%3ADownload%2Fcipher_shield_20260102_030405.cbbx',
      );
      await waitFor(tester, () => host.writeStarted.isCompleted);
      expect(host.writeStarted.isCompleted, isTrue);
      expect(host.depthWhenWriteStarted, 1);
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);

      // 拷贝完成（含关闭 sink）后闸门释放，UI 正常提示导出成功。
      host.allowWrite.complete();
      await pumpUntil(
        tester,
        find.textContaining(
          '备份已导出到：Download/cipher_shield_20260102_030405.cbbx',
        ),
      );
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      expect(host.written.toBytes(), payload);
      expect(host.closedHandles, hasLength(1));
      expect(host.deletedUris, isEmpty);
      await flushSnackBars(tester);
      expect(AppLockGuard.depth, 0);
    },
  );
}
