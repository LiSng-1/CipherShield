// V1a「松手才跳 + 拖动时暂停」纯逻辑测试：
// - ScrubSession 拖动/暂停状态机（播放中拖动→暂停→松手→恢复；暂停中拖动→松手→仍暂停）
// - SeekMerger seek 合并规则（拖动中 0 次 seekTo、松手恰 1 次、重复松手只提交一次、
//   在途期间新目标 latest-wins）
// - shouldSeekToStart（打开/切集减少不必要 seek）

import 'dart:async';

import 'package:cipher_shield/data/playback_resume.dart';
import 'package:cipher_shield/ui/scrub_session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ScrubSession 拖动/暂停状态机（V1a）', () {
    test('播放中拖动 → 暂停 → 松手 → 恢复播放', () {
      final ScrubSession s = ScrubSession();
      // 拖动开始：正在播放 → 要求暂停（调用方执行 pause）
      expect(s.begin(isPlaying: true), isTrue);
      expect(s.isDragging, isTrue);
      expect(s.wasPlaying, isTrue);
      // 拖动中：只更新预览（不产生任何 seek 目标）
      s.update(30_000);
      s.update(45_000);
      expect(s.previewMs, 45_000);
      // 松手：恰好一次提交目标
      expect(s.commit(), 45_000);
      // 定位完成：按原状态恢复播放
      expect(s.resumeAfterSeek(), isTrue);
      // 恢复只消费一次
      expect(s.resumeAfterSeek(), isFalse);
    });

    test('暂停中拖动 → 松手 → 仍暂停（只更新位置）', () {
      final ScrubSession s = ScrubSession();
      expect(s.begin(isPlaying: false), isFalse, reason: '暂停中不需暂停');
      s.update(12_000);
      expect(s.commit(), 12_000);
      expect(s.resumeAfterSeek(), isFalse, reason: '原本暂停则保持暂停');
    });

    test('拖动中 0 次提交：update 不产生 seek 目标', () {
      final ScrubSession s = ScrubSession();
      s.begin(isPlaying: true);
      for (int ms = 0; ms <= 100_000; ms += 500) {
        s.update(ms);
      }
      expect(s.isDragging, isTrue);
      expect(s.isConsumed, isFalse, reason: '拖动中不提交任何 seek');
      expect(s.previewMs, 100_000);
    });

    test('拖动结束与松手事件重复触发：只提交一次', () {
      final ScrubSession s = ScrubSession();
      s.begin(isPlaying: true);
      s.update(60_000);
      expect(s.commit(60_000), 60_000);
      expect(s.commit(60_000), isNull, reason: '重复结束事件不提交');
      expect(s.commit(61_000), isNull, reason: '松手事件再触发也不提交');
      expect(s.resumeAfterSeek(), isTrue, reason: '原来在播仍恢复');
    });

    test('同一手势内重复 begin 不重复暂停、不重置状态', () {
      final ScrubSession s = ScrubSession();
      expect(s.begin(isPlaying: true), isTrue);
      expect(s.begin(isPlaying: true), isFalse);
      expect(s.begin(isPlaying: false), isFalse);
      s.update(5_000);
      expect(s.begin(isPlaying: true), isFalse);
      expect(s.previewMs, 5_000, reason: '重复 begin 不清预览');
    });

    test('abort 放弃本次拖动：不提交、恢复拖动前播放状态', () {
      final ScrubSession s = ScrubSession();
      s.begin(isPlaying: true);
      s.update(20_000);
      expect(s.abort(), isTrue, reason: '拖动前在播 → 恢复');
      expect(s.commit(), isNull, reason: '放弃后不可提交');
      expect(s.resumeAfterSeek(), isFalse);

      final ScrubSession s2 = ScrubSession();
      s2.begin(isPlaying: false);
      expect(s2.abort(), isFalse, reason: '拖动前暂停 → 不恢复');
    });

    test('reset 清空：切集后挂起的恢复不再生效', () {
      final ScrubSession s = ScrubSession();
      s.begin(isPlaying: true);
      s.update(10_000);
      s.commit();
      s.reset();
      expect(s.isDragging, isFalse);
      expect(s.isConsumed, isFalse);
      expect(s.resumeAfterSeek(), isFalse);
    });

    test('未 begin 时 commit/abort/resume 都安全', () {
      final ScrubSession s = ScrubSession();
      expect(s.commit(), isNull);
      expect(s.abort(), isFalse);
      expect(s.resumeAfterSeek(), isFalse);
    });

    test('新手势可重新开始（上一手势已提交/放弃后）', () {
      final ScrubSession s = ScrubSession();
      s.begin(isPlaying: true);
      s.commit(1_000);
      expect(s.resumeAfterSeek(), isTrue);
      // 新一轮拖动
      expect(s.begin(isPlaying: true), isTrue);
      s.update(2_000);
      expect(s.commit(), 2_000);
      expect(s.resumeAfterSeek(), isTrue);
    });
  });

  group('SeekMerger 串行/合并（latest-wins）', () {
    test('空闲时立即下发一次', () async {
      final List<int> got = <int>[];
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
        },
      );
      await m.request(100);
      expect(got, <int>[100]);
      expect(m.dispatchedCount, 1);
      expect(m.isBusy, isFalse);
    });

    test('在途期间新目标只记最新，完成后再补发最新（latest-wins）', () async {
      final List<int> got = <int>[];
      final Completer<void> gate = Completer<void>();
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
          if (got.length == 1) await gate.future; // 首次挂起，模拟慢 seek
        },
      );
      final Future<void> first = m.request(100);
      expect(got, <int>[100]);
      expect(m.isBusy, isTrue);
      // 在途期间连发多个新目标：只记录最新
      unawaited(m.request(200));
      unawaited(m.request(300));
      unawaited(m.request(400));
      expect(m.pendingTarget, 400);
      expect(got, <int>[100], reason: '在途期间不再下发');
      gate.complete();
      await first;
      expect(got, <int>[100, 400], reason: '只补发最新目标');
      expect(m.dispatchedCount, 2);
      expect(m.pendingTarget, isNull);
    });

    test('同值重复提交合并为一次补发', () async {
      final List<int> got = <int>[];
      final Completer<void> gate = Completer<void>();
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
          if (got.length == 1) await gate.future;
        },
      );
      final Future<void> first = m.request(500);
      unawaited(m.request(500));
      unawaited(m.request(500));
      gate.complete();
      await first;
      expect(got, <int>[500, 500], reason: '首次 + 补发最新（同值）各一次');
    });

    test('单次失败不中断合并队列', () async {
      final List<int> got = <int>[];
      final Completer<void> gate = Completer<void>();
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
          if (t == 100) {
            await gate.future;
            throw StateError('seek failed');
          }
        },
      );
      final Future<void> first = m.request(100);
      unawaited(m.request(200));
      gate.complete();
      await first;
      expect(got, <int>[100, 200], reason: '失败后仍补发最新目标');
      expect(m.isBusy, isFalse);
    });

    test('reset 丢弃未下发目标（切集后不向新控制器补发旧目标）', () async {
      final List<int> got = <int>[];
      final Completer<void> gate = Completer<void>();
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
          if (got.length == 1) await gate.future;
        },
      );
      final Future<void> first = m.request(100);
      unawaited(m.request(200));
      m.reset();
      expect(m.pendingTarget, isNull);
      gate.complete();
      await first;
      expect(got, <int>[100], reason: 'reset 后不补发');
    });

    test('request 返回 Future 在队列清空后完成', () async {
      final List<int> got = <int>[];
      final SeekMerger m = SeekMerger(
        execute: (int t) async {
          got.add(t);
        },
      );
      unawaited(m.request(1));
      await m.request(2);
      expect(got, <int>[1, 2]);
    });
  });

  group('组合：拖动 0 次 seekTo、松手恰 1 次（ScrubSession + SeekMerger）', () {
    test('播放中完整拖动：拖动 0 次 seek、松手 1 次、恢复播放', () async {
      final List<int> seeks = <int>[];
      final SeekMerger merger = SeekMerger(
        execute: (int t) async {
          seeks.add(t);
        },
      );
      final ScrubSession session = ScrubSession();
      // 播放中开始拖动 → 暂停
      expect(session.begin(isPlaying: true), isTrue);
      // 20 步拖动：只走 update（页面拖动回调路径），绝不发 seek
      for (int i = 1; i <= 20; i++) {
        session.update(i * 1000);
      }
      expect(seeks, isEmpty, reason: '拖动期间 0 次 seekTo');
      // 松手：只提交一次
      final int? target = session.commit();
      expect(target, 20_000);
      await merger.request(target!);
      // 重复松手/拖动结束事件不再提交
      expect(session.commit(), isNull);
      expect(session.commit(999), isNull);
      expect(seeks, <int>[20_000], reason: '松手恰 1 次 seekTo');
      expect(session.resumeAfterSeek(), isTrue, reason: '定位后按原状态恢复播放');
    });

    test('暂停中完整拖动：松手 1 次 seek、仍暂停', () async {
      final List<int> seeks = <int>[];
      final SeekMerger merger = SeekMerger(
        execute: (int t) async {
          seeks.add(t);
        },
      );
      final ScrubSession session = ScrubSession();
      expect(session.begin(isPlaying: false), isFalse);
      session.update(8_000);
      final int? target = session.commit();
      await merger.request(target!);
      expect(seeks, <int>[8_000]);
      expect(session.resumeAfterSeek(), isFalse, reason: '原本暂停保持暂停');
    });

    test('在途 seek 期间又松手：latest-wins 只补发最新', () async {
      final List<int> seeks = <int>[];
      final Completer<void> gate = Completer<void>();
      final SeekMerger merger = SeekMerger(
        execute: (int t) async {
          seeks.add(t);
          if (seeks.length == 1) await gate.future;
        },
      );
      // 第一次松手提交（在途）
      unawaited(merger.request(1_000));
      // 快速第二次拖动+松手
      final ScrubSession session = ScrubSession();
      session.begin(isPlaying: true);
      session.update(90_000);
      final int? target = session.commit();
      final Future<void> pending = merger.request(target!);
      gate.complete();
      await pending;
      expect(seeks, <int>[1_000, 90_000], reason: '新目标作为最新被补发');
    });
  });

  group('shouldSeekToStart（打开/切集减少不必要 seek）', () {
    test('目标为 0（从头）不 seek', () {
      expect(shouldSeekToStart(0, 0), isFalse);
      expect(shouldSeekToStart(5_000, 0), isFalse);
    });

    test('已处于合法起始位置（±300ms）不 seek', () {
      expect(shouldSeekToStart(30_000, 30_000), isFalse);
      expect(shouldSeekToStart(30_250, 30_000), isFalse);
      expect(shouldSeekToStart(29_750, 30_000), isFalse);
    });

    test('差距超过容差才 seek', () {
      expect(shouldSeekToStart(29_000, 30_000), isTrue);
      expect(shouldSeekToStart(0, 30_000), isTrue);
      expect(shouldSeekToStart(30_000, 30_000, toleranceMs: 0), isFalse);
      expect(shouldSeekToStart(29_999, 30_000, toleranceMs: 0), isTrue);
    });
  });
}
