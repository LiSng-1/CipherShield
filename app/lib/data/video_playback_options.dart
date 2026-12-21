import 'package:video_player/video_player.dart';

/// 密盾视频播放器的音频/生命周期策略（真机验收后的明确约束）。
///
/// - `mixWithOthers: true`：ExoPlayer 调用 `setAudioAttributes(attrs, handleAudioFocus=false)`，
///   **不申请音频焦点**。因此本 App 起播不会让其他 App 的视频/音乐暂停或 duck；
///   其他 App 请求/抢占音频焦点时 ExoPlayer 也不会收到焦点丢失、不会自动暂停。
///   多路媒体由系统按媒体音量混音（系统级通话/收音策略仍由 Android 音频路由决定）。
/// - `allowBackgroundPlayback: true`：关闭 video_player 自带的“一 paused 就 pause”的
///   生命周期观察器，改由本 App `VideoPlayerPage.didChangeAppLifecycleState` 统一处理：
///   画中画（PiP）或 `backgroundPlay` 开启时继续出画面/出声；普通全屏切后台且
///   `backgroundPlay=false` 时才暂停。否则原生插件会在 PiP/后台时抢先 pause，
///   导致小窗被其他 App 或生命周期事件打断。
VideoPlayerOptions buildVideoPlayerOptions() =>
    VideoPlayerOptions(mixWithOthers: true, allowBackgroundPlayback: true);
