import 'package:cipher_shield/data/video_playback_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

void main() {
  test('视频播放策略：音频混播（不申请焦点）且由页面接管后台/PiP 生命周期', () {
    final VideoPlayerOptions o = buildVideoPlayerOptions();
    // mixWithOthers=true → ExoPlayer 以 handleAudioFocus=false 设置音频属性：
    // 不抢其他 App 焦点、不因其他 App 的焦点变化暂停；PiP/后台由页面决定。
    expect(o.mixWithOthers, isTrue);
    // 关闭 video_player 自带「paused 即 pause」观察器，避免 PiP 小窗被生命周期打断；
    // VideoPlayerPage.didChangeAppLifecycleState 会在非 PiP 且 backgroundPlay=false 时暂停。
    expect(o.allowBackgroundPlayback, isTrue);
    expect(o.preventsDisplaySleepDuringVideoPlayback, isTrue);
  });
}
