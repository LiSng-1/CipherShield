import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../bridge/cbx_core.dart';
import '../../bridge/saf_bridge.dart';
import '../../data/app_settings.dart';
import '../../data/capsules.dart';
import '../../data/import_service.dart';
import '../../data/import_progress.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/vault_controller.dart';
import '../overlays/image_viewer.dart';
import '../widgets/album_sheets.dart';
import '../widgets/async_thumb.dart';
import '../widgets/backdrop.dart';
import '../widgets/capsule_editor_sheet.dart';
import '../widgets/ds_snack_bar.dart';
import '../widgets/folder_sheets.dart';
import '../widgets/import_progress_overlay.dart';
import '../widgets/memory_card.dart';
import '../widgets/security_score_card.dart';
import '../widgets/pinch_column_detector.dart';
import '../widgets/preview_veil.dart';
import '../widgets/sel_batch_bar.dart';
import '../widgets/partial_export_sheet.dart';
import '../widgets/sel_selection.dart';
import '../widgets/sort_sheet.dart';
import '../widgets/timeline_grouping.dart';
import 'album_overview_page.dart';
import 'file_viewer_page.dart';
import 'import_flow.dart';
import 'permission_center_page.dart';
import 'settings_pages.dart';
import 'video_player_page.dart';
import '../../security/app_lock.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';

import '../ds/ds_bottom_bar.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../haptics.dart';
import '../file_type_icons.dart';
import '../theme/app_transition.dart';
import '../theme/ds_tokens.dart';
import '../theme/prism.dart';

/// 主壳：底部四 Tab（图片/视频/文件/设置），IndexedStack 保活。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell>
    with SingleTickerProviderStateMixin {
  int _index = 0;

  /// 切换开始时正在显示的 Tab。前 32% 仍显示它，随后切换到目标 Tab（此时遮罩为
  /// 纯背景色，新页的首次栅格化被遮住），后 68% 让新页从背景中淡入。
  int _fromIndex = 0;
  static const double _swapAt = 0.32;

  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    // 真机 A/B：260ms 背景淡化（前 83ms 淡出 → 换页 → 后 177ms 淡入）。
    // 减少动效时在 _selectTab 内缩短为 100ms，仍保留淡入淡出的可感知性。
    duration: DsMotion.tab,
    value: 1,
  )..addStatusListener(_onTabAnimStatus);

  // Tab 子树默认只构造一次：外层 setState/切换动画期间复用同一批 Widget，Flutter
  // 不会触发非活动 Tab 的 element 更新/重建。但各 Tab 在 build 里静态读取 DsColors，
  // 色板切换（含深色时间表到点自动切换）不会让 const/identical 子树自动刷新；
  // 因此记录构造时的色板 revision，revision 变化时重新构造同一批 Tab（同 runtimeType、
  // 无 key，Element/State 原地复用，搜索文本/滚动位置等状态保留）。
  List<Widget>? _tabs;
  int _tabsRevision = -1;

  /// 当前可见 Tab 下标（文件 Tab = 2）。Tab 子树只构造一次、切换时不重建，
  /// 因此用可通知值让常驻的文件 Tab 感知自己是否可见（仅可见时接管返回键）。
  final ValueNotifier<int> _tabActive = ValueNotifier<int>(0);

  List<Widget> _currentTabs() {
    final int revision = DsColors.revision.value;
    if (_tabs == null || revision != _tabsRevision) {
      _tabsRevision = revision;
      _tabs = <Widget>[
        _MediaTab(kind: _MediaKind.image),
        _MediaTab(kind: _MediaKind.video),
        _FilesTab(shellTab: _tabActive),
        _SettingsTab(),
      ];
    }
    return _tabs!;
  }

  void _onTabAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        _fromIndex != _index) {
      setState(() => _fromIndex = _index);
    }
  }

  @override
  void dispose() {
    _tabAnim.dispose();
    _tabActive.dispose();
    super.dispose();
  }

  void _selectTab(int next) {
    if (next == _index) return;
    final AppSettings s = ref.read(settingsProvider);
    final bool reduced = s.reduceMotion;
    unawaited(appHaptic(ref));
    // 快速连点时从当前真正可见的页面出发，避免闪回旧页。
    final int currentlyShown =
        (_fromIndex != _index && _tabAnim.value < _swapAt)
        ? _fromIndex
        : _index;
    _tabAnim.stop();
    _tabAnim.duration = reduced ? DsMotion.reduced : DsMotion.tab;
    setState(() {
      _fromIndex = currentlyShown;
      _index = next;
    });
    _tabActive.value = next;
    _tabAnim.forward(from: 0);
  }

  /// 只保留当前可见 Tab（其余 Offstage，保持状态但不绘制/不命中），
  /// 加 TickerMode 停掉不可见页动画；每页 RepaintBoundary 缓存内容。
  ///
  /// 切换动效（[mode]）：旧页与新页叠加过渡（淡入淡出/滑动/缩放淡入），
  /// 去掉旧版「纯背景遮罩」中间态，消除整屏颜色跳变带来的闪烁。
  Widget _buildTabLayer(int i, Widget child, AppTransitionMode mode) {
    return AnimatedBuilder(
      key: ValueKey<String>('tab.layer.$i'),
      animation: _tabAnim,
      child: child,
      builder: (BuildContext context, Widget? tab) {
        final bool animating = _fromIndex != _index;
        final bool active = i == _index;
        // 可见性：切换中旧页与新页同在（叠加过渡），其余 Offstage；否则仅 active。
        final bool visible = animating ? (i == _fromIndex || active) : active;
        // 交互：仅非切换的 active 页接受输入；切换中两页均不接受。
        final bool interactive = !animating && active;
        final double e = animating
            ? DsEasing.emphasized.transform(_tabAnim.value.clamp(0.0, 1.0))
            : 1.0;
        // 淡化：切换中旧页淡出、新页淡入；否则 active 全显、其余全隐。
        final double opacity = animating
            ? (i == _fromIndex ? 1 - e : e).clamp(0.0, 1.0)
            : (active ? 1.0 : 0.0);
        // 变换（按 mode）：切换中旧/新页施加位移或缩放，否则恒等。
        // 结构恒定（同一层变换始终存在），避免切换时子树重建丢失 tab 状态。
        final Widget base = tab!;
        Widget content = base;
        switch (mode) {
          case AppTransitionMode.fade:
            break;
          case AppTransitionMode.slide:
            final double width = MediaQuery.of(context).size.width;
            final double dx = animating
                ? (i == _fromIndex
                      ? -width * 0.28 * e
                      : width * 0.28 * (1 - e))
                : 0.0;
            content = Transform.translate(offset: Offset(dx, 0), child: base);
            break;
          case AppTransitionMode.zoom:
            final double scale = animating
                ? (i == _fromIndex ? 1 + 0.05 * e : 0.95 + 0.05 * e)
                : 1.0;
            content = Transform.scale(scale: scale, child: base);
            break;
        }
        // 结构恒定：Offstage → TickerMode → IgnorePointer → RepaintBoundary →
        // Opacity → [mode 变换] → 内容。仅参数随动画变化，element/State 复用，
        // 切换中 tab 内部状态（搜索框文本等）不被卸载重建。
        return Offstage(
          offstage: !visible,
          child: TickerMode(
            enabled: interactive,
            child: IgnorePointer(
              ignoring: !interactive,
              // 每个 Tab 单独成层：滚动/图片解码只影响本页，切页无需重绘内容。
              child: RepaintBoundary(
                child: Opacity(opacity: opacity, child: content),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 底部 Dock 四项；label 为本地化文案，build 时按当前 locale 取。
  List<DsBarItem> _items(BuildContext context) => <DsBarItem>[
    DsBarItem(glyph: CbxGlyphs.photo, label: l10n(context).home_tab_image),
    DsBarItem(glyph: CbxGlyphs.video, label: l10n(context).home_tab_video),
    DsBarItem(glyph: CbxGlyphs.folder, label: l10n(context).home_tab_file),
    DsBarItem(glyph: CbxGlyphs.gear, label: l10n(context).home_tab_settings),
  ];

  @override
  Widget build(BuildContext context) {
    final AppSettings st = ref.watch(settingsProvider);
    final AppTransitionMode mode = appTransitionModeFrom(st.appTransition);
    final ImportProgress? progress = ref.watch(importProgressProvider);
    final List<Widget> tabs = _currentTabs();
    return PopScope(
      // 导入写入索引期间禁止返回退出；模态进度层同时拦住底部 Tab 与重复导入。
      canPop: progress == null,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Scaffold(
            // 背景由 body 最底层的 AppBackdrop 绘制；Scaffold 透明，底部 dock 的玻璃
            // 才会透出应用背景。extendBody 保持不变，列表仍可滚到 dock 下方。
            backgroundColor: Colors.transparent,
            extendBody: true,
            body: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                const AppBackdrop(),
                SafeArea(
                  bottom: false,
                  child: ClipRect(
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        for (int i = 0; i < tabs.length; i++)
                          _buildTabLayer(i, tabs[i], mode),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            bottomNavigationBar: DsBottomBar(
              items: _items(context),
              index: _index,
              onChanged: _selectTab,
              fullGlass: st.glassStyle == 'full',
            ),
          ),
          if (progress != null)
            Positioned.fill(child: ImportProgressOverlay(progress: progress)),
        ],
      ),
    );
  }
}

enum _MediaKind { image, video }

/// Tab 顶部命令条的统一点按胶囊：图标+短标签、固定 34dp 触控高度、12dp 圆角。
/// 普通态用主色柔和底，激活态（如多选中“完成”）用主色实底白字；禁用态降低对比度。
class _HeaderActionButton extends StatelessWidget {
  const _HeaderActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;
    final Color fg = highlighted
        ? Colors.white
        : enabled
        ? DsColors.primary
        : DsColors.textTertiary;
    final Color bg = highlighted
        ? DsColors.primary
        : enabled
        ? DsColors.primarySoft.withValues(alpha: DsColors.isDark ? 0.72 : 0.88)
        : DsColors.outline.withValues(alpha: 0.34);
    return Tooltip(
      message: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            height: 34,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 16, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

void _showSoon(BuildContext context, String what) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(l10n(context).home_snack_soon(what))),
    );
}

class _MediaTab extends ConsumerStatefulWidget {
  const _MediaTab({required this.kind});
  final _MediaKind kind;

  @override
  ConsumerState<_MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends ConsumerState<_MediaTab> {
  /// 当前选中分类胶囊的 **id**（非下标：胶囊可被隐藏/删除/重排，下标会错位）。
  /// 失效时（当前列表里没有）由 build 回退到第一个胶囊，不写状态。
  String _chipId = 'all';
  final TextEditingController _search = TextEditingController();
  bool _importing = false;

  // C7 多选批量 / C6 捏合调列数 / 边缘自动滚动的本地状态（设置仍以 settingsProvider 为准）。
  final ScrollController _scroll = ScrollController();
  final GlobalKey _viewportKey = GlobalKey(debugLabel: 'media-viewport');
  final Map<String, GlobalKey> _tileKeys = <String, GlobalKey>{};
  final Set<String> _visibleIds = <String>{};

  /// 当前列表 id → Entry：长按松手时凭锚点 id 找回条目（打开操作面板）。
  final Map<String, Entry> _visibleEntriesById = <String, Entry>{};
  final Set<String> _selected = <String>{};
  bool _selecting = false;
  bool _batchBusy = false;
  int _gridPointerCount = 0;
  bool _suppressMultiTouchTap = false;
  bool _brushing = false;
  bool _brushValue = true;
  Offset? _brushStart;
  Offset? _brushLast;

  // M1：长按后先只记锚点（待定态）；移动超过 [_brushDragSlop] 才进入刷选，
  // 未移动松手则打开既有操作面板（保留旧入口）。
  Offset? _pressAnchor;
  String? _pressAnchorId;

  // 刷选跨行触觉的节流状态（行桶 = (指针 Y + 滚动量) / 行高，一行最多一次）。
  double _brushRowHeight = 0;
  int _brushRowBucket = 0;
  Timer? _autoScrollTimer;

  // 滚动驱动顶部标题/搜索/分类的「段落式」收起：0 全显 → 1 隐藏搜索 → 2 再隐藏分类 → 3 全部隐藏。
  int _headerLevel = 0;
  double _lastScrollPx = 0;
  double _scrollAccum = 0;
  int _scrollDir = 0;

  static const Duration _autoScrollInterval = Duration(milliseconds: 16);

  /// 长按后进入刷选的移动阈值：≈ 系统 kTouchSlop（18 逻辑像素），
  /// 区分「手抖/未移动」与「真正拖动」。
  static const double _brushDragSlop = 18;

  /// 边缘自动滚动最大速度（px/帧）：方案允许 12→18–24，防长列表滚动太慢。
  static const double _autoScrollMaxStep = 22;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScrollForHeader);
  }

  @override
  void dispose() {
    _autoScrollTimer?.cancel();
    _scroll.removeListener(_onScrollForHeader);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  /// 滚动方向/距离驱动顶部三段收起与展开（带回差与惯性累积，避免抖动）。
  void _onScrollForHeader() {
    if (!_scroll.hasClients) return;
    final double p = _scroll.position.pixels;
    final double delta = p - _lastScrollPx;
    _lastScrollPx = p;
    if (p <= 4) {
      _scrollAccum = 0;
      _scrollDir = 0;
      if (_headerLevel != 0) setState(() => _headerLevel = 0);
      return;
    }
    if (delta.abs() < 0.5) return;
    final int dir = delta > 0 ? 1 : -1;
    if (dir != _scrollDir) {
      _scrollDir = dir;
      _scrollAccum = 0;
    }
    _scrollAccum += delta;
    int next = _headerLevel;
    if (dir > 0) {
      if (next == 0 && _scrollAccum >= 24) next = 1;
      if (next == 1 && _scrollAccum >= 56) next = 2;
      if (next == 2 && _scrollAccum >= 88) next = 3;
    } else {
      if (next == 3 && _scrollAccum <= -28) next = 2;
      if (next == 2 && _scrollAccum <= -28) next = 1;
      if (next == 1 && _scrollAccum <= -28) next = 0;
    }
    if (next == _headerLevel) return;
    setState(() {
      _headerLevel = next;
      _scrollAccum = 0;
    });
    // header 收缩会改变滚动范围/位置；帧末重新对齐，避免把布局回弹误判成反向上滑。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _lastScrollPx = _scroll.position.pixels;
      _scrollAccum = 0;
    });
  }

  /// 列表筛选：搜索（文件名/备注）与胶囊谓词正交，随后按设置排序。
  /// 胶囊谓词统一走 [ResolvedCapsule.matches]（docs/18 §6）：预设逐字复刻旧
  /// switch 语义，自定义胶囊为多维度 AND，全部是能真实作用于列表的谓词。
  List<Entry> _apply(List<Entry> src, AppSettings st, ResolvedCapsule chip) {
    final int now = DateTime.now().millisecondsSinceEpoch;
    final String q = _search.text.trim().toLowerCase();
    final List<Entry> list = src.where((e) {
      if (q.isNotEmpty &&
          !e.fileName.toLowerCase().contains(q) &&
          !e.note.toLowerCase().contains(q)) {
        return false;
      }
      return chip.matches(e, st, nowMs: now);
    }).toList();
    // C5 排序面板：字段（日期/名称/大小/类型）× 方向（升/降）；查看器顺序与网格同源
    int compare(Entry a, Entry b) {
      switch (st.sortField) {
        case 'name':
          return a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase());
        case 'size':
          return a.plainSize.compareTo(b.plainSize);
        case 'type':
          return _extOf(a.fileName).compareTo(_extOf(b.fileName));
        default: // date
          return a.takenAt.compareTo(b.takenAt);
      }
    }

    list.sort((a, b) => st.sortDir == 'asc' ? compare(a, b) : -compare(a, b));
    return list;
  }

  static String _extOf(String name) {
    final int dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  }

  // ------------------------- C7 多选批量 -------------------------

  GlobalKey _tileKey(String id) =>
      _tileKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'media-tile-$id'));

  void _resetBrush() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
    _brushing = false;
    _brushStart = null;
    _brushLast = null;
    _brushRowHeight = 0;
    _brushRowBucket = 0;
  }

  /// 清理当前列表里已不存在的选中项；列表变空则退出多选。
  /// 由 build 在按最新列表重建时调用，此处只改字段，不调用 setState。
  void _pruneSelection(Set<String> visibleIds) {
    if (_selected.isNotEmpty) {
      final Set<String> next = pruneSelectionIds(_selected, visibleIds);
      if (next.length != _selected.length) {
        _selected
          ..clear()
          ..addAll(next);
      }
    }
    if (_selecting && visibleIds.isEmpty) {
      _selecting = false;
      _resetBrush();
    }
  }

  void _enterSelection({String? selectId}) {
    appHaptic(ref);
    setState(() {
      _resetBrush();
      _selecting = true;
      _selected.clear();
      if (selectId != null) _selected.add(selectId);
    });
  }

  void _exitSelection() {
    _resetBrush();
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelectAll(List<Entry> list) {
    if (_batchBusy || list.isEmpty) return;
    appHaptic(ref);
    final bool all = list.every((e) => _selected.contains(e.id));
    setState(() {
      _selected.clear();
      if (!all) _selected.addAll(list.map((e) => e.id));
    });
  }

  void _onTileTap(Entry e, int index, List<Entry> list) {
    // 双指捏合期间/结束时，留在原地的单指可能被 InkWell 识别成点按；这一次多指手势的
    // 残留点按直接忽略，直到下一次全新的单指按下才恢复。
    if (_suppressMultiTouchTap) return;
    if (_selecting) {
      // 多选模式：点按只切换选中，不进入查看器。
      appHaptic(ref);
      setState(() {
        final Set<String> next = toggleSelectionId(_selected, e.id);
        _selected
          ..clear()
          ..addAll(next);
      });
      return;
    }
    if (e.kind == EntryKind.image) {
      openImageViewer(context, list, index);
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => VideoPlayerPage(entries: list, initialIndex: index),
        ),
      );
    }
  }

  void _snack(String message, {SnackBarAction? action}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(buildDsSnackBar(message: message, action: action));
  }

  Future<void> _runBatch(Future<void> Function() body) async {
    if (_batchBusy) return;
    // await 前预取本地化实例：避免跨 async gap 使用 BuildContext。
    final AppLocalizations l = l10n(context);
    setState(() => _batchBusy = true);
    try {
      await body();
    } catch (e) {
      _snack(l.home_batch_failed(e));
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchFavorite(bool favorite) async {
    if (_batchBusy || _selected.isEmpty) return;
    final List<String> ids = _selected.toList();
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final AppLocalizations l = l10n(context);
    await _runBatch(() async {
      await lib.setFavorite(ids, favorite);
      _snack(
        favorite
            ? l.home_batch_favorited(ids.length)
            : l.home_batch_unfavorited(ids.length),
      );
    });
  }

  Future<void> _batchRecycle() async {
    if (_batchBusy || _selected.isEmpty) return;
    final List<String> ids = _selected.toList();
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final AppLocalizations l = l10n(context);
    await _runBatch(() async {
      await lib.moveToRecycle(ids);
      if (mounted) _exitSelection();
      _snack(
        l.home_batch_recycled(ids.length),
        action: SnackBarAction(
          label: l.home_undo,
          onPressed: () => lib.restore(ids),
        ),
      );
    });
  }

  Future<void> _batchAddToAlbum(List<Entry> list) async {
    if (_batchBusy) return;
    final List<Entry> entries = list
        .where((e) => _selected.contains(e.id))
        .toList();
    if (entries.isEmpty) return;
    await showMoveToAlbumSheet(context, ref, entries);
    if (mounted) setState(() {});
  }

  /// 部分自选加密导出：选中条目 → 独立密码的迷你 CBBX 加密包。
  Future<void> _batchExportEncrypted(List<Entry> list) async {
    final List<Entry> selected = list
        .where((Entry e) => _selected.contains(e.id))
        .toList();
    if (selected.isEmpty || _batchBusy) return;
    await showPartialExportSheet(context, ref, selected);
  }

  // ------------------------- C7 长按拖动刷选 + 边缘自动滚动 -------------------------

  Rect? _tileRect(String id) {
    final RenderObject? ro = _tileKeys[id]?.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return ro.localToGlobal(Offset.zero) & ro.size;
  }

  String? _entryAt(Offset globalPosition) {
    for (final String id in _visibleIds) {
      final Rect? r = _tileRect(id);
      if (r != null && r.contains(globalPosition)) return id;
    }
    return null;
  }

  /// 以按下点为锚点、指针当前位置为另一角形成矩形；与矩形相交的已挂载条目
  /// 统一设为 [_brushValue]（进入时按锚点原状态取反，即未选→选，已选→取消）。
  void _applyBrushAt(Offset point) {
    final Offset? anchor = _brushStart;
    if (!_brushing || anchor == null) return;
    final Rect marquee = Rect.fromPoints(anchor, point);
    final List<String> hits = <String>[];
    for (final String id in _visibleIds) {
      final Rect? r = _tileRect(id);
      if (r != null && r.overlaps(marquee)) hits.add(id);
    }
    final Set<String> next = applyBrushSelection(
      _selected,
      hits,
      select: _brushValue,
    );
    if (sameSelection(next, _selected)) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(next);
    });
  }

  // ------------------------- M1 网格级长按/移动识别（统一手势入口） -------------------------
  // 旧实现：InkWell.onLongPress（普通态 → 操作面板）+ 仅 _selecting 时挂载的
  // GestureDetector（选择态 → 刷选），两套手势各管一半、入口深。M1 统一为：
  // 长按开始只记锚点 → 移动超过阈值才进入刷选（普通态顺带 _selecting=true，
  // 选中锚点条目）→ 未移动松手才打开 _entryActions；选择态未移动松手沿用旧
  // 语义（旧实现长按即翻转锚点条目）。一次手势内连续刷选，松手保持多选态。

  void _onGridLongPressStart(LongPressStartDetails details) {
    if (_batchBusy || _gridPointerCount >= 2) return;
    final String? anchorId = _entryAt(details.globalPosition);
    if (anchorId == null) return; // 长按在分组头/空隙：不刷选也不开面板
    _brushRowHeight = _tileRect(anchorId)?.height ?? 0;
    _pressAnchor = details.globalPosition;
    _pressAnchorId = anchorId;
  }

  void _onGridLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (_brushing) {
      _brushLast = details.globalPosition;
      _applyBrushAt(details.globalPosition);
      _rowHapticAt(details.globalPosition.dy);
      return;
    }
    // 长按开始只记锚点；移动超过阈值才进入刷选（未移动松手 → 操作面板）。
    if (_pressAnchor == null || _pressAnchorId == null) return;
    if (details.offsetFromOrigin.distance <= _brushDragSlop) return;
    _beginBrushAt(details.globalPosition);
  }

  void _onGridLongPressEnd(LongPressEndDetails details) {
    if (_brushing) {
      _pressAnchor = null;
      _pressAnchorId = null;
      // 松手保持多选态（_selecting 不变），只结束本次刷选。
      _resetBrush();
      setState(() {});
      return;
    }
    final String? anchorId = _pressAnchorId;
    final Entry? entry = anchorId == null
        ? null
        : _visibleEntriesById[anchorId];
    _pressAnchor = null;
    _pressAnchorId = null;
    if (entry == null || _batchBusy) return;
    if (!_selecting) {
      // 长按未移动松手：保留旧入口（操作面板）。
      unawaited(_entryActions(entry));
    } else {
      // 选择态长按未移动松手：沿用旧语义（翻转锚点条目）。
      appHaptic(ref);
      setState(() {
        final Set<String> next = toggleSelectionId(_selected, entry.id);
        _selected
          ..clear()
          ..addAll(next);
      });
    }
  }

  void _onGridLongPressCancel() {
    _pressAnchor = null;
    _pressAnchorId = null;
    if (!_brushing) return;
    _resetBrush();
    setState(() {});
  }

  /// 移动超过阈值后进入刷选。普通态直接进入多选并选中锚点条目（刷选统一
  /// 选中）；选择态按锚点原状态取反（已选 → 取消该区间，未选 → 选中该区间）。
  void _beginBrushAt(Offset point) {
    final String? anchorId = _pressAnchorId;
    final Offset? anchor = _pressAnchor;
    if (anchor == null || anchorId == null) return;
    if (_batchBusy || _gridPointerCount >= 2) return;
    setState(() {
      if (!_selecting) {
        _selecting = true;
        _selected
          ..clear()
          ..add(anchorId);
        _brushValue = true;
      } else {
        _brushValue = !_selected.contains(anchorId);
      }
      _brushing = true;
      _brushStart = anchor;
      _brushLast = point;
    });
    _brushRowBucket = _rowBucketAt(point.dy);
    appHaptic(ref); // 进入刷选：一次触觉
    _applyBrushAt(point);
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(
      _autoScrollInterval,
      (_) => _autoScrollTick(),
    );
  }

  /// 「指针 Y + 当前滚动量」折算的行号：滚动跨行与指针跨行同样计数。
  int _rowBucketAt(double pointerY) {
    if (_brushRowHeight <= 0) return 0;
    final double scrollPx = _scroll.hasClients ? _scroll.position.pixels : 0;
    return ((pointerY + scrollPx) / _brushRowHeight).floor();
  }

  /// 跨行触觉（节流）：行桶变化才触发，一行最多一次。
  void _rowHapticAt(double pointerY) {
    if (_brushRowHeight <= 0) return;
    final int bucket = _rowBucketAt(pointerY);
    if (bucket == _brushRowBucket) return;
    _brushRowBucket = bucket;
    appHaptic(ref);
  }

  Rect? _viewportRect() {
    final RenderObject? ro = _viewportKey.currentContext?.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return ro.localToGlobal(Offset.zero) & ro.size;
  }

  void _autoScrollTick() {
    final Offset? last = _brushLast;
    if (!_brushing || last == null || !_scroll.hasClients) return;
    final Rect? viewport = _viewportRect();
    if (viewport == null) return;
    final double step = browseAutoScrollStep(
      pointerY: last.dy,
      viewportTop: viewport.top,
      viewportBottom: viewport.bottom,
      maxStep: _autoScrollMaxStep,
    );
    if (step == 0) return;
    final ScrollPosition pos = _scroll.position;
    final double target = (pos.pixels + step).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((target - pos.pixels).abs() < 0.01) return;
    _scroll.jumpTo(target);
    // 滚动后的布局落位，再按当前指针位置重算命中，滚动带出的新条目也会被刷到。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_brushing) return;
      final Offset? p = _brushLast;
      if (p == null) return;
      _applyBrushAt(p);
      _rowHapticAt(p.dy); // 滚动跨行也算「每跨一行」
    });
  }

  void _onGridPointerCountChanged(int count) {
    final int previous = _gridPointerCount;
    _gridPointerCount = count;
    if (count >= 2) {
      _suppressMultiTouchTap = true;
    } else if (count == 1 && previous <= 1) {
      // 全新的一次单指按下：恢复普通点按。
      _suppressMultiTouchTap = false;
    }
    if (count >= 2) {
      // 双指捏合开始时中止刷选与待定长按，避免边调列数边误选。
      _pressAnchor = null;
      _pressAnchorId = null;
      if (_brushing) {
        _resetBrush();
        if (mounted) setState(() {});
      }
    }
  }

  void _onPinchColumns(int next) {
    if (next == ref.read(settingsProvider).gridColumns) return;
    ref
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.gridColumns = next);
  }

  /// 长按分类胶囊 → 编辑面板（显示/隐藏/排序/新建自定义；与设置页
  /// 「外观 → 相册分类 → 分类胶囊管理」是同一个弹层，docs/18 §5.1）。
  Future<void> _openCapsuleEditor({required bool isImage}) async {
    await showCapsuleEditorSheet(context, image: isImage);
  }

  Future<void> _showSortSheet() async {
    await showDsSheet<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final AppSettings st = ref.watch(settingsProvider);
          final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
          void apply(String field, String dir) {
            notifier.set((s) {
              s.sortField = field;
              s.sortDir = dir;
            });
            Navigator.of(ctx).pop();
          }

          final List<List<String>> fields = <List<String>>[
            <String>['date', l10n(ctx).home_sort_field_date],
            <String>['name', l10n(ctx).home_sort_field_name],
            <String>['size', l10n(ctx).home_sort_field_size],
            <String>['type', l10n(ctx).home_sort_field_type],
          ];
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              DsSpace.lg,
              DsSpace.md,
              DsSpace.lg,
              DsSpace.xl,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                  child: Text(
                    l10n(ctx).home_sort_title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: DsSpace.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n(ctx).home_sort_field_label,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: DsSpace.sm),
                      Wrap(
                        spacing: DsSpace.sm,
                        runSpacing: DsSpace.sm,
                        children: [
                          for (final List<String> f in fields)
                            DsFilterChip(
                              label: f[1],
                              selected: st.sortField == f[0],
                              onTap: () => apply(f[0], st.sortDir),
                            ),
                        ],
                      ),
                      const SizedBox(height: DsSpace.lg),
                      Text(
                        l10n(ctx).home_sort_direction_label,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: DsSpace.sm),
                      Wrap(
                        spacing: DsSpace.sm,
                        children: [
                          DsFilterChip(
                            label: l10n(ctx).home_sort_desc,
                            selected: st.sortDir == 'desc',
                            onTap: () => apply(st.sortField, 'desc'),
                          ),
                          DsFilterChip(
                            label: l10n(ctx).home_sort_asc,
                            selected: st.sortDir == 'asc',
                            onTap: () => apply(st.sortField, 'asc'),
                          ),
                        ],
                      ),
                      const SizedBox(height: DsSpace.md),
                      Text(
                        l10n(ctx).home_sort_viewer_hint,
                        style: TextStyle(
                          fontSize: 12,
                          color: DsColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    if (n < 1024 * 1024 * 1024) {
      return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  Future<Directory> _importSourceDir() async {
    if (Platform.isAndroid) {
      final Directory? ext = await getExternalStorageDirectory();
      if (ext != null) return Directory('${ext.path}/import');
    }
    return Directory('${Directory.systemTemp.path}/cipher_shield_import');
  }

  Future<void> _runImport() async {
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final ImportProgressNotifier progress = ref.read(
      importProgressProvider.notifier,
    );
    final int? handle = lib.currentHandle;
    final String? vaultDir = lib.vaultDir;
    if (handle == null || vaultDir == null) {
      _showSoon(context, l10n(context).home_snack_locked);
      return;
    }
    if (ref.read(libraryProvider).loadFailed) {
      _showSoon(context, l10n(context).home_snack_index_blocked);
      return;
    }
    // 自动锁闸门只覆盖真正的读取/解密/写盘临界区，不覆盖之后等待用户操作的
    // 结果/删除确认弹层（否则切后台自动锁会被弹层无限期推迟）。
    bool lockHeld = false;
    void releaseLock() {
      if (!lockHeld) return;
      lockHeld = false;
      AppLockGuard.end();
    }

    setState(() => _importing = true);
    progress.update(
      const ImportProgress(phase: ImportPhase.preparing, total: 0),
    );
    try {
      AppLockGuard.begin();
      lockHeld = true;
      final Directory src = await _importSourceDir();
      if (!src.existsSync()) src.createSync(recursive: true);
      final ImportService svc = ImportService.fromSettings(
        core: CbxCore.instance(),
        vaultDir: vaultDir,
        handle: handle,
        settings: ref.read(settingsProvider),
      );
      final ImportOutcome out = await svc.importDirectoryAsync(
        src,
        onProgress: progress.update,
      );
      // C11（Q4）：视频真帧缩略图（loopback 抽帧 → 加密缩略图），在写索引前回填 thumbRef。
      final int videoCount = out.imported
          .where((Entry e) => e.kind == EntryKind.video && e.thumbRef == null)
          .length;
      if (videoCount > 0) {
        progress.update(
          ImportProgress(phase: ImportPhase.thumbnails, total: videoCount),
        );
        await svc.attachVideoThumbnails(
          out.imported,
          onProgress: (int done, int total) {
            progress.update(
              ImportProgress(
                phase: ImportPhase.thumbnails,
                total: total,
                completed: done,
              ),
            );
          },
        );
      }
      if (out.imported.isNotEmpty) {
        progress.update(
          ImportProgress(
            phase: ImportPhase.indexing,
            total: out.imported.length,
            completed: out.imported.length,
          ),
        );
        await lib.addImported(out.imported);
      }
      // 索引已落盘：在展示结果弹层/等待用户确认删除前释放自动锁闸门。
      releaseLock();
      progress.clear();
      if (!mounted) return;
      await showImportResultSheet(
        context,
        l10n(context).home_import_source_scan(src.path),
        out,
      );
      // 导入成功后再选择是否删除原文件（不再静默自动删除）；删除时逐项显示进度。
      if (out.imported.isNotEmpty &&
          mounted &&
          ref.read(settingsProvider).importMoveEnabled) {
        final List<OriginalFile> originals = <OriginalFile>[
          for (final Entry e in out.imported)
            if (e.relPath != null)
              OriginalFile(
                name: e.relPath!,
                delete: () async {
                  final File f = File('${src.path}/${e.relPath}');
                  if (!f.existsSync()) return false;
                  await f.delete();
                  return true;
                },
              ),
        ];
        await showOriginalDeleteSheet(context: context, files: originals);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(
              SnackBar(content: Text(l10n(context).home_import_failed(e))),
            );
      }
    } finally {
      progress.clear();
      if (mounted) setState(() => _importing = false);
      // 异常/提前 return 路径兜底释放；正常路径已释放时为无操作（不重复 end）。
      releaseLock();
    }
  }

  /// Android SAF 文件夹选择导入（零存储权限，通过系统文档选择器）。
  Future<void> _safImport() async {
    if (!Platform.isAndroid) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n(context).home_saf_android_only),
          ),
        );
      }
      return;
    }
    final String? uri = await SafBridge.instance.pickDirectory();
    if (uri == null || !mounted) return;
    final List<SafEntry> entries = await SafBridge.instance.listTree(uri);
    if (entries.isEmpty || !mounted) return;
    await _importPicked(
      l10n(context).home_import_source_saf(entries.length),
      entries,
    );
  }

  /// 系统照片选择器多选导入（Photo Picker，零权限；高频入口）。
  Future<void> _mediaImport() async {
    if (!Platform.isAndroid) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          SnackBar(
            content: Text(l10n(context).home_photo_picker_android_only),
          ),
        );
      }
      return;
    }
    final List<SafEntry> entries = await SafBridge.instance.pickMedia();
    if (entries.isEmpty || !mounted) return;
    await _importPicked(
      l10n(context).home_import_source_photos(entries.length),
      entries,
    );
  }

  /// 系统文件选择器多选导入（OPEN_DOCUMENT，零权限；补齐 B1 单/多文件基线）。
  Future<void> _filesImport() async {
    if (!Platform.isAndroid) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(
          SnackBar(
            content: Text(l10n(context).home_file_picker_android_only),
          ),
        );
      }
      return;
    }
    final List<SafEntry> entries = await SafBridge.instance.pickFiles();
    if (entries.isEmpty || !mounted) return;
    await _importPicked(
      l10n(context).home_import_source_files(entries.length),
      entries,
    );
  }

  /// 把 [SafEntry] 列表流式加密入库（SAF 目录树 / 照片选择器 / 文件多选共用管线，
  /// 实现在 import_flow.dart）。manifest 校验、隔离、B8 导入移动语义均保持不变。
  Future<void> _importPicked(String source, List<SafEntry> entries) async {
    await importPickedEntries(
      ref: ref,
      context: context,
      source: source,
      entries: entries,
      onImporting: (bool v) {
        if (mounted) setState(() => _importing = v);
      },
      onResult: (ImportOutcome out) async {
        if (!mounted) return;
        await showImportResultSheet(context, source, out);
      },
      onError: (Object e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(
                SnackBar(content: Text(l10n(context).home_import_failed(e))),
              );
        }
      },
    );
  }

  Future<void> _importSheet() async {
    final Directory src = await _importSourceDir();
    if (!mounted) return;
    await showDsSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n(ctx).home_import_title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: DsSpace.md),
            Text(
              l10n(ctx).home_import_guide,
              style: TextStyle(
                fontSize: 13,
                color: DsColors.textSecondary,
                height: 1.5,
              ),
            ),
            const SizedBox(height: DsSpace.md),
            DsCard(
              color: DsColors.surfaceAlt,
              padding: const EdgeInsets.all(DsSpace.md),
              child: SelectableText(
                src.path,
                style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
              ),
            ),
            const SizedBox(height: DsSpace.lg),
            DsButton(
              label: l10n(ctx).home_import_pick_media,
              icon: Icons.photo_library_outlined,
              loading: _importing,
              onPressed: () {
                Navigator.of(ctx).pop();
                _mediaImport();
              },
            ),
            const SizedBox(height: DsSpace.sm),
            DsButton(
              label: l10n(ctx).home_import_pick_files,
              icon: Icons.file_open_outlined,
              tone: DsButtonTone.tonal,
              loading: _importing,
              onPressed: () {
                Navigator.of(ctx).pop();
                _filesImport();
              },
            ),
            const SizedBox(height: DsSpace.sm),
            DsButton(
              label: l10n(ctx).home_import_pick_saf,
              icon: Icons.folder_open_rounded,
              tone: DsButtonTone.tonal,
              onPressed: _importing
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      _safImport();
                    },
            ),
            const SizedBox(height: DsSpace.sm),
            DsButton(
              label: l10n(ctx).home_import_scan_dir,
              icon: Icons.drive_folder_upload_outlined,
              tone: DsButtonTone.tonal,
              loading: _importing,
              onPressed: () {
                Navigator.of(ctx).pop();
                _runImport();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _entryActions(Entry e) async {
    await showDsSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DsListTile(
              icon: Icons.checklist_rounded,
              title: l10n(context).home_action_multi_select,
              subtitle: l10n(context).home_action_multi_select_hint,
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                _enterSelection(selectId: e.id);
              },
            ),
            DsListTile(
              icon: e.favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              title: e.favorite
                  ? l10n(context).home_action_unfavorite
                  : l10n(context).home_action_favorite,
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                ref.read(libraryProvider.notifier).toggleFavorite(e.id);
              },
            ),
            DsListTile(
              icon: Icons.mark_email_unread_outlined,
              title: l10n(context).home_action_clear_inbox,
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                ref.read(libraryProvider.notifier).setInbox(<String>[
                  e.id,
                ], false);
              },
            ),
            DsListTile(
              icon: Icons.photo_album_outlined,
              title: l10n(context).home_action_add_to_album,
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                showMoveToAlbumSheet(context, ref, <Entry>[e]);
              },
            ),
            DsListTile(
              icon: Icons.delete_outline_rounded,
              title: l10n(context).home_action_move_to_trash,
              iconColor: DsColors.danger,
              iconBg: DsColors.dangerSoft,
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                ref.read(libraryProvider.notifier).moveToRecycle(<String>[
                  e.id,
                ]);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isImage = widget.kind == _MediaKind.image;
    final LibraryState lib = ref.watch(libraryProvider);
    if (lib.loadFailed) return _LibraryLoadErrorView(state: lib);
    final AppSettings st = ref.watch(settingsProvider);
    // 分类胶囊：按设置解析（顺序/显隐/自定义，docs/18）；选中项失效回退第一个。
    final List<ResolvedCapsule> capsules = resolveCapsules(
      st,
      image: isImage,
    );
    final ResolvedCapsule active = capsules.firstWhere(
      (ResolvedCapsule c) => c.id == _chipId,
      orElse: () => capsules.first,
    );
    final EntryKind kind = isImage ? EntryKind.image : EntryKind.video;
    final List<Entry> base = lib.byKind(kind);
    final List<Entry> list = _apply(base, st, active);
    final int totalBytes = list.fold(0, (s, e) => s + e.plainSize);

    // C7：数据 / 筛选 / 搜索 / 排序变化后，先清掉已不在当前列表里的选中项。
    final Set<String> visibleIds = <String>{for (final Entry e in list) e.id};
    _pruneSelection(visibleIds);
    _visibleIds
      ..clear()
      ..addAll(visibleIds);
    _visibleEntriesById
      ..clear()
      ..addEntries(list.map((Entry e) => MapEntry<String, Entry>(e.id, e)));
    final List<Entry> selectedEntries = list
        .where((e) => _selected.contains(e.id))
        .toList();
    final SelectionCapabilities caps = selectionCapabilitiesFor(
      selectedEntries,
      busy: _batchBusy,
    );
    final bool allSelected =
        list.isNotEmpty && selectedEntries.length == list.length;
    final Duration headerMotion = st.reduceMotion
        ? Duration.zero
        : DsMotion.fast;

    // 单个 CustomScrollView + sliver 懒构建（替代旧 ListView + Column +
    // 每段 shrinkWrap GridView）：只构建视口附近的网格条目，不再一次性挂起全部图片。
    final Widget scroll = CustomScrollView(
      key: _viewportKey,
      controller: _scroll,
      slivers: <Widget>[
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.lg,
            DsSpace.lg,
            0,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                // 第 3 段：标题行（滚动继续后最终隐藏）
                AnimatedSize(
                  duration: headerMotion,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _headerLevel >= 3
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            // 顶部命令条：白/深色自适应圆角卡 + 统一胶囊按钮。
                            // 标题/计数在左，高频动作在右；窄屏下计数自动省略，不挤压按钮。
                            Container(
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                10,
                                10,
                                10,
                              ),
                              decoration: BoxDecoration(
                                color: DsColors.surface.withValues(
                                  alpha: DsColors.isDark ? 0.72 : 0.90,
                                ),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: DsColors.outline.withValues(
                                    alpha: DsColors.isDark ? 0.70 : 0.55,
                                  ),
                                ),
                                boxShadow: DsColors.isDark
                                    ? null
                                    : const <BoxShadow>[
                                        BoxShadow(
                                          color: Color(0x0C17365D),
                                          blurRadius: 18,
                                          offset: Offset(0, 8),
                                        ),
                                      ],
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          isImage
                                              ? l10n(context).home_tab_image
                                              : l10n(context).home_tab_video,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 23,
                                            height: 1.1,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.4,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          l10n(
                                            context,
                                          ).home_count_size(
                                            list.length,
                                            _fmtBytes(totalBytes),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: DsColors.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  _HeaderActionButton(
                                    key: const ValueKey('media.header.sort'),
                                    icon: Icons.sort_rounded,
                                    label: l10n(context).home_sort_title,
                                    onPressed: _showSortSheet,
                                  ),
                                  if (isImage) ...<Widget>[
                                    const SizedBox(width: 4),
                                    _HeaderActionButton(
                                      key: const ValueKey(
                                        'media.header.albums',
                                      ),
                                      icon: Icons.photo_library_outlined,
                                      label: l10n(context).home_header_album,
                                      onPressed: () => Navigator.of(context)
                                          .push(
                                            MaterialPageRoute<void>(
                                              builder: (_) =>
                                                  const AlbumOverviewPage(),
                                            ),
                                          ),
                                    ),
                                  ],
                                  const SizedBox(width: 4),
                                  _HeaderActionButton(
                                    key: const ValueKey('media.header.select'),
                                    icon: _selecting
                                        ? Icons.check_rounded
                                        : Icons.check_box_outlined,
                                    label: _selecting
                                        ? l10n(context).common_done
                                        : l10n(context).home_header_select,
                                    highlighted: _selecting,
                                    onPressed: _selecting
                                        ? _exitSelection
                                        : (list.isEmpty
                                              ? null
                                              : () => _enterSelection()),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: DsSpace.md),
                          ],
                        ),
                ),
                // 第 1 段：搜索框最先收起
                AnimatedSize(
                  duration: headerMotion,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _headerLevel >= 1
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: DsSpace.xs,
                              ),
                              child: DsSearchField(
                                hint: isImage
                                    ? l10n(context).home_search_images_hint
                                    : l10n(context).home_search_videos_hint,
                                controller: _search,
                                onChanged: (_) => setState(() {}),
                              ),
                            ),
                            const SizedBox(height: DsSpace.md),
                          ],
                        ),
                ),
                // 第 2 段：分类胶囊随后收起；高度留足并不裁剪缩放/光晕动效。
                AnimatedSize(
                  duration: headerMotion,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: _headerLevel >= 2
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            SizedBox(
                              height: 46,
                              child: ListView.separated(
                                clipBehavior: Clip.none,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                ),
                                scrollDirection: Axis.horizontal,
                                itemCount: capsules.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(width: DsSpace.sm),
                                itemBuilder: (_, i) {
                                  final ResolvedCapsule cap = capsules[i];
                                  // 长按胶囊 → 编辑面板（显示/隐藏/排序/自定义）；
                                  // 点按仍是切换筛选，手势分层互不抢占。
                                  return Center(
                                    child: GestureDetector(
                                      key: ValueKey<String>(
                                        'media.chip.${cap.id}',
                                      ),
                                      onLongPress: () =>
                                          _openCapsuleEditor(isImage: isImage),
                                      child: DsFilterChip(
                                        label: cap.label,
                                        selected: active.id == cap.id,
                                        onTap: () =>
                                            setState(() => _chipId = cap.id),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: DsSpace.lg),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
        if (list.isEmpty)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
            sliver: SliverToBoxAdapter(
              child: DsEmptyState(
                icon: isImage
                    ? Icons.photo_outlined
                    : Icons.movie_creation_outlined,
                title: isImage
                    ? l10n(context).home_empty_images_title
                    : l10n(context).home_empty_videos_title,
                message: isImage
                    ? l10n(context).home_empty_images_message
                    : l10n(context).home_empty_videos_message,
                // 真实库与独立诱饵库都有各自的会话句柄，导入入口保持一致。
                action: DsButton(
                  label: l10n(context).home_import_action,
                  icon: Icons.add_rounded,
                  expand: false,
                  tone: DsButtonTone.tonal,
                  onPressed: _importing ? null : _importSheet,
                ),
              ),
            ),
          )
        else ...[
          ..._buildBrowseSlivers(list, st),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: <Widget>[
                  const SizedBox(height: DsSpace.md),
                  Center(
                    child: TextButton.icon(
                      onPressed: _importing ? null : _importSheet,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(
                        _importing
                            ? l10n(context).home_import_in_progress
                            : l10n(context).home_import_action,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        // 底部留白：非多选 110（避开底部 Dock），多选时由批量条让出空间。
        SliverToBoxAdapter(
          child: SizedBox(height: _selecting ? DsSpace.xxl : 110),
        ),
      ],
    );

    // C6 双指捏合列数 + M1 长按拖动刷选：手势层包住单滚动视图。
    // 捏合走 Listener 原始指针不抢手势；长按/移动识别无条件挂载（M1 统一入口：
    // 普通态长按拖动也直接刷选，长按未移动松手才打开操作面板）。
    final Widget scroller = list.isEmpty
        ? scroll
        : PinchColumnDetector(
            columns: st.gridColumns,
            onColumnsChanged: _onPinchColumns,
            onPointerCountChanged: _onGridPointerCountChanged,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onLongPressStart: _onGridLongPressStart,
              onLongPressMoveUpdate: _onGridLongPressMoveUpdate,
              onLongPressEnd: _onGridLongPressEnd,
              onLongPressCancel: _onGridLongPressCancel,
              child: scroll,
            ),
          );

    return Column(
      children: [
        Expanded(child: scroller),
        // C7 底部批量操作条：位于导航 Dock 之上；出现时列表视口自动收缩，不遮挡尾部条目。
        if (_selecting)
          Padding(
            padding: EdgeInsets.only(bottom: dsBottomBarInset(context)),
            child: SelBatchBar(
              capabilities: caps,
              allSelected: allSelected,
              onToggleSelectAll: _batchBusy || list.isEmpty
                  ? null
                  : () => _toggleSelectAll(list),
              onFavorite: caps.canFavorite ? () => _batchFavorite(true) : null,
              onUnfavorite: caps.canUnfavorite
                  ? () => _batchFavorite(false)
                  : null,
              onAddToAlbum: caps.canAddToAlbum
                  ? () => _batchAddToAlbum(list)
                  : null,
              onExportEncrypted: _batchBusy || caps.count == 0
                  ? null
                  : () => _batchExportEncrypted(list),
              onRecycle: caps.canRecycle ? _batchRecycle : null,
              onExit: _exitSelection,
            ),
          ),
      ],
    );
  }

  /// 懒构建网格 sliver：只挂载视口附近的条目。此前是「ListView + Column +
  /// 每段 shrinkWrap GridView」，导入 40 张后一次 build 会挂起全部 tile；
  /// sliver 版本在首帧、筛选/选择切换与滚动时都只布局可见区域。
  /// 列数 / 圆角 / 间距都来自 AppSettings，items 用原排序列表的全局下标。
  Widget _gridSliver(List<Entry> list, int start, int end, AppSettings st) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: st.gridColumns,
          mainAxisSpacing: st.gridSpacing,
          crossAxisSpacing: st.gridSpacing,
          childAspectRatio: 1,
        ),
        delegate: SliverChildBuilderDelegate((BuildContext context, int local) {
          final int i = start + local;
          _prefetchFrom(list, i, st);
          return _buildTile(list[i], i, list, st);
        }, childCount: end - start),
      ),
    );
  }

  /// C2：对 C5 排序后的同一份列表插入「年 → 日」分组头（sliver 版本），不重排任何条目。
  List<Widget> _buildBrowseSlivers(List<Entry> list, AppSettings st) {
    if (!st.timelineGrouped) {
      return <Widget>[_gridSliver(list, 0, list.length, st)];
    }
    final List<TimelineYearSection> years = buildTimelineYears(<int>[
      for (final Entry e in list) e.takenAt,
    ], now: DateTime.now());
    final List<Widget> slivers = <Widget>[];
    for (int yi = 0; yi < years.length; yi++) {
      final TimelineYearSection year = years[yi];
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
          sliver: SliverToBoxAdapter(
            child: _TimelineYearHeader(
              year: year.year,
              count: year.count,
              first: yi == 0,
            ),
          ),
        ),
      );
      for (int di = 0; di < year.days.length; di++) {
        final TimelineDaySection day = year.days[di];
        slivers.add(
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
            sliver: SliverToBoxAdapter(
              child: _TimelineDayHeader(
                label: day.label,
                count: day.count,
                first: di == 0,
              ),
            ),
          ),
        );
        slivers.add(_gridSliver(list, day.start, day.end, st));
      }
    }
    return slivers;
  }

  /// 网格缩略图解码宽度（物理像素）：按当前列数/间距/设备 DPR 计算，
  /// 避免把 512/1024 的缩略图按原尺寸整幅解码进内存（40 张时内存/解码开销显著）。
  int? _tileDecodeWidth(AppSettings st) {
    final double screenW = MediaQuery.sizeOf(context).width;
    final double dpr = MediaQuery.devicePixelRatioOf(context);
    final int cols = st.gridColumns < 1 ? 1 : st.gridColumns;
    final double tileW =
        (screenW - DsSpace.lg * 2 - st.gridSpacing * (cols - 1)) / cols;
    if (!tileW.isFinite || tileW <= 0 || !dpr.isFinite || dpr <= 0) return null;
    final int px = (tileW * dpr).ceil();
    return px > 0 ? px : null;
  }

  /// 预取当前可见 tile 之后约两行（按列数）：sliver 只构建视口附近，滚动时
  /// 由新可见 tile 依次触发下一段预取；loadThumb 内部去重，不会重复解密。
  void _prefetchFrom(List<Entry> list, int i, AppSettings st) {
    final int cols = st.gridColumns.clamp(1, 8);
    final int start = i + 1;
    final int end = (i + 1 + cols * 2).clamp(0, list.length);
    if (start >= end) return;
    ref
        .read(libraryProvider.notifier)
        .prefetchThumbs(list.sublist(start, end), limit: cols * 2);
  }

  Widget _buildTile(Entry e, int index, List<Entry> list, AppSettings st) {
    final bool selected = _selected.contains(e.id);
    final bool isImage = e.kind == EntryKind.image;
    // 每格独立 RepaintBoundary：选中遮罩/图片解码时只重绘单个 tile，不牵连整片网格。
    return RepaintBoundary(
      child: KeyedSubtree(
        key: _tileKey(e.id),
        child: Semantics(
          label: e.fileName,
          button: true,
          selected: _selecting ? selected : null,
          child: Material(
            color: DsColors.surfaceAlt,
            borderRadius: BorderRadius.circular(st.gridCorner),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _onTileTap(e, index, list),
              // 长按统一交给网格级 GestureDetector（M1）：普通态长按拖动 = 刷选、
              // 未移动松手 = 操作面板；这里不再挂 onLongPress，避免两套手势竞争。
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CbxThumb(
                    key: ValueKey<String>('thumb.${e.id}'),
                    entry: e,
                    veil: previewVeilModeFrom(
                      st.previewVeilMode,
                      st.blurPreviews,
                    ),
                    cacheWidth: _tileDecodeWidth(st),
                    placeholder: Icon(
                      isImage ? Icons.image_outlined : Icons.movie_outlined,
                      color: DsColors.textTertiary,
                      size: 30,
                    ),
                  ),
                  if (_selecting && selected)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: DsColors.primary.withValues(alpha: 0.14),
                        ),
                      ),
                    ),
                  if (e.favorite)
                    Positioned(
                      top: _selecting ? null : 6,
                      bottom: _selecting ? 6 : null,
                      right: 6,
                      child: const Icon(
                        Icons.favorite_rounded,
                        size: 16,
                        color: Colors.white,
                        shadows: [Shadow(blurRadius: 4, color: Colors.black45)],
                      ),
                    ),
                  // 多选态隐藏收件箱蓝点，避免与选择指示器混淆。
                  if (e.inbox && !_selecting)
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: DsColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  if (_selecting)
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: selected
                              ? DsColors.primary
                              : Colors.black.withValues(alpha: 0.20),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.9),
                            width: 1.2,
                          ),
                        ),
                        child: selected
                            ? const Icon(
                                Icons.check_rounded,
                                size: 11,
                                color: Colors.white,
                              )
                            : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilesTab extends ConsumerStatefulWidget {
  const _FilesTab({required this.shellTab});

  /// 主壳当前可见 Tab 下标（文件 Tab = 2）。Tab 子树常驻不重建，文件 Tab
  /// 只有在可见时才接管系统返回键（否则返回键继续走主壳/退出语义）。
  final ValueNotifier<int> shellTab;

  @override
  ConsumerState<_FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends ConsumerState<_FilesTab> {
  /// 底部 Dock 中文件 Tab 的下标（与 `_currentTabs()` 的顺序一致）。
  static const int _tabIndex = 2;

  final TextEditingController _search = TextEditingController();
  bool _importing = false;

  /// M8 文件夹导航栈：`''`（根）→ 逐级进入的文件夹 id；栈深即返回键回退层级。
  final List<String> _stack = <String>[''];

  bool _selecting = false;
  final Set<String> _selected = <String>{};
  bool _batchBusy = false;

  bool get _shellActive => widget.shellTab.value == _tabIndex;
  String get _folderId => _stack.isEmpty ? '' : _stack.last;
  bool get _atRoot => _stack.length <= 1;

  static final ButtonStyle _linkStyle = TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    minimumSize: const Size(0, 28),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    foregroundColor: DsColors.primary,
  );

  @override
  void initState() {
    super.initState();
    widget.shellTab.addListener(_onShellTabChanged);
  }

  void _onShellTabChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.shellTab.removeListener(_onShellTabChanged);
    _search.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ------------------------- M8 文件夹导航栈 -------------------------

  void _clearSelection() {
    _selecting = false;
    _selected.clear();
    _batchBusy = false;
  }

  /// 进入下一级文件夹（导航栈压栈；清空搜索与多选）。
  void _enterFolder(String id) {
    setState(() {
      _stack.add(id);
      _search.clear();
      _clearSelection();
    });
  }

  /// 返回上一级（系统返回键 / 面包屑）。
  void _goUp() {
    if (_atRoot) return;
    setState(() {
      _stack.removeLast();
      _search.clear();
      _clearSelection();
    });
  }

  /// 面包屑跳到第 [depth] 级（0 = 根；已是当前级则无操作）。
  void _jumpTo(int depth) {
    if (depth < 0 || depth >= _stack.length - 1) return;
    setState(() {
      _stack.removeRange(depth + 1, _stack.length);
      _search.clear();
      _clearSelection();
    });
  }

  // ------------------------- 多选批量 -------------------------

  void _enterSelection() {
    setState(() {
      _selecting = true;
      _selected.clear();
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _toggleSelectAll(List<Entry> list) {
    if (_batchBusy || list.isEmpty) return;
    final bool all = list.every((Entry e) => _selected.contains(e.id));
    setState(() {
      _selected.clear();
      if (!all) _selected.addAll(list.map((Entry e) => e.id));
    });
  }

  void _onFileTap(Entry e) {
    if (_selecting) {
      setState(() {
        if (!_selected.remove(e.id)) _selected.add(e.id);
      });
      return;
    }
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => FileViewerPage(entry: e)));
  }

  Future<void> _runBatch(Future<void> Function() body) async {
    if (_batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      await body();
    } catch (e) {
      if (mounted) _snack(l10n(context).home_batch_failed('$e'));
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  /// 批量移入回收站（复用 moveToRecycle 的软删除安全语义）。
  Future<void> _batchRecycle() async {
    if (_batchBusy || _selected.isEmpty) return;
    final List<String> ids = _selected.toList();
    final LibraryController lib = ref.read(libraryProvider.notifier);
    await _runBatch(() async {
      await lib.moveToRecycle(ids);
      if (mounted) _exitSelection();
      if (mounted) _snack(l10n(context).dedup_bulk_done_snack(ids.length));
    });
  }

  /// 批量移动到文件夹（文件夹选择弹层，复用 album_sheets 的弹层模式）。
  Future<void> _batchMoveToFolder() async {
    if (_batchBusy || _selected.isEmpty) return;
    final List<String> ids = _selected.toList();
    await _runBatch(() async {
      await showMoveToFolderSheet(context, ref, entryIds: ids);
      if (mounted) _exitSelection();
    });
  }

  /// 顶部命令条「新建文件夹」：在当前目录创建。
  Future<void> _createFolder() async {
    final Folder? folder = await showCreateFolderDialog(
      context,
      ref,
      parentId: _folderId,
    );
    if (folder != null && mounted) {
      _snack(l10n(context).folder_created_snack(folder.name));
    }
  }

  /// 文件 Tab 多选导入（OPEN_DOCUMENT，零权限；共用 import_flow 管线）。
  Future<void> _filesImport() async {
    if (!Platform.isAndroid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n(context).home_file_picker_android_only)),
      );
      return;
    }
    final List<SafEntry> entries = await SafBridge.instance.pickFiles();
    if (entries.isEmpty || !mounted) return;
    final String source = l10n(context).home_import_source_files_plain;
    await importPickedEntries(
      ref: ref,
      context: context,
      source: l10n(context).home_import_source_files(entries.length),
      entries: entries,
      // M8：文件页处于某文件夹时，新导入的 file 条目落入当前文件夹。
      targetFolderId: _folderId,
      onImporting: (bool v) {
        if (mounted) setState(() => _importing = v);
      },
      onResult: (ImportOutcome out) async {
        if (!mounted) return;
        await showImportResultSheet(context, source, out);
      },
      onError: (Object e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(
                SnackBar(content: Text(l10n(context).home_import_failed(e))),
              );
        }
      },
    );
  }

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    if (lib.loadFailed) return _LibraryLoadErrorView(state: lib);
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    // 当前文件夹已被删除（别处删除/恢复流程）→ 回退根，避免视图指向不存在的目录。
    if (!_atRoot && ctl.folderById(_folderId) == null) {
      _stack
        ..clear()
        ..add('');
      _clearSelection();
    }
    final AppSettings st = ref.watch(settingsProvider);

    final String q = _search.text.trim().toLowerCase();
    // 搜索只作用于当前目录的文件（与原实现同谓词）；搜索时不列文件夹。
    final List<Entry> base = ctl.entriesOfFolder(_folderId);
    final List<Entry> files = q.isEmpty
        ? base
        : base
              .where(
                (Entry e) =>
                    e.fileName.toLowerCase().contains(q) ||
                    e.note.toLowerCase().contains(q),
              )
              .toList();
    final List<Entry> sorted = _sortFiles(files, st);
    final List<Folder> subFolders = q.isEmpty
        ? ctl.childFolders(_folderId)
        : const <Folder>[];
    final int total = sorted.fold(0, (int s, Entry e) => s + e.plainSize);
    final List<Entry> allFiles = lib.byKind(EntryKind.file);

    // 数据/筛选变化后清掉已不在当前列表里的选中项（与图片/视频 Tab 同规则）。
    final Set<String> visibleIds = <String>{for (final Entry e in sorted) e.id};
    if (_selected.isNotEmpty) {
      final Set<String> next = pruneSelectionIds(_selected, visibleIds);
      if (next.length != _selected.length) {
        _selected
          ..clear()
          ..addAll(next);
      }
    }
    if (_selecting && visibleIds.isEmpty) _clearSelection();

    return PopScope(
      // 文件 Tab 可见且不在根目录时接管返回键：返回上一级，而不是退出应用。
      canPop: !_shellActive || _atRoot,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (didPop || !_shellActive || _atRoot) return;
        _goUp();
      },
      child: Column(
        children: <Widget>[
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.lg,
                DsSpace.lg,
                110,
              ),
              children: <Widget>[
                // 标题行：文件 + 当前目录计数。
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        l10n(context).home_tab_file,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(width: DsSpace.sm),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          l10n(
                            context,
                          ).home_count_size(sorted.length, _fmt(total)),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: DsColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: DsSpace.md),
                // 顶部命令条：排序 / 新建文件夹 / 多选。
                _buildCommandRow(sorted),
                const SizedBox(height: DsSpace.sm),
                // 面包屑：根 / 子路径，点按回退到该级。
                _buildBreadcrumb(ctl),
                const SizedBox(height: DsSpace.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
                  child: DsSearchField(
                    hint: l10n(context).home_search_files_hint,
                    controller: _search,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: DsSpace.lg),
                if (q.isNotEmpty && sorted.isEmpty)
                  DsEmptyState(
                    icon: Icons.search_off_rounded,
                    title: l10n(context).home_search_no_match_title,
                    message: l10n(
                      context,
                    ).home_search_no_match_message(_search.text.trim()),
                    action: DsButton(
                      label: l10n(context).home_search_clear,
                      icon: Icons.close_rounded,
                      expand: false,
                      tone: DsButtonTone.tonal,
                      onPressed: () => setState(() {
                        _search.clear();
                      }),
                    ),
                  )
                else if (sorted.isEmpty && subFolders.isEmpty)
                  allFiles.isEmpty && _atRoot
                  ? DsEmptyState(
                      icon: Icons.folder_open_rounded,
                      title: l10n(context).home_empty_files_title,
                      message: l10n(context).home_empty_files_message,
                      action: DsButton(
                        label: l10n(context).home_import_files_action,
                        icon: Icons.add_rounded,
                        expand: false,
                        tone: DsButtonTone.tonal,
                        onPressed: _importing ? null : () => _filesImport(),
                      ),
                    )
                  : DsEmptyState(
                      icon: Icons.folder_open_rounded,
                      title: l10n(context).folder_empty_title,
                      message: l10n(context).folder_empty_message,
                      action: DsButton(
                        label: l10n(context).home_import_files_action,
                        icon: Icons.add_rounded,
                        expand: false,
                        tone: DsButtonTone.tonal,
                        onPressed: _importing ? null : () => _filesImport(),
                      ),
                    )
                else ...<Widget>[
                  if (subFolders.isNotEmpty) _buildFolderCard(subFolders, ctl),
                  if (sorted.isNotEmpty) _buildFileCard(sorted),
                  if (sorted.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: DsSpace.xs,
                        vertical: DsSpace.sm,
                      ),
                      child: Text(
                        _atRoot
                            ? l10n(context).home_empty_files_title
                            : l10n(context).folder_no_files,
                        style: TextStyle(
                          fontSize: 13,
                          color: DsColors.textSecondary,
                        ),
                      ),
                    ),
                  Center(
                    child: TextButton.icon(
                      onPressed: _importing ? null : _filesImport,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(
                        _importing
                            ? l10n(context).home_import_in_progress
                            : l10n(context).home_import_files_action,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (_selecting) _buildBatchBar(sorted),
        ],
      ),
    );
  }

  /// 顶部命令条：排序（复用既有排序面板）/ 新建文件夹 / 多选。
  Widget _buildCommandRow(List<Entry> files) {
    return Row(
      children: <Widget>[
        _HeaderActionButton(
          key: const ValueKey<String>('files.header.sort'),
          icon: Icons.sort_rounded,
          label: l10n(context).home_sort_title,
          onPressed: _selecting ? null : () => showSortSheet(context),
        ),
        const SizedBox(width: 4),
        _HeaderActionButton(
          key: const ValueKey<String>('files.header.new_folder'),
          icon: Icons.create_new_folder_outlined,
          label: l10n(context).folder_create,
          onPressed: _selecting || _importing ? null : _createFolder,
        ),
        const SizedBox(width: 4),
        _HeaderActionButton(
          key: const ValueKey<String>('files.header.select'),
          icon: _selecting ? Icons.check_rounded : Icons.check_box_outlined,
          label: _selecting
              ? l10n(context).common_done
              : l10n(context).home_action_multi_select,
          highlighted: _selecting,
          onPressed: _selecting
              ? _exitSelection
              : (files.isEmpty ? null : _enterSelection),
        ),
      ],
    );
  }

  /// 面包屑：根 / 子文件夹路径；点按非当前级回退到该级。
  Widget _buildBreadcrumb(LibraryController ctl) {
    final List<Widget> segments = <Widget>[];
    for (int i = 0; i < _stack.length; i++) {
      final bool current = i == _stack.length - 1;
      final String label = i == 0
          ? l10n(context).folder_crumb_root
          : (ctl.folderById(_stack[i])?.name ??
                l10n(context).folder_crumb_root);
      if (i > 0) {
        segments.add(
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '›',
              style: TextStyle(fontSize: 13, color: DsColors.textTertiary),
            ),
          ),
        );
      }
      segments.add(
        GestureDetector(
          key: ValueKey<String>('files.crumb.$i'),
          behavior: HitTestBehavior.opaque,
          onTap: current ? null : () => _jumpTo(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: current ? FontWeight.w700 : FontWeight.w500,
                color: current ? DsColors.text : DsColors.textSecondary,
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        child: Row(mainAxisSize: MainAxisSize.min, children: segments),
      ),
    );
  }

  /// 文件夹卡片区（在文件之前）。
  Widget _buildFolderCard(List<Folder> folders, LibraryController ctl) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < folders.length; i++) ...<Widget>[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.only(left: 60),
                child: Divider(height: 1),
              ),
            _buildFolderTile(folders[i], ctl),
          ],
        ],
      ),
    );
  }

  /// 文件夹卡：点按进入下一级；长按打开 重命名 / 移动 / 删除 菜单。
  Widget _buildFolderTile(Folder f, LibraryController ctl) {
    final int fileCount = ctl.entriesOfFolder(f.id).length;
    final int subCount = ctl.childFolders(f.id).length;
    return GestureDetector(
      key: ValueKey<String>('files.folder.${f.id}'),
      behavior: HitTestBehavior.translucent,
      onLongPress: _selecting
          ? null
          : () => showFolderActionsSheet(context, ref, f),
      child: DsListTile(
        icon: Icons.folder_rounded,
        iconColor: DsColors.primary,
        iconBg: DsColors.primarySoft,
        title: f.name,
        subtitle: l10n(context).folder_card_counts(fileCount, subCount),
        showChevron: true,
        onTap: _selecting ? null : () => _enterFolder(f.id),
      ),
    );
  }

  /// 文件卡片区（文件夹之后）。
  Widget _buildFileCard(List<Entry> files) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          for (int i = 0; i < files.length; i++) ...<Widget>[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.only(left: 60),
                child: Divider(height: 1),
              ),
            _buildFileTile(files[i]),
          ],
        ],
      ),
    );
  }

  static String _extOf(String name) {
    final int dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  }

  /// 与图片/视频 Tab 同一套 C5 排序（字段 × 方向），共用排序面板设置项。
  List<Entry> _sortFiles(List<Entry> src, AppSettings st) {
    final List<Entry> list = List<Entry>.of(src);
    int compare(Entry a, Entry b) {
      switch (st.sortField) {
        case 'name':
          return a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase());
        case 'size':
          return a.plainSize.compareTo(b.plainSize);
        case 'type':
          return _extOf(a.fileName).compareTo(_extOf(b.fileName));
        default: // date
          return a.takenAt.compareTo(b.takenAt);
      }
    }

    list.sort(
      (Entry a, Entry b) => st.sortDir == 'asc' ? compare(a, b) : -compare(a, b),
    );
    return list;
  }

  /// 底部批量操作条（文件 Tab 版：全选/退出 + 移动到文件夹/移入回收站）。
  Widget _buildBatchBar(List<Entry> files) {
    final int count = _selected.length;
    final bool allSelected =
        files.isNotEmpty && files.every((Entry e) => _selected.contains(e.id));
    return Padding(
      padding: EdgeInsets.only(bottom: dsBottomBarInset(context)),
      child: DsCard(
        radius: DsRadius.lg,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Text(
                  l10n(context).album_selected_count(count),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton(
                  style: _linkStyle,
                  onPressed: _batchBusy || files.isEmpty
                      ? null
                      : () => _toggleSelectAll(files),
                  child: Text(
                    allSelected
                        ? l10n(context).common_deselect_all
                        : l10n(context).common_select_all,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  style: _linkStyle,
                  onPressed: _exitSelection,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.close_rounded, size: 15),
                      const SizedBox(width: 2),
                      Text(
                        l10n(context).common_done,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: <Widget>[
                  _batchAction(
                    icon: Icons.drive_file_move_outline,
                    label: l10n(context).folder_move_to,
                    onPressed: _batchBusy || count == 0
                        ? null
                        : _batchMoveToFolder,
                  ),
                  const SizedBox(width: 8),
                  _batchAction(
                    icon: Icons.delete_outline_rounded,
                    label: l10n(context).home_action_move_to_trash,
                    danger: true,
                    onPressed: _batchBusy || count == 0 ? null : _batchRecycle,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _batchAction({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool danger = false,
  }) {
    final bool enabled = onPressed != null;
    final Color fg = enabled
        ? (danger ? DsColors.danger : DsColors.primary)
        : DsColors.textTertiary.withValues(alpha: 0.7);
    final Color bg = enabled
        ? (danger ? DsColors.dangerSoft : DsColors.primarySoft)
        : DsColors.surfaceAlt;
    return Material(
      color: bg.withValues(alpha: enabled ? 0.85 : 0.55),
      borderRadius: BorderRadius.circular(DsRadius.pill),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(DsRadius.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFileTile(Entry e) {
    final FileTypeVisual visual = fileTypeVisualFor(e.fileName);
    final bool selected = _selected.contains(e.id);
    return DsListTile(
      key: ValueKey<String>('files.entry.${e.id}'),
      icon: visual.icon,
      iconColor: visual.color,
      iconBg: visual.color.withValues(alpha: 0.12),
      title: e.fileName,
      subtitle:
          '${_fmt(e.plainSize)}${e.relPath != null ? ' · ${e.relPath}' : ''}',
      showChevron: !_selecting,
      trailing: _selecting ? _selectionDot(selected) : null,
      onTap: () => _onFileTap(e),
    );
  }

  /// 多选态的选中指示（替代右侧 chevron）。
  Widget _selectionDot(bool selected) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? DsColors.primary : Colors.transparent,
        border: Border.all(
          color: selected ? DsColors.primary : DsColors.outline,
          width: 1.6,
        ),
      ),
      child: selected
          ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
          : null,
    );
  }
}

class _SettingsTab extends ConsumerWidget {
  const _SettingsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 胁迫密码进入的是无句柄、无真实数据的诱饵态：必须换用独立精简设置页，
    // 绝不暴露主密码/胁迫密码/备份恢复/安全日志等真实安全入口。
    if (ref.watch(vaultControllerProvider).isDecoy) {
      return const _DecoySettingsTab();
    }
    final AppSettings st = ref.watch(settingsProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        DsSpace.lg,
        DsSpace.lg,
        DsSpace.lg,
        110,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
          child: Text(
            l10n(context).home_tab_settings,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        DsCard(
          padding: const EdgeInsets.all(DsSpace.lg),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF4FA3FF), DsColors.primary],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.shield_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(context).home_vault_title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      l10n(context).home_vault_desc,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: DsColors.successSoft,
                  borderRadius: BorderRadius.circular(DsRadius.pill),
                ),
                child: Text(
                  l10n(context).home_vault_local_badge,
                  style: TextStyle(
                    fontSize: 12,
                    color: DsColors.success,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        const SecurityScoreCard(),
        const SizedBox(height: DsSpace.lg),
        const MemoryUsageCard(),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: l10n(context).home_settings_section_title,
          children: [
            DsListTile(
              icon: Icons.palette_outlined,
              title: l10n(context).settings_appearance_title,
              subtitle: l10n(
                context,
              ).home_settings_appearance_subtitle(
                st.gridColumns,
                switch (st.themeMode) {
                  'light' => l10n(context).settings_theme_light,
                  'dark' => l10n(context).settings_theme_dark,
                  _ => l10n(context).settings_theme_follow_system,
                },
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AppearanceSettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.shield_outlined,
              title: l10n(context).settings_security_title,
              subtitle: l10n(
                context,
              ).home_settings_security_subtitle(st.autoLockSeconds),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SecuritySettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.play_circle_outline_rounded,
              title: l10n(context).settings_playback_page_title,
              subtitle: l10n(context).home_settings_playback_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PlaybackSettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.folder_outlined,
              title: l10n(context).settings_data_title,
              subtitle: l10n(context).home_settings_data_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DataSettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.verified_user_outlined,
              title: l10n(context).permission_page_title,
              subtitle: l10n(context).home_settings_permissions_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PermissionCenterPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.info_outline_rounded,
              title: l10n(context).settings_about_title,
              subtitle: l10n(
                context,
              ).home_settings_about_subtitle(AboutSettingsPage.appVersion),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AboutSettingsPage(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 诱饵态设置页：与正常保险箱一样包含外观、安全、播放、数据、关于等完整分类，
/// 只隐藏会碰真实凭据/真实数据或暴露真实历史的敏感项（修改主密码、胁迫密码、保险库
/// 备份/恢复、安全日志、伪装壳等）。诱饵库是独立加密库，因此其导入/回收站/存储分析
/// 都使用当前诱饵会话句柄与诱饵目录，正常可用且不会触碰真实库。
class _DecoySettingsTab extends ConsumerWidget {
  const _DecoySettingsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      key: const ValueKey('settings.decoy'),
      padding: const EdgeInsets.fromLTRB(
        DsSpace.lg,
        DsSpace.lg,
        DsSpace.lg,
        110,
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
          child: Text(
            l10n(context).home_tab_settings,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        DsCard(
          padding: const EdgeInsets.all(DsSpace.lg),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF4FA3FF), DsColors.primary],
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.shield_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(context).home_vault_title,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n(context).lock_footer_trust,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: l10n(context).home_settings_section_title,
          children: [
            DsListTile(
              icon: Icons.palette_outlined,
              title: l10n(context).settings_appearance_title,
              subtitle: l10n(
                context,
              ).home_settings_decoy_appearance_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AppearanceSettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.shield_outlined,
              title: l10n(context).settings_security_title,
              subtitle: l10n(context).home_settings_decoy_security_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const SecuritySettingsPage(decoy: true),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.play_circle_outline_rounded,
              title: l10n(context).settings_playback_page_title,
              subtitle: l10n(context).home_settings_decoy_playback_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PlaybackSettingsPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.folder_outlined,
              title: l10n(context).settings_data_title_decoy,
              subtitle: l10n(context).home_settings_decoy_data_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DataSettingsPage(decoy: true),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.verified_user_outlined,
              title: l10n(context).permission_page_title,
              subtitle: l10n(context).home_settings_permissions_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PermissionCenterPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.info_outline_rounded,
              title: l10n(context).settings_about_title,
              subtitle: l10n(
                context,
              ).home_settings_about_subtitle(AboutSettingsPage.appVersion),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const AboutSettingsPage(),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: l10n(context).home_settings_decoy_section_session,
          children: [
            DsListTile(
              key: const ValueKey('decoy.lockNow'),
              icon: Icons.lock_outline_rounded,
              title: l10n(context).settings_lock_now_title,
              subtitle: l10n(context).home_settings_decoy_lock_now_subtitle,
              onTap: () {
                final ScaffoldMessengerState? messenger =
                    ScaffoldMessenger.maybeOf(context);
                messenger?.clearSnackBars();
                messenger?.removeCurrentSnackBar();
                Navigator.of(context)
                    .popUntil((Route<dynamic> route) => route.isFirst);
                ref.read(vaultControllerProvider.notifier).lock();
                ref.read(stageProvider.notifier).go(AppStage.lock);
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// C2 时间轴年份分组头。
class _TimelineYearHeader extends StatelessWidget {
  const _TimelineYearHeader({
    required this.year,
    required this.count,
    required this.first,
  });

  final int year;
  final int count;
  final bool first;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : DsSpace.lg, bottom: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            l10n(context).home_timeline_year(year),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(width: DsSpace.sm),
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text(
              l10n(context).home_count_items(count),
              style: TextStyle(fontSize: 12, color: DsColors.textTertiary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 索引读取/解密失败时的兜底视图：明确告知失败，不能再显示成“空保险箱”
/// 诱导用户导入并覆盖原索引；控制器已拒绝一切写回，原索引保持不变。
class _LibraryLoadErrorView extends StatelessWidget {
  const _LibraryLoadErrorView({required this.state});

  final LibraryState state;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 42, color: DsColors.danger),
            const SizedBox(height: DsSpace.md),
            Text(
              l10n(context).home_index_error_title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: DsColors.text,
              ),
            ),
            const SizedBox(height: DsSpace.sm),
            Text(
              state.error ?? l10n(context).home_index_error_message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: DsColors.textSecondary),
            ),
            const SizedBox(height: DsSpace.md),
            Text(
              l10n(context).home_index_error_hint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, height: 1.5, color: DsColors.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

/// C2 时间轴日期分组头（今天 / 昨天 / M月d日）。
class _TimelineDayHeader extends StatelessWidget {
  const _TimelineDayHeader({
    required this.label,
    required this.count,
    required this.first,
  });

  final String label;
  final int count;
  final bool first;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        top: first ? DsSpace.xs : DsSpace.lg,
        bottom: DsSpace.sm,
      ),
      child: Row(
        children: [
          Container(
            width: 3,
            height: 14,
            decoration: BoxDecoration(
              color: DsColors.primary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(width: DsSpace.sm),
          Text(
            l10n(context).home_count_items(count),
            style: TextStyle(fontSize: 12, color: DsColors.textTertiary),
          ),
        ],
      ),
    );
  }
}
