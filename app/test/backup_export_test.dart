import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/data/backup_export.dart';
import 'package:cipher_shield/data/export_service.dart';
import 'package:cipher_shield/ui/pages/backup_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 记录分块写入的假导出目标：
/// - [chunks] 保留每块原始引用（用于验证源缓冲没有被复用踩踏）；
/// - [snapshots] 是写入时刻的内容快照。
class _RecordingSink implements ExportSink {
  _RecordingSink({this.failAfterWrites});

  /// 写入次数超过该值后模拟目标写入失败（null = 永不失败）。
  final int? failAfterWrites;

  final List<Uint8List> chunks = <Uint8List>[];
  final List<Uint8List> snapshots = <Uint8List>[];
  int writes = 0;
  bool closed = false;
  bool aborted = false;

  int get maxWriteSize {
    int max = 0;
    for (final Uint8List c in chunks) {
      if (c.length > max) max = c.length;
    }
    return max;
  }

  Uint8List get bytes {
    final BytesBuilder builder = BytesBuilder(copy: false);
    for (final Uint8List c in chunks) {
      builder.add(Uint8List.fromList(c));
    }
    return builder.toBytes();
  }

  @override
  Future<void> write(Uint8List chunk) async {
    writes++;
    if (failAfterWrites != null && writes > failAfterWrites!) {
      throw StateError('target write failed');
    }
    chunks.add(chunk);
    snapshots.add(Uint8List.fromList(chunk));
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> abort() async {
    aborted = true;
    closed = false;
    chunks.clear();
    snapshots.clear();
  }
}

/// 可编程的保存位置选择器假件。
class _FakePicker {
  _FakePicker({this.result = 'content://documents/export-target'});

  final String? result;
  final List<({String fileName, String mime})> calls =
      <({String fileName, String mime})>[];

  Future<String?> pick({required String fileName, required String mime}) async {
    calls.add((fileName: fileName, mime: mime));
    return result;
  }
}

/// mock `cbx/saf` MethodChannel 的假 SAF 宿主（createDocument/openWrite/
/// writeChunk/closeWrite/deleteUri 全流程）。
class _FakeSafHost {
  _FakeSafHost({this.createResult, this.failWrite = false});

  /// createDocument 返回值（null = 用户取消）。
  final String? createResult;
  final bool failWrite;

  String? createdFileName;
  String? createdMime;
  int _nextHandle = 0;
  final Map<int, BytesBuilder> written = <int, BytesBuilder>{};
  final List<int> closedHandles = <int>[];
  final List<String> deletedUris = <String>[];
  final List<String> methods = <String>[];

  Uint8List get bytes {
    final BytesBuilder builder = BytesBuilder(copy: false);
    for (final BytesBuilder b in written.values) {
      builder.add(b.toBytes());
    }
    return builder.toBytes();
  }

  Future<Object?> handle(MethodCall call) async {
    methods.add(call.method);
    final Map<dynamic, dynamic> args =
        call.arguments as Map<dynamic, dynamic>;
    switch (call.method) {
      case 'createDocument':
        createdFileName = args['fileName'] as String?;
        createdMime = args['mime'] as String?;
        return createResult;
      case 'openWrite':
        final int handle = ++_nextHandle;
        written[handle] = BytesBuilder(copy: false);
        return handle;
      case 'writeChunk':
        if (failWrite) {
          throw PlatformException(code: 'write_failed', message: 'disk full');
        }
        final int handle = args['handle'] as int;
        written[handle]!.add(
          Uint8List.fromList(args['bytes'] as List<int>),
        );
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

Uint8List _patternBytes(int length) => Uint8List.fromList(
  List<int>.generate(length, (int i) => (i * 31 + 7) & 0xFF),
);

void main() {
  group('默认导出文件名与目标描述', () {
    test('backupExportFileName 生成 cipher_shield_YYYYMMDD_HHMMSS.cbbx', () {
      expect(
        backupExportFileName(DateTime(2026, 12, 20, 18, 53, 6)),
        'cipher_shield_20261220_185306.cbbx',
      );
      expect(
        backupExportFileName(DateTime(2026, 1, 2, 3, 4, 5)),
        'cipher_shield_20260102_030405.cbbx',
      );
      final RegExp pattern = RegExp(r'^cipher_shield_\d{8}_\d{6}\.cbbx$');
      expect(
        pattern.hasMatch(backupExportFileName(DateTime.now())),
        isTrue,
        reason: '默认文件名必须符合 cipher_shield_YYYYMMDD_HHMMSS.cbbx',
      );
    });

    test('describeBackupExportTarget 解码 SAF Uri 为可读保存路径', () {
      expect(
        describeBackupExportTarget(
          'content://com.android.externalstorage.documents/document/'
          'primary%3ADownload%2Fcipher_shield_20260102_030405.cbbx',
        ),
        'Download/cipher_shield_20260102_030405.cbbx',
      );
      expect(describeBackupExportTarget('/sdcard/x.cbbx'), '/sdcard/x.cbbx');
    });
  });

  group('exportBackupFile（成功 / 取消 / 失败）', () {
    late Directory tmp;
    late File backup;
    final Uint8List payload = _patternBytes(300000);

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cbx_backup_export_test');
      backup = File('${tmp.path}/cipher_shield_20260102_030405.cbbx');
      backup.writeAsBytesSync(payload);
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('成功：SAF 选位 → 流式复制 → 返回目标与字节数', () async {
      final _FakePicker picker = _FakePicker(
        result: 'content://documents/primary%3ADownload%2Fx.cbbx',
      );
      final _RecordingSink sink = _RecordingSink();
      final BackupExportResult? result = await exportBackupFile(
        backup: backup,
        pickTarget: picker.pick,
        sinkFor: (String target) => sink,
        chunkSize: 64 * 1024,
      );
      expect(result, isNotNull);
      expect(result!.target, 'content://documents/primary%3ADownload%2Fx.cbbx');
      expect(result.bytesWritten, payload.length);
      expect(sink.closed, isTrue);
      expect(sink.aborted, isFalse);
      expect(sink.bytes, payload);
      expect(picker.calls, hasLength(1));
      expect(picker.calls.single.mime, 'application/octet-stream');
      expect(
        RegExp(r'^cipher_shield_\d{8}_\d{6}\.cbbx$').hasMatch(
          picker.calls.single.fileName,
        ),
        isTrue,
      );
    });

    test('成功：suggestedFileName 经既有 sanitize 处理后传给选择器', () async {
      final _FakePicker picker = _FakePicker();
      await exportBackupFile(
        backup: backup,
        suggestedFileName: 'bad/name:cbbx',
        pickTarget: picker.pick,
        sinkFor: (String target) => _RecordingSink(),
      );
      expect(picker.calls.single.fileName, 'bad_name_cbbx');
    });

    test('取消：选择器返回 null 时不创建目标、不写任何字节', () async {
      final _FakePicker picker = _FakePicker(result: null);
      bool sinkCreated = false;
      final BackupExportResult? result = await exportBackupFile(
        backup: backup,
        pickTarget: picker.pick,
        sinkFor: (String target) {
          sinkCreated = true;
          return _RecordingSink();
        },
      );
      expect(result, isNull);
      expect(sinkCreated, isFalse);
      expect(picker.calls, hasLength(1));
    });

    test('失败：目标写入中断 → abort 清理半成品并如实抛出', () async {
      final _FakePicker picker = _FakePicker();
      final _RecordingSink sink = _RecordingSink(failAfterWrites: 1);
      await expectLater(
        exportBackupFile(
          backup: backup,
          pickTarget: picker.pick,
          sinkFor: (String target) => sink,
          chunkSize: 64 * 1024,
        ),
        throwsA(isA<BackupExportException>()),
      );
      expect(sink.aborted, isTrue);
      expect(sink.closed, isFalse);
    });

    test('失败：备份文件不存在 → 报错且不弹保存位置选择器', () async {
      final _FakePicker picker = _FakePicker();
      await expectLater(
        exportBackupFile(
          backup: File('${tmp.path}/missing.cbbx'),
          pickTarget: picker.pick,
          sinkFor: (String target) => _RecordingSink(),
        ),
        throwsA(isA<BackupExportException>()),
      );
      expect(picker.calls, isEmpty);
    });

    test('失败：打开导出目标失败 → 包装为 BackupExportException', () async {
      final _FakePicker picker = _FakePicker();
      await expectLater(
        exportBackupFile(
          backup: backup,
          pickTarget: picker.pick,
          sinkFor: (String target) => throw StateError('open failed'),
        ),
        throwsA(isA<BackupExportException>()),
      );
    });

    test('失败：选择器异常 → 包装为 BackupExportException', () async {
      await expectLater(
        exportBackupFile(
          backup: backup,
          pickTarget: ({required String fileName, required String mime}) async {
            throw StateError('picker crashed');
          },
          sinkFor: (String target) => _RecordingSink(),
        ),
        throwsA(isA<BackupExportException>()),
      );
    });
  });

  group('流式复制（分块 / 大文件不整读）', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cbx_backup_copy_test');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('8 MiB 大备份按 64 KiB 分块写出，绝不整读进内存', () async {
      const int chunkSize = 64 * 1024;
      const int totalSize = 8 * 1024 * 1024;
      final Uint8List payload = _patternBytes(totalSize);
      final File big = File('${tmp.path}/big.cbbx');
      big.writeAsBytesSync(payload);
      final _RecordingSink sink = _RecordingSink();
      final List<({int written, int total})> progress =
          <({int written, int total})>[];
      final int written = await copyBackupToSink(
        backup: big,
        sink: sink,
        chunkSize: chunkSize,
        onProgress: (int done, int total) =>
            progress.add((written: done, total: total)),
      );
      expect(written, totalSize);
      expect(sink.bytes, payload);
      expect(sink.closed, isTrue);
      expect(sink.aborted, isFalse);
      // 分块证据：写入次数 = 期望块数，且没有任何一块超过 chunkSize。
      expect(sink.writes, totalSize ~/ chunkSize);
      expect(sink.maxWriteSize, lessThanOrEqualTo(chunkSize));
      // 防缓冲区踩踏：每块都是独立拷贝，异步延迟读取内容不变。
      expect(sink.chunks, hasLength(sink.snapshots.length));
      for (int i = 0; i < sink.chunks.length; i++) {
        expect(sink.chunks[i], sink.snapshots[i]);
      }
      // 进度：从 (0,total) 起单调不减，最终 done == total。
      expect(progress.first.written, 0);
      expect(progress.first.total, totalSize);
      expect(progress.last.written, totalSize);
      int prev = -1;
      for (final ({int written, int total}) p in progress) {
        expect(p.total, totalSize);
        expect(p.written, greaterThanOrEqualTo(prev));
        prev = p.written;
      }
    });

    test('非整除长度：最后一块单独写出且字节一致', () async {
      const int chunkSize = 64 * 1024;
      final Uint8List payload = _patternBytes(300000);
      final File src = File('${tmp.path}/odd.cbbx');
      src.writeAsBytesSync(payload);
      final _RecordingSink sink = _RecordingSink();
      await copyBackupToSink(backup: src, sink: sink, chunkSize: chunkSize);
      expect(sink.snapshots.map((Uint8List c) => c.length).toList(), <int>[
        chunkSize,
        chunkSize,
        chunkSize,
        chunkSize,
        300000 - 4 * chunkSize,
      ]);
      expect(sink.bytes, payload);
    });

    test('块大小非法：直接拒绝', () async {
      final File src = File('${tmp.path}/x.cbbx')..writeAsBytesSync(<int>[1]);
      await expectLater(
        copyBackupToSink(backup: src, sink: _RecordingSink(), chunkSize: 0),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('默认 SAF 目标（mock MethodChannel cbx/saf）', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const MethodChannel channel = MethodChannel('cbx/saf');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory tmp;
    late File backup;
    final Uint8List payload = _patternBytes(200000);

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('cbx_backup_saf_test');
      backup = File('${tmp.path}/cipher_shield_20260102_030405.cbbx');
      backup.writeAsBytesSync(payload);
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('成功：createDocument → openWrite/writeChunk/closeWrite 全链路', () async {
      final _FakeSafHost host = _FakeSafHost(
        createResult:
            'content://com.android.externalstorage.documents/document/'
            'primary%3ADownload%2Fcipher_shield.cbbx',
      );
      messenger.setMockMethodCallHandler(channel, host.handle);
      final BackupExportResult? result = await exportBackupFile(backup: backup);
      expect(result, isNotNull);
      expect(
        result!.target,
        'content://com.android.externalstorage.documents/document/'
        'primary%3ADownload%2Fcipher_shield.cbbx',
      );
      expect(result.bytesWritten, payload.length);
      expect(host.createdMime, 'application/octet-stream');
      expect(
        RegExp(r'^cipher_shield_\d{8}_\d{6}\.cbbx$').hasMatch(
          host.createdFileName!,
        ),
        isTrue,
      );
      expect(host.bytes, payload);
      expect(host.closedHandles, isNotEmpty);
      expect(host.deletedUris, isEmpty);
    });

    test('取消：createDocument 返回 null → 整个导出取消', () async {
      final _FakeSafHost host = _FakeSafHost(createResult: null);
      messenger.setMockMethodCallHandler(channel, host.handle);
      final BackupExportResult? result = await exportBackupFile(backup: backup);
      expect(result, isNull);
      expect(host.methods, isNot(contains('openWrite')));
      expect(host.written, isEmpty);
    });

    test('失败：SAF 写入异常 → 报错并删除半成品文档', () async {
      final _FakeSafHost host = _FakeSafHost(
        createResult: 'content://documents/half-written.cbbx',
        failWrite: true,
      );
      messenger.setMockMethodCallHandler(channel, host.handle);
      await expectLater(
        exportBackupFile(backup: backup),
        throwsA(isA<BackupExportException>()),
      );
      expect(host.closedHandles, isNotEmpty);
      expect(host.deletedUris, <String>['content://documents/half-written.cbbx']);
    });
  });

  group('BackupPage 风险警示与导出入口', () {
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
      sup = Directory.systemTemp.createTempSync('cbx_backup_page_test');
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
      messenger.setMockMethodCallHandler(pathChannel, null);
      messenger.setMockMethodCallHandler(safChannel, null);
      try {
        if (sup.existsSync()) sup.deleteSync(recursive: true);
      } catch (_) {
        // Windows 测试宿主偶有句柄未释放，清理失败不影响断言结果。
      }
    });

    // 说明：testWidgets 的 fake async 不推进 dart:io 异步（File/目录列举会
    // 永远挂起），且玻璃按钮（liquid_glass）的后台 Ticker 让 pumpAndSettle
    // 永远等不到"无帧"；因此用 runAsync 推进真实 IO，再固定步进渲染结果帧。

    /// 让真实事件循环运行一轮（推进 dart:io / MethodChannel 异步），再渲染。
    Future<void> step(WidgetTester tester, {int rounds = 3}) async {
      for (int i = 0; i < rounds; i++) {
        await tester.runAsync<void>(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// 步进直到 [finder] 命中（或达到上限，交给随后的断言报错）。
    Future<void> pumpUntil(
      WidgetTester tester,
      Finder finder, {
      int maxRounds = 60,
    }) async {
      for (int i = 0; i < maxRounds; i++) {
        if (finder.evaluate().isNotEmpty) return;
        await step(tester, rounds: 1);
      }
    }

    /// 消化 SnackBar 的隐藏计时器，避免 "Timer is still pending"。
    Future<void> flushSnackBars(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 10));
    }

    Future<void> pumpBackupPage(
      WidgetTester tester, {
      Future<String> Function(String password)? exporter,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: BackupPage(unboundMetaExporter: exporter),
          ),
        ),
      );
      // 等待页面 _init 的真实 IO（建目录 + 目录列举）完成、列表就绪。
      await pumpUntil(
        tester,
        find.text('cipher_shield_20260102_030405.cbbx'),
      );
    }

    testWidgets('顶部展示「清除应用数据」风险警示与导出提示', (WidgetTester tester) async {
      await pumpBackupPage(tester);
      expect(
        find.byKey(const ValueKey('backup.clearDataWarning')),
        findsOneWidget,
      );
      expect(find.textContaining('清除应用数据'), findsWidgets);
      expect(find.textContaining('请定期导出到系统文件夹/云盘保存'), findsOneWidget);
      // 每项「导出」按钮 + 底部「导出最新备份」入口。
      expect(find.text('导出'), findsOneWidget);
      expect(find.text('导出最新备份到系统文件夹'), findsOneWidget);
      await flushSnackBars(tester);
    });

    testWidgets('每项导出按钮 → SAF 流式导出成功后提示目标路径', (WidgetTester tester) async {
      final _FakeSafHost host = _FakeSafHost(
        createResult:
            'content://com.android.externalstorage.documents/document/'
            'primary%3ADownload%2Fcipher_shield_20260102_030405.cbbx',
      );
      messenger.setMockMethodCallHandler(safChannel, host.handle);
      await pumpBackupPage(tester);
      await tester.tap(find.text('导出'));
      await pumpUntil(
        tester,
        find.textContaining(
          '备份已导出到：Download/cipher_shield_20260102_030405.cbbx',
        ),
      );
      expect(host.createdMime, 'application/octet-stream');
      expect(host.bytes, payload);
      expect(
        find.textContaining(
          '备份已导出到：Download/cipher_shield_20260102_030405.cbbx',
        ),
        findsOneWidget,
      );
      await flushSnackBars(tester);
    });

    testWidgets('导出取消/失败时如实提示', (WidgetTester tester) async {
      // 取消：createDocument 返回 null。
      messenger.setMockMethodCallHandler(
        safChannel,
        _FakeSafHost(createResult: null).handle,
      );
      await pumpBackupPage(tester);
      await tester.tap(find.text('导出'));
      await pumpUntil(tester, find.textContaining('已取消导出'));
      expect(find.textContaining('已取消导出'), findsOneWidget);

      // 失败：SAF 写入异常。
      messenger.setMockMethodCallHandler(
        safChannel,
        _FakeSafHost(
          createResult: 'content://documents/x.cbbx',
          failWrite: true,
        ).handle,
      );
      await tester.tap(find.text('导出'));
      await pumpUntil(tester, find.textContaining('导出失败'));
      expect(find.textContaining('导出失败'), findsWidgets);
      await flushSnackBars(tester);
    });

    testWidgets('创建备份成功后的 SnackBar 附带「导出」快捷动作', (WidgetTester tester) async {
      Directory('${sup.path}/vault/objects').createSync(recursive: true);
      File('${sup.path}/vault/vault.meta').writeAsBytesSync(<int>[9, 9, 9]);
      File('${sup.path}/vault/objects/abc.cbox').writeAsBytesSync(<int>[1, 2]);
      final _FakeSafHost host = _FakeSafHost(
        createResult:
            'content://com.android.externalstorage.documents/document/'
            'primary%3ADownload%2Ffresh.cbbx',
      );
      messenger.setMockMethodCallHandler(safChannel, host.handle);
      await pumpBackupPage(
        tester,
        exporter: (String pw) async => '{"v":1,"unbound":true}',
      );
      await tester.tap(find.text('创建整库备份'));
      // 创建前先过「验证主密码」弹窗（生成硬件解绑备份 meta）。
      await pumpUntil(tester, find.text('验证主密码'));
      await tester.enterText(find.byType(TextField), 'TestPass2026Xy');
      await tester.tap(find.text('确认'));
      final Finder action = find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('导出'),
      );
      await pumpUntil(tester, action);
      // 结果面板附带清数据风险提示。
      expect(find.textContaining('请导出到系统文件夹/云盘保存'), findsWidgets);
      expect(action, findsOneWidget);
      // 等 SnackBar 进场动画完成再点快捷动作，避免 tap 落空。
      await step(tester, rounds: 6);
      await tester.tap(action);
      // 点击快捷动作直接导出刚创建的备份。
      await pumpUntil(
        tester,
        find.textContaining('备份已导出到：Download/fresh.cbbx'),
      );
      expect(find.textContaining('备份已导出到：Download/fresh.cbbx'), findsOneWidget);
      await flushSnackBars(tester);
    });
  });
}
