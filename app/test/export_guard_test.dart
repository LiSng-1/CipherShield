import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/export_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/security/app_lock.dart';
import 'package:cipher_shield/security/ime_guard.dart';
import 'package:cipher_shield/ui/widgets/export_sheet.dart';
import 'package:cipher_shield/ui/widgets/partial_export_sheet.dart';
import 'package:cipher_shield/ui/widgets/secret_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 回归（P1-同类）：`AppLockGuard` 只允许覆盖真正的导出 I/O 临界区。
///
/// 修复前 `exportEntryWithUi` / `showPartialExportSheet` 把整个流程包进
/// `AppLockGuard.protectAsync`：用户停留在生物识别提示、导出密码弹层、
/// 系统保存选择器（SAF createDocument），甚至「导出完成」结果弹层期间，
/// 闸门一直不放（app.dart 自动锁计时器看到 `AppLockGuard.inFlight` 就每 2s
/// 重排），自动锁定被无限期推迟。
///
/// 本文件通过 mock 平台通道 + 可暂停的假 sink / 假 SAF 宿主，精确采样各阶段
/// 的 [AppLockGuard.depth]：
/// 1. 生物识别、导出密码、保存位置选择器等待期间 depth == 0；
/// 2. 真正流式解密写 sink / 转加密打包 / 复制到 SAF 目标期间 depth == 1；
/// 3. 成功结果弹层展示（用户停留）、取消、失败后 depth 回到 0 且不成负。

Uint8List _payload(int seed) => Uint8List.fromList(
  List<int>.generate(64, (int i) => (i * 13 + seed) & 0xFF),
);

Entry _entry({
  required String id,
  required String fileName,
  required Uint8List payload,
}) => Entry(
  id: id,
  kind: EntryKind.file,
  fileName: fileName,
  plainSize: payload.length,
  plainSha256: sha256.convert(payload).toString(),
  takenAt: 0,
  importedAt: 0,
  objSalt: '',
);

/// 仅提供导出所需的最小库状态：当前会话句柄 + 保险库目录（隔离的临时目录），
/// 不读写桌面共享测试库。
class _FakeLibrary extends LibraryController {
  _FakeLibrary({required this.handle, required this.dirPath});

  final int handle;
  final String dirPath;

  @override
  LibraryState build() => const LibraryState(loaded: true);

  @override
  int? get currentHandle => handle;

  @override
  String? get vaultDir => dirPath;
}

/// 生物识别通道假宿主：`authenticate` 可被 [gate] 暂停，便于在“用户停留在
/// 生物识别提示”时采样闸门状态；记录调用时的闸门深度。
class _BiometricHost {
  _BiometricHost({this.allow = true});

  bool allow;
  Completer<void>? gate;
  final Completer<void> started = Completer<void>();
  int? depthAtCanAuthenticate;
  int? depthAtAuthenticate;
  int authenticateCalls = 0;

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'canAuthenticate':
        depthAtCanAuthenticate = AppLockGuard.depth;
        return true;
      case 'authenticate':
        authenticateCalls++;
        depthAtAuthenticate = AppLockGuard.depth;
        if (!started.isCompleted) started.complete();
        final Completer<void>? g = gate;
        if (g != null) await g.future;
        return allow;
      default:
        return null;
    }
  }
}

/// 可暂停的假明文导出目标：首次 `write` 发出 [writeStarted]，随后等待
/// [allowWrite] 才真正写完，用于在“拷贝阶段”精确采样闸门状态。
class _GatedSink implements ExportSink {
  final Completer<void> writeStarted = Completer<void>();
  final Completer<void> allowWrite = Completer<void>();
  final List<int> written = <int>[];
  int? depthInWrite;
  int? depthInClose;
  bool closed = false;
  bool aborted = false;

  @override
  Future<void> write(Uint8List chunk) async {
    depthInWrite ??= AppLockGuard.depth;
    if (!writeStarted.isCompleted) writeStarted.complete();
    await allowWrite.future;
    written.addAll(chunk);
  }

  @override
  Future<void> close() async {
    depthInClose = AppLockGuard.depth;
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
  }
}

/// 首次写入即失败的假目标：记录进入 write 时观察到的闸门深度。
class _ThrowingSink implements ExportSink {
  int? depthInWrite;
  bool closed = false;
  bool aborted = false;

  @override
  Future<void> write(Uint8List chunk) async {
    depthInWrite = AppLockGuard.depth;
    throw StateError('disk full');
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
  }
}

/// 可暂停的假 `cbx/saf` 宿主：openWrite / writeChunk（可暂停或抛错）/
/// closeWrite / deleteUri；记录调用时观察到的闸门深度。
class _SafHost {
  _SafHost({this.failWrite = false});

  final bool failWrite;
  final Completer<void> writeStarted = Completer<void>();
  final Completer<void> allowWrite = Completer<void>();
  final List<String> methods = <String>[];
  final BytesBuilder written = BytesBuilder(copy: false);
  final List<int> closedHandles = <int>[];
  final List<String> deletedUris = <String>[];
  int? depthInWriteChunk;
  int? depthInCloseWrite;
  int _nextHandle = 0;

  Future<Object?> handle(MethodCall call) async {
    methods.add(call.method);
    final Map<dynamic, dynamic> args = call.arguments as Map<dynamic, dynamic>;
    switch (call.method) {
      case 'openWrite':
        return ++_nextHandle;
      case 'writeChunk':
        depthInWriteChunk ??= AppLockGuard.depth;
        if (!writeStarted.isCompleted) writeStarted.complete();
        await allowWrite.future;
        if (failWrite) {
          throw PlatformException(code: 'io', message: 'disk full');
        }
        written.add(Uint8List.fromList(args['bytes'] as List<int>));
        return null;
      case 'closeWrite':
        depthInCloseWrite = AppLockGuard.depth;
        closedHandles.add((args['handle'] as num).toInt());
        return null;
      case 'deleteUri':
        deletedUris.add(args['uri'] as String);
        return true;
      case 'createDocument':
        // 注入 pickTarget 后不应再走原生系统选择器。
        throw StateError('unexpected createDocument');
    }
    return null;
  }
}

/// 单文件导出测试宿主：点击按钮调用真实的 `exportEntryWithUi`。
class _ExportHarness extends ConsumerStatefulWidget {
  const _ExportHarness({
    required this.entry,
    required this.pickSink,
    required this.done,
    required this.errors,
  });

  final Entry entry;
  final ExportSinkPicker pickSink;
  final Completer<void> done;
  final List<Object> errors;

  @override
  ConsumerState<_ExportHarness> createState() => _ExportHarnessState();
}

class _ExportHarnessState extends ConsumerState<_ExportHarness> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            try {
              await exportEntryWithUi(
                context,
                ref,
                widget.entry,
                pickSink: widget.pickSink,
              );
            } catch (error) {
              widget.errors.add(error);
            } finally {
              if (!widget.done.isCompleted) widget.done.complete();
            }
          },
          child: const Text('开始单文件导出'),
        ),
      ),
    );
  }
}

/// 部分加密导出测试宿主：点击按钮调用真实的 `showPartialExportSheet`。
class _PartialHarness extends ConsumerStatefulWidget {
  const _PartialHarness({
    required this.entries,
    this.pickTarget,
    required this.done,
    required this.errors,
  });

  final List<Entry> entries;
  final PartialExportTargetPicker? pickTarget;
  final Completer<void> done;
  final List<Object> errors;

  @override
  ConsumerState<_PartialHarness> createState() => _PartialHarnessState();
}

class _PartialHarnessState extends ConsumerState<_PartialHarness> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () async {
            try {
              await showPartialExportSheet(
                context,
                ref,
                widget.entries,
                pickTarget: widget.pickTarget,
              );
            } catch (error) {
              widget.errors.add(error);
            } finally {
              if (!widget.done.isCompleted) widget.done.complete();
            }
          },
          child: const Text('开始部分加密导出'),
        ),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel biometricChannel = MethodChannel('cbx/biometric');
  const MethodChannel safChannel = MethodChannel('cbx/saf');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory tmp;
  late Directory vaultDir;
  late CbxCore core;
  late int handle;

  setUp(() {
    AppLockGuard.resetForTest();
    tmp = Directory.systemTemp.createTempSync('cbx_export_guard_test');
    vaultDir = Directory('${tmp.path}/vault')..createSync(recursive: true);
    Directory('${vaultDir.path}/objects').createSync(recursive: true);
    core = CbxCore.instance();
    handle = core.createVault('main-pass-123', mKib: 1024, t: 1, p: 1).handle;
  });

  tearDown(() {
    AppLockGuard.resetForTest();
    messenger.setMockMethodCallHandler(biometricChannel, null);
    messenger.setMockMethodCallHandler(safChannel, null);
    try {
      core.close(handle);
    } catch (_) {}
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  void writeObject(String id, String fileName, Uint8List payload) {
    File('${vaultDir.path}/objects/$id.cbox')
        .writeAsBytesSync(core.encryptBytes(handle, fileName, payload));
  }

  ProviderContainer scope() {
    final _FakeLibrary lib = _FakeLibrary(
      handle: handle,
      dirPath: vaultDir.path,
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => lib)],
    );
    addTearDown(container.dispose);
    return container;
  }

  /// 导出密码弹层内容较高：默认 800×600 测试视口会把底部按钮挤出屏幕/溢出。
  /// 放大逻辑视口（600×1200）后再渲染弹层。
  void useTallSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  /// 只推进假时钟（不推进真实 I/O）：让底部弹层的入场/退场动画走完，避免在
  /// 动画途中点击到屏幕外/仍残留的旧弹层。
  Future<void> settleFrames(WidgetTester tester, {int frames = 8}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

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
    bool Function() condition, {
    int maxRounds = 120,
    String reason = '等待条件超时',
  }) async {
    for (int i = 0; i < maxRounds && !condition(); i++) {
      await step(tester, rounds: 1);
    }
    if (!condition()) fail(reason);
  }

  Finder passwordFields() => find.descendant(
    of: find.byType(SecretField),
    matching: find.byType(TextField),
  );

  group('exportEntryWithUi（单文件解密导出）', () {
    testWidgets('生物识别/保存选择器等待时不持闸门；写 sink 期间持有一次；结果弹层停留时已释放', (
      WidgetTester tester,
    ) async {
      final Uint8List payload = _payload(1);
      writeObject('e1', 'secret.bin', payload);
      final Entry entry = _entry(
        id: 'e1',
        fileName: 'secret.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost()..gate = Completer<void>();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);

      final _GatedSink sink = _GatedSink();
      final Completer<ExportSink?> pickGate = Completer<ExportSink?>();
      bool pickerCalled = false;
      int? depthInPicker;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _ExportHarness(
              entry: entry,
              pickSink: (String fileName, String mime) {
                pickerCalled = true;
                depthInPicker = AppLockGuard.depth;
                return pickGate.future;
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始单文件导出'));
      await pumpUntil(tester, () => bio.started.isCompleted);

      // 用户停留在生物识别提示：闸门必须释放。
      expect(bio.depthAtCanAuthenticate, 0);
      expect(bio.depthAtAuthenticate, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '生物识别等待期间不得持有闸门');
      expect(pickerCalled, isFalse, reason: '生物识别未通过前不应进入保存选择');
      expect(find.text('正在导出'), findsNothing);

      bio.gate!.complete();
      await pumpUntil(tester, () => pickerCalled);

      // 用户停留在系统保存选择器：闸门必须释放，进度弹层尚未出现。
      expect(depthInPicker, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '保存选择器等待期间不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('正在导出'), findsNothing);
      expect(sink.writeStarted.isCompleted, isFalse);

      // 选择器返回目标 → 真正开始流式写文件：此时才持有闸门，且只持有一次。
      pickGate.complete(sink);
      await pumpUntil(
        tester,
        () => sink.writeStarted.isCompleted,
        reason: '应开始向目标 sink 分块写明文',
      );
      expect(sink.depthInWrite, 1, reason: '写 sink 阶段应处于临界区内');
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);
      expect(find.text('正在导出'), findsOneWidget);
      // 拷贝挂起期间继续持有闸门，不会提前释放。
      await step(tester, rounds: 3);
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);
      expect(sink.closed, isFalse);

      // 写完并关闭 sink 后闸门释放；结果弹层停留期间保持释放。
      sink.allowWrite.complete();
      await pumpUntil(
        tester,
        () => find.text('导出完成').evaluate().isNotEmpty,
        maxRounds: 200,
        reason: '导出完成后应展示结果弹层',
      );
      expect(sink.depthInClose, 1, reason: '关闭 sink 仍应在临界区内');
      expect(sink.closed, isTrue);
      expect(sink.aborted, isFalse);
      expect(sink.written, payload);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '结果弹层等待用户点「完成」时不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('导出完成'), findsOneWidget);

      await tester.tap(find.text('完成'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('生物识别取消：全程不持闸门、不打开选择器与进度弹层，depth 归零', (
      WidgetTester tester,
    ) async {
      final Uint8List payload = _payload(2);
      writeObject('e2', 'cancel_bio.bin', payload);
      final Entry entry = _entry(
        id: 'e2',
        fileName: 'cancel_bio.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost(allow: false)
        ..gate = Completer<void>();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);

      bool pickerCalled = false;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _ExportHarness(
              entry: entry,
              pickSink: (String fileName, String mime) async {
                pickerCalled = true;
                return _GatedSink();
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始单文件导出'));
      await pumpUntil(tester, () => bio.started.isCompleted);
      expect(bio.depthAtAuthenticate, 0);
      await step(tester, rounds: 3);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);

      bio.gate!.complete();
      await pumpUntil(
        tester,
        () => find.text('已取消导出').evaluate().isNotEmpty,
        reason: '生物识别取消应提示已取消导出',
      );
      await pumpUntil(tester, () => done.isCompleted);
      expect(bio.authenticateCalls, 1);
      expect(pickerCalled, isFalse, reason: '生物识别取消后不得进入保存选择');
      expect(find.text('正在导出'), findsNothing);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('保存选择器取消：等待期间不持闸门，不写 sink，depth 归零', (
      WidgetTester tester,
    ) async {
      final Uint8List payload = _payload(3);
      writeObject('e3', 'cancel_pick.bin', payload);
      final Entry entry = _entry(
        id: 'e3',
        fileName: 'cancel_pick.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);

      final Completer<ExportSink?> pickGate = Completer<ExportSink?>();
      bool pickerCalled = false;
      int? depthInPicker;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _ExportHarness(
              entry: entry,
              pickSink: (String fileName, String mime) {
                pickerCalled = true;
                depthInPicker = AppLockGuard.depth;
                return pickGate.future;
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始单文件导出'));
      await pumpUntil(tester, () => pickerCalled);
      expect(depthInPicker, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '选择器等待期间不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('正在导出'), findsNothing);

      pickGate.complete(null);
      await pumpUntil(
        tester,
        () => find.text('已取消导出').evaluate().isNotEmpty,
        reason: '选择器取消应提示已取消导出',
      );
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(find.text('正在导出'), findsNothing);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('写 sink 失败：失败前位于临界区；失败结果展示时闸门已配对释放且 sink 已 abort', (
      WidgetTester tester,
    ) async {
      final Uint8List payload = _payload(4);
      writeObject('e4', 'fail.bin', payload);
      final Entry entry = _entry(
        id: 'e4',
        fileName: 'fail.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _ThrowingSink sink = _ThrowingSink();
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _ExportHarness(
              entry: entry,
              pickSink: (String fileName, String mime) async => sink,
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始单文件导出'));
      await pumpUntil(
        tester,
        () => find.textContaining('disk full').evaluate().isNotEmpty,
        reason: '写入失败应展示失败原因',
      );
      expect(sink.depthInWrite, 1, reason: '失败发生在导出临界区内');
      expect(sink.aborted, isTrue, reason: '失败清理逻辑（sink.abort）必须保留');
      expect(sink.closed, isFalse);
      expect(find.text('导出失败'), findsOneWidget);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '失败结果等待关闭时不得持有闸门');
      expect(AppLockGuard.depth, 0);

      await tester.tap(find.text('关闭'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('保存选择器抛异常：不进入临界区、异常向上传播、depth 归零', (WidgetTester tester) async {
      final Uint8List payload = _payload(5);
      writeObject('e5', 'pick_throw.bin', payload);
      final Entry entry = _entry(
        id: 'e5',
        fileName: 'pick_throw.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      int? depthInPicker;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _ExportHarness(
              entry: entry,
              pickSink: (String fileName, String mime) {
                depthInPicker = AppLockGuard.depth;
                throw StateError('picker crashed');
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始单文件导出'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(depthInPicker, 0);
      expect(errors, hasLength(1));
      expect(errors.single.toString(), contains('picker crashed'));
      expect(find.text('正在导出'), findsNothing);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });
  });

  group('showPartialExportSheet（部分自选加密导出 CBBX）', () {
    testWidgets('生物识别/密码/保存选择器等待时不持闸门；转加密与写 SAF 时持有一次；完成展示时已释放', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(6);
      writeObject('pe1', 'part.bin', payload);
      final Entry entry = _entry(
        id: 'pe1',
        fileName: 'part.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost()..gate = Completer<void>();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _SafHost saf = _SafHost();
      messenger.setMockMethodCallHandler(safChannel, saf.handle);

      final Completer<String?> targetGate = Completer<String?>();
      bool pickerCalled = false;
      int? depthInPicker;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              pickTarget: ({required String fileName, required String mime}) {
                pickerCalled = true;
                depthInPicker = AppLockGuard.depth;
                return targetGate.future;
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(tester, () => bio.started.isCompleted);

      // 用户停留在生物识别提示：闸门释放。
      expect(bio.depthAtCanAuthenticate, 0);
      expect(bio.depthAtAuthenticate, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '生物识别等待期间不得持有闸门');
      expect(find.text('设置导出密码'), findsNothing);
      expect(pickerCalled, isFalse);

      bio.gate!.complete();
      await pumpUntil(
        tester,
        () => find.text('设置导出密码').evaluate().isNotEmpty,
        reason: '生物识别通过后应弹出导出密码弹层',
      );
      await settleFrames(tester);

      // 用户停留在导出密码弹层：闸门必须释放（密码可长时间思考/输入）。
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '导出密码弹层等待输入期间不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.byType(ImeGuard), findsNWidgets(2));
      expect(find.byType(SecretField), findsNWidgets(2));
      expect(pickerCalled, isFalse);

      // 原有密码校验逻辑保留：长度策略 / 两次不一致都不关闭弹层、不持闸门。
      await tester.enterText(passwordFields().at(0), 'short');
      await tester.enterText(passwordFields().at(1), 'short');
      await tester.tap(find.text('开始导出'));
      await tester.pump();
      expect(find.text('主密码至少 12 位'), findsOneWidget);
      expect(find.text('设置导出密码'), findsOneWidget);
      expect(pickerCalled, isFalse);
      expect(AppLockGuard.inFlight, isFalse);

      await tester.enterText(passwordFields().at(0), 'MySecretPass2026');
      await tester.enterText(passwordFields().at(1), 'DifferentPass2026');
      await tester.tap(find.text('开始导出'));
      await tester.pump();
      expect(find.text('两次输入的导出密码不一致'), findsOneWidget);
      expect(find.text('设置导出密码'), findsOneWidget);
      expect(pickerCalled, isFalse);
      expect(AppLockGuard.inFlight, isFalse);

      // 合法且一致的导出密码 → 弹层关闭并进入系统保存选择器（可长时间等待）。
      await tester.enterText(passwordFields().at(0), 'MySecretPass2026');
      await tester.enterText(passwordFields().at(1), 'MySecretPass2026');
      await tester.tap(find.text('开始导出'));
      await pumpUntil(tester, () => pickerCalled);
      await settleFrames(tester);
      expect(find.text('设置导出密码'), findsNothing);
      expect(depthInPicker, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '保存选择器等待期间不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('正在加密导出'), findsNothing);
      expect(saf.methods, isEmpty, reason: '选择器未返回前不得开始写目标');

      // 选择器返回目标 URI → 开始真正的转加密/打包/复制 I/O：此时才持有闸门。
      targetGate.complete(
        'content://com.example.test/document/primary%3ADownload%2Fexport.cbbx',
      );
      bool sawBusy = false;
      bool heldWhileBusy = false;
      for (int i = 0; i < 400 && !saf.writeStarted.isCompleted; i++) {
        await step(tester, rounds: 1);
        final bool busy =
            find.text('正在加密导出').evaluate().isNotEmpty ||
            find.text('正在保存').evaluate().isNotEmpty;
        if (busy) {
          sawBusy = true;
          if (AppLockGuard.inFlight) heldWhileBusy = true;
        }
      }
      expect(
        saf.writeStarted.isCompleted,
        isTrue,
        reason: '应把 CBBX 复制写入 SAF 目标',
      );
      expect(sawBusy, isTrue);
      expect(heldWhileBusy, isTrue, reason: '转加密/打包/复制 I/O 期间必须持有闸门');
      expect(saf.depthInWriteChunk, 1, reason: '写 SAF 目标时应处于临界区内且只持有一次');
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);

      // 复制完成并关闭目标后闸门释放；完成结果弹层停留期间保持释放。
      saf.allowWrite.complete();
      await pumpUntil(
        tester,
        () => find.text('导出完成').evaluate().isNotEmpty,
        maxRounds: 300,
        reason: '应展示部分导出完成结果',
      );
      expect(saf.depthInCloseWrite, 1, reason: '关闭 SAF 目标仍应在临界区内');
      expect(saf.written.length, greaterThan(0));
      expect(saf.deletedUris, isEmpty, reason: '成功导出不应删除目标');
      expect(saf.closedHandles, hasLength(1));
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '完成结果等待用户点「完成」时不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('导出完成'), findsOneWidget);
      expect(done.isCompleted, isFalse, reason: '弹层未关闭前导出入口仍在等待');

      await tester.tap(find.text('完成'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('生物识别取消：全程不持闸门、不弹密码、不调用选择器，depth 归零', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(7);
      writeObject('pe2', 'cancel_bio.bin', payload);
      final Entry entry = _entry(
        id: 'pe2',
        fileName: 'cancel_bio.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost(allow: false)
        ..gate = Completer<void>();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _SafHost saf = _SafHost();
      messenger.setMockMethodCallHandler(safChannel, saf.handle);
      bool pickerCalled = false;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              pickTarget:
                  ({required String fileName, required String mime}) async {
                    pickerCalled = true;
                    return 'content://unexpected';
                  },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(tester, () => bio.started.isCompleted);
      expect(bio.depthAtAuthenticate, 0);
      await step(tester, rounds: 3);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);

      bio.gate!.complete();
      await pumpUntil(
        tester,
        () => find.text('已取消导出').evaluate().isNotEmpty,
        reason: '生物识别取消应提示已取消导出',
      );
      await pumpUntil(tester, () => done.isCompleted);
      expect(find.text('设置导出密码'), findsNothing);
      expect(pickerCalled, isFalse);
      expect(saf.methods, isEmpty);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('导出密码弹层取消：不持闸门、不调用选择器、不进入导出进度', (WidgetTester tester) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(8);
      writeObject('pe3', 'cancel_pw.bin', payload);
      final Entry entry = _entry(
        id: 'pe3',
        fileName: 'cancel_pw.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _SafHost saf = _SafHost();
      messenger.setMockMethodCallHandler(safChannel, saf.handle);
      bool pickerCalled = false;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              pickTarget:
                  ({required String fileName, required String mime}) async {
                    pickerCalled = true;
                    return 'content://unexpected';
                  },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(
        tester,
        () => find.text('设置导出密码').evaluate().isNotEmpty,
        reason: '应弹出导出密码弹层',
      );
      await settleFrames(tester);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 3);
      expect(AppLockGuard.inFlight, isFalse);

      await tester.tap(find.text('取消'));
      await pumpUntil(
        tester,
        () => find.text('已取消导出').evaluate().isNotEmpty,
        reason: '取消导出密码应提示已取消导出',
      );
      await pumpUntil(tester, () => find.text('设置导出密码').evaluate().isEmpty);
      await pumpUntil(tester, () => done.isCompleted);
      expect(pickerCalled, isFalse);
      expect(find.text('正在加密导出'), findsNothing);
      expect(saf.methods, isEmpty);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('保存选择器取消：等待期间不持闸门，不写目标、不进入进度弹层', (WidgetTester tester) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(9);
      writeObject('pe4', 'cancel_pick.bin', payload);
      final Entry entry = _entry(
        id: 'pe4',
        fileName: 'cancel_pick.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _SafHost saf = _SafHost();
      messenger.setMockMethodCallHandler(safChannel, saf.handle);
      final Completer<String?> targetGate = Completer<String?>();
      bool pickerCalled = false;
      int? depthInPicker;
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              pickTarget: ({required String fileName, required String mime}) {
                pickerCalled = true;
                depthInPicker = AppLockGuard.depth;
                return targetGate.future;
              },
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(tester, () => find.text('设置导出密码').evaluate().isNotEmpty);
      await settleFrames(tester);
      await tester.enterText(passwordFields().at(0), 'MySecretPass2026');
      await tester.enterText(passwordFields().at(1), 'MySecretPass2026');
      await tester.tap(find.text('开始导出'));
      await pumpUntil(tester, () => pickerCalled);
      await settleFrames(tester);
      expect(find.text('设置导出密码'), findsNothing);

      expect(depthInPicker, 0);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '保存选择器等待期间不得持有闸门');
      expect(AppLockGuard.depth, 0);
      expect(find.text('正在加密导出'), findsNothing);
      expect(saf.methods, isEmpty);

      targetGate.complete(null);
      await pumpUntil(
        tester,
        () => find.text('已取消导出').evaluate().isNotEmpty,
        reason: '选择器取消应提示已取消导出',
      );
      await pumpUntil(tester, () => done.isCompleted);
      expect(find.text('正在加密导出'), findsNothing);
      expect(saf.methods, isEmpty, reason: '选择器取消后不得产生任何写入/删除调用');
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    });

    testWidgets('写 SAF 失败：写期间持有闸门，失败结果展示时已释放并 abort 清理半成品', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(10);
      writeObject('pe5', 'fail_saf.bin', payload);
      final Entry entry = _entry(
        id: 'pe5',
        fileName: 'fail_saf.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final _SafHost saf = _SafHost(failWrite: true);
      saf.allowWrite.complete();
      messenger.setMockMethodCallHandler(safChannel, saf.handle);
      const String target =
          'content://com.example.test/document/primary%3ADownload%2Ffail.cbbx';
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              pickTarget: ({
                required String fileName,
                required String mime,
              }) async => target,
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(tester, () => find.text('设置导出密码').evaluate().isNotEmpty);
      await settleFrames(tester);
      await tester.enterText(passwordFields().at(0), 'MySecretPass2026');
      await tester.enterText(passwordFields().at(1), 'MySecretPass2026');
      await tester.tap(find.text('开始导出'));

      await pumpUntil(
        tester,
        () => find.textContaining('写入目标中断').evaluate().isNotEmpty,
        maxRounds: 400,
        reason: '写 SAF 失败应展示失败结果',
      );
      expect(saf.depthInWriteChunk, 1, reason: '写失败发生在导出临界区内且深度为 1');
      expect(saf.closedHandles, hasLength(1), reason: '失败后应关闭 SAF 输出句柄');
      expect(saf.deletedUris, <String>[
        target,
      ], reason: 'copyBackupToSink 失败清理（sink.abort → deleteDocument）必须保留');
      expect(find.text('导出失败'), findsOneWidget);
      expect(AppLockGuard.inFlight, isFalse, reason: '失败后闸门必须配对释放');
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '失败结果等待关闭时不得持有闸门');
      expect(AppLockGuard.depth, 0);

      await tester.tap(find.text('完成'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    }, timeout: const Timeout(Duration(minutes: 3)));

    testWidgets('转加密失败（源对象缺失）：异常后闸门释放、失败结果可停留、清理不重复释放', (
      WidgetTester tester,
    ) async {
      useTallSurface(tester);
      final Uint8List payload = _payload(11);
      final Entry entry = _entry(
        id: 'missing-object',
        fileName: 'missing.bin',
        payload: payload,
      );
      final _BiometricHost bio = _BiometricHost();
      messenger.setMockMethodCallHandler(biometricChannel, bio.handle);
      final Completer<void> done = Completer<void>();
      final List<Object> errors = <Object>[];

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope(),
          child: MaterialApp(
            home: _PartialHarness(
              entries: <Entry>[entry],
              done: done,
              errors: errors,
            ),
          ),
        ),
      );

      await tester.tap(find.text('开始部分加密导出'));
      await pumpUntil(tester, () => find.text('设置导出密码').evaluate().isNotEmpty);
      await settleFrames(tester);
      expect(AppLockGuard.inFlight, isFalse);
      await tester.enterText(passwordFields().at(0), 'MySecretPass2026');
      await tester.enterText(passwordFields().at(1), 'MySecretPass2026');
      await tester.tap(find.text('开始导出'));

      await pumpUntil(
        tester,
        () => find.textContaining('对象缺失').evaluate().isNotEmpty,
        maxRounds: 400,
        reason: '源对象缺失应展示失败结果',
      );
      expect(find.text('导出失败'), findsOneWidget);
      expect(AppLockGuard.inFlight, isFalse, reason: '转加密异常后闸门必须释放');
      expect(AppLockGuard.depth, 0);
      await step(tester, rounds: 4);
      expect(AppLockGuard.inFlight, isFalse, reason: '失败结果等待关闭时不得持有闸门');
      expect(AppLockGuard.depth, 0);

      await tester.tap(find.text('完成'));
      await pumpUntil(tester, () => done.isCompleted);
      expect(errors, isEmpty);
      expect(AppLockGuard.inFlight, isFalse);
      expect(AppLockGuard.depth, 0);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
