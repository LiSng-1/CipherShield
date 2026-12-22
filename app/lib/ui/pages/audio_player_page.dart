// M4 音频播放页：mp3 / flac / wav / m4a / ogg / aac 播放（docs/21 §0 M4）。
//
// 明文不落盘（docs/21 §1 红线 1）：构造传入的明文字节经**内存 loopback**
// （127.0.0.1 随机端口的 Dart HttpServer，只服务内存字节，支持 Range）喂给
// video_player（ExoPlayer）——全程不写临时文件。音频没有视频轨，ExoPlayer
// 初始化时上报 size 0×0，本页因此不渲染 VideoPlayer 画面（也从不读取
// aspectRatio，规避 0/0 的 NaN），封面缺失时用 fileTypeVisual 图标占位，
// 整页黑底布局沿用视频页的 DsSpace / 颜色 token。
//
// 拖动进度复用视频页 V1a「松手才跳 + 拖动时暂停」（ScrubSession +
// PrecisionScrubBar）：拖动只更新时间/进度预览、不发 seekTo，松手一次性
// seek，定位完成后按拖动前状态恢复播放。
//
// 上一曲/下一曲：构造可选传入同目录音频条目（[AudioPlayerPage.siblings]，
// 按播放顺序、含当前曲）与按条目读字节的回调（[AudioPlayerPage.onLoadBytes]，
// 分发方接 library readObject）；未传则为单曲模式，上一曲/下一曲按钮禁用
// （返回列表由顶部返回按钮完成）。
//
// i18n：中文文案按 §7 先硬编码，后续由 lead 统一提取接线（勿改 l10n）。
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../../data/models.dart';
import '../../data/video_playback_options.dart';
import '../../l10n/l10n.dart';
import '../../security/privacy_signal.dart';
import '../file_type_icons.dart';
import '../scrub_session.dart';
import '../theme/ds_tokens.dart';
import '../widgets/precision_scrub_bar.dart';
import 'video_player_page.dart' show fmtVideoMs;

/// 按扩展名推断音频 Content-Type（ExoPlayer 本身会按流嗅探，这里给出正确
/// 响应头更稳妥；未知扩展回退 octet-stream，仍可被嗅探识别）。
String audioMimeFor(String fileName) {
  final String name = fileName.trim().toLowerCase();
  final int slash = name.lastIndexOf('/');
  final int dot = name.lastIndexOf('.');
  final String ext = dot > slash + 1 && dot >= 0 ? name.substring(dot + 1) : '';
  switch (ext) {
    case 'mp3':
      return 'audio/mpeg';
    case 'wav':
      return 'audio/wav';
    case 'flac':
      return 'audio/flac';
    case 'm4a':
    case 'mp4a':
      return 'audio/mp4';
    case 'aac':
      return 'audio/aac';
    case 'ogg':
    case 'oga':
    case 'opus':
      return 'audio/ogg';
    default:
      return 'application/octet-stream';
  }
}

/// 音频播放器页：`bytes` 明文字节 + `sourceName` 文件名直喂播放器。
///
/// 分发接入（由 lead 统一改 file_viewer_page）：
/// ```dart
/// AudioPlayerPage(
///   bytes: bytes,
///   sourceName: current.fileName,
///   siblings: sameDirAudioEntries,      // 可选：同目录音频（含当前曲）
///   onLoadBytes: (e) => lib.readObject(e), // 可选：按条目解密读字节
/// )
/// ```
class AudioPlayerPage extends StatefulWidget {
  const AudioPlayerPage({
    super.key,
    required this.bytes,
    required this.sourceName,
    this.siblings,
    this.initialIndex = 0,
    this.onLoadBytes,
    this.controllerFactory,
  });

  /// 当前曲的明文字节（内存，不落盘）。
  final Uint8List bytes;

  /// 当前曲文件名（展示 + 封面图标推断 + loopback mime 推断）。
  final String sourceName;

  /// 同目录音频条目（按播放顺序、含当前曲）；null/空 = 单曲模式
  /// （上一曲/下一曲禁用）。切换曲目经 [onLoadBytes] 读字节。
  final List<Entry>? siblings;

  /// [siblings] 中当前曲下标（越界时钳制到 0；初值字节即 [bytes]）。
  final int initialIndex;

  /// 切换曲目时按条目读取明文字节的回调（分发方接 library readObject，
  /// 返回 null 表示解密失败 → 错误态）。
  final Uint8List? Function(Entry entry)? onLoadBytes;

  /// Widget 测试注入：替换真实平台播放器（生产不传，走 ExoPlayer + 内存
  /// loopback）；fake 覆写 initialize/seekTo/play/pause 并保持 playerId
  /// 未初始化即可，url 仍为真实 loopback 地址（可回读字节验证不落盘链路）。
  @visibleForTesting
  final VideoPlayerController Function(Uri url)? controllerFactory;

  @override
  State<AudioPlayerPage> createState() => _AudioPlayerPageState();
}

class _AudioPlayerPageState extends State<AudioPlayerPage> {
  // 内存 loopback：整个页面生命周期一个服务端，_serving/_servingMime 随
  // 当前曲切换；controllerFactory/真实播放器都只拿到 127.0.0.1 地址。
  HttpServer? _server;
  Uint8List? _serving;
  String _servingMime = 'application/octet-stream';

  int _openToken = 0;
  VideoPlayerController? _c;
  int _index = 0;
  String _name = '';
  bool _error = false;
  bool _endHandled = false;
  String _tickSig = '';

  // V1a「松手才跳 + 拖动时暂停」：状态机 + seek 串行合并（纯逻辑见 scrub_session）。
  final ScrubSession _scrub = ScrubSession();
  late final SeekMerger _seekMerger = SeekMerger(execute: _executeSeek);
  int _dragMs = 0;
  bool _seeking = false;

  // 防窥遮罩触发的暂停标记（恢复后续播）。
  bool _privacyPaused = false;

  bool get _playlistMode =>
      widget.siblings != null &&
      widget.siblings!.isNotEmpty &&
      widget.onLoadBytes != null;

  List<Entry> get _tracks => widget.siblings ?? const <Entry>[];

  int _clampIndex(int i) {
    if (!_playlistMode || _tracks.length == 1) return 0;
    if (i < 0) return 0;
    return i >= _tracks.length ? _tracks.length - 1 : i;
  }

  late final int _initialIndex = _clampIndex(widget.initialIndex);

  bool get _hasPrev => _playlistMode && _index > 0;
  bool get _hasNext => _playlistMode && _index < _tracks.length - 1;

  @override
  void initState() {
    super.initState();
    _index = _initialIndex;
    _name = widget.sourceName;
    privacySignal.addListener(_onPrivacySignal);
    unawaited(_initLoopbackThenOpen());
  }

  @override
  void dispose() {
    privacySignal.removeListener(_onPrivacySignal);
    _openToken++;
    _releaseController();
    final HttpServer? server = _server;
    _server = null;
    if (server != null) {
      unawaited(() async {
        try {
          await server.close(force: true);
        } catch (_) {
          // 页面销毁时关闭失败不影响退出。
        }
      }());
    }
    super.dispose();
  }

  /// 防窥/接近感应：遮罩出现即暂停、消失后（若因此暂停过）续播。
  void _onPrivacySignal() {
    if (privacySignal.value) {
      if (_c?.value.isPlaying ?? false) {
        _privacyPaused = true;
        _c?.pause();
      }
    } else if (_privacyPaused) {
      _privacyPaused = false;
      _c?.play();
    }
  }

  // ------------------------- 内存 loopback -------------------------

  Future<void> _initLoopbackThenOpen() async {
    try {
      final HttpServer server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      if (!mounted) {
        try {
          await server.close(force: true);
        } catch (_) {}
        return;
      }
      _server = server;
      // 在 root zone 监听：响应处理走真实事件循环、不依赖调用方 zone 的
      // 微任务泵（widget 测试的 FakeAsync 下真实回读不会因此死锁；生产环境
      // 本就是 root zone，行为不变）。
      Zone.root.run(() {
        server.listen(
          _serveBytes,
          onError: (Object _) {},
          cancelOnError: false,
        );
      });
    } catch (err) {
      if (mounted) setState(() => _error = true);
      return;
    }
    if (mounted) await _open(_initialIndex);
  }

  /// 只服务内存字节：支持单区间 Range（ExoPlayer seek 会带 Range 头），
  /// 响应 no-store，明文永不写盘。
  Future<void> _serveBytes(HttpRequest req) async {
    try {
      final Uint8List? bytes = _serving;
      if (bytes == null) {
        req.response.statusCode = HttpStatus.notFound;
      } else {
        final int len = bytes.length;
        final String? range = req.headers.value(HttpHeaders.rangeHeader);
        int start = 0;
        int end = len - 1;
        bool partial = false;
        final Match? m = range == null
            ? null
            : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range);
        if (m != null) {
          final String s = m.group(1)!;
          final String e = m.group(2)!;
          if (s.isEmpty && e.isEmpty) {
            req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes */$len',
            );
            return;
          } else if (s.isEmpty) {
            // 后缀范围：最后 N 字节。
            final int n = int.tryParse(e) ?? 0;
            start = len - n;
            if (start < 0) start = 0;
            end = len - 1;
          } else {
            start = int.tryParse(s) ?? 0;
            end = e.isEmpty ? len - 1 : int.tryParse(e) ?? len - 1;
            if (end > len - 1) end = len - 1;
          }
          if (start > end || start >= len || start < 0) {
            req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes */$len',
            );
            return;
          }
          partial = true;
        }
        req.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        req.response.headers.contentType = ContentType.parse(_servingMime);
        if (partial) {
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/$len',
          );
          req.response.contentLength = end - start + 1;
          req.response.add(bytes.sublist(start, end + 1));
        } else {
          req.response.contentLength = len;
          req.response.add(bytes);
        }
      }
    } catch (_) {
      // 客户端中途断开等：忽略。
    } finally {
      try {
        await req.response.close();
      } catch (_) {}
    }
  }

  // ------------------------- 打开 / 切换曲目 -------------------------

  Future<void> _open(int i) async {
    final int token = ++_openToken;
    _releaseController();
    final int idx = _clampIndex(i);
    if (!mounted || token != _openToken) return;
    setState(() {
      _index = idx;
      _error = false;
      _endHandled = false;
      _seeking = false;
      _dragMs = 0;
    });
    _scrub.reset();

    // 取当前曲明文字节：初值曲直接用构造传入的 bytes（不重复解密），
    // 其余经 onLoadBytes 回调读取；全部在内存，不落盘。
    final Uint8List? bytes;
    final String name;
    try {
      if (!_playlistMode || idx == _initialIndex) {
        bytes = widget.bytes;
        name = widget.sourceName;
      } else {
        final Uint8List? b = widget.onLoadBytes!(_tracks[idx]);
        if (b == null) throw StateError('decrypt failed');
        bytes = b;
        name = _tracks[idx].fileName;
      }
    } catch (err) {
      if (mounted && token == _openToken) {
        setState(() => _error = true);
      }
      return;
    }
    if (!mounted || token != _openToken) return;
    setState(() {
      _name = name;
      _serving = bytes;
      _servingMime = audioMimeFor(name);
    });

    final HttpServer? server = _server;
    if (server == null) {
      if (mounted && token == _openToken) {
        setState(() => _error = true);
      }
      return;
    }

    VideoPlayerController? pending;
    try {
      final Uri url = Uri.parse(
        'http://127.0.0.1:${server.port}/${token}_$idx',
      );
      final VideoPlayerController c =
          widget.controllerFactory?.call(url) ??
          VideoPlayerController.networkUrl(
            url,
            // 与视频页同一策略：不申请音频焦点（mixWithOthers）+ 关闭
            // video_player 自带生命周期暂停（本页无后台暂停策略，
            // 音频切后台继续出声，符合音频播放器预期）。
            videoPlayerOptions: buildVideoPlayerOptions(),
          );
      pending = c;
      _c = c;
      await c.initialize();
      if (!_isOpenCurrent(token, c)) return;
      try {
        // 循环/音量并行设置（单项失败静默，不阻塞 play 关键路径）。
        await Future.wait<void>(<Future<void>>[
          c.setLooping(false),
          c.setVolume(1),
        ]);
      } catch (_) {
        // 初始化设置失败静默。
      }
      if (!_isOpenCurrent(token, c)) return;
      c.addListener(_onTick);
      await c.play();
      if (!_isOpenCurrent(token, c)) return;
      if (mounted) setState(() {});
    } catch (err) {
      // 只有仍属于当前页面且未被下一次 _open 取代时才报告错误；
      // 已被取代/页面销毁时静默退出，不让挂起操作碰已销毁状态。
      final bool current =
          mounted &&
          token == _openToken &&
          (pending == null || identical(_c, pending));
      if (current) {
        _releaseController();
        if (mounted) setState(() => _error = true);
      }
    }
  }

  bool _isOpenCurrent(int token, VideoPlayerController c) =>
      mounted && token == _openToken && identical(_c, c);

  void _releaseController() {
    final VideoPlayerController? old = _c;
    _c = null;
    old?.removeListener(_onTick);
    if (old != null) {
      // dispose 返回的 Future 可能因插件通道已释放而报错；吞掉避免
      // 未处理异常导致进程异常（与视频页同款处理）。
      unawaited(old.dispose().catchError((Object _) {}));
    }
    _scrub.reset();
    _seeking = false;
  }

  // ------------------------- 播放控制 -------------------------

  void _onTick() {
    if (!mounted || _c == null) return;
    final VideoPlayerValue? v = _c?.value;
    if (v == null || !v.isInitialized) return;
    // 播完自动下一曲（单曲/最后一首停在结尾）。
    if (v.isCompleted && !_endHandled && _hasNext) {
      _endHandled = true;
      unawaited(_open(_index + 1));
      return;
    }
    final String sig =
        '${v.isPlaying}|${v.isCompleted}|${v.hasError}|${v.duration}|${v.position}';
    if (sig != _tickSig) {
      _tickSig = sig;
      if (mounted) setState(() {});
    }
  }

  void _togglePlayPause() {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      c.play();
    }
    if (mounted) setState(() {});
  }

  /// 快退/快进 [direction] × 10 秒（固定步长，音频页不接设置项）。
  Future<void> _skip(int direction) async {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final int dur = c.value.duration.inMilliseconds;
    final int target = (c.value.position.inMilliseconds + direction * 10_000)
        .clamp(0, dur);
    await _seekMs(target);
  }

  void _nextOrPrev(int delta) {
    if (!_playlistMode) return;
    final int n = _index + delta;
    if (n < 0 || n >= _tracks.length) return;
    unawaited(_open(n));
  }

  // ------------------------- 进度条（V1a） -------------------------

  /// 所有 seek 经 [SeekMerger] 串行下发：同一时刻只有一个在途，在途期间
  /// 只记最新目标、完成后再补发最新（与视频页同款防重/合并）。
  Future<void> _seekMs(int ms) => _seekMerger.request(ms);

  Future<void> _executeSeek(int ms) async {
    final VideoPlayerController? c = _c;
    if (c == null || !c.value.isInitialized) return;
    final int target = ms.clamp(0, c.value.duration.inMilliseconds);
    try {
      await c.seekTo(Duration(milliseconds: target));
    } catch (_) {
      // 失败回退真实位置：下一次 tick 会按 value.position 刷新显示。
      if (mounted) setState(() {});
    }
  }

  /// 拖动开始：若正在播放则记住「原来在播」并立即暂停；拖动期间只更新
  /// 预览，绝不发 seekTo。
  void _onScrubStart() {
    final VideoPlayerController? c = _c;
    if (_scrub.begin(isPlaying: c?.value.isPlaying ?? false)) {
      unawaited(c?.pause());
    }
    _seeking = true;
    if (mounted) setState(() {});
  }

  /// 拖动中：只更新预览位置/进度条（不发 seekTo）。
  void _onScrubUpdate(int ms, bool fine) {
    _seeking = true;
    _dragMs = ms;
    _scrub.update(ms);
    if (mounted) setState(() {});
  }

  /// 拖动结束：唯一一次 seek 提交 → 定位完成 → 按拖动前状态恢复播放。
  void _onScrubEnd(int ms) {
    final int? target = _scrub.commit(ms);
    _seeking = false;
    if (mounted) setState(() {});
    if (target == null) return; // 重复结束/松手事件：只提交一次
    unawaited(() async {
      await _seekMs(target);
      final VideoPlayerController? c = _c;
      if (c == null || !c.value.isInitialized) return;
      if (_scrub.resumeAfterSeek()) await c.play();
      if (mounted) setState(() {});
    }());
  }

  // ------------------------- UI -------------------------

  @override
  Widget build(BuildContext context) {
    final VideoPlayerController? c = _c;
    final VideoPlayerValue? v = c?.value;
    final bool inited = v?.isInitialized ?? false;
    final bool playerBroken = inited && (v?.hasError ?? false);
    final bool hasError = _error || playerBroken;
    final FileTypeVisual visual = fileTypeVisualFor(_name);
    final int posMs = v?.position.inMilliseconds ?? 0;
    final int durMs = inited ? v!.duration.inMilliseconds : 0;
    // 拖动中显示预览位置，否则显示真实播放位置。
    final int shownMs = _seeking ? _dragMs : posMs;
    final bool playing = inited && !playerBroken && (v?.isPlaying ?? false);
    final bool controlsEnabled = inited && !playerBroken;

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            // 顶部：返回 + 文件名（+ 曲目序号）。
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpace.sm,
                vertical: DsSpace.xs,
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    key: const ValueKey('audio.back'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(
                      Icons.arrow_back_rounded,
                      color: Colors.white,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _name,
                          key: const ValueKey('audio.fileName'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_playlistMode)
                          Text(
                            l10n(context).audio_track_index(
                              _index + 1,
                              _tracks.length,
                            ),
                            key: const ValueKey('audio.trackIndex'),
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // 中央：错误态 / 加载中 / 封面占位（fileTypeVisual 图标）。
            Expanded(
              child: Center(
                child: hasError
                    ? _errorView()
                    : !inited
                    ? const CircularProgressIndicator(color: Colors.white70)
                    : _coverView(visual),
              ),
            ),
            // 底部控制区（进度 + 大控制按钮），常驻不自动隐藏。
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.md,
                DsSpace.lg,
                DsSpace.xl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        fmtVideoMs(shownMs),
                        key: const ValueKey('audio.position'),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      Expanded(
                        child: PrecisionScrubBar(
                          fraction: inited
                              ? scrubFraction(shownMs, durMs)
                              : 0.0,
                          bufferedFraction: 0.0,
                          durationMs: durMs,
                          basePositionMs: posMs,
                          enabled: inited,
                          onScrubStart: _onScrubStart,
                          onScrubUpdate: _onScrubUpdate,
                          onScrubEnd: _onScrubEnd,
                        ),
                      ),
                      Text(
                        fmtVideoMs(durMs),
                        key: const ValueKey('audio.duration'),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: DsSpace.xs),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                  IconButton(
                    key: const ValueKey('audio.prev'),
                        tooltip: l10n(context).audio_tooltip_prev,
                        onPressed: _hasPrev ? () => _nextOrPrev(-1) : null,
                        icon: Icon(
                          Icons.skip_previous_rounded,
                          color: _hasPrev ? Colors.white : Colors.white24,
                        ),
                      ),
                  IconButton(
                    key: const ValueKey('audio.rewind'),
                        tooltip: l10n(context).video_tooltip_rewind(10),
                        onPressed: controlsEnabled ? () => _skip(-1) : null,
                        icon: Icon(
                          Icons.replay_10_rounded,
                          color: controlsEnabled
                              ? Colors.white
                              : Colors.white24,
                        ),
                      ),
                  IconButton(
                    key: const ValueKey('audio.playPause'),
                        tooltip: playing
                            ? l10n(context).video_tooltip_pause
                            : l10n(context).video_tooltip_play,
                        iconSize: 56,
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(
                          minWidth: 68,
                          minHeight: 68,
                        ),
                        onPressed: controlsEnabled ? _togglePlayPause : null,
                        icon: Icon(
                          playing
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_fill_rounded,
                          color: controlsEnabled
                              ? Colors.white
                              : Colors.white24,
                        ),
                      ),
                  IconButton(
                    key: const ValueKey('audio.forward'),
                        tooltip: l10n(context).video_tooltip_forward(10),
                        onPressed: controlsEnabled ? () => _skip(1) : null,
                        icon: Icon(
                          Icons.forward_10_rounded,
                          color: controlsEnabled
                              ? Colors.white
                              : Colors.white24,
                        ),
                      ),
                  IconButton(
                    key: const ValueKey('audio.next'),
                        tooltip: l10n(context).audio_tooltip_next,
                        onPressed: _hasNext ? () => _nextOrPrev(1) : null,
                        icon: Icon(
                          Icons.skip_next_rounded,
                          color: _hasNext ? Colors.white : Colors.white24,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 封面缺失占位：音频无内嵌封面信息时用文件类型图标（fileTypeVisual）。
  Widget _coverView(FileTypeVisual visual) => Container(
    key: const ValueKey('audio.cover'),
    width: 176,
    height: 176,
    decoration: BoxDecoration(
      color: visual.color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(DsRadius.xl),
    ),
    child: Icon(visual.icon, size: 88, color: visual.color),
  );

  Widget _errorView() => Padding(
    padding: const EdgeInsets.all(DsSpace.xl),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Icon(
          Icons.error_outline_rounded,
          size: 56,
          color: Colors.white38,
        ),
        const SizedBox(height: DsSpace.md),
        Text(
          l10n(context).audio_error_title,
          key: const ValueKey('audio.error'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: DsSpace.xs),
        Text(
          l10n(context).audio_error_detail,
          style: const TextStyle(color: Colors.white38, fontSize: 12),
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );
}
