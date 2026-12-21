import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';

/// M1「长按即选、拖动连选」Widget 手势测试（S1 范围：仅媒体主网格）。
/// 覆盖 §1.6 验收口径：长按-移动-松手连选、长按不动出操作面板、边缘自动滚动、
/// 双指捏合中止刷选、反向从已选项起拖取消、快速跨行不遗漏、跨行触觉节流。
Directory _vaultDir() => isolatedVaultRoot;

Future<void> _settle(WidgetTester tester, {int ms = 120}) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump();
  // 真实库解锁含真实文件 IO（fake-async 测试里必须通过 runAsync 推进）。
  final DateTime deadline = DateTime.now().add(const Duration(seconds: 8));
  while (tester.binding.hasScheduledFrame &&
      DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 16)),
    );
    await tester.pump(const Duration(milliseconds: 40));
  }
}

List<Entry> _entries(int n) {
  final int now = DateTime.now().millisecondsSinceEpoch;
  return <Entry>[
    for (int i = 0; i < n; i++)
      Entry(
        id: 'ent-$i',
        kind: EntryKind.image,
        fileName: 'img-$i.jpg',
        plainSize: 1000,
        plainSha256: 'sha-$i',
        // 同一分钟内：时间轴只剩「今年/今天」两个头，行几何可预期。
        takenAt: now - i * 1000,
        importedAt: now,
        objSalt: '',
      ),
  ];
}

/// 建库 + 写入索引 + 启动 App 解锁，停在媒体主网格（图片 Tab）。
Future<void> _openGrid(WidgetTester tester, List<Entry> entries) async {
  tester.view.physicalSize = const Size(720, 2200);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final Directory dir = _vaultDir()..createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  final Uint8List plain = Uint8List.fromList(
    utf8.encode(jsonEncode(VaultIndex(entries: entries).toJson())),
  );
  File('${dir.path}/index.enc')
      .writeAsBytesSync(core.encryptIndex(created.handle, plain));
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
  core.close(created.handle);

  await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
  await _settle(tester);
  await tester.enterText(
    find.byKey(const ValueKey('secret.lock')),
    'abcdefghij',
  );
  await tester.pump();
  await tester.tap(find.text('解锁'));
  await _settle(tester, ms: 400);
}

/// 条目缩略图占位（CbxThumb）中心 ≈ tile 中心。
Offset _tileCenter(WidgetTester tester, String id) =>
    tester.getCenter(find.byKey(ValueKey<String>('thumb.$id')));

/// 读取条目 tile 的语义选中态（tile 的 Semantics label = 文件名）。
bool _tileSelected(WidgetTester tester, String fileName) {
  for (final Semantics w in tester.widgetList<Semantics>(
    find.byType(Semantics),
  )) {
    if (w.properties.label == fileName && w.properties.selected != null) {
      return w.properties.selected!;
    }
  }
  return false;
}

/// 批量条「已选 N 项」计数；未进入多选返回 -1。
int _selectedCount(WidgetTester tester) {
  for (final Text t in tester.widgetList<Text>(find.byType(Text))) {
    final Match? m = RegExp(r'^已选 (\d+) 项$').firstMatch(t.data ?? '');
    if (m != null) return int.parse(m.group(1)!);
  }
  return -1;
}

void main() {
  setUp(() {
    startIsolatedVault('media_multiselect');
    final Directory d = _vaultDir();
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  testWidgets('M1① 普通态长按-拖动-松手：一次手势连续刷选，松手保持多选', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(12));
    // 普通态：顶部是「选择」，无批量条。
    expect(find.text('选择'), findsOneWidget);
    expect(_selectedCount(tester), -1);

    final TestGesture g = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600)); // 沿用系统长按节奏
    // 长按开始只记锚点：尚未进入多选。
    expect(_selectedCount(tester), -1);
    expect(find.text('选择'), findsOneWidget);

    await g.moveTo(_tileCenter(tester, 'ent-5')); // 移动超阈值 → 进入刷选
    await tester.pump();
    await g.moveTo(_tileCenter(tester, 'ent-4')); // 不松手继续拖动 → 连续刷选
    await tester.pump();
    await g.up();
    await tester.pump();

    // 松手保持多选态，经过条目连续选中。
    expect(find.text('完成'), findsOneWidget);
    expect(_tileSelected(tester, 'img-0.jpg'), isTrue);
    expect(_tileSelected(tester, 'img-5.jpg'), isTrue);
    expect(_tileSelected(tester, 'img-4.jpg'), isTrue);
    expect(_selectedCount(tester), greaterThanOrEqualTo(4));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1② 长按-不动-松手：仍打开既有操作面板，不进入多选', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(6));
    final TestGesture g = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    await g.up();
    await tester.pumpAndSettle();

    // 旧入口保留：操作面板（多选/收藏/清除收件箱/相簿/回收站）。
    expect(find.text('多选'), findsOneWidget);
    expect(find.text('清除收件箱标记'), findsOneWidget);
    expect(find.text('添加到相簿…'), findsOneWidget);
    // 未进入多选态。
    expect(_selectedCount(tester), -1);
    expect(find.text('选择'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1③ 刷选贴视口底边自动滚动，能选中列表尾部条目', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(40));
    final TestGesture g = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    // 拖到屏幕底部边缘 → 触发边缘自动滚动，滚动带出的条目继续被矩形刷到。
    final Offset start = _tileCenter(tester, 'ent-0');
    await g.moveTo(Offset(start.dx, 1090));
    await tester.pump();
    for (int i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    await g.up();
    await tester.pump();

    // 列表尾部条目被选中（已滚入视口并落入刷选矩形）。
    expect(_tileSelected(tester, 'img-39.jpg'), isTrue);
    expect(_selectedCount(tester), greaterThan(10));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1④ 双指捏合开始中止刷选，捏合移动不误选', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(12));
    final TestGesture g1 = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    await g1.moveTo(_tileCenter(tester, 'ent-5'));
    await tester.pump();
    final int brushed = _selectedCount(tester);
    expect(brushed, greaterThan(0));

    // 第二指加入 → 中止刷选；两指移动（捏合调列数）不得新增选中。
    final TestGesture g2 = await tester.startGesture(
      _tileCenter(tester, 'ent-8'),
      pointer: 2,
    );
    await tester.pump();
    await g2.moveTo(_tileCenter(tester, 'ent-6')); // 两指收拢（捏合）
    await tester.pump();
    await g2.moveTo(_tileCenter(tester, 'ent-7'));
    await tester.pump();
    // 捏合后残留的第一指继续移动，不得再启动刷选。
    await g1.moveTo(_tileCenter(tester, 'ent-4'));
    await tester.pump();
    await g2.up();
    await g1.up();
    await tester.pump();

    // 选中集合与中止前一致，且第一指后续移动不得再启动刷选。
    expect(_selectedCount(tester), brushed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1⑤ 从已选项起拖（反向）：取消该区间选中', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(12));
    // 先正向刷选：ent-0 → ent-5。
    final TestGesture g1 = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    await g1.moveTo(_tileCenter(tester, 'ent-5'));
    await tester.pump();
    await g1.up();
    await tester.pump();
    final int selected = _selectedCount(tester);
    expect(selected, greaterThan(0));

    // 从已选项 ent-5 起拖（锚点已选 → 刷选值为「取消」）反向拖回 ent-0。
    final TestGesture g2 = await tester.startGesture(_tileCenter(tester, 'ent-5'));
    await tester.pump(const Duration(milliseconds: 600));
    await g2.moveTo(_tileCenter(tester, 'ent-0'));
    await tester.pump();
    await g2.up();
    await tester.pump();

    expect(_selectedCount(tester), 0);
    expect(_tileSelected(tester, 'img-0.jpg'), isFalse);
    expect(_tileSelected(tester, 'img-5.jpg'), isFalse);
    // 多选态仍保持（退出只走批量条/完成/返回）。
    expect(find.text('完成'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1⑥ 快速拖动跨行（跳行大步进）不遗漏中间行条目', (
    WidgetTester tester,
  ) async {
    await _openGrid(tester, _entries(12));
    final TestGesture g = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    // 快速两步：先一步跨两行到 ent-6（跳过 ent-3 所在行），再折向 ent-4。
    await g.moveTo(_tileCenter(tester, 'ent-6'));
    await g.moveTo(_tileCenter(tester, 'ent-4'));
    await g.up();
    await tester.pump();

    // 被跳过的中间行与末段条目都在矩形覆盖内，不得遗漏。
    expect(_tileSelected(tester, 'img-3.jpg'), isTrue);
    expect(_tileSelected(tester, 'img-6.jpg'), isTrue);
    expect(_tileSelected(tester, 'img-4.jpg'), isTrue);
    expect(_tileSelected(tester, 'img-0.jpg'), isTrue);
    expect(_selectedCount(tester), greaterThanOrEqualTo(5));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('M1⑦ 触觉：进入刷选一次 + 每跨一行（同行移动不重复）', (
    WidgetTester tester,
  ) async {
    final List<String> haptics = <String>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (
      MethodCall call,
    ) async {
      if (call.method.startsWith('HapticFeedback')) haptics.add(call.method);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _openGrid(tester, _entries(12));
    final TestGesture g = await tester.startGesture(_tileCenter(tester, 'ent-0'));
    await tester.pump(const Duration(milliseconds: 600));
    expect(haptics, isEmpty); // 长按开始只记锚点，不触觉

    await g.moveTo(_tileCenter(tester, 'ent-1')); // 进入刷选：一次
    await tester.pump();
    expect(haptics.length, 1);

    await g.moveTo(_tileCenter(tester, 'ent-2')); // 同一行移动：不重复
    await tester.pump();
    expect(haptics.length, 1);

    await g.moveTo(_tileCenter(tester, 'ent-4')); // 跨到下一行：再一次（节流）
    await tester.pump();
    expect(haptics.length, 2);
    await g.up();
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });
}
