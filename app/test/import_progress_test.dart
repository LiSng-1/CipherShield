import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/saf_bridge.dart';
import 'package:cipher_shield/data/import_progress.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/saf_import.dart';
import 'package:cipher_shield/ui/widgets/import_progress_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _ProgressChunkSource implements ChunkSource {
  _ProgressChunkSource(this.files, this.maxChunk);
  final Map<String, Uint8List> files;
  final int maxChunk;
  int _next = 1;
  final Map<int, (Uint8List, int)> _cursor = <int, (Uint8List, int)>{};
  final Set<int> openHandles = <int>{};

  @override
  Future<int> open(String uri) async {
    final int h = _next++;
    _cursor[h] = (files[uri]!, 0);
    openHandles.add(h);
    return h;
  }

  @override
  Future<Uint8List> read(int handle, int maxBytes) async {
    final (Uint8List data, int off) = _cursor[handle]!;
    if (off >= data.length) return Uint8List(0);
    final int end = (off + maxBytes).clamp(0, data.length);
    _cursor[handle] = (data, end);
    return Uint8List.sublistView(data, off, end);
  }

  @override
  Future<void> close(int handle) async {
    openHandles.remove(handle);
    _cursor.remove(handle);
  }
}

void main() {
  test('ImportProgress：总进度计入当前文件字节进度并限制在 0..1', () {
    const ImportProgress reading = ImportProgress(
      phase: ImportPhase.reading,
      total: 100,
      completed: 10,
      currentName: 'a.jpg',
      currentBytesDone: 50,
      currentBytesTotal: 100,
    );
    expect(reading.fraction, closeTo(0.105, 1e-9));
    expect(reading.currentFileFraction, 0.5);
    expect(reading.title, '正在加密导入');

    const ImportProgress unknown = ImportProgress(
      phase: ImportPhase.reading,
      total: 2,
      completed: 0,
      currentBytesTotal: 0,
    );
    expect(unknown.currentFileFraction, isNull);
    expect(unknown.fraction, 0);
    expect(unknown.title, isNotEmpty);
  });

  test('importSafTree 实时上报准备/文件/字节进度并逐条回调入库条目', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_import_progress_test',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory vault = Directory('${tmp.path}/vault')..createSync();
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 16, t: 1, p: 1);
    addTearDown(() => core.close(created.handle));
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
      chunkSize: 8,
    );
    final Uint8List a = Uint8List.fromList(List<int>.generate(26, (i) => i));
    final Uint8List b = Uint8List.fromList(
      List<int>.generate(21, (i) => 200 - i),
    );
    final _ProgressChunkSource source = _ProgressChunkSource(
      <String, Uint8List>{'u:a': a, 'u:b': b},
      4, // 强制短读，验证字节进度跨多个分块递增。
    );
    final List<ImportProgress> progress = <ImportProgress>[];
    final List<String> entered = <String>[];

    final ImportOutcome out = await importSafTree(
      service: svc,
      entries: <SafEntry>[
        SafEntry(path: 'a.bin', uri: 'u:a', size: a.length),
        SafEntry(path: 'b.bin', uri: 'u:b', size: b.length),
      ],
      readFile: (String _) async => Uint8List(0),
      chunks: source,
      onProgressDetail: progress.add,
      onEntry: (Entry e) async => entered.add(e.fileName),
    );

    expect(out.imported.map((Entry e) => e.fileName).toList(), <String>[
      'a.bin',
      'b.bin',
    ]);
    expect(out.errors, isEmpty);
    expect(entered, <String>['a.bin', 'b.bin']);
    expect(source.openHandles, isEmpty);
    expect(progress.first.phase, ImportPhase.preparing);
    expect(progress.first.total, 2);
    final List<ImportProgress> reading = progress
        .where((ImportProgress p) => p.phase == ImportPhase.reading)
        .toList();
    expect(reading.any((ImportProgress p) => p.currentName == 'a.bin'), isTrue);
    expect(
      reading
          .where((ImportProgress p) => p.currentName == 'a.bin')
          .any(
            (ImportProgress p) =>
                p.currentBytesDone > 0 &&
                p.currentBytesDone < p.currentBytesTotal,
          ),
      isTrue,
    );
    expect(reading.last.completed, 2);
    expect(reading.last.fraction, 1);
  });

  test('目录扫描导入同样上报文件与字节进度', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_dir_progress_',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory src = Directory('${tmp.path}/src')..createSync();
    final Directory vault = Directory('${tmp.path}/vault')..createSync();
    File('${src.path}/one.bin').writeAsBytesSync(
      Uint8List.fromList(List<int>.generate(60000, (i) => i & 0xFF)),
    );
    File('${src.path}/two.bin').writeAsBytesSync(
      Uint8List.fromList(List<int>.generate(12000, (i) => (i * 3) & 0xFF)),
    );
    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 16, t: 1, p: 1);
    addTearDown(() => core.close(created.handle));
    final ImportService svc = ImportService(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
      chunkSize: 4096,
    );
    final List<ImportProgress> events = <ImportProgress>[];
    final ImportOutcome out = await svc.importDirectoryAsync(
      src,
      onProgress: events.add,
    );
    expect(out.imported.map((Entry e) => e.fileName).toSet(), <String>{
      'one.bin',
      'two.bin',
    });
    expect(events.first.phase, ImportPhase.preparing);
    expect(events.first.total, 2);
    expect(
      events.any(
        (ImportProgress p) =>
            p.phase == ImportPhase.reading &&
            p.currentName == 'one.bin' &&
            p.currentBytesDone > 0 &&
            p.currentBytesDone < p.currentBytesTotal,
      ),
      isTrue,
    );
    expect(events.last.completed, 2);
    expect(events.last.fraction, 1);
  });

  testWidgets('导入进度层显示文件名、字节与文件计数', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ImportProgressOverlay(
            progress: ImportProgress(
              phase: ImportPhase.reading,
              total: 100,
              completed: 37,
              currentName: 'IMG_20261220_001.jpg',
              currentBytesDone: 512 * 1024,
              currentBytesTotal: 2 * 1024 * 1024,
            ),
          ),
        ),
      ),
    );
    expect(
      find.byKey(const ValueKey<String>('import.progress')),
      findsOneWidget,
    );
    expect(find.text('正在加密导入'), findsOneWidget);
    expect(find.text('已完成 37 / 100 个文件'), findsOneWidget);
    expect(find.text('IMG_20261220_001.jpg'), findsOneWidget);
    expect(find.text('512.0 KB / 2.0 MB · 25%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final LinearProgressIndicator bar = tester.widget(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, closeTo(0.3725, 1e-6));
  });
}
