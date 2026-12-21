import 'dart:async';
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/data/import_progress.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/app_lock.dart';
import 'package:cipher_shield/ui/pages/home_shell.dart';
import 'package:cipher_shield/ui/pages/import_flow.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

/// 回归（P1）：AppLockGuard 只覆盖真正的读取/解密/写盘临界区。
/// 修复前 `importPickedEntries` 与 `_runImport` 的 begin/end 包住了
/// `showImportResultSheet` / `showOriginalDeleteSheet`，等待用户点按的弹层
/// 会把切后台自动锁无限期推迟（`_onAutoLockTimer` 见 AppLockGuard.inFlight 就重排）。
/// 本文件覆盖：
/// 1. importPickedEntries：I/O 读块期间闸门占用；结果弹层、删除确认弹层展示时已释放；
///    正常结束后 depth 归零（不重复 end）。
/// 2. importPickedEntries：回调抛异常时 onError 被调用且闸门仍正确释放（不成负）。
/// 3. 主壳 `_runImport`（扫描导入目录）：结果/删除弹层展示时闸门已释放且仅释放一次。
Directory _vaultDir() => isolatedVaultRoot;

Directory _scanImportDir() =>
    Directory('${Directory.systemTemp.path}/cipher_shield_import');

Uint8List _pngBytes() {
  final img.Image im = img.Image(width: 64, height: 48);
  img.fill(im, color: img.ColorRgb8(10, 200, 80));
  return Uint8List.fromList(img.encodePng(im));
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

/// 真实异步（文件 I/O / isolate / 平台通道）与假异步混跑时，用 runAsync 推进真实
/// 事件循环，再 pump 推进帧与微任务，直到 [condition] 成立或超时。
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 800,
}) async {
  for (int i = 0; i < attempts && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// 条件成立后继续推进若干帧，等 GlassModalSheet 滑入/滑出动画结束再点击按钮
/// （仅条件成立时弹层可能还在屏幕外动画途中）。
Future<void> _pumpUntilSettled(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 800,
}) async {
  await _pumpUntil(tester, condition, attempts: attempts);
  for (int i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> _seedVault(WidgetTester tester) async {
  final Directory dir = _vaultDir()..createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  core.close(created.handle);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

  final ProviderContainer container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(libraryProvider);
  final bool? unlocked = await tester.runAsync<bool>(
    () => container.read(vaultControllerProvider.notifier).unlock('abcdefghij'),
  );
  expect(unlocked, isTrue);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 150)),
  );
  expect(container.read(libraryProvider.notifier).currentHandle, isNotNull);
  return container;
}

class _ImportLog {
  final List<bool> importing = <bool>[];
  final List<Object> errors = <Object>[];
  final List<bool> lockAtResultCallback = <bool>[];
  final List<bool> lockAtDeleteSheetCheck = <bool>[];
  int resultCount = 0;
}

class _ImportHarness extends ConsumerStatefulWidget {
  const _ImportHarness({
    required this.entries,
    required this.log,
    required this.onResult,
  });

  final List<SafEntry> entries;
  final _ImportLog log;
  final Future<void> Function(BuildContext context, ImportOutcome out) onResult;

  @override
  ConsumerState<_ImportHarness> createState() => _ImportHarnessState();
}

class _ImportHarnessState extends ConsumerState<_ImportHarness> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () {
            unawaited(
              importPickedEntries(
                ref: ref,
                context: context,
                source: '测试导入',
                entries: widget.entries,
                onImporting: (bool v) => widget.log.importing.add(v),
                onResult: (ImportOutcome out) =>
                    widget.onResult(context, out),
                onError: (Object e) => widget.log.errors.add(e),
              ),
            );
          },
          child: const Text('开始导入'),
        ),
      ),
    );
  }
}

/// 供 cbx/saf 通道 mock 使用的分块数据源（open → read* → close）。
class _ChunkFeed {
  _ChunkFeed(this.bytes);
  final Uint8List bytes;
  int _offset = 0;

  Uint8List next(int maxBytes) {
    if (_offset >= bytes.length || maxBytes <= 0) return Uint8List(0);
    final int end = (_offset + maxBytes) > bytes.length
        ? bytes.length
        : _offset + maxBytes;
    final Uint8List chunk = Uint8List.fromList(
      Uint8List.sublistView(bytes, _offset, end),
    );
    _offset = end;
    return chunk;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel safChannel = MethodChannel('cbx/saf');
  const MethodChannel permChannel = MethodChannel('cbx/permissions');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final Map<int, _ChunkFeed> feeds = <int, _ChunkFeed>{};
  final Map<String, Uint8List> bytesByUri = <String, Uint8List>{};
  final List<bool> lockDuringRead = <bool>[];
  int nextHandle = 1;

  setUp(() {
    startIsolatedVault('import_flow_guard');
    AppLockGuard.resetForTest();
    feeds.clear();
    bytesByUri.clear();
    lockDuringRead.clear();
    nextHandle = 1;
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
    final Directory scan = _scanImportDir();
    if (scan.existsSync()) scan.deleteSync(recursive: true);

    messenger.setMockMethodCallHandler(
      permChannel,
      (MethodCall call) async => <String, Object?>{},
    );
    messenger.setMockMethodCallHandler(safChannel, (MethodCall call) async {
      switch (call.method) {
        case 'openRead':
          final String uri = call.arguments['uri'] as String;
          final Uint8List? data = bytesByUri[uri];
          if (data == null) {
            throw PlatformException(code: 'not_found', message: uri);
          }
          final int handle = nextHandle++;
          feeds[handle] = _ChunkFeed(data);
          return handle;
        case 'readChunk':
          final int handle = (call.arguments['handle'] as num).toInt();
          final int maxBytes = (call.arguments['maxBytes'] as num).toInt();
          final Uint8List chunk =
              feeds[handle]?.next(maxBytes) ?? Uint8List(0);
          if (chunk.isNotEmpty) {
            // 读块是真正的临界区 I/O：此刻闸门必须处于占用状态。
            lockDuringRead.add(AppLockGuard.inFlight);
          }
          return chunk;
        case 'closeRead':
          feeds.remove((call.arguments['handle'] as num).toInt());
          return null;
        case 'deleteUri':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    endIsolatedVault();
    messenger.setMockMethodCallHandler(safChannel, null);
    messenger.setMockMethodCallHandler(permChannel, null);
    final Directory scan = _scanImportDir();
    if (scan.existsSync()) scan.deleteSync(recursive: true);
    for (final Directory d in <Directory>[
      _vaultDir(),
      Directory('${_vaultDir().path}_decoy'),
    ]) {
      try {
        if (d.existsSync()) d.deleteSync(recursive: true);
      } catch (_) {}
    }
    AppLockGuard.resetForTest();
  });

  testWidgets(
    'importPickedEntries：I/O 时占用闸门；结果弹层与删除确认弹层展示时已释放（不重复 end）',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final ProviderContainer container = await _seedVault(tester);
      final Uint8List png = _pngBytes();
      const String uri = 'content://com.example.test/document/a.png';
      bytesByUri[uri] = png;
      final SafEntry entry = SafEntry(
        path: 'a.png',
        uri: uri,
        size: png.length,
        mime: 'image/png',
      );
      final _ImportLog log = _ImportLog();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: _ImportHarness(
              entries: <SafEntry>[entry],
              log: log,
              onResult: (BuildContext context, ImportOutcome out) async {
                log.resultCount++;
                log.lockAtResultCallback.add(AppLockGuard.inFlight);
                await showImportResultSheet(context, '测试导入', out);
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始导入'));
      await _pumpUntilSettled(
        tester,
        () => find.text('导入结果').evaluate().isNotEmpty,
      );

      // 结果弹层已显示：读取完成并已释放闸门；读取期间闸门确实被占用。
      expect(find.text('导入结果'), findsOneWidget);
      expect(log.resultCount, 1);
      expect(log.errors, isEmpty);
      expect(lockDuringRead, isNotEmpty);
      expect(
        lockDuringRead.every((bool held) => held),
        isTrue,
        reason: '读取块期间 AppLockGuard 必须处于占用状态',
      );
      expect(log.lockAtResultCallback, <bool>[false]);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      // 条目已经入库。
      expect(container.read(libraryProvider).entries.length, 1);

      // 关闭结果弹层 → 展示「是否删除原文件」确认弹层：仍不占闸门。
      await tester.tap(find.text('好的'));
      await _pumpUntilSettled(
        tester,
        () => find.text('导入完成').evaluate().isNotEmpty,
      );
      expect(find.text('导入完成'), findsOneWidget);
      log.lockAtDeleteSheetCheck.add(AppLockGuard.inFlight);
      expect(log.lockAtDeleteSheetCheck, <bool>[false]);
      expect(AppLockGuard.depth, 0);

      // 选择保留原文件 → 流程收尾成功，不重复 end（depth 保持 0，不为负）。
      await tester.tap(find.text('保留原文件'));
      await _pumpUntil(
        tester,
        () =>
            log.importing.isNotEmpty &&
            !log.importing.last &&
            container.read(importProgressProvider) == null,
      );
      expect(log.errors, isEmpty);
      expect(log.importing.first, isTrue);
      expect(log.importing.last, isFalse);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    },
  );

  testWidgets(
    'importPickedEntries：回调抛异常时调用 onError 并释放闸门（不成负、不泄漏）',
    (WidgetTester tester) async {
      final ProviderContainer container = await _seedVault(tester);
      final _ImportLog log = _ImportLog();

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: _ImportHarness(
              entries: const <SafEntry>[],
              log: log,
              onResult: (BuildContext context, ImportOutcome out) async {
                log.lockAtResultCallback.add(AppLockGuard.inFlight);
                throw StateError('结果回调失败');
              },
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始导入'));
      await _pumpUntil(
        tester,
        () => log.errors.isNotEmpty && log.importing.isNotEmpty &&
            !log.importing.last,
      );

      expect(log.errors.length, 1);
      expect(log.errors.single.toString(), contains('结果回调失败'));
      expect(log.lockAtResultCallback, <bool>[false]);
      expect(log.importing.first, isTrue);
      expect(log.importing.last, isFalse);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      expect(container.read(importProgressProvider), isNull);
    },
  );

  testWidgets(
    '主壳扫描导入目录：结果弹层 / 删除确认弹层展示时 AppLockGuard 已释放，完成后 depth 归零',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      // 预置导入目录（桌面测试环境 _importSourceDir() 返回系统临时目录下的该目录）。
      final Directory scan = _scanImportDir()..createSync(recursive: true);
      File('${scan.path}/photo.png').writeAsBytesSync(_pngBytes());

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
      expect(find.text('图片'), findsWidgets);

      // 打开导入弹层并点击「扫描导入目录」触发 _runImport。
      await tester.tap(find.text('导入数据').first);
      await tester.pumpAndSettle();
      expect(find.text('扫描导入目录'), findsOneWidget);
      await tester.tap(find.text('扫描导入目录'));
      await tester.pump();

      await _pumpUntilSettled(
        tester,
        () => find.text('导入结果').evaluate().isNotEmpty,
        attempts: 1500,
      );
      // 结果弹层展示期间：自动锁不应再被导入流程占用。
      expect(find.text('导入结果'), findsOneWidget);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);

      await tester.tap(find.text('好的'));
      await _pumpUntilSettled(
        tester,
        () => find.text('导入完成').evaluate().isNotEmpty,
      );
      expect(find.text('导入完成'), findsOneWidget);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);

      await tester.tap(find.text('保留原文件'));
      await _pumpUntilSettled(
        tester,
        () =>
            find.text('导入完成').evaluate().isEmpty &&
            find.text('导入中…').evaluate().isEmpty,
      );
      expect(find.text('导入完成'), findsNothing);
      expect(find.text('导入结果'), findsNothing);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      final ProviderContainer container = ProviderScope.containerOf(
        tester.element(find.byType(HomeShell)),
      );
      expect(
        container.read(libraryProvider).entries.map((e) => e.fileName),
        contains('photo.png'),
      );
      expect(container.read(importProgressProvider), isNull);
    },
  );
}
