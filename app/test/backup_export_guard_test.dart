import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/data/backup_export.dart';
import 'package:cipher_shield/data/export_service.dart';
import 'package:cipher_shield/security/app_lock.dart';
import 'package:flutter_test/flutter_test.dart';

/// 可暂停的假导出目标：第一次 write 时发出 [writeStarted]，随后等待
/// [allowWrite] 才真正写完，用于在「拷贝阶段」精确采样 AppLockGuard 状态。
class _GatedSink implements ExportSink {
  final Completer<void> writeStarted = Completer<void>();
  final Completer<void> allowWrite = Completer<void>();
  final List<Uint8List> chunks = <Uint8List>[];
  bool closed = false;
  bool aborted = false;

  @override
  Future<void> write(Uint8List chunk) async {
    if (!writeStarted.isCompleted) writeStarted.complete();
    await allowWrite.future;
    chunks.add(chunk);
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

/// 写入即失败的假导出目标，记录进入 write 时观察到的闸门深度。
class _FailingSink implements ExportSink {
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

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String reason = '等待条件超时',
}) async {
  final Stopwatch sw = Stopwatch()..start();
  while (!condition()) {
    if (sw.elapsed > timeout) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory tmp;
  late File backup;
  final Uint8List payload = Uint8List.fromList(
    List<int>.generate(64, (int i) => i),
  );

  setUp(() {
    AppLockGuard.resetForTest();
    tmp = Directory.systemTemp.createTempSync('cbx_backup_guard_test');
    backup = File('${tmp.path}/cipher_shield_20260102_030405.cbbx')
      ..writeAsBytesSync(payload);
  });

  tearDown(() {
    AppLockGuard.resetForTest();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('选择器挂起期间不持有闸门；返回后仅拷贝临界区持有，完成释放', () async {
    final _GatedSink sink = _GatedSink();
    final Completer<String?> picked = Completer<String?>();
    bool pickerCalled = false;
    int? depthInPicker;
    bool sinkCreated = false;
    int? depthInSinkFor;
    bool futureDone = false;
    final List<int> progressDepths = <int>[];

    final Future<BackupExportResult?> future = exportBackupFile(
      backup: backup,
      chunkSize: 4,
      pickTarget: ({required String fileName, required String mime}) {
        pickerCalled = true;
        depthInPicker = AppLockGuard.depth;
        return picked.future;
      },
      sinkFor: (String target) {
        sinkCreated = true;
        depthInSinkFor = AppLockGuard.depth;
        return sink;
      },
      onProgress: (int done, int total) => progressDepths.add(AppLockGuard.depth),
    );
    unawaited(future.then((_) => futureDone = true));

    await _waitUntil(() => pickerCalled, reason: '应当调用保存位置选择器');
    expect(depthInPicker, 0, reason: '选择器回调内不应持有闸门');
    // 模拟用户长时间停留在系统保存选择器：闸门必须保持释放。
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
    expect(sinkCreated, isFalse);
    expect(futureDone, isFalse);

    // 选择器返回目标后进入写文件临界区。
    picked.complete('content://documents/export-target');
    await _waitUntil(() => sink.writeStarted.isCompleted, reason: '应开始分块拷贝');
    expect(sinkCreated, isTrue);
    expect(depthInSinkFor, 1, reason: '打开导出目标时应处于临界区内');
    expect(AppLockGuard.inFlight, isTrue);
    expect(AppLockGuard.depth, 1);
    expect(futureDone, isFalse, reason: '拷贝未完成时不应提前释放闸门');

    sink.allowWrite.complete();
    final BackupExportResult? result = await future;
    expect(result, isNotNull);
    expect(result!.target, 'content://documents/export-target');
    expect(result.bytesWritten, payload.length);
    expect(sink.closed, isTrue);
    expect(sink.aborted, isFalse);
    expect(futureDone, isTrue);
    // 进度回调（页面 setState）发生在 I/O 临界区内，且临界区结束后闸门归零。
    expect(progressDepths, isNotEmpty);
    expect(progressDepths.every((int d) => d == 1), isTrue);
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
  });

  test('用户取消保存位置：全程不持有闸门，不创建 sink', () async {
    bool pickerCalled = false;
    int? depthInPicker;
    bool sinkCreated = false;
    final BackupExportResult? result = await exportBackupFile(
      backup: backup,
      pickTarget: ({required String fileName, required String mime}) async {
        pickerCalled = true;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        depthInPicker = AppLockGuard.depth;
        return null;
      },
      sinkFor: (String target) {
        sinkCreated = true;
        return _GatedSink();
      },
    );
    expect(pickerCalled, isTrue);
    expect(depthInPicker, 0);
    expect(result, isNull);
    expect(sinkCreated, isFalse);
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
  });

  test('选择器抛异常：不进入临界区、不持有也不释放闸门，仍包装为导出异常', () async {
    int? depthInPicker;
    await expectLater(
      exportBackupFile(
        backup: backup,
        pickTarget: ({required String fileName, required String mime}) async {
          depthInPicker = AppLockGuard.depth;
          throw StateError('picker crashed');
        },
        sinkFor: (String target) => _GatedSink(),
      ),
      throwsA(isA<BackupExportException>()),
    );
    expect(depthInPicker, 0);
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
  });

  test('打开导出目标失败：位于临界区内，异常后闸门配对释放', () async {
    int? depthInSinkFor;
    await expectLater(
      exportBackupFile(
        backup: backup,
        pickTarget: ({required String fileName, required String mime}) async =>
            'content://documents/open-fail',
        sinkFor: (String target) {
          depthInSinkFor = AppLockGuard.depth;
          throw StateError('open failed');
        },
      ),
      throwsA(isA<BackupExportException>()),
    );
    expect(depthInSinkFor, 1);
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
  });

  test('写入失败：只释放自己那一次闸门，不重复释放、不影响外层临界区', () async {
    final _FailingSink sink = _FailingSink();
    int? depthInSinkFor;
    AppLockGuard.begin(); // 模拟调用方自己持有的另一段临界区。
    try {
      expect(AppLockGuard.depth, 1);
      await expectLater(
        exportBackupFile(
          backup: backup,
          chunkSize: 4,
          pickTarget: ({required String fileName, required String mime}) async =>
              'content://documents/write-fail',
          sinkFor: (String target) {
            depthInSinkFor = AppLockGuard.depth;
            return sink;
          },
        ),
        throwsA(isA<BackupExportException>()),
      );
      expect(depthInSinkFor, 2, reason: '目标打开阶段：外层 + 导出临界区');
      expect(sink.depthInWrite, 2, reason: '写入阶段：外层 + 导出临界区');
      expect(sink.aborted, isTrue);
      expect(sink.closed, isFalse);
      // 导出失败只 end 一次：外层临界区仍然有效。
      expect(AppLockGuard.inFlight, isTrue);
      expect(AppLockGuard.depth, 1);
    } finally {
      AppLockGuard.end();
    }
    expect(AppLockGuard.inFlight, isFalse);
    expect(AppLockGuard.depth, 0);
  });
}
