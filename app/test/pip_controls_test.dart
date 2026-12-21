import 'package:cipher_shield/bridge/pip_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// PiP 小窗播放控制纯逻辑 + 桥接协议测试。
/// 覆盖：系统媒体动作 → 播放控制映射、播放态 → 按钮/图标切换、下发给原生的 setActions 载荷、
/// 原生 pipAction 回调过滤与 pipChanged 同步。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('cbx/pip');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('系统媒体控制动作 → 播放控制映射', () {
    test('play / pause / toggle / 快进退 / 切集 / seek 归一化', () {
      expect(playbackCommandOf('play'), PlaybackCommand.play);
      expect(playbackCommandOf('pause'), PlaybackCommand.pause);
      expect(playbackCommandOf('toggle'), PlaybackCommand.toggle);
      expect(playbackCommandOf('rewind'), PlaybackCommand.rewind);
      expect(playbackCommandOf('forward'), PlaybackCommand.forward);
      expect(playbackCommandOf('prev'), PlaybackCommand.prev);
      expect(playbackCommandOf('next'), PlaybackCommand.next);
      expect(playbackCommandOf('seek'), PlaybackCommand.seek);
    });

    test('容忍首尾空白与大小写；未知/空动作归为 unknown（调用方必须忽略）', () {
      expect(playbackCommandOf('  PAUSE '), PlaybackCommand.pause);
      expect(playbackCommandOf('Play'), PlaybackCommand.play);
      for (final String bad in <String>['', '   ', 'stop', 'skip', 'play;rm']) {
        expect(playbackCommandOf(bad), PlaybackCommand.unknown, reason: bad);
      }
    });

    test('play/pause/toggle 的目标播放态：toggle 以当前真实状态取反', () {
      expect(playbackTargetOf(PlaybackCommand.play, isPlaying: false), isTrue);
      expect(playbackTargetOf(PlaybackCommand.play, isPlaying: true), isTrue);
      expect(playbackTargetOf(PlaybackCommand.pause, isPlaying: true), isFalse);
      expect(
        playbackTargetOf(PlaybackCommand.pause, isPlaying: false),
        isFalse,
      );
      expect(
        playbackTargetOf(PlaybackCommand.toggle, isPlaying: true),
        isFalse,
      );
      expect(
        playbackTargetOf(PlaybackCommand.toggle, isPlaying: false),
        isTrue,
      );
    });

    test('非播放/暂停动作不改变播放态，返回 null', () {
      for (final PlaybackCommand cmd in <PlaybackCommand>[
        PlaybackCommand.prev,
        PlaybackCommand.next,
        PlaybackCommand.rewind,
        PlaybackCommand.forward,
        PlaybackCommand.seek,
        PlaybackCommand.unknown,
      ]) {
        expect(
          playbackTargetOf(cmd, isPlaying: true),
          isNull,
          reason: cmd.name,
        );
        expect(
          playbackTargetOf(cmd, isPlaying: false),
          isNull,
          reason: cmd.name,
        );
      }
    });
  });

  group('PiP RemoteAction 按钮规格（状态 → 动作/图标）', () {
    test('播放中：中间键是「暂停」图标 + pause 动作；有相邻集时共 5 键', () {
      final List<PipActionSpec> specs = buildPipActionSpecs(
        playing: true,
        stepMs: 15000,
        hasPrev: true,
        hasNext: true,
      );
      expect(
        specs.map((PipActionSpec s) => s.action).toList(),
        <PlaybackCommand>[
          PlaybackCommand.prev,
          PlaybackCommand.rewind,
          PlaybackCommand.pause,
          PlaybackCommand.forward,
          PlaybackCommand.next,
        ],
      );
      expect(specs.map((PipActionSpec s) => s.icon).toList(), <PipActionIcon>[
        PipActionIcon.prev,
        PipActionIcon.rewind,
        PipActionIcon.pause,
        PipActionIcon.forward,
        PipActionIcon.next,
      ]);
      expect(specs.map((PipActionSpec s) => s.label).toList(), <String>[
        '上一集',
        '快退 15 秒',
        '暂停',
        '快进 15 秒',
        '下一集',
      ]);
    });

    test('暂停中：同一位置切换为「播放」图标 + play 动作，文案同步', () {
      final List<PipActionSpec> specs = buildPipActionSpecs(
        playing: false,
        stepMs: 15000,
        hasPrev: true,
        hasNext: true,
      );
      final PipActionSpec toggle = specs[2];
      expect(toggle.action, PlaybackCommand.play);
      expect(toggle.icon, PipActionIcon.play);
      expect(toggle.label, '播放');
      // 左右两侧的快退/快进不随播放态变化。
      expect(specs[1].action, PlaybackCommand.rewind);
      expect(specs[1].icon, PipActionIcon.rewind);
      expect(specs[3].action, PlaybackCommand.forward);
      expect(specs[3].icon, PipActionIcon.forward);
    });

    test('核心三键永远存在且顺序为 快退 → 播放/暂停 → 快进（不依赖设备是否允许 5 个）', () {
      for (final bool playing in <bool>[true, false]) {
        final List<PipActionSpec> specs = buildPipActionSpecs(
          playing: playing,
          stepMs: 10000,
        );
        expect(specs.length, 3);
        expect(
          specs.map((PipActionSpec s) => s.action).toList(),
          <PlaybackCommand>[
            PlaybackCommand.rewind,
            playing ? PlaybackCommand.pause : PlaybackCommand.play,
            PlaybackCommand.forward,
          ],
        );
      }
    });

    test('首集只有下一集 / 末集只有上一集时按钮数量与动作正确', () {
      final List<PipActionSpec> first = buildPipActionSpecs(
        playing: true,
        stepMs: 10000,
        hasNext: true,
      );
      expect(first.length, 4);
      expect(first.last.action, PlaybackCommand.next);
      expect(first.last.icon, PipActionIcon.next);
      expect(
        first.any((PipActionSpec s) => s.action == PlaybackCommand.prev),
        isFalse,
      );

      final List<PipActionSpec> last = buildPipActionSpecs(
        playing: false,
        stepMs: 10000,
        hasPrev: true,
      );
      expect(last.length, 4);
      expect(last.first.action, PlaybackCommand.prev);
      expect(
        last.any((PipActionSpec s) => s.action == PlaybackCommand.next),
        isFalse,
      );
    });

    test('快退/快进步长沿用 seekStepSeconds 的秒数语义（不少于 1 秒）', () {
      String rewindLabel(int stepMs) =>
          buildPipActionSpecs(playing: true, stepMs: stepMs).first.label;
      expect(rewindLabel(30000), '快退 30 秒');
      expect(rewindLabel(10000), '快退 10 秒');
      expect(rewindLabel(1500), '快退 1 秒');
      expect(rewindLabel(0), '快退 1 秒');
      expect(
        buildPipActionSpecs(playing: true, stepMs: 45000)[2].label,
        '快进 45 秒',
      );
    });

    test('toMap 输出原生协议字段（action/icon 用枚举名），仅允许白名单动作', () {
      final Map<String, Object?> map = const PipActionSpec(
        action: PlaybackCommand.pause,
        label: '暂停',
        icon: PipActionIcon.pause,
      ).toMap();
      expect(map, <String, Object?>{
        'action': 'pause',
        'label': '暂停',
        'icon': 'pause',
      });
      final List<Map<String, Object?>> all = buildPipActionSpecs(
        playing: true,
        stepMs: 10000,
        hasPrev: true,
        hasNext: true,
      ).map((PipActionSpec s) => s.toMap()).toList();
      expect(
        all.map((Map<String, Object?> m) => m['action']).toList(),
        <String>['prev', 'rewind', 'pause', 'forward', 'next'],
      );
      expect(all.map((Map<String, Object?> m) => m['icon']).toList(), <String>[
        'prev',
        'rewind',
        'pause',
        'forward',
        'next',
      ]);
    });
  });

  group('PipBridge.setActions 下发协议', () {
    test('播放/暂停状态切换会改变中间按钮动作与图标，禁用时不带任何按钮', () async {
      final List<MethodCall> calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        return null;
      });

      await PipBridge.instance.setActions(
        enabled: true,
        stepMs: 10000,
        playing: true,
        hasPrev: true,
        hasNext: true,
      );
      await PipBridge.instance.setActions(
        enabled: true,
        stepMs: 10000,
        playing: false,
        hasPrev: true,
        hasNext: false,
      );
      await PipBridge.instance.setActions(
        enabled: false,
        stepMs: 10000,
        playing: false,
      );

      expect(calls.length, 3);
      expect(calls.every((MethodCall c) => c.method == 'setActions'), isTrue);

      final Map<Object?, Object?> playingArgs =
          calls[0].arguments as Map<Object?, Object?>;
      expect(playingArgs['enabled'], isTrue);
      expect(playingArgs['playing'], isTrue);
      expect(playingArgs['stepMs'], 10000);
      final List<Map<Object?, Object?>> playingActions =
          (playingArgs['actions'] as List<Object?>)
              .cast<Map<Object?, Object?>>();
      expect(
        playingActions.map((Map<Object?, Object?> m) => m['icon']).toList(),
        <String>['prev', 'rewind', 'pause', 'forward', 'next'],
      );
      expect(
        playingActions.map((Map<Object?, Object?> m) => m['action']).toList(),
        <String>['prev', 'rewind', 'pause', 'forward', 'next'],
      );
      expect(playingActions[2]['label'], '暂停');

      final Map<Object?, Object?> pausedArgs =
          calls[1].arguments as Map<Object?, Object?>;
      expect(pausedArgs['playing'], isFalse);
      final List<Map<Object?, Object?>> pausedActions =
          (pausedArgs['actions'] as List<Object?>)
              .cast<Map<Object?, Object?>>();
      expect(
        pausedActions.map((Map<Object?, Object?> m) => m['icon']).toList(),
        <String>['prev', 'rewind', 'play', 'forward'],
      );
      expect(pausedActions[2]['action'], 'play');
      expect(pausedActions[2]['label'], '播放');

      final Map<Object?, Object?> disabledArgs =
          calls[2].arguments as Map<Object?, Object?>;
      expect(disabledArgs['enabled'], isFalse);
      expect(disabledArgs['actions'], isEmpty);
    });

    test('无插件（非 Android / 测试环境）时 setActions 静默降级，不抛异常', () async {
      await PipBridge.instance.setActions(
        enabled: true,
        stepMs: 10000,
        playing: false,
      );
      await PipBridge.instance.setActions(
        enabled: false,
        stepMs: 10000,
        playing: false,
      );
    });
  });

  group('原生 → Dart 的 pipAction / pipChanged 回调', () {
    Future<void> emit(String method, [Map<String, Object?>? args]) async {
      await messenger.handlePlatformMessage(
        'cbx/pip',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (ByteData? _) {},
      );
      await Future<void>.delayed(Duration.zero);
    }

    test('只把白名单动作转发到 actions 流，未知动作丢弃', () async {
      final PipBridge bridge = PipBridge.instance;
      final List<String> got = <String>[];
      final sub = bridge.actions.listen(got.add);
      addTearDown(sub.cancel);

      for (final String action in <String>[
        'pause',
        'play',
        'rewind',
        'forward',
        'prev',
        'next',
        'hack',
        '',
      ]) {
        await emit('pipAction', <String, Object?>{'action': action});
      }
      expect(got, <String>[
        'pause',
        'play',
        'rewind',
        'forward',
        'prev',
        'next',
      ]);
    });

    test('pipChanged 更新 inPip，供页面读取与小窗遮罩同步', () async {
      final PipBridge bridge = PipBridge.instance;
      addTearDown(() => bridge.inPip.value = false);
      await emit('pipChanged', <String, Object?>{'inPip': true});
      expect(bridge.inPip.value, isTrue);
      await emit('pipChanged', <String, Object?>{'inPip': false});
      expect(bridge.inPip.value, isFalse);
    });
  });
}
