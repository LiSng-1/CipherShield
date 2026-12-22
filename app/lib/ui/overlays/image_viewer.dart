import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../data/special_image_decode.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_misc.dart';
import '../pages/image_editor_page.dart';
import '../haptics.dart';
import '../widgets/veiled_image.dart';
import '../widgets/async_thumb.dart';
import '../widgets/album_sheets.dart';
import '../widgets/export_sheet.dart';
import '../widgets/preview_veil.dart';
import '../widgets/rename_dialog.dart';
import '../theme/ds_tokens.dart';
import 'viewer_gesture_policy.dart';

/// 从混合条目列表中筛出 [kind] 类型的条目，并把 [initialIndex] 映射到筛选后的下标。
///
/// 相簿 / 智能相簿的条目列表可同时含图片、视频与文件；查看器只接受图片，
/// 视频播放器只接受视频。若 [initialIndex] 指向的不是 [kind] 类型（异常输入），
/// 落到它之前最近的一个同类型条目（没有则落到第一个）；筛选结果为空时返回 null。
({List<Entry> entries, int index})? selectViewerEntries(
  List<Entry> entries,
  int initialIndex,
  EntryKind kind,
) {
  final List<Entry> selected = <Entry>[];
  final int safeIndex = entries.isEmpty
      ? -1
      : initialIndex.clamp(0, entries.length - 1);
  int index = -1;
  for (int i = 0; i < entries.length; i++) {
    final Entry e = entries[i];
    if (e.kind != kind) continue;
    if (i == safeIndex) index = selected.length;
    selected.add(e);
  }
  if (selected.isEmpty) return null;
  if (index < 0) {
    int before = 0;
    for (int i = 0; i < safeIndex; i++) {
      if (entries[i].kind == kind) before++;
    }
    index = before > 0 ? before - 1 : 0;
  }
  return (entries: selected, index: index);
}

/// 查看器单张图片解码的像素预算（物理像素总数）。
///
/// 4MP × 4B(RGBA) ≈ 16 MB；超过屏幕 1000×2000 级别的需求，但能把
/// 1080×24000 长截图（约 100 MB）压到 2000 高以内，避免整幅超大图解码 OOM。
const int kViewerDecodeMaxPixels = 4000000;

/// 计算查看器传给解码器的目标尺寸请求（物理像素）。
///
/// 在原图尺寸 [sourceWidth]×[sourceHeight] 基础上，按 [maxWidth]/[maxHeight]
/// 显示框等比缩小，并保证 `width * height <= maxPixels`。
/// 返回值是“请求尺寸”：小图允许请求值大于原图（与旧实现固定请求屏宽×dpr×1.25
/// 一致），最终由 `ResizeImage`（`allowUpscaling: false`）钳制到原图尺寸，不会放大。
/// 原图尺寸未知（<= 0）时返回 null，调用方应退回按显示框 fit 的兜底解码。
({int width, int height})? viewerDecodeTargetSize({
  required int sourceWidth,
  required int sourceHeight,
  required int maxWidth,
  required int maxHeight,
  int maxPixels = kViewerDecodeMaxPixels,
}) {
  if (sourceWidth <= 0 || sourceHeight <= 0) return null;
  if (maxWidth <= 0 || maxHeight <= 0 || maxPixels <= 0) return null;
  // 先用整数比较选出显示框的触限边，避免 2000/24000 这类浮点误差把 90 算成 89。
  int width;
  int height;
  if (maxWidth * sourceHeight <= maxHeight * sourceWidth) {
    width = maxWidth;
    height = (sourceHeight * maxWidth) ~/ sourceWidth;
  } else {
    height = maxHeight;
    width = (sourceWidth * maxHeight) ~/ sourceHeight;
  }
  width = math.max(1, width);
  height = math.max(1, height);
  // 总像素预算可能比显示框更紧：按 sqrt(预算/原图像素) 等比缩小并向下取整。
  if (width * height > maxPixels) {
    final double scale = math.sqrt(maxPixels / (sourceWidth * sourceHeight));
    width = math.max(1, (sourceWidth * scale).floor());
    height = math.max(1, (sourceHeight * scale).floor());
    if (width * height > maxPixels) {
      height = math.max(1, maxPixels ~/ width);
    }
    // 极端细长图（单边取 1 后另一边仍超预算）再钳一次，保证预算不变量。
    if (width * height > maxPixels) {
      width = math.max(1, maxPixels ~/ height);
    }
  }
  return (width: width, height: height);
}

/// 查看器统一的解码约束：按 [width]×[height] 包围盒等比缩放（不拉伸、不放大）。
ImageProvider<Object> viewerDecodeProvider(
  Uint8List bytes,
  ({int width, int height})? target,
) {
  final MemoryImage memory = MemoryImage(bytes);
  if (target == null) return memory;
  return ResizeImage(
    memory,
    width: target.width,
    height: target.height,
    policy: ResizeImagePolicy.fit,
  );
}

/// 特殊格式（SVG / HEIC）预解码位图缓存。
///
/// 键 = 条目缓存键 + 目标包围盒尺寸：同一条目在不同显示尺寸（旋转/窗口变化）
/// 下各自缓存，避免尺寸不同的位图互相覆盖后反复重解码。
final Map<String, Future<SpecialImageBitmap?>> _specialDecodeCache =
    <String, Future<SpecialImageBitmap?>>{};

/// 清空特殊格式解码缓存（测试与锁定清理用）。
void clearSpecialImageDecodeCache() => _specialDecodeCache.clear();

/// 查看器统一的**特殊格式**解码入口：SVG → `flutter_svg` 预渲染位图，
/// HEIC/HEIF → 原生 `ImageThumbChannel.decodeFull`；其余格式返回 null，
/// 调用方继续走 [viewerDecodeProvider] 的既有路径（其余格式不动）。
///
/// [cacheKey] 用条目 id；为空时退化为字节身份，避免不同条目串缓存。
/// [target] 为目标包围盒：SVG 按它栅格化（矢量无损放大），
/// HEIC 按它等比缩放（不放大）。结果按「缓存键 + 尺寸」缓存。
Future<SpecialImageBitmap?> viewerSpecialDecode(
  Uint8List bytes, {
  String? cacheKey,
  ({int width, int height})? target,
}) async {
  if (sniffSpecialImageFormat(bytes) == null) return null;
  final String key =
      (cacheKey != null && cacheKey.isNotEmpty)
      ? cacheKey
      : 'img-${identityHashCode(bytes)}';
  final String sizedKey = '$key|${target?.width ?? 0}x${target?.height ?? 0}';
  return _specialDecodeCache.putIfAbsent(sizedKey, () {
    return decodeSpecialImage(
      bytes,
      maxWidth: target?.width,
      maxHeight: target?.height,
    );
  });
}

/// 打开图片查看器覆盖层（Navigator 路由，下层主壳保活）。
/// 已实现：E1 双击缩放、E2 捏合/平移、E5 下滑关闭、E6 上滑信息、E9 长按操作、
/// E10 胶片条 + chrome 8s 自动隐藏 + 顶部 n/总数·大小、E11 与网格顺序同源翻页。
/// 待完善：E3 旋转吸附、E4 捏合关闭、E7 边缘接力、E8 显式轴锁。
Future<void> openImageViewer(
  BuildContext context,
  List<Entry> entries,
  int initialIndex,
) {
  // 防御：调用方可能传入图片/视频/文件混合列表，这里只保留图片并重算初始下标。
  final ({List<Entry> entries, int index})? selection = selectViewerEntries(
    entries,
    initialIndex,
    EntryKind.image,
  );
  if (selection == null) return Future<void>.value();
  return Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      // 半透明背景由 viewerDimAlpha 控制；不透明路由会让该设置失去可见效果。
      opaque: false,
      transitionDuration: DsMotion.viewerIn,
      reverseTransitionDuration: DsMotion.viewerOut,
      pageBuilder: (_, _, _) => ImageViewerOverlay(
        entries: selection.entries,
        initialIndex: selection.index,
      ),
      transitionsBuilder:
          (
            BuildContext context,
            Animation<double> a,
            Animation<double> _,
            Widget child,
          ) {
            // 打开：240ms 淡入 + 0.985→1.0；关闭 220ms 反之（用 easeIn 让退出更干脆）。
            final CurvedAnimation curved = CurvedAnimation(
              parent: a,
              curve: DsEasing.emphasized,
              reverseCurve: Curves.easeInCubic,
            );
            if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
              return FadeTransition(opacity: curved, child: child);
            }
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
                child: child,
              ),
            );
          },
    ),
  );
}

class ImageViewerOverlay extends ConsumerStatefulWidget {
  const ImageViewerOverlay({
    super.key,
    required this.entries,
    required this.initialIndex,
  });
  final List<Entry> entries;
  final int initialIndex;

  @override
  ConsumerState<ImageViewerOverlay> createState() => _ImageViewerOverlayState();
}

class _ImageViewerOverlayState extends ConsumerState<ImageViewerOverlay> {
  late final PageController _pager;
  late int _index;
  bool _chrome = true;
  bool _zoomed = false;
  Timer? _hideTimer;
  Timer? _hintTimer;
  bool _showHints = true;
  final Map<String, Uint8List?> _bytes = <String, Uint8List?>{};
  final Set<String> _prefetching = <String>{};
  final List<Entry> _entries = <Entry>[];

  @override
  void initState() {
    super.initState();
    // 防御：即使直接构造 ImageViewerOverlay 时传入了混合列表，也只保留图片，
    // 预取/解密/解码永远不会碰到视频或文件条目；初始下标同步重映射。
    final ({List<Entry> entries, int index})? selection = selectViewerEntries(
      widget.entries,
      widget.initialIndex,
      EntryKind.image,
    );
    if (selection != null) {
      _entries.addAll(selection.entries);
      _index = selection.index;
    } else {
      _index = 0;
    }
    _pager = PageController(initialPage: _index);
    _resetHide();
    _hintTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _showHints = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prefetchAround(_index);
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hintTimer?.cancel();
    _pager.dispose();
    super.dispose();
  }

  void _resetHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && _chrome) setState(() => _chrome = false);
    });
  }

  void _toggleChrome() {
    setState(() => _chrome = !_chrome);
    if (_chrome) _resetHide();
  }

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

  Uint8List? _load(Entry e) {
    if (e.kind != EntryKind.image) return null;
    return _bytes.containsKey(e.id)
        ? _bytes[e.id]
        : (_bytes[e.id] = ref.read(libraryProvider.notifier).readObject(e));
  }

  /// 统一翻页入口（横滑/边缘接力/左右箭头/点按两侧/胶片条）。
  void _goToPage(int target) {
    if (target < 0 || target >= _entries.length || target == _index) {
      return;
    }
    // 预取通常已完成；首次立刻滑动时兜底先解出目标明文，避免动画中途卡顿。
    final Entry targetEntry = _entries[target];
    if (!_bytes.containsKey(targetEntry.id)) {
      try {
        _load(targetEntry);
      } catch (_) {}
    }
    _pager.animateToPage(
      target,
      duration: DsMotion.pageTurn,
      curve: DsEasing.emphasized,
    );
  }

  /// 当前屏幕对应的解码包围盒（物理像素）：宽高均为屏宽/屏高×dpr×1.25。
  ({int width, int height})? _viewerDecodeBox() {
    final MediaQueryData mq = MediaQuery.of(context);
    final double logicalW = mq.size.width;
    final double logicalH = mq.size.height;
    final double dpr = mq.devicePixelRatio;
    if (!logicalW.isFinite ||
        logicalW <= 0 ||
        !logicalH.isFinite ||
        logicalH <= 0 ||
        !dpr.isFinite ||
        dpr <= 0) {
      return null;
    }
    return (
      width: (logicalW * dpr * 1.25).round(),
      height: (logicalH * dpr * 1.25).round(),
    );
  }

  /// 某个条目的解码目标：按原图尺寸 + 显示框 + 像素预算等比计算；
  /// 条目缺少宽高信息时退回显示框兜底（仍同时限制宽高，只是不保证 ≤ 像素预算）。
  ({int width, int height})? _viewerDecodeTarget(Entry e) {
    final ({int width, int height})? box = _viewerDecodeBox();
    if (box == null) return null;
    final ({int width, int height})? target = viewerDecodeTargetSize(
      sourceWidth: e.width,
      sourceHeight: e.height,
      maxWidth: box.width,
      maxHeight: box.height,
    );
    if (target != null) return target;
    // 缺少尺寸信息兜底：仍用整屏包围盒 fit，并把包围盒总像素压到预算内。
    if (box.width * box.height <= kViewerDecodeMaxPixels) return box;
    return (
      width: box.width,
      height: math.max(1, kViewerDecodeMaxPixels ~/ box.width),
    );
  }

  /// 预取当前页相邻的上一张/下一张：提前解密并让引擎按显示尺寸解码，
  /// 这样左右滑动启动动画时不会在目标页 itemBuilder 里才同步解密/解码。
  Future<void> _prefetchAround(int center) async {
    for (final int i in <int>[center + 1, center - 1]) {
      if (!mounted) return;
      if (i < 0 || i >= _entries.length) continue;
      // 让出当前帧，避免预取本身阻塞正在进行的滑动/手势。
      await Future<void>.delayed(const Duration(milliseconds: 32));
      if (!mounted || center != _index) return;
      final Entry e = _entries[i];
      if (e.kind != EntryKind.image) continue;
      if (!_prefetching.add(e.id)) continue;
      try {
        Uint8List? bytes = _bytes[e.id];
        if (bytes == null && !_bytes.containsKey(e.id)) {
          try {
            bytes = _load(e);
          } catch (_) {
            bytes = null;
          }
        }
        if (bytes == null || !mounted) continue;
        final ({int width, int height})? target = _viewerDecodeTarget(e);
        if (sniffSpecialImageFormat(bytes) != null) {
          // SVG/HEIC：引擎 precache 解不了，改为预热特殊解码（预渲染/原生通道）。
          unawaited(
            viewerSpecialDecode(
              bytes,
              cacheKey: e.id,
              target: target,
            ).then((_) {}),
          );
          continue;
        }
        unawaited(
          precacheImage(
            viewerDecodeProvider(bytes, target),
            context,
          ).catchError((_) {}),
        );
      } finally {
        _prefetching.remove(e.id);
      }
    }
  }

  /// 仅保留当前页前后各一张的明文图片字节，防止浏览大量原图后内存持续上涨。
  void _trimPlainCache(int center) {
    final Set<String> keep = <String>{
      for (int k = center - 1; k <= center + 1; k++)
        if (k >= 0 && k < _entries.length) _entries[k].id,
    };
    _bytes.removeWhere((String id, _) => !keep.contains(id));
  }

  Future<void> _info(Entry e) async {
    final strings = l10n(context);
    final List<List<String>> rows = <List<String>>[
      <String>[strings.viewer_info_file_name, e.fileName],
      <String>[strings.viewer_info_size, _fmt(e.plainSize)],
      if (e.width > 0)
        <String>[strings.viewer_info_dimensions, '${e.width} × ${e.height}'],
      <String>[
        strings.viewer_info_import_time,
        DateTime.fromMillisecondsSinceEpoch(e.importedAt)
            .toString()
            .substring(0, 16),
      ],
      <String>[
        strings.viewer_info_album,
        e.albumIds.isEmpty
            ? strings.viewer_info_album_none
            : ref
                  .read(libraryProvider)
                  .albums
                  .where((a) => e.albumIds.contains(a.id))
                  .map((a) => a.name)
                  .join(strings.viewer_info_album_separator),
      ],
      <String>[
        strings.viewer_info_note,
        e.note.isEmpty ? strings.viewer_info_note_none : e.note,
      ],
      <String>['SHA-256', '${e.plainSha256.padRight(17).substring(0, 16)}…'],
    ];
    // 信息面板使用自绘底部弹层：缓动滑入/滑回 + 顶部小圆角 + 把手留白，
    // 避免原玻璃弹层的进出场显生硬；关闭/下滑回退走标准相反曲线。
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.30),
      sheetAnimationStyle: const AnimationStyle(
        duration: Duration(milliseconds: 300),
        reverseDuration: Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      ),
      builder: (BuildContext ctx) => Material(
        color: DsColors.surface,
        clipBehavior: Clip.antiAlias,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpace.xl,
              10,
              DsSpace.xl,
              DsSpace.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: DsColors.textTertiary.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: DsSpace.lg),
                Text(
                  l10n(context).viewer_info_title,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: DsSpace.sm),
                for (final List<String> r in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 76,
                          child: Text(
                            r[0],
                            style: TextStyle(
                              fontSize: 13,
                              color: DsColors.textSecondary,
                            ),
                          ),
                        ),
                        Expanded(
                          child: SelectableText(
                            r[1],
                            style: const TextStyle(fontSize: 13.5),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _actions(Entry e) async {
    await showDsSheet<void>(
      context: context,
      // 小屏/横屏/大字体下操作项可滚动，新增「编辑图片」后不再挤压底部。
      builder: (ctx) => SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.md,
            DsSpace.lg,
            DsSpace.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(
                  e.favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: DsColors.primary,
                ),
                title: Text(
                  e.favorite
                      ? l10n(context).viewer_favorite_remove
                      : l10n(context).viewer_favorite_add,
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  ref.read(libraryProvider.notifier).toggleFavorite(e.id);
                  setState(() {});
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.photo_album_outlined,
                  color: DsColors.primary,
                ),
                title: Text(l10n(context).viewer_add_to_album),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showMoveToAlbumSheet(context, ref, <Entry>[e]);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.edit_outlined,
                  color: DsColors.primary,
                ),
                title: Text(l10n(context).viewer_rename),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showRenameDialog(context, ref, e).then((_) {
                    if (mounted) setState(() {});
                  });
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.info_outline_rounded,
                  color: DsColors.primary,
                ),
                title: Text(l10n(context).viewer_view_info),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _info(e);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.tune_rounded,
                  color: DsColors.primary,
                ),
                title: Text(l10n(context).viewer_edit_image),
                subtitle: Text(l10n(context).viewer_edit_image_description),
                onTap: () {
                  Navigator.of(ctx).pop();
                  unawaited(_editEntry(e));
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.file_download_outlined,
                  color: DsColors.primary,
                ),
                title: Text(l10n(context).viewer_export_file),
                subtitle: Text(l10n(context).viewer_export_description),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await exportEntryWithUi(context, ref, e);
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: DsColors.danger,
                ),
                title: Text(
                  l10n(context).viewer_move_to_trash,
                  style: TextStyle(color: DsColors.danger),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  ref.read(libraryProvider.notifier).moveToRecycle(<String>[
                    e.id,
                  ]);
                  Navigator.of(context).maybePop();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 打开内置编辑器；保存副本成功后把它加入当前查看序列并直接翻到新副本。
  Future<void> _editEntry(Entry e) async {
    Uint8List? bytes;
    try {
      bytes = _load(e);
    } catch (_) {
      bytes = null;
    }
    if (!mounted) return;
    if (bytes == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(l10n(context).viewer_edit_source_unreadable),
            persist: false,
            showCloseIcon: true,
          ),
        );
      return;
    }
    final Entry? edited = await openImageEditor(
      context,
      entry: e,
      bytes: bytes,
    );
    if (!mounted || edited == null) return;
    int? newIndex;
    setState(() {
      final int existing = _entries.indexWhere(
        (Entry item) => item.id == edited.id,
      );
      if (existing >= 0) {
        newIndex = existing;
      } else {
        _entries.add(edited);
        newIndex = _entries.length - 1;
      }
      _bytes[edited.id] = _load(edited);
      _index = newIndex!;
      _zoomed = false;
      _chrome = true;
      _showHints = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pager.hasClients || newIndex == null) return;
      _pager.jumpToPage(newIndex!);
      _trimPlainCache(newIndex!);
      _resetHide();
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool filmStrip = ref.watch(
      settingsProvider.select((s) => s.filmStripEnabled),
    );
    // 防预览遮挡只作用于列表页缩略图；点开的内容（本查看器）保持清晰可辨，
    // 不做马赛克/模糊——长按显形随之取消，长按恢复为操作面板。
    const PreviewVeilMode veil = PreviewVeilMode.off;
    final double zoom = ref.watch(
      settingsProvider.select((s) => s.doubleTapZoom),
    );
    final double dimAlpha = ref
        .watch(settingsProvider.select((s) => s.viewerDimAlpha))
        .clamp(0.0, 1.0)
        .toDouble();
    final bool gestureHints = ref.watch(
      settingsProvider.select((s) => s.showGestureHints),
    );
    final bool reduceMotion = ref.watch(
      settingsProvider.select((s) => s.reduceMotion),
    );
    if (_entries.isEmpty) {
      // 没有可查看的图片（异常输入/空列表）：不崩溃，给出可读提示。
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Text(
            l10n(context).viewer_empty,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
      );
    }
    final Entry cur = _entries[_index];
    return Scaffold(
      backgroundColor: Colors.black.withValues(alpha: dimAlpha),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 翻页淡入淡出：PageView 负责横向跟手/位移，本层按 pager.page 叠加相邻页
          // 的透明度与轻微缩放；当前页始终 1.0。减少动效时退化为纯翻页。
          PageView.builder(
            controller: _pager,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _entries.length,
            onPageChanged: (i) {
              setState(() {
                _index = i;
                _zoomed = false;
                _chrome = true;
              });
              _trimPlainCache(i);
              _resetHide();
              unawaited(_prefetchAround(i));
            },
            itemBuilder: (_, i) {
              final Entry item = _entries[i];
              final ({int width, int height})? target = _viewerDecodeTarget(
                item,
              );
              return AnimatedBuilder(
                animation: _pager,
                child: _ZoomableImage(
                  key: ValueKey(item.id),
                  bytes: _load(item),
                  aspect: item.width > 0 && item.height > 0
                      ? item.width / item.height
                      : 1,
                  doubleTapZoom: zoom,
                  veil: veil,
                  cacheWidth: target?.width,
                  cacheHeight: target?.height,
                  cacheKey: item.id,
                  onZoomChanged: (z) {
                    if (_zoomed != z) setState(() => _zoomed = z);
                  },
                  onRevealChanged: (bool revealing) {
                    // 按住显形触发一次轻触觉（松开复原不再震）。
                    if (revealing) unawaited(appHaptic(ref));
                  },
                  chromeVisible: _chrome,
                  onTap: _toggleChrome,
                  onSwipeDown: () => Navigator.of(context).maybePop(),
                  onSwipeUp: () => _info(item),
                  onLongPress: () => _actions(item),
                  onEdgePage: (dir) => _goToPage(_index + dir),
                ),
                builder: (BuildContext context, Widget? page) {
                  if (reduceMotion) return page ?? const SizedBox.shrink();
                  final double current = _pager.hasClients
                      ? (_pager.page ?? _index.toDouble())
                      : _index.toDouble();
                  final double dist = (i - current).abs().clamp(0.0, 1.0);
                  final double pageOpacity = (1 - 0.55 * dist).clamp(0.45, 1.0);
                  final double pageScale = 1 - 0.03 * dist;
                  return Transform.scale(
                    scale: pageScale,
                    child: Opacity(
                      opacity: pageOpacity,
                      alwaysIncludeSemantics: false,
                      child: page,
                    ),
                  );
                },
              );
            },
          ),
          // 顶部 chrome 必须放在 Positioned(top/left/right) 里，只覆盖顶部工具条。
          // 之前它是 Stack 的非定位子项，被 StackFit.expand 拉成全屏渐变层：
          // 既把整张图片压灰（0x99→透明的黑罩），又吞掉所有点击/缩放手势。
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chrome,
              child: AnimatedOpacity(
                opacity: _chrome ? 1 : 0,
                duration: DsMotion.fast,
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x99000000), Color(0x00000000)],
                    ),
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: DsSpace.sm,
                        vertical: DsSpace.xs,
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.of(context).maybePop(),
                            icon: const Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                            ),
                          ),
                          Expanded(
                            child: Column(
                              children: [
                                AnimatedSwitcher(
                                  duration: DsMotion.fast,
                                  switchInCurve: Curves.easeOut,
                                  switchOutCurve: Curves.easeIn,
                                  child: Text(
                                    key: ValueKey<String>('count-$_index'),
                                    // gen-l10n 对简单插值按占位符字母序生成参数
                                    // （current, size, total），与文本顺序不同。
                                    l10n(context).viewer_top_counter(
                                      _index + 1,
                                      _fmt(cur.plainSize),
                                      _entries.length,
                                    ),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                AnimatedSwitcher(
                                  duration: DsMotion.fast,
                                  switchInCurve: Curves.easeOut,
                                  switchOutCurve: Curves.easeIn,
                                  child: Text(
                                    key: ValueKey<String>('name-$_index'),
                                    cur.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            key: const ValueKey<String>('viewer.edit'),
                            tooltip: l10n(context).viewer_edit_image,
                            onPressed: () => unawaited(_editEntry(cur)),
                            icon: const Icon(
                              Icons.tune_rounded,
                              color: Colors.white,
                            ),
                          ),
                          IconButton(
                            onPressed: () => _actions(cur),
                            icon: const Icon(
                              Icons.more_horiz_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (filmStrip && _chrome)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xCC000000), Color(0x00000000)],
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: SizedBox(
                    height: 74,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: DsSpace.md,
                        vertical: DsSpace.sm,
                      ),
                      itemCount: _entries.length,
                      itemBuilder: (_, i) {
                        final bool sel = i == _index;
                        return GestureDetector(
                          onTap: () => _pager.animateToPage(
                            i,
                            duration: DsMotion.pageTurn,
                            curve: DsEasing.emphasized,
                          ),
                          child: Container(
                            width: 50,
                            margin: const EdgeInsets.only(right: DsSpace.sm),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: sel ? Colors.white : Colors.transparent,
                                width: 2,
                              ),
                              color: const Color(0x33FFFFFF),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: CbxThumb(
                              entry: _entries[i],
                              fit: BoxFit.cover,
                              placeholder: const Icon(
                                Icons.image_outlined,
                                color: Colors.white54,
                                size: 20,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          // 明确的左右翻页按钮：作为边缘手势冲突时的可靠替代（chrome 显示时可用）。
          if (_chrome && _entries.length > 1) ...[
            Positioned(
              left: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: _ViewerPageArrow(
                  key: const ValueKey<String>('viewer.prev'),
                  icon: Icons.chevron_left_rounded,
                  tooltip: l10n(context).viewer_previous_image,
                  enabled: _index > 0,
                  onTap: () => _goToPage(_index - 1),
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: _ViewerPageArrow(
                  key: const ValueKey<String>('viewer.next'),
                  icon: Icons.chevron_right_rounded,
                  tooltip: l10n(context).viewer_next_image,
                  enabled: _index + 1 < _entries.length,
                  onTap: () => _goToPage(_index + 1),
                ),
              ),
            ),
          ],
          if (gestureHints && _showHints)
            Positioned(
              top: 96,
              left: 16,
              right: 16,
              child: IgnorePointer(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x99000000),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      l10n(context).viewer_gesture_hint,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ViewerPageArrow extends StatelessWidget {
  const _ViewerPageArrow({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x66000000),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        onPressed: enabled ? onTap : null,
        icon: Icon(
          icon,
          color: enabled ? Colors.white : Colors.white24,
          size: 30,
        ),
      ),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  const _ZoomableImage({
    super.key,
    required this.bytes,
    required this.aspect,
    required this.doubleTapZoom,
    required this.veil,
    required this.chromeVisible,
    this.cacheWidth,
    this.cacheHeight,
    this.cacheKey,
    required this.onZoomChanged,
    this.onRevealChanged,
    required this.onTap,
    required this.onSwipeDown,
    required this.onSwipeUp,
    required this.onLongPress,
    required this.onEdgePage,
  });

  final Uint8List? bytes;

  /// 图片宽高比（width / height），用于 E3 奇数倍 90° 旋转时适配缩放。
  final double aspect;
  final double doubleTapZoom;

  /// 预览遮挡档位（C11），语义见 [PreviewVeilMode]：零成本档走降采样、
  /// 涂抹/油画/半色调走一次性后处理、blur=σ18 小纹理化、off=现状。
  final PreviewVeilMode veil;
  final bool chromeVisible;

  /// 解码包围盒（物理像素）：宽高同时传递并按等比 fit 解码，避免长截图只限宽。
  final int? cacheWidth;
  final int? cacheHeight;

  /// 后处理结果缓存键（entry id），与网格缩略图共享 [VeilCache]。
  final String? cacheKey;
  final ValueChanged<bool> onZoomChanged;

  /// 按住显形状态变化（true=显形中）：父级用于触发轻触觉。
  final ValueChanged<bool>? onRevealChanged;
  final VoidCallback onTap;
  final VoidCallback onSwipeDown;
  final VoidCallback onSwipeUp;
  final VoidCallback onLongPress;

  /// E7 边缘接力翻页：direction = -1 上一张，+1 下一张。
  final void Function(int direction) onEdgePage;

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

/// 特殊格式（SVG/HEIC）在查看器内的解码阶段：
/// none = 普通格式（走既有 `viewerDecodeProvider`）；loading = 解码中；
/// done = 已得到位图；failed = 解码失败（显示错误态）。
enum _SpecialState { none, loading, done, failed }

class _ZoomableImageState extends State<_ZoomableImage>
    with TickerProviderStateMixin {
  /// 特殊格式解码结果与阶段；请求序号用于丢弃翻页后过期的回调。
  _SpecialState _specialState = _SpecialState.none;
  SpecialImageBitmap? _special;
  int _specialRequest = 0;

  @override
  void initState() {
    super.initState();
    _startSpecialDecode();
  }

  @override
  void didUpdateWidget(covariant _ZoomableImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.bytes, widget.bytes) ||
        oldWidget.cacheKey != widget.cacheKey ||
        oldWidget.cacheWidth != widget.cacheWidth ||
        oldWidget.cacheHeight != widget.cacheHeight) {
      _startSpecialDecode();
    }
  }

  /// SVG/HEIC 分支：异步预渲染或走原生通道解码；普通格式直接置 none。
  void _startSpecialDecode() {
    final Uint8List? bytes = widget.bytes;
    if (bytes == null || sniffSpecialImageFormat(bytes) == null) {
      _specialRequest++;
      _special = null;
      _specialState = _SpecialState.none;
      return;
    }
    final int request = ++_specialRequest;
    _special = null;
    _specialState = _SpecialState.loading;
    viewerSpecialDecode(
      bytes,
      cacheKey: widget.cacheKey,
      target: (widget.cacheWidth != null && widget.cacheHeight != null)
          ? (width: widget.cacheWidth!, height: widget.cacheHeight!)
          : null,
    ).then((SpecialImageBitmap? bmp) {
      // 翻页/dispose 后的过期结果一律丢弃。
      if (!mounted || request != _specialRequest) return;
      setState(() {
        if (bmp == null) {
          _specialState = _SpecialState.failed;
        } else {
          _special = bmp;
          _specialState = _SpecialState.done;
        }
      });
    });
  }

  /// 展示用宽高比：优先用特殊位图解码出的原始内容尺寸（SVG viewBox /
  /// HEIC 原图），否则用条目元数据宽高。
  double get _aspect {
    final SpecialImageBitmap? bmp = _special;
    if (bmp != null && bmp.contentWidth > 0 && bmp.contentHeight > 0) {
      return bmp.contentWidth / bmp.contentHeight;
    }
    return widget.aspect;
  }


  late final AnimationController _anim =
      AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )
        ..addListener(_onAnimTick)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) {
            widget.onZoomChanged(_isZoomed);
          }
        });

  // 手势松手后的位移缓动：替代直接 setState 归零的硬切，避免上滑/下滑回弹生硬。
  late final AnimationController _dragAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..addListener(_onDragAnimTick);
  double _fromDragDx = 0;
  double _fromDragDy = 0;

  // 当前变换（绕视图中心）：先平移到 center + offset，旋转，缩放，再回到中心。
  double _scale = 1;
  double _rotation = 0;
  Offset _offset = Offset.zero;

  // 手势起始快照
  double _s0 = 1;
  double _r0 = 0;
  Offset _o0 = Offset.zero;
  Offset _f0 = Offset.zero;

  // 动画中间量
  double _fromS = 1, _toS = 1, _fromR = 0, _toR = 0;
  Offset _fromO = Offset.zero, _toO = Offset.zero;

  // E8 轴锁定（单指）
  String? _lockAxis;

  /// 按住显形（veil != off）：长按临时显示清晰原图，松开恢复遮挡。
  bool _revealed = false;

  // 单指 1x 拖动视觉量
  double _dragDx = 0;
  double _dragDy = 0;
  bool _twoFinger = false;
  bool _closing = false;
  double _fade = 1;

  Size _viewSize = Size.zero;

  bool get _isZoomed => _scale > 1.01 || _rotation.abs() > 0.01;

  @override
  void dispose() {
    _anim.dispose();
    _dragAnim.dispose();
    super.dispose();
  }

  void _onDragAnimTick() {
    final double t = Curves.easeOutCubic.transform(_dragAnim.value);
    setState(() {
      _dragDx = _fromDragDx * (1 - t);
      _dragDy = _fromDragDy * (1 - t);
    });
  }

  /// 松手后把页面位移平滑收回到 0（不改变已经提交的翻页/信息动作）。
  void _settleDrag() {
    if (_dragDx.abs() < 0.1 && _dragDy.abs() < 0.1) {
      if (_dragDx != 0 || _dragDy != 0) setState(() => _dragDx = _dragDy = 0);
      return;
    }
    _fromDragDx = _dragDx;
    _fromDragDy = _dragDy;
    _dragAnim.forward(from: 0);
  }

  void _onAnimTick() {
    final double t = Curves.easeOutCubic.transform(_anim.value);
    setState(() {
      _scale = _lerp(_fromS, _toS, t);
      _rotation = _lerp(_fromR, _toR, t);
      _offset = Offset.lerp(_fromO, _toO, t)!;
    });
  }

  double _lerp(double a, double b, double t) => a + (b - a) * t;

  void _animateTo({
    required double scale,
    required double rotation,
    required Offset offset,
  }) {
    _fromS = _scale;
    _fromR = _rotation;
    _fromO = _offset;
    _toS = scale;
    _toR = rotation;
    _toO = offset;
    _anim.forward(from: 0);
  }

  Offset _rotateVec(Offset v, double a) {
    final double c = math.cos(a), s = math.sin(a);
    return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c);
  }

  Offset _maxOffset(double scale) {
    final Size v = _viewSize;
    final double mx = math.max(0, (v.width * scale - v.width) / 2);
    final double my = math.max(0, (v.height * scale - v.height) / 2);
    return Offset(mx, my);
  }

  Offset _clampOffset(Offset o, double scale, {double slack = 0}) {
    final Offset m = _maxOffset(scale);
    return Offset(
      o.dx.clamp(-m.dx - slack, m.dx + slack),
      o.dy.clamp(-m.dy - slack, m.dy + slack),
    );
  }

  /// E3：旋转到最近的 90° 倍数时，若为奇数倍 90° 计算适配缩放（保证不超出屏幕）。
  double _fitScaleForRotation(double rotation, double scale) {
    final double k = (rotation / (math.pi / 2)).roundToDouble();
    final bool odd = k.abs() % 2 == 1;
    if (!odd) return scale;
    final Size v = _viewSize;
    if (v.width <= 0 || v.height <= 0) return scale;
    final double screenAspect = v.width / v.height;
    final double a = _aspect > 0 ? _aspect : 1;
    final double fitFactor = a >= screenAspect
        ? math.min(1.0, a)
        : screenAspect;
    return math.max(1.0, math.min(scale, scale * fitFactor));
  }

  void _handleScaleStart(ScaleStartDetails d) {
    _anim.stop();
    _dragAnim.stop();
    _s0 = _scale;
    _r0 = _rotation;
    _o0 = _offset;
    _f0 = d.localFocalPoint;
    _lockAxis = null;
    _dragDx = 0;
    _dragDy = 0;
    _closing = false;
    _twoFinger = d.pointerCount >= 2;
  }

  void _handleScaleUpdate(ScaleUpdateDetails d) {
    final bool two = d.pointerCount >= 2;
    if (two) _twoFinger = true;
    final Size v = _viewSize;
    final Offset center = Offset(v.width / 2, v.height / 2);

    if (_twoFinger) {
      // E2 捏合 + E3 双指旋转
      double ns = _s0 * d.scale;
      final double nr = _r0 + d.rotation;
      // E4：缩放 < 0.8x → 渐隐关闭
      if (ns < 0.8) {
        _closing = true;
        _fade = (ns / 0.8).clamp(0.0, 1.0);
      } else {
        _fade = 1;
      }
      ns = ns.clamp(0.2, 5.0);
      // 围绕起始焦点锚定缩放/旋转
      final Offset p = _rotateVec(_f0 - center - _o0, -_r0) / _s0;
      final Offset no = d.localFocalPoint - center - _rotateVec(p * ns, nr);
      setState(() {
        _scale = ns;
        _rotation = nr;
        _offset = _closing ? no : _clampOffset(no, ns, slack: 40);
      });
      return;
    }

    // 单指
    final Offset delta = d.localFocalPoint - _f0;
    if (_isZoomed) {
      // E2 放大态平移；E7 边缘接力
      final Offset raw = _o0 + delta;
      setState(() {
        _offset = _clampOffset(raw, _scale, slack: 60);
      });
      return;
    }

    // 1x：E8 轴锁定一次判定
    if (_lockAxis == null && delta.distance > 6) {
      final bool horizontal = delta.dx.abs() >= delta.dy.abs();
      if (horizontal &&
          !viewerAllowsHorizontalStart(x: _f0.dx, width: v.width)) {
        // 系统返回手势热区起手：不抢横滑，交给系统（查看器返回网格）。
        _lockAxis = 'edge';
      } else {
        _lockAxis = horizontal ? 'h' : 'v';
      }
    }
    if (_lockAxis == 'h') {
      setState(() => _dragDx = delta.dx);
    } else if (_lockAxis == 'v') {
      setState(() => _dragDy = delta.dy);
    }
  }

  void _handleScaleEnd(ScaleEndDetails d) {
    final double velocityX = d.velocity.pixelsPerSecond.dx;

    if (_closing) {
      // E4 捏合关闭
      widget.onSwipeDown();
      return;
    }

    if (_twoFinger) {
      // E3 松手 90° 吸附（弹簧动画）
      final double snapped =
          (math.pi / 2) * (_rotation / (math.pi / 2)).round();
      double ns = _scale.clamp(1.0, 5.0);
      if ((snapped / (math.pi / 2)).round() % 2 != 0) {
        final double fit = _fitScaleForRotation(snapped, ns);
        if (fit != ns) {
          ns = fit;
          // 旋转吸附时以视图中心为基准，尺寸变化后钳制偏移
        }
      }
      final Offset no = _clampOffset(_offset, ns);
      _fade = 1;
      _twoFinger = false;
      setState(() => _dragDx = 0);
      _animateTo(scale: ns, rotation: snapped, offset: no);
      return;
    }

    if (_isZoomed) {
      // E7：放大态拖到左右边缘继续拖 → 无缝翻页
      final Offset m = _maxOffset(_scale);
      if (_offset.dx > m.dx + 45) {
        _animateTo(scale: 1, rotation: 0, offset: Offset.zero);
        widget.onEdgePage(-1);
        return;
      }
      if (_offset.dx < -m.dx - 45) {
        _animateTo(scale: 1, rotation: 0, offset: Offset.zero);
        widget.onEdgePage(1);
        return;
      }
      _animateTo(
        scale: _scale,
        rotation: _rotation,
        offset: _clampOffset(_offset, _scale),
      );
      return;
    }

    // 1x 单指手势判定
    final double dx = _dragDx;
    final double dy = _dragDy;
    final String? axis = _lockAxis;
    _lockAxis = null;

    if (axis == 'edge') {
      // 起手在屏幕边缘 guard 内：远离系统返回热区，本页不翻页也不误触。
      _settleDrag();
      return;
    }

    if (axis == 'v' || (axis == null && dy.abs() > 30)) {
      _settleDrag();
      if (dy > 90) {
        widget.onSwipeDown(); // E5 下滑关闭
      } else if (dy < -70) {
        widget.onSwipeUp(); // E6 上滑信息
      }
      return;
    }

    // 横向：翻页（E8 保证不与下滑/上滑抖动）
    final bool fastFling = velocityX.abs() > 450;
    final bool enoughDrag = dx.abs() > 70;
    _settleDrag();
    if (enoughDrag || fastFling) {
      final double dirDx = enoughDrag ? dx : velocityX;
      widget.onEdgePage(dirDx < 0 ? 1 : -1);
    }
  }

  void _handleDoubleTapDown(TapDownDetails d) {
    _anim.stop();
    final Size v = _viewSize;
    if (v.isEmpty) return;
    final Offset center = Offset(v.width / 2, v.height / 2);

    if (_isZoomed) {
      // E1：再次双击复位（同时复位旋转）
      _animateTo(scale: 1, rotation: 0, offset: Offset.zero);
      return;
    }
    final double z = widget.doubleTapZoom.clamp(1.0, 5.0);
    final Offset p = d.localPosition - center;
    // 以触点为锚点：使 p 缩放后仍在原处
    final Offset no = _clampOffset(p - p * z, z);
    _animateTo(scale: z, rotation: 0, offset: no);
  }

  /// 长按开始（仅 veil != off）：切到清晰原图 + 一次轻触觉。
  void _handleRevealStart(LongPressStartDetails _) {
    if (widget.veil == PreviewVeilMode.off || _revealed) return;
    setState(() => _revealed = true);
    widget.onRevealChanged?.call(true);
  }

  /// 长按结束/取消：恢复遮挡（幂等，onLongPressEnd/Up 均可进入）。
  void _handleRevealEnd([LongPressEndDetails? _]) {
    if (!_revealed) return;
    setState(() => _revealed = false);
    widget.onRevealChanged?.call(false);
  }

  /// 单击：chrome 显示时任意点按收起；chrome 隐藏时点按左右 28% 翻页，中间唤出 chrome。
  /// 双击/放大态仍走原逻辑（不触发翻页）。
  void _handleTapUp(TapUpDetails d) {
    if (!_isZoomed && !widget.chromeVisible) {
      final int dir = viewerSideTapDirection(
        x: d.localPosition.dx,
        width: _viewSize.width,
      );
      if (dir != 0) {
        widget.onEdgePage(dir);
        return;
      }
    }
    widget.onTap();
  }

  /// 清晰态内容：普通格式保持既有 [viewerDecodeProvider] 路径（其余格式不动）；
  /// SVG → 预渲染位图、HEIC → 原生通道位图，解码中显示加载指示、失败给错误态。
  Widget _buildClearContent(({int width, int height})? target) {
    switch (_specialState) {
      case _SpecialState.none:
        return Image(
          image: viewerDecodeProvider(widget.bytes!, target),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        );
      case _SpecialState.loading:
        return const Center(
          child: SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: Colors.white54,
            ),
          ),
        );
      case _SpecialState.failed:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.broken_image_outlined,
                color: Colors.white54,
                size: 44,
              ),
              const SizedBox(height: 12),
              Text(
                l10n(context).archive_image_decode_error,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ],
          ),
        );
      case _SpecialState.done:
        return Image(
          image: MemoryImage(_special!.bytes),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
        );
    }
  }

  Widget _buildContent() {
    if (widget.bytes == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 44,
            ),
            const SizedBox(height: 12),
            Text(
              l10n(context).viewer_item_undecryptable,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
      );
    }
    final Size v = _viewSize;
    final Offset center = Offset(v.width / 2, v.height / 2);
    final Matrix4 m = Matrix4.identity()
      ..translateByDouble(center.dx + _offset.dx, center.dy + _offset.dy, 0, 1)
      ..rotateZ(_rotation)
      ..scaleByDouble(_scale, _scale, 1, 1)
      ..translateByDouble(-center.dx, -center.dy, 0, 1);

    // 按住显形时展示清晰原图（正常解码宽度、无遮挡）。
    final PreviewVeilMode effective = _revealed
        ? PreviewVeilMode.off
        : widget.veil;
    final Widget content;
    if (effective == PreviewVeilMode.off) {
      // 显形或本就无遮挡：清晰原图，按屏幕框 + 像素预算等比解码（不拉伸）。
      final ({int width, int height})? target =
          (widget.cacheWidth != null && widget.cacheHeight != null)
          ? (width: widget.cacheWidth!, height: widget.cacheHeight!)
          : null;
      content = _buildClearContent(target);
    } else {
      // 遮挡态：零成本档降采样、涂抹等一次性后处理、blur 小纹理模糊。
      content = PreviewVeiledImage(
        bytes: widget.bytes!,
        veil: effective,
        viewer: true,
        cacheWidth: widget.cacheWidth,
        // 遮挡档解码出的是低分辨率纹理（24/16/64/256px 宽）。必须显式给出
        // 视口尺寸，否则 Image 会按解码后纹理的固有尺寸布局，在整屏查看器里
        // 缩成一张缩略图大小的图；由 fit=contain 放大铺满视口才是遮挡态。
        width: v.width,
        height: v.height,
        fit: BoxFit.contain,
        blurSigma: 18,
        cacheKey: widget.cacheKey,
      );
    }

    return Transform(
      transform: m,
      alignment: Alignment.topLeft,
      child: Center(child: content),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewSize = Size(constraints.maxWidth, constraints.maxHeight);
        final bool atBase = !_isZoomed;
        // 1x 态：下滑跟手位移 + 渐隐；横滑给轻微位移反馈
        final double dyShift = atBase && _dragDy > 0
            ? _dragDy * 0.6
            : (atBase && _dragDy < 0 ? _dragDy * 0.25 : 0);
        final double dxShift = atBase ? _dragDx * 0.25 : 0;
        final double dyFade = atBase && _dragDy > 0
            ? (1 - _dragDy / 400).clamp(0.35, 1.0)
            : 1.0;

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _handleTapUp,
          onDoubleTapDown: _handleDoubleTapDown,
          onDoubleTap: () {},
          // veil==off：长按=操作面板（现状不变）；veil!=off：长按=按住显形、
          // 松开复原（操作面板仍可从右上角菜单按钮进入，双击/点按/横滑不变）。
          onLongPress: widget.veil == PreviewVeilMode.off
              ? widget.onLongPress
              : null,
          onLongPressStart: widget.veil != PreviewVeilMode.off
              ? _handleRevealStart
              : null,
          onLongPressEnd: widget.veil != PreviewVeilMode.off
              ? _handleRevealEnd
              : null,
          onLongPressUp: widget.veil != PreviewVeilMode.off
              ? _handleRevealEnd
              : null,
          onScaleStart: _handleScaleStart,
          onScaleUpdate: _handleScaleUpdate,
          onScaleEnd: _handleScaleEnd,
          child: Transform.translate(
            offset: Offset(dxShift, dyShift),
            child: Opacity(
              opacity: (_fade * dyFade).clamp(0.0, 1.0),
              child: _buildContent(),
            ),
          ),
        );
      },
    );
  }
}
