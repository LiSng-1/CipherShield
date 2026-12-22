// M4 音频播放页测试（fake 播放器计数 + 真实内存 loopback 回读）：
// ① 页面渲染与控制按钮（文件名/时长/封面占位；单曲模式上一曲/下一曲禁用）；
// ② 播放/暂停切换与进度更新（时间文本随播放位置前进）；
// ③ 进度拖动 V1a：拖动 0 次 seekTo、松手恰 1 次、拖动暂停/松手恢复播放；
// ④ 错误态：损坏音频 initialize 失败 → 中文「音频无法播放」+ 控制禁用；
// ⑤ 内存 loopback：页面给出的 127.0.0.1 地址可回读出与明文一致的字节
//    （含 Range 206），即「字节走 loopback、不落盘」链路的 Dart 侧验证；
// ⑥ 播放列表：上一曲/下一曲切换（走 onLoadBytes 回调）+ 播完自动下一曲。
//
// 真实平台播放器替换为 FakeAudioController（同 video_scrub_widget_test 思路，
// 保持 playerId 未初始化即可，不触碰平台通道）。页面自身的 HttpServer.bind
// 与字节回读属真实 I/O，经 tester.runAsync 驱动。

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/ui/pages/audio_player_page.dart';
import 'package:cipher_shield/ui/widgets/precision_scrub_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// fake 播放器控制器：seek/play/pause 计数 + 可控 initialize 失败/闸门。
/// 不触碰平台通道；保持 playerId 未初始化，页面也不渲染 VideoPlayer 视图。
class FakeAudioController extends VideoPlayerController {
  FakeAudioController({this.initGate, this.failInit = false})
    : super.networkUrl(Uri.parse('http://127.0.0.1:0/fake'));

  /// initialize 完成闸门（null = 立即完成）。
  final Completer<void>? initGate;

  /// 模拟损坏音频：initialize 直接抛错。
  final bool failInit;

  int seekCount = 0;
  int playCount = 0;
  int pauseCount = 0;
  final List<int> seekTargets = <int>[];

  @override
  Future<void> initialize() async {
    final Completer<void>? gate = initGate;
    if (gate != null) await gate.future;
    if (failInit) throw Exception('corrupt audio stream');
    value = value.copyWith(
      duration: const Duration(milliseconds: 180_000),
      position: Duration.zero,
      isInitialized: true,
    );
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekCount += 1;
    seekTargets.add(position.inMilliseconds);
    value = value.copyWith(position: position, isBuffering: false);
  }

  @override
  Future<void> play() async {
    playCount += 1;
    value = value.copyWith(isPlaying: true, isCompleted: false);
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

/// 每个用例的播放器工厂记录：按打开次序收集 fake 与传入的 loopback 地址。
class _Recorder {
  final List<FakeAudioController> fakes = <FakeAudioController>[];
  final List<String> urls = <String>[];
  bool failInit = false;

  VideoPlayerController factory(Uri url) {
    final FakeAudioController fake = FakeAudioController(failInit: failInit);
    fakes.add(fake);
    urls.add(url.toString());
    return fake;
  }
}

Uint8List _bytesOf(int seed) =>
    Uint8List.fromList(List<int>.generate(64, (int i) => (i * 7 + seed) % 251));

Entry _entry(String id, String name) => Entry(
  id: id,
  kind: EntryKind.file,
  fileName: name,
  plainSize: 64,
  plainSha256: '',
  takenAt: 0,
  importedAt: 0,
  objSalt: '',
);

/// 有限推进：只 flush 微任务/短定时器（页面无自动隐藏计时器）。
Future<void> _pumpBriefly(WidgetTester tester, {int steps = 4}) async {
  for (int i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

/// pump 页面并等待「HttpServer.bind + 打开曲目」的真实 I/O 链路完成。
Future<void> _pumpPage(WidgetTester tester, Widget app) async {
  tester.view.physicalSize = const Size(1200, 2000);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(app);
  // FakeAsync 不驱动真实 socket：runAsync 桥接真实事件循环，让
  // HttpServer.bind 完成并推进到控制器初始化。
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 250)),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 30));
}

AudioPlayerPage _page(
  _Recorder rec, {
  required Uint8List bytes,
  required String name,
}) => AudioPlayerPage(
  bytes: bytes,
  sourceName: name,
  controllerFactory: rec.factory,
);

/// 回读页面真实 loopback 的 GET（可选 Range 头）。
/// flutter_test binding 会把 `HttpOverrides.global` 设成恒返 400 的 mock，
/// 且 `HttpOverrides` 只有 setter 没有 getter（读不回旧值），所以由用例 ⑤
/// 在发请求前把全局 override 清空；flutter test 每个测试文件跑在独立进程，
/// 本文件后续用例不再发 HTTP，不外溢影响。
Future<(int, String?, Uint8List?)> _realGet(Uri url, {String? range}) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientRequest req = await client.getUrl(url);
    if (range != null) {
      req.headers.set(HttpHeaders.rangeHeader, range);
    }
    final HttpClientResponse resp = await req.close();
    final List<int> chunks = <int>[];
    await for (final List<int> c in resp) {
      chunks.addAll(c);
    }
    return (
      resp.statusCode,
      resp.headers.contentType?.mimeType,
      Uint8List.fromList(chunks),
    );
  } finally {
    client.close(force: true);
  }
}

Text _textOf(WidgetTester tester, ValueKey<String> key) =>
    tester.widget<Text>(find.byKey(key));

void main() {
  testWidgets('① 单曲模式：文件名/时长/封面占位渲染，播放按钮可用、上下一曲禁用', (
    WidgetTester tester,
  ) async {
    final _Recorder rec = _Recorder();
    await _pumpPage(
      tester,
      MaterialApp(
        home: _page(rec, bytes: _bytesOf(1), name: '会议录音.mp3'),
      ),
    );

    expect(find.textContaining('无法播放'), findsNothing, reason: '页面不应报错');
    expect(_textOf(tester, const ValueKey('audio.fileName')).data, '会议录音.mp3');
    // 时长 03:00 / 当前 00:00（fake 播放器 180s）。
    expect(_textOf(tester, const ValueKey('audio.duration')).data, '03:00');
    expect(_textOf(tester, const ValueKey('audio.position')).data, '00:00');
    // 音频封面缺失 → fileTypeVisual 图标占位（mp3 → 音频图标）。
    expect(find.byKey(const ValueKey('audio.cover')), findsOneWidget);
    expect(find.byIcon(Icons.audio_file_rounded), findsOneWidget);
    // 控制按钮：打开即播，播放按钮可用；单曲模式上一曲/下一曲禁用。
    expect(rec.fakes, hasLength(1));
    expect(rec.fakes.single.playCount, 1, reason: '打开即自动播放');
    final IconButton play = tester.widget<IconButton>(
      find.byKey(const ValueKey('audio.playPause')),
    );
    expect(play.onPressed, isNotNull);
    expect(find.byTooltip('暂停'), findsOneWidget, reason: '打开即播 → 显示暂停按钮');
    final IconButton prev = tester.widget<IconButton>(
      find.byKey(const ValueKey('audio.prev')),
    );
    final IconButton next = tester.widget<IconButton>(
      find.byKey(const ValueKey('audio.next')),
    );
    expect(prev.onPressed, isNull, reason: '单曲模式上一曲禁用');
    expect(next.onPressed, isNull, reason: '单曲模式下一曲禁用');
    // 进度条可用。
    expect(find.byType(PrecisionScrubBar), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('② 播放/暂停切换与进度更新（时间文本随位置前进）', (WidgetTester tester) async {
    final _Recorder rec = _Recorder();
    await _pumpPage(
      tester,
      MaterialApp(
        home: _page(rec, bytes: _bytesOf(2), name: '课件讲解.wav'),
      ),
    );
    final FakeAudioController fake = rec.fakes.single;
    expect(fake.playCount, 1);

    // 进度更新：播放位置前进 → 当前时间文本刷新。
    expect(_textOf(tester, const ValueKey('audio.position')).data, '00:00');
    fake.value = fake.value.copyWith(position: const Duration(seconds: 60));
    await tester.pump();
    expect(
      _textOf(tester, const ValueKey('audio.position')).data,
      '01:00',
      reason: '进度更新反映到时间文本',
    );

    // 暂停 → 图标文案切换为「播放」。
    await tester.tap(find.byKey(const ValueKey('audio.playPause')));
    await tester.pump();
    expect(fake.pauseCount, 1);
    expect(find.byTooltip('暂停'), findsNothing);
    expect(find.byTooltip('播放'), findsOneWidget);

    // 再点 → 恢复播放。
    await tester.tap(find.byKey(const ValueKey('audio.playPause')));
    await tester.pump();
    expect(fake.playCount, 2);
    expect(find.byTooltip('暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('③ 进度拖动：拖动 0 次 seekTo、松手恰 1 次、拖动暂停松手恢复', (
    WidgetTester tester,
  ) async {
    final _Recorder rec = _Recorder();
    await _pumpPage(
      tester,
      MaterialApp(
        home: _page(rec, bytes: _bytesOf(3), name: 'podcast.mp3'),
      ),
    );
    final FakeAudioController fake = rec.fakes.single;

    final Finder bar = find.byType(PrecisionScrubBar);
    expect(bar, findsOneWidget);
    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(bar),
    );
    await tester.pump();
    // 两次移动超过手势 slop，确保进入拖动。
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(fake.pauseCount, 1, reason: '拖动开始时暂停（原来在播）');
    expect(fake.seekCount, 0, reason: '拖动期间 0 次 seekTo');
    expect(fake.playCount, 1, reason: '拖动中不恢复播放');

    await gesture.up();
    await _pumpBriefly(tester);
    expect(fake.seekCount, 1, reason: '松手恰 1 次 seekTo');
    expect(fake.seekTargets.single, greaterThan(0), reason: 'seek 到拖动预览位置');
    expect(fake.playCount, 2, reason: '原来在播 → 定位后恢复播放');
    expect(find.textContaining('无法播放'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('④ 错误态：损坏音频初始化失败 → 「音频无法播放」且控制禁用', (WidgetTester tester) async {
    final _Recorder rec = _Recorder()..failInit = true;
    await _pumpPage(
      tester,
      MaterialApp(
        home: _page(rec, bytes: _bytesOf(4), name: 'broken.m4a'),
      ),
    );

    expect(find.byKey(const ValueKey('audio.error')), findsOneWidget);
    expect(find.textContaining('无法播放'), findsOneWidget, reason: '中文错误文案');
    expect(
      find.byKey(const ValueKey('audio.cover')),
      findsNothing,
      reason: '错误态不显示封面',
    );
    final IconButton play = tester.widget<IconButton>(
      find.byKey(const ValueKey('audio.playPause')),
    );
    expect(play.onPressed, isNull, reason: '错误态播放按钮禁用');
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('audio.rewind')))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('⑤ 内存 loopback：地址回读字节与明文一致（Range 206），不落盘链路', (
    WidgetTester tester,
  ) async {
    final Uint8List plain = _bytesOf(5);
    final _Recorder rec = _Recorder();
    await _pumpPage(
      tester,
      MaterialApp(
        home: _page(rec, bytes: plain, name: 'song.mp3'),
      ),
    );
    expect(rec.urls, hasLength(1));
    final Uri url = Uri.parse(rec.urls.single);
    expect(url.host, '127.0.0.1', reason: '只绑本机回环');
    // 清掉 flutter_test 的 400 拦截（见 _realGet 注释），发真实请求。
    HttpOverrides.global = null;

    final (int status, String? mime, Uint8List? body) =
        await tester.runAsync(() => _realGet(url)) ?? (0, null, null);
    expect(status, 200);
    expect(mime, 'audio/mpeg', reason: '按扩展名给出音频 Content-Type');
    expect(body, plain, reason: '回读字节 == 构造传入的明文字节（仅内存，不写盘）');

    // Range 请求（ExoPlayer seek 会带）→ 206 + 正确切片。
    final (int rStatus, _, Uint8List? rBody) =
        await tester.runAsync(() => _realGet(url, range: 'bytes=2-9')) ??
        (0, null, null);
    expect(rStatus, 206);
    expect(rBody, plain.sublist(2, 10));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('⑥ 播放列表：上一曲/下一曲切换（onLoadBytes 回调）+ 播完自动下一曲', (
    WidgetTester tester,
  ) async {
    final Uint8List b1 = _bytesOf(6);
    final Uint8List b2 = _bytesOf(7);
    final Uint8List b3 = _bytesOf(8);
    final List<Entry> entries = <Entry>[
      _entry('e1', '第一首.mp3'),
      _entry('e2', '第二首.mp3'),
      _entry('e3', '第三首.wav'),
    ];
    int loads = 0;
    final _Recorder rec = _Recorder();
    await _pumpPage(
      tester,
      MaterialApp(
        home: AudioPlayerPage(
          bytes: b1,
          sourceName: '第一首.mp3',
          siblings: entries,
          initialIndex: 0,
          onLoadBytes: (Entry e) {
            loads += 1;
            if (e.id == 'e2') return b2;
            if (e.id == 'e3') return b3;
            return b1;
          },
          controllerFactory: rec.factory,
        ),
      ),
    );

    expect(_textOf(tester, const ValueKey('audio.fileName')).data, '第一首.mp3');
    expect(_textOf(tester, const ValueKey('audio.trackIndex')).data, '1/3 首');
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('audio.prev')))
          .onPressed,
      isNull,
      reason: '第一首没有上一曲',
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('audio.next')))
          .onPressed,
      isNotNull,
    );

    // 下一曲：文件名/序号刷新，走 onLoadBytes 读第二首字节，新建控制器。
    await tester.tap(find.byKey(const ValueKey('audio.next')));
    await _pumpBriefly(tester, steps: 6);
    expect(loads, 1, reason: '切歌经回调读字节');
    expect(_textOf(tester, const ValueKey('audio.fileName')).data, '第二首.mp3');
    expect(_textOf(tester, const ValueKey('audio.trackIndex')).data, '2/3 首');
    expect(rec.fakes, hasLength(2));
    expect(rec.fakes[1].playCount, 1, reason: '切歌后自动播放');
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('audio.prev')))
          .onPressed,
      isNotNull,
      reason: '第二首可以回上一曲',
    );

    // 播完自动下一曲。
    rec.fakes[1].value = rec.fakes[1].value.copyWith(isCompleted: true);
    await _pumpBriefly(tester, steps: 6);
    expect(rec.fakes, hasLength(3), reason: '播完自动打开下一曲');
    expect(loads, 2);
    expect(_textOf(tester, const ValueKey('audio.fileName')).data, '第三首.wav');
    expect(_textOf(tester, const ValueKey('audio.trackIndex')).data, '3/3 首');
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('audio.next')))
          .onPressed,
      isNull,
      reason: '最后一首下一曲禁用',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
