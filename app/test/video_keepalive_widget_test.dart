// 媒体保活（mediaKeepAlive）切集回归测试：
// ① 后台播放中切下一集：新控制器 initialize 很慢（> 自动锁定 2s 评估周期）期间
//    mediaKeepAlive 不能被临时释放清成 false；新集开播后保持 true；用户暂停后清除。
// ② PiP 中切下一集：切集期间保持 true；退出 PiP（且未开后台播放）后按真实状态清除。
// ③ 切集失败（initialize 抛错）：不得残留 true；之后恢复重新打开能正常回到 true。
// ④ 切集进行中 dispose / 正常播放中 dispose：立即清除保活，旧加载恢复后也不得回写 true。
//
// 走真实 CbxCore 建库 + 导入 + loopback（host FFI），仅替换平台播放器为
// _KeepAliveVideoController，并用 _FakeVaultLibrary 注入本次测试专属的保险箱目录与句柄。
// 不共用 LibraryController 的固定测试目录：其他测试并行运行时不会互删对方库文件。

import 'dart:async';
import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/pip_bridge.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/security/privacy_signal.dart';
import 'package:cipher_shield/ui/pages/video_player_page.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

/// fake 播放器控制器：不触碰平台通道；保持 playerId 未初始化，VideoPlayer 渲染占位。
/// 支持 initialize 闸门（模拟慢设备/大文件）与 initialize 抛错（模拟新集加载失败）。
class _KeepAliveVideoController extends VideoPlayerController {
  _KeepAliveVideoController({this.initGate, this.initError})
    : super.networkUrl(Uri.parse('http://127.0.0.1:0/fake'));

  final Completer<void>? initGate;
  final Object? initError;
  bool disposed = false;
  int playCount = 0;

  @override
  Future<void> initialize() async {
    final Completer<void>? gate = initGate;
    if (gate != null) await gate.future;
    final Object? err = initError;
    if (err != null) throw err;
    value = value.copyWith(
      duration: const Duration(milliseconds: 120_000),
      size: const Size(1920, 1080),
      position: Duration.zero,
      isInitialized: true,
    );
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = value.copyWith(position: position, isBuffering: false);
  }

  @override
  Future<void> play() async {
    playCount += 1;
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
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
    disposed = true;
    await super.dispose();
  }
}

/// 仅提供播放器需要的保险箱句柄/目录（真实库文件由 [_seedVault] 写入专属临时目录）。
class _FakeVaultLibrary extends LibraryController {
  _FakeVaultLibrary({required this.handle, required this.dir});

  final int handle;
  final String dir;

  @override
  LibraryState build() => const LibraryState(loaded: true);

  @override
  int? get currentHandle => handle;

  @override
  String? get vaultDir => dir;

  @override
  Future<void> savePlaybackPosition(String id, int positionMs) async {}
}

/// 在独立临时目录建库 + 导入两条视频对象（真实 FFI 加密/落盘），返回条目与句柄。
Future<({List<Entry> entries, int handle, String dir})> _seedVault() async {
  final Directory dir = Directory.systemTemp.createTempSync(
    'cipher_shield_keepalive_',
  );
  final CbxCore core = CbxCore.instance();
  final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
  File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
  final int handle = created.handle;
  final String dirPath = dir.path;
  addTearDown(() {
    try {
      core.close(handle);
    } catch (_) {}
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  final ImportService svc = ImportService(
    core: core,
    vaultDir: dirPath,
    handle: handle,
  );
  final Uint8List bytes1 = Uint8List.fromList(
    List<int>.generate(200_000, (int i) => (i * 7) % 251),
  );
  final Uint8List bytes2 = Uint8List.fromList(
    List<int>.generate(180_000, (int i) => (i * 11 + 3) % 241),
  );
  final Entry e1 = svc.importBytes('clip1.mp4', bytes1);
  // Windows 上 DateTime.now() 精度可能只有毫秒级：稍等确保两条 id 不同、对象不互相覆盖。
  sleep(const Duration(milliseconds: 3));
  final Entry e2 = svc.importBytes('clip2.mp4', bytes2);
  expect(e2.id, isNot(e1.id));
  return (entries: <Entry>[e1, e2], handle: handle, dir: dirPath);
}

/// 用专属句柄/目录的假库替代 libraryProvider（不触碰共享测试目录与 Keystore）。
Future<ProviderContainer> _unlockAndSeed(
  WidgetTester tester,
  ({List<Entry> entries, int handle, String dir}) seeded,
) async {
  final ProviderContainer container = ProviderContainer(
    overrides: [
      libraryProvider.overrideWith(
        () => _FakeVaultLibrary(handle: seeded.handle, dir: seeded.dir),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

/// 有限推进：只 flush 微任务/短定时器，避免把 4s 控制条自动隐藏计时器跑掉。
Future<void> _pumpBriefly(WidgetTester tester, {int steps = 6}) async {
  for (int i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

/// 经原生通道注入小窗动作（与真实 RemoteAction 回调同一路径：
/// `_onPipAction` → `_applySystemPlaybackAction` → `_nextOrPrev` + `_syncPipState`）。
Future<void> _emitPipAction(String action) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'cbx/pip',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('pipAction', <String, Object?>{'action': action}),
        ),
        (ByteData? _) {},
      );
}

/// 经原生通道更新 PiP 状态（模拟进入/退出小窗）。
Future<void> _emitPipChanged(bool inPip) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'cbx/pip',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('pipChanged', <String, Object?>{'inPip': inPip}),
        ),
        (ByteData? _) {},
      );
}

class _Harness {
  _Harness(this.fakes);

  final List<_KeepAliveVideoController> fakes;
  _KeepAliveVideoController get first => fakes[0];
  _KeepAliveVideoController get second => fakes[1];
}

/// 挂载视频页：第 1 个控制器立即初始化成功；第 2 个（切集目标）的 initialize
/// 闸门/错误由参数控制；之后的控制器（如失败后的重试）恢复正常。
Future<_Harness> _openPlayer(
  WidgetTester tester,
  ProviderContainer container, {
  required List<Entry> entries,
  Completer<void>? nextInitGate,
  Object? nextInitError,
}) async {
  final List<_KeepAliveVideoController> fakes = <_KeepAliveVideoController>[];
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: VideoPlayerPage(
          entries: entries,
          initialIndex: 0,
          controllerFactory: (Uri _) {
            final int idx = fakes.length;
            final _KeepAliveVideoController c = idx == 0
                ? _KeepAliveVideoController()
                : idx == 1
                ? _KeepAliveVideoController(
                    initGate: nextInitGate,
                    initError: nextInitError,
                  )
                : _KeepAliveVideoController();
            fakes.add(c);
            return c;
          },
        ),
      ),
    ),
  );
  await _pumpBriefly(tester);
  expect(find.textContaining('无法播放'), findsNothing, reason: '页面不应报错');
  return _Harness(fakes);
}

Future<void> _disposePlayer(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

const MethodChannel _pipChannel = MethodChannel('cbx/pip');

void main() {
  setUp(() {
    // 拦截发往原生的 cbx/pip 调用（isSupported/isInPip/setAutoPip/setActions），
    // 让页面的平台媒体初始化在 FakeAsync 下确定地完成；原生 → Dart 回调仍走
    // handlePlatformMessage（PipBridge 自己的 message handler）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_pipChannel, (MethodCall call) async {
          switch (call.method) {
            case 'isSupported':
              return true;
            case 'isInPip':
              return PipBridge.instance.inPip.value;
            default:
              return null;
          }
        });
    // 全局状态兜底复位：每个用例结束（卸载页面之后）恢复默认。
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_pipChannel, null);
      mediaKeepAlive.value = false;
      PipBridge.instance.inPip.value = false;
    });
  });

  testWidgets('后台播放中慢速切下一集：保活全程不中断；暂停后清除', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final seeded = await _seedVault();
    final List<Entry> entries = seeded.entries;
    final ProviderContainer container = await _unlockAndSeed(tester, seeded);
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.backgroundPlay = true);

    final Completer<void> initGate = Completer<void>();
    final _Harness h = await _openPlayer(
      tester,
      container,
      entries: entries,
      nextInitGate: initGate,
    );
    expect(h.fakes, hasLength(1));
    expect(h.first.playCount, 1);
    expect(mediaKeepAlive.value, isTrue, reason: '后台播放中应保活');

    // 通过小窗动作切下一集（与通知栏/RemoteAction 共用入口，含紧随其后的 _syncPipState）。
    await _emitPipAction('next');
    await tester.pump();
    expect(h.fakes, hasLength(2), reason: '已创建新集控制器');
    expect(mediaKeepAlive.value, isTrue, reason: '切集开始后不得立即清掉保活');
    expect(h.first.disposed, isTrue, reason: '旧控制器已在切集时释放');

    // 新集 initialize 迟迟不完成：超过自动锁定 2s 评估周期仍须保活。
    await tester.pump(const Duration(seconds: 3));
    expect(mediaKeepAlive.value, isTrue, reason: '切集加载超过 2s 仍不能中断保活');
    expect(h.second.disposed, isFalse);

    // 新集就绪并开播：保活保持 true，且加载期间积累的状态没有被误清。
    initGate.complete();
    await _pumpBriefly(tester, steps: 8);
    expect(h.second.playCount, 1);
    expect(mediaKeepAlive.value, isTrue, reason: '新集开播后继续保活');

    // 用户停止播放（暂停）：非 PiP 且未在播 → 立即清除保活，不残留。
    await _emitPipAction('pause');
    await _pumpBriefly(tester);
    expect(h.second.value.isPlaying, isFalse);
    expect(mediaKeepAlive.value, isFalse, reason: '暂停后必须清除保活');

    await _disposePlayer(tester);
    expect(mediaKeepAlive.value, isFalse);
  });

  testWidgets('PiP 中慢速切下一集：保活不中断；退出 PiP 后按真实状态清除', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    PipBridge.instance.inPip.value = true; // 进入 PiP 后再打开页面
    addTearDown(() => PipBridge.instance.inPip.value = false);
    final seeded = await _seedVault();
    final List<Entry> entries = seeded.entries;
    final ProviderContainer container = await _unlockAndSeed(tester, seeded);

    final Completer<void> initGate = Completer<void>();
    final _Harness h = await _openPlayer(
      tester,
      container,
      entries: entries,
      nextInitGate: initGate,
    );
    expect(mediaKeepAlive.value, isTrue, reason: 'PiP 中应保活');

    // 第一集播完自动连播下一集（_onTick → _open，无紧随其后的 _syncPipState）。
    h.first.value = h.first.value.copyWith(isCompleted: true);
    await tester.pump();
    expect(h.fakes, hasLength(2));
    expect(mediaKeepAlive.value, isTrue, reason: 'PiP 切集开始不得清保活');
    await tester.pump(const Duration(seconds: 3));
    expect(mediaKeepAlive.value, isTrue, reason: 'PiP 切集加载超过 2s 仍保活');

    initGate.complete();
    await _pumpBriefly(tester, steps: 8);
    expect(h.second.playCount, 1);
    expect(mediaKeepAlive.value, isTrue, reason: 'PiP 中新集开播继续保活');

    // 退出 PiP（未开启后台播放）：真实状态不再满足保活 → 清除。
    await _emitPipChanged(false);
    await _pumpBriefly(tester, steps: 3);
    expect(mediaKeepAlive.value, isFalse, reason: '退出 PiP 后应清除保活');

    await _disposePlayer(tester);
  });

  testWidgets('切集失败（新集 initialize 抛错）：不残留保活，后续重开可恢复', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final seeded = await _seedVault();
    final List<Entry> entries = seeded.entries;
    final ProviderContainer container = await _unlockAndSeed(tester, seeded);
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.backgroundPlay = true);

    final _Harness h = await _openPlayer(
      tester,
      container,
      entries: entries,
      nextInitError: StateError('decode failed'),
    );
    expect(mediaKeepAlive.value, isTrue);

    await _emitPipAction('next');
    await _pumpBriefly(tester, steps: 8);
    expect(h.fakes, hasLength(2));
    expect(find.textContaining('无法播放'), findsOneWidget);
    expect(mediaKeepAlive.value, isFalse, reason: '切集失败后必须清除保活，不得卡在 true');

    // 失败后状态已收尾：回前台触发容错重开（_recoverIfBroken → _open），应能重新保活。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _pumpBriefly(tester, steps: 8);
    expect(h.fakes, hasLength(3), reason: '失败后应能重新打开当前集');
    expect(h.fakes[2].playCount, 1);
    expect(mediaKeepAlive.value, isTrue, reason: '重新开播后保活恢复正常');

    await _disposePlayer(tester);
    expect(mediaKeepAlive.value, isFalse);
  });

  testWidgets('切集加载中 dispose：立即清除保活；之后旧加载完成也不得回写 true', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final seeded = await _seedVault();
    final List<Entry> entries = seeded.entries;
    final ProviderContainer container = await _unlockAndSeed(tester, seeded);
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.backgroundPlay = true);

    final Completer<void> initGate = Completer<void>();
    final _Harness h = await _openPlayer(
      tester,
      container,
      entries: entries,
      nextInitGate: initGate,
    );
    expect(mediaKeepAlive.value, isTrue);

    await _emitPipAction('next');
    await tester.pump();
    expect(h.fakes, hasLength(2));
    expect(mediaKeepAlive.value, isTrue, reason: '切集加载中暂时保活');

    // 加载中销毁页面：必须立即清掉保活（真正退出不保活）。
    await _disposePlayer(tester);
    expect(mediaKeepAlive.value, isFalse, reason: 'dispose 必须清除保活');
    expect(h.second.disposed, isTrue, reason: '切集中的新控制器也应被释放');

    // 旧加载恢复后不得回写全局保活，也不应报错。
    initGate.complete();
    await _pumpBriefly(tester, steps: 6);
    expect(mediaKeepAlive.value, isFalse, reason: '已销毁页面的挂起加载不得回写保活');
  });

  testWidgets('正常播放中 dispose：立即清除保活', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final seeded = await _seedVault();
    final List<Entry> entries = seeded.entries;
    final ProviderContainer container = await _unlockAndSeed(tester, seeded);
    await container
        .read(settingsProvider.notifier)
        .set((s) => s.backgroundPlay = true);

    final _Harness h = await _openPlayer(tester, container, entries: entries);
    expect(mediaKeepAlive.value, isTrue);
    expect(h.first.disposed, isFalse);

    await _disposePlayer(tester);
    expect(mediaKeepAlive.value, isFalse, reason: 'dispose 必须清除保活');
    expect(h.first.disposed, isTrue);
  });
}
