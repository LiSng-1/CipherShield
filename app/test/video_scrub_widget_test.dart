// V1a「松手才跳 + 拖动时暂停」Widget 测试（fake 播放器控制器计数）：
// ① 拖动期间不触发 seekTo；② 松手只发一次 seek；③ 拖动时暂停、松手后按原状态恢复
// （暂停中拖动→松手→仍暂停）；④ spinner：打开时显示 loading、拖动中不显示、
// 松手定位慢时显示「定位中…」。
//
// 测试走真实 vault + 导入 + loopback（host FFI），仅替换平台播放器为 FakeVideoController。
// 注意：desktop/测试环境的保险箱目录由 LibraryController._desktopDir 硬编码为
// 每个用例独立的临时 vault 目录（见 support/isolated_vault_dir.dart，与其它
// 测试文件同一隔离约定：setUp 生成唯一目录、tearDown 清理），
// 本文件与其同款 setUp 清理；指定文件运行互不影响。

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/ui/pages/video_player_page.dart';
import 'package:cipher_shield/ui/widgets/precision_scrub_bar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'support/isolated_vault_dir.dart';

/// fake 播放器控制器：seek/play/pause 计数 + 可控 initialize/seek 完成时机。
/// 不触碰平台通道；保持 playerId 未初始化，VideoPlayer 渲染占位（不建平台视图）。
class FakeVideoController extends VideoPlayerController {
  FakeVideoController({this.initGate})
    : super.networkUrl(Uri.parse('http://127.0.0.1:0/fake'));

  /// initialize 完成闸门（null = 立即完成）。
  final Completer<void>? initGate;

  /// seekTo 完成闸门（每次 seek 读取当前值；null = 立即完成）。
  Completer<void>? seekGate;

  int seekCount = 0;
  int playCount = 0;
  int pauseCount = 0;
  final List<int> seekTargets = <int>[];

  @override
  Future<void> initialize() async {
    final Completer<void>? gate = initGate;
    if (gate != null) await gate.future;
    value = value.copyWith(
      duration: const Duration(milliseconds: 120_000),
      size: const Size(1920, 1080),
      position: Duration.zero,
      isInitialized: true,
    );
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekCount += 1;
    seekTargets.add(position.inMilliseconds);
    final Completer<void>? gate = seekGate;
    if (gate != null) await gate.future;
    value = value.copyWith(position: position, isBuffering: false);
  }

  @override
  Future<void> play() async {
    playCount += 1;
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    pauseCount += 1;
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> setLooping(bool looping) async {}

  @override
  Future<void> setPlaybackSpeed(double speed) async {}

  @override
  Future<void> dispose() async {
    await super.dispose();
  }
}

Directory _vaultDir() => isolatedVaultRoot;

/// material_ui 包自带同名 CircularProgressIndicator（与 flutter/material 不同类），
/// 页面经 material_ui 使用它；测试按 runtimeType 名称匹配，不受 import 影响。
Finder _spinner() => find.byWidgetPredicate(
  (Widget w) => w.runtimeType.toString() == 'CircularProgressIndicator',
  description: 'CircularProgressIndicator',
);

/// 建库 + 导入视频对象（真实 FFI 加密/落盘），返回可直接喂给 VideoPlayerPage 的条目。
Future<Entry> _seedVideoEntry() async {
  final Directory dir = _vaultDir();
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
  final ImportService svc = ImportService(
    core: core,
    vaultDir: dir.path,
    handle: created.handle,
  );
  final Uint8List bytes = Uint8List.fromList(
    List<int>.generate(200_000, (int i) => (i * 7) % 251),
  );
  final Entry entry = svc.importBytes('clip.mp4', bytes);
  core.close(created.handle);
  return entry;
}

/// 解锁 + 入库（真实 Keystore 完整性校验走 runAsync，见 widget_test.dart 同款流程）。
Future<ProviderContainer> _unlockAndSeed(
  WidgetTester tester,
  Entry entry,
) async {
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
  await container.read(libraryProvider.notifier).addImported(<Entry>[entry]);
  return container;
}

/// 有限推进：只 flush 微任务/短定时器，避免把 4s 控制条自动隐藏计时器跑掉。
Future<void> _pumpBriefly(WidgetTester tester, {int steps = 4}) async {
  for (int i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<FakeVideoController> _openPlayer(
  WidgetTester tester,
  ProviderContainer container, {
  required List<Entry> entries,
  Completer<void>? initGate,
}) async {
  final FakeVideoController fake = FakeVideoController(initGate: initGate);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: VideoPlayerPage(
          entries: entries,
          initialIndex: 0,
          controllerFactory: (Uri _) => fake,
        ),
      ),
    ),
  );
  await _pumpBriefly(tester);
  expect(find.textContaining('无法播放'), findsNothing, reason: '页面不应报错');
  return fake;
}

Future<TestGesture> _startDrag(WidgetTester tester) async {
  final Finder bar = find.byType(PrecisionScrubBar);
  expect(bar, findsOneWidget);
  final TestGesture gesture = await tester.startGesture(tester.getCenter(bar));
  await tester.pump();
  // 两次移动超过手势 slop，确保进入拖动。
  await gesture.moveBy(const Offset(40, 0));
  await tester.pump();
  await gesture.moveBy(const Offset(40, 0));
  await tester.pump();
  return gesture;
}

void main() {
  setUp(() {
    startIsolatedVault('video_scrub');
    final Directory dir = _vaultDir();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  testWidgets('① 拖动期间 0 次 seekTo；② 松手恰 1 次；③ 拖动暂停、松手恢复播放', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Entry entry = await _seedVideoEntry();
    final ProviderContainer container = await _unlockAndSeed(tester, entry);
    final FakeVideoController fake = await _openPlayer(
      tester,
      container,
      entries: <Entry>[entry],
    );

    // 打开即播；起始位置合法（0）时不额外 seek。
    expect(fake.playCount, 1);
    expect(fake.seekCount, 0, reason: '打开时已在合法起始位置，不发多余 seek');

    final TestGesture gesture = await _startDrag(tester);
    // ③ 拖动开始（原本在播）→ 立即暂停
    expect(fake.pauseCount, 1, reason: '拖动开始时暂停（原来在播）');
    // ① 拖动期间：只更新预览，不发 seekTo
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(fake.seekCount, 0, reason: '拖动期间 0 次 seekTo');
    expect(fake.playCount, 1, reason: '拖动中不恢复播放');

    // ② 松手：恰好一次 seek
    await gesture.up();
    await _pumpBriefly(tester);
    expect(fake.seekCount, 1, reason: '松手恰 1 次 seekTo');
    expect(fake.seekTargets.single, greaterThan(0), reason: 'seek 到拖动预览位置');
    // ③ 定位完成 → 按原状态恢复播放
    expect(fake.playCount, 2, reason: '原来在播 → 定位后恢复播放');
    expect(find.textContaining('无法播放'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('③ 暂停中拖动 → 松手 → 仍暂停（只更新位置）', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Entry entry = await _seedVideoEntry();
    final ProviderContainer container = await _unlockAndSeed(tester, entry);
    final FakeVideoController fake = await _openPlayer(
      tester,
      container,
      entries: <Entry>[entry],
    );

    // 用户暂停
    await fake.pause();
    await tester.pump();
    final int playsBefore = fake.playCount;

    final TestGesture gesture = await _startDrag(tester);
    expect(fake.pauseCount, 1, reason: '原本暂停时拖动不重复暂停');
    expect(fake.seekCount, 0, reason: '拖动期间仍 0 次 seekTo');
    await gesture.up();
    await _pumpBriefly(tester);
    expect(fake.seekCount, 1, reason: '松手仍提交一次 seek');
    expect(fake.playCount, playsBefore, reason: '原本暂停 → 保持暂停');
    expect(find.textContaining('无法播放'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('④ spinner：打开显示 loading、拖动中不显示、定位慢显示「定位中…」', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Entry entry = await _seedVideoEntry();
    final ProviderContainer container = await _unlockAndSeed(tester, entry);

    // 首次打开：initialize 未完成 → 显示 loading 转圈
    final Completer<void> initGate = Completer<void>();
    final FakeVideoController fake = await _openPlayer(
      tester,
      container,
      entries: <Entry>[entry],
      initGate: initGate,
    );
    await tester.pump();
    expect(
      _spinner(),
      findsOneWidget,
      reason: '首次打开显示 loading',
    );
    initGate.complete();
    await _pumpBriefly(tester, steps: 6);
    expect(_spinner(), findsNothing);

    // 拖动中：isBuffering 反复也不显示转圈/定位提示
    final TestGesture gesture = await _startDrag(tester);
    fake.value = fake.value.copyWith(isBuffering: true);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      _spinner(),
      findsNothing,
      reason: '拖动中不显示缓冲转圈',
    );
    expect(find.byKey(const ValueKey('video.locating')), findsNothing);

    // 松手：seek 迟迟不完（>300ms）→ 显示小号「定位中…」，且不与转圈同时出现
    fake.seekGate = Completer<void>();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('video.locating')),
      findsNothing,
      reason: '定位未超时前不显示（防闪现）',
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.byKey(const ValueKey('video.locating')),
      findsOneWidget,
      reason: '松手定位超 300ms 显示「定位中…」',
    );
    expect(
      _spinner(),
      findsNothing,
      reason: '定位中不显示居中转圈',
    );

    // 定位完成 → 提示消失
    fake.seekGate!.complete();
    await _pumpBriefly(tester, steps: 6);
    expect(find.byKey(const ValueKey('video.locating')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('④ 缓冲转圈去抖：持续 300ms 才显示、结束即消失（非拖动）', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final Entry entry = await _seedVideoEntry();
    final ProviderContainer container = await _unlockAndSeed(tester, entry);
    final FakeVideoController fake = await _openPlayer(
      tester,
      container,
      entries: <Entry>[entry],
    );
    expect(_spinner(), findsNothing);

    // isBuffering 抖动（每 100ms 翻转）：去抖窗口内不显示，避免每秒闪圈
    for (int i = 0; i < 3; i++) {
      fake.value = fake.value.copyWith(isBuffering: true);
      await tester.pump(const Duration(milliseconds: 100));
      fake.value = fake.value.copyWith(isBuffering: false);
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      _spinner(),
      findsNothing,
      reason: '缓冲抖动不闪圈',
    );

    // 持续缓冲 300ms 后才显示
    fake.value = fake.value.copyWith(isBuffering: true);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_spinner(), findsNothing, reason: '持续缓冲未满 300ms 不显示');
    await tester.pump(const Duration(milliseconds: 150));
    expect(_spinner(), findsOneWidget, reason: '持续缓冲满 300ms 显示转圈');

    // 缓冲结束立即消失
    fake.value = fake.value.copyWith(isBuffering: false);
    await tester.pump();
    expect(_spinner(), findsNothing, reason: '缓冲结束立即消失');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
