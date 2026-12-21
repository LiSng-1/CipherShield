import 'package:flutter_test/flutter_test.dart';

import 'package:cipher_shield/bridge/audio_bridge.dart';
import 'package:cipher_shield/bridge/biometric_bridge.dart';
import 'package:cipher_shield/bridge/media_bridge.dart';
import 'package:cipher_shield/bridge/pip_bridge.dart';
import 'package:cipher_shield/ui/pages/video_player_page.dart';
import 'package:cipher_shield/ui/widgets/precision_scrub_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // 桥的构造会在通道上注册回调，纯单测需先初始化绑定（提供 binary messenger）。
  TestWidgetsFlutterBinding.ensureInitialized();

  group('F9 scrub math', () {
    test('fraction maps to ms and clamps', () {
      expect(scrubMsFromFraction(0.0, 120000), 0);
      expect(scrubMsFromFraction(0.5, 120000), 60000);
      expect(scrubMsFromFraction(1.5, 120000), 120000);
      expect(scrubMsFromFraction(-0.2, 120000), 0);
      expect(scrubMsFromFraction(0.5, 0), 0);
    });

    test('fine scrub moves 1/4 speed relative to full-width drag', () {
      // 300px 宽、120s：拖满整条宽度普通映射 120s；精细模式只移动 30s。
      expect(
        scrubFineMs(baseMs: 60000, dx: 300, width: 300, durationMs: 120000),
        90000,
      );
      expect(
        scrubFineMs(baseMs: 60000, dx: -300, width: 300, durationMs: 120000),
        30000,
      );
      // 边界钳制
      expect(
        scrubFineMs(baseMs: 1000, dx: -300, width: 300, durationMs: 120000),
        0,
      );
      expect(
        scrubFineMs(baseMs: 119000, dx: 300, width: 300, durationMs: 120000),
        120000,
      );
    });

    test('scrub seek throttles to 100ms', () {
      expect(shouldScrubSeek(lastSeekAtMs: null, nowMs: 1000), true);
      expect(shouldScrubSeek(lastSeekAtMs: 1000, nowMs: 1050), false);
      expect(shouldScrubSeek(lastSeekAtMs: 1000, nowMs: 1100), true);
      expect(shouldScrubSeek(lastSeekAtMs: 1000, nowMs: 1200), true);
    });

    test('scrubFraction bounds', () {
      expect(scrubFraction(30000, 120000), 0.25);
      expect(scrubFraction(500, 0), 0.0);
      expect(scrubFraction(999999, 120000), 1.0);
    });
  });

  group('新增原生桥在测试环境静默降级', () {
    test('PIP 不支持时返回 false，setAutoPip 不抛', () async {
      expect(await PipBridge.instance.isSupported(), false);
      expect(await PipBridge.instance.enterPip(width: 160, height: 100), false);
      await PipBridge.instance.setAutoPip(
        enabled: true,
        width: 160,
        height: 100,
      );
      expect(PipBridge.instance.inPip.value, false);
    });

    test('媒体通知更新/停止不抛异常', () async {
      await MediaBridge.instance.update(
        title: '密盾 · 加密视频',
        playing: true,
        positionMs: 1000,
        durationMs: 60000,
        hasNext: true,
        hasPrev: false,
      );
      await MediaBridge.instance.stop();
    });

    test('响度增强在无插件时返回 0', () async {
      expect(await AudioBridge.instance.setLoudnessBoost(6), 0);
      await AudioBridge.instance.releaseLoudness();
    });

    test('生物识别不支持时确认直接放行', () async {
      expect(await BiometricBridge.instance.canAuthenticate(), false);
      expect(await BiometricBridge.instance.confirmSensitive('确认导出？'), true);
    });
  });

  group('播放器控制条快退/快进图标随 seekStepSeconds 切换', () {
    test('5 / 10 / 30 秒使用 Material 数字专用图标，方向不串', () {
      expect(seekStepIcon(5, forward: false), Icons.replay_5_rounded);
      expect(seekStepIcon(10, forward: false), Icons.replay_10_rounded);
      expect(seekStepIcon(30, forward: false), Icons.replay_30_rounded);
      expect(seekStepIcon(5, forward: true), Icons.forward_5_rounded);
      expect(seekStepIcon(10, forward: true), Icons.forward_10_rounded);
      expect(seekStepIcon(30, forward: true), Icons.forward_30_rounded);
    });

    test('无专用图标的步长（含 15 秒）回退到通用 replay/forward 图标，不显示错误数字', () {
      for (final int seconds in <int>[15, 3, 20, 60, 0, -5]) {
        expect(
          seekStepIcon(seconds, forward: false),
          Icons.replay_rounded,
          reason: '快退 $seconds 秒',
        );
        expect(
          seekStepIcon(seconds, forward: true),
          Icons.forward_rounded,
          reason: '快进 $seconds 秒',
        );
      }
      // Material Icons 没有 replay_15/forward_15 专用字形：15 秒不得伪装成 10 秒图标。
      expect(seekStepIcon(15, forward: false), isNot(Icons.replay_10_rounded));
      expect(seekStepIcon(15, forward: true), isNot(Icons.forward_10_rounded));
    });
  });
}
