import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/media_actions.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';
import '../widgets/async_thumb.dart';
import '../widgets/ds_snack_bar.dart';
import '../widgets/preview_veil.dart';
import 'recycle_page.dart';

/// 查重清理：完全重复（plainSha256 分组）/ 相似图片（pHash 贪心聚类）。
/// 分组身份严格使用 hash 或首条目 id（逐组唯一，避免历史「串组」缺陷）。
///
/// 一键清除重复（设计说明见 docs/19-查重一键清除设计.md）：
/// - 每组按策略保留 1 项（完全重复→最早拍摄/导入时间；相似→最高分辨率），
///   其余一键移入回收站；组内可点「保留这个」改保留项。
/// - 删除链路与逐项删除完全一致（LibraryController.moveToRecycle 软删除进回收站），
///   绝不调用 purge 硬删，不绕过回收站 / 删除密码等既有安全语义。
/// - 相簿内查重同样只作用于本相簿范围（见 build 中 active 过滤）。
class DedupPage extends ConsumerStatefulWidget {
  const DedupPage({super.key, this.albumId, this.albumName});

  /// H3：限定相簿范围查重（按相簿 id 传参，不用名字）。
  final String? albumId;
  final String? albumName;

  @override
  ConsumerState<DedupPage> createState() => _DedupPageState();
}

class _DedupPageState extends ConsumerState<DedupPage> {
  int _mode = 0; // 0 完全重复 1 相似图片

  /// 逐项「将移除」勾选（保留既有单条删除路径，与一键清除并存）。
  final Set<String> _toDelete = <String>{};

  /// 组身份 → 保留项 id（用户点「保留这个」或策略默认）。
  final Map<String, String> _keepers = <String, String>{};

  /// 参与一键清除的组（组头勾选，默认全选；「全选组/取消」行可批量切换）。
  final Set<String> _selectedGroups = <String>{};

  /// 已完成默认初始化（预填勾选 + 默认保留项）的组，避免每次 build 覆盖用户操作。
  final Set<String> _knownGroups = <String>{};

  bool _hashing = false;
  int _hashTotal = 0;
  int _hashDone = 0;
  bool _clearing = false;

  /// 组身份：模式前缀 + 组内 id 升序拼接（逐组唯一、数据变化后自然失效）。
  String _identity(List<Entry> g) {
    final List<String> ids = g.map((Entry e) => e.id).toList()..sort();
    return '$_mode:${ids.join('|')}';
  }

  /// 切换查重模式时重置全部组级选择状态。
  void _resetGroupState() {
    _toDelete.clear();
    _keepers.clear();
    _selectedGroups.clear();
    _knownGroups.clear();
  }

  List<Entry> _activeOf(LibraryState lib) => widget.albumId == null
      ? lib.active
      : lib.active
            .where((Entry e) => e.albumIds.contains(widget.albumId))
            .toList();

  List<List<Entry>> _groupsOf(List<Entry> active) => _mode == 0
      ? groupExactDuplicates(active)
      : groupSimilarImages(active);

  /// 组的当前保留项：用户切换过且仍有效则用之，否则按策略计算并缓存。
  Entry _keeperFor(List<Entry> g, String id) {
    final String? kept = _keepers[id];
    if (kept != null) {
      for (final Entry e in g) {
        if (e.id == kept) return e;
      }
    }
    final Entry keeper = _mode == 0 ? pickExactKeeper(g) : pickSimilarKeeper(g);
    _keepers[id] = keeper.id;
    return keeper;
  }

  /// build 中同步组状态：清理失效 id、给新组预填默认保留项与「将移除」勾选。
  /// （与既有 `_toDelete.removeWhere` 同模式：只改内存字段，不触发 setState。）
  void _syncGroups(List<List<Entry>> groups, Set<String> validIds) {
    _toDelete.removeWhere((String id) => !validIds.contains(id));
    final Set<String> live = groups.map(_identity).toSet();
    _keepers.removeWhere((String k, String v) => !live.contains(k));
    _selectedGroups.removeWhere((String k) => !live.contains(k));
    _knownGroups.removeWhere((String k) => !live.contains(k));
    for (final List<Entry> g in groups) {
      final String id = _identity(g);
      final Entry keeper = _keeperFor(g, id);
      if (_knownGroups.add(id)) {
        // 新组：默认参与一键清除，除保留项外全部预填「将移除」
        // （顶部文案「已默认勾选每组除保留项外的条目」在此真实生效）。
        _selectedGroups.add(id);
        for (final Entry e in g) {
          if (e.id != keeper.id) _toDelete.add(e.id);
        }
      }
    }
  }

  /// 为相似图片补算 pHash：带进度反馈（每 4 项让出事件循环刷新一次）。
  Future<void> _ensureSimilarHashes() async {
    if (_hashing) return;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final List<Entry> imgs = lib.current.active
        .where(
          (Entry e) =>
              (widget.albumId == null || e.albumIds.contains(widget.albumId)) &&
              e.kind == EntryKind.image &&
              e.phash == null,
        )
        .toList();
    if (imgs.isEmpty) return; // 全部已有指纹：无需进度，也无需写库
    _hashTotal = imgs.length;
    _hashDone = 0;
    _hashing = true;
    if (mounted) setState(() {});
    final Map<String, String> hashes = <String, String>{};
    for (final Entry e in imgs) {
      final String? h = computePhash(lib.readThumb(e));
      if (h != null) hashes[e.id] = h;
      _hashDone++;
      if (_hashDone % 4 == 0) {
        if (mounted) setState(() {});
        await Future<void>.delayed(Duration.zero);
      }
    }
    if (hashes.isNotEmpty) await lib.setPhashBatch(hashes);
    _hashing = false;
    if (mounted) setState(() {});
  }

  /// 切换单组「参与一键清除」。
  void _toggleGroup(String id, bool selected) {
    setState(() {
      if (selected) {
        _selectedGroups.add(id);
      } else {
        _selectedGroups.remove(id);
      }
    });
  }

  /// 全选 / 清空参与一键清除的组。
  void _setAllGroups(List<List<Entry>> groups, bool selected) {
    setState(() {
      if (selected) {
        for (final List<Entry> g in groups) {
          _selectedGroups.add(_identity(g));
        }
      } else {
        _selectedGroups.clear();
      }
    });
  }

  /// 单组内切换保留项：新保留项取消勾选，组内其余项全部勾为「将移除」。
  void _setKeeper(List<Entry> g, Entry e) {
    setState(() {
      _keepers[_identity(g)] = e.id;
      for (final Entry x in g) {
        if (x.id == e.id) {
          _toDelete.remove(x.id);
        } else {
          _toDelete.add(x.id);
        }
      }
    });
  }

  /// 一键清除的移除条目数（仅统计参与的组，每组除保留项外全部）。
  int _bulkCount(List<List<Entry>> groups) {
    int n = 0;
    for (final List<Entry> g in groups) {
      if (_selectedGroups.contains(_identity(g))) n += g.length - 1;
    }
    return n;
  }

  /// 一键清除：确认对话（数量 / 保留策略 / 回收站可恢复）→ 移入回收站 →
  /// SnackBar 结果 + 跳转回收站入口。删除链路与逐项删除完全一致（moveToRecycle）。
  Future<void> _bulkClear(List<List<Entry>> groups) async {
    final List<String> ids = <String>[];
    int groupCount = 0;
    for (final List<Entry> g in groups) {
      final String id = _identity(g);
      if (!_selectedGroups.contains(id)) continue;
      groupCount++;
      final Entry keeper = _keeperFor(g, id);
      ids.addAll(bulkClearTargets(g, keeper).map((Entry e) => e.id));
    }
    if (ids.isEmpty || _clearing) return;
    final int retentionDays = ref.read(settingsProvider).recycleRetentionDays;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState nav = Navigator.of(context);
    final String strategy = _mode == 0
        ? l10n(context).dedup_bulk_strategy_exact
        : l10n(context).dedup_bulk_strategy_similar;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(l10n(ctx).dedup_bulk_confirm_title),
        content: Text(
          l10n(ctx).dedup_bulk_confirm_body(
            ids.length,
            retentionDays,
            groupCount,
            strategy,
          ) +
              (widget.albumId == null
                  ? ''
                  : '\n\n${l10n(ctx).dedup_bulk_confirm_album_only}'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(ctx).common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              l10n(ctx).trash_move_to,
              style: TextStyle(
                color: DsColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _clearing = true);
    try {
      await ref.read(libraryProvider.notifier).moveToRecycle(ids);
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
    if (!mounted) return;
    messenger.showSnackBar(
      buildDsSnackBar(
        message: l10n(context).dedup_bulk_done_snack(ids.length),
        action: SnackBarAction(
          label: l10n(context).trash_view,
          onPressed: () => nav.push(
            MaterialPageRoute<void>(builder: (_) => const RecyclePage()),
          ),
        ),
      ),
    );
  }

  /// 既有逐项删除（软删除进回收站），保持原语义并补跳转回收站入口。
  Future<void> _deleteSelected() async {
    final List<String> ids = _toDelete.toList();
    if (ids.isEmpty) return;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState nav = Navigator.of(context);
    await ref.read(libraryProvider.notifier).moveToRecycle(ids);
    if (!mounted) return;
    setState(() => _toDelete.clear());
    messenger.showSnackBar(
      buildDsSnackBar(
        message: l10n(context).dedup_delete_done_snack(ids.length),
        action: SnackBarAction(
          label: l10n(context).trash_view,
          onPressed: () => nav.push(
            MaterialPageRoute<void>(builder: (_) => const RecyclePage()),
          ),
        ),
      ),
    );
  }

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

  /// 条目时间展示（沿用保留策略口径：拍摄时间优先，否则导入时间）。
  String _fmtTime(Entry e) {
    final int t = entryEffectiveTime(e);
    if (t <= 0) return '';
    final DateTime d = DateTime.fromMillisecondsSinceEpoch(t);
    String two(int n) => n.toString().padLeft(2, '0');
    return ' · ${d.year}-${two(d.month)}-${two(d.day)}';
  }

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    // 查重页缩略图与网格/相簿一致，跟随当前预览遮挡档位（含 legacy blurPreviews 回退）。
    final PreviewVeilMode veil = previewVeilModeFrom(
      ref.watch(settingsProvider.select((s) => s.previewVeilMode)),
      ref.watch(settingsProvider.select((s) => s.blurPreviews)),
    );
    final List<Entry> active = _activeOf(lib);
    final List<List<Entry>> groups = _groupsOf(active);
    // 清理失效选择并为新组做默认初始化（条目可能已被删除）。
    final Set<String> validIds = active.map((Entry e) => e.id).toSet();
    _syncGroups(groups, validIds);
    final int bulkN = _bulkCount(groups);
    final int participating = groups
        .where((List<Entry> g) => _selectedGroups.contains(_identity(g)))
        .length;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.albumId == null
              ? l10n(context).dedup_title
              : l10n(context).dedup_album_title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.sm,
          DsSpace.lg,
          120,
        ),
        children: [
          Row(
            children: [
              DsFilterChip(
                label: l10n(context).dedup_mode_exact,
                selected: _mode == 0,
                onTap: () => setState(() {
                  _mode = 0;
                  _resetGroupState();
                }),
              ),
              const SizedBox(width: DsSpace.sm),
              DsFilterChip(
                label: l10n(context).dedup_mode_similar,
                selected: _mode == 1,
                onTap: () {
                  setState(() {
                    _mode = 1;
                    _resetGroupState();
                  });
                  _ensureSimilarHashes();
                },
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  widget.albumId == null
                      ? l10n(context).dedup_scope_library
                      : l10n(context)
                            .dedup_scope_album(widget.albumName ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpace.md),
          // 保留策略说明（用户可见文案，与确认对话口径一致）。
          DsCard(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.md,
              vertical: 10,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: DsColors.primary,
                ),
                const SizedBox(width: DsSpace.sm),
                Expanded(
                  child: Text(
                    _mode == 0
                        ? l10n(context).dedup_strategy_exact
                        : l10n(context).dedup_strategy_similar,
                    style: TextStyle(
                      fontSize: 12,
                      color: DsColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.md),
          if (_mode == 1 && _hashing)
            Padding(
              padding: const EdgeInsets.all(DsSpace.xl),
              child: Center(
                child: Column(
                  children: [
                    CircularProgressIndicator(
                      value: _hashTotal > 0 ? _hashDone / _hashTotal : null,
                    ),
                    const SizedBox(height: DsSpace.md),
                    Text(
                      l10n(context).dedup_hash_progress(
                        _hashDone,
                        _hashTotal,
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: DsSpace.xs),
                    Text(
                      l10n(context).dedup_hash_hint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: DsColors.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else if (groups.isEmpty)
            DsEmptyState(
              icon: Icons.cleaning_services_outlined,
              title: _mode == 0
                  ? l10n(context).dedup_empty_exact_title
                  : l10n(context).dedup_empty_similar_title,
              message: _mode == 0
                  ? l10n(context).dedup_empty_exact_message
                  : l10n(context).dedup_empty_similar_message,
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(
                left: DsSpace.xs,
                bottom: DsSpace.sm,
              ),
              child: Text(
                l10n(context).dedup_groups_found(groups.length),
                style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
              ),
            ),
            // 选择性操作：全选组 / 清空组，与一键清除并存（可只清部分组）。
            Padding(
              padding: const EdgeInsets.only(
                left: DsSpace.xs,
                right: DsSpace.xs,
                bottom: DsSpace.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n(context).dedup_groups_selected(
                        participating,
                        groups.length,
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: DsColors.primary,
                    ),
                    onPressed: () => _setAllGroups(groups, true),
                    child: Text(
                      l10n(context).dedup_select_all_groups,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: DsColors.primary,
                    ),
                    onPressed: () => _setAllGroups(groups, false),
                    child: Text(
                      l10n(context).dedup_clear_groups,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            for (int gi = 0; gi < groups.length; gi++) ...[
              Builder(
                builder: (BuildContext context) {
                  final List<Entry> g = groups[gi];
                  final String id = _identity(g);
                  return _GroupCard(
                    groupNo: gi + 1,
                    groupKey: id,
                    items: g,
                    keeperId: _keeperFor(g, id).id,
                    participating: _selectedGroups.contains(id),
                    strategyLabel: _mode == 0
                        ? l10n(context).dedup_strategy_label_exact
                        : l10n(context).dedup_strategy_label_similar,
                    toDelete: _toDelete,
                    fmt: _fmt,
                    fmtTime: _fmtTime,
                    veil: veil,
                    onToggleItem: (Entry e, bool checked) => setState(() {
                      if (checked) {
                        _toDelete.add(e.id);
                      } else {
                        _toDelete.remove(e.id);
                      }
                    }),
                    onToggleParticipating: _toggleGroup,
                    onSetKeeper: _setKeeper,
                  );
                },
              ),
              const SizedBox(height: DsSpace.md),
            ],
          ],
        ],
      ),
      bottomNavigationBar: groups.isEmpty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.sm,
                DsSpace.lg,
                DsSpace.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: DsButton(
                      label: bulkN == 0
                          ? l10n(context).dedup_bulk_none
                          : l10n(context).dedup_bulk_button(bulkN),
                      icon: Icons.cleaning_services_outlined,
                      tone: DsButtonTone.danger,
                      loading: _clearing,
                      onPressed: bulkN == 0 || _clearing
                          ? null
                          : () => _bulkClear(groups),
                    ),
                  ),
                  const SizedBox(width: DsSpace.sm),
                  Expanded(
                    child: DsButton(
                      label: l10n(context)
                          .dedup_delete_selected_button(_toDelete.length),
                      icon: Icons.delete_outline_rounded,
                      tone: DsButtonTone.danger,
                      onPressed: _toDelete.isEmpty || _clearing
                          ? null
                          : _deleteSelected,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

/// 查重组卡片：组头（参与勾选 + 策略说明）+ 组内项缩略图并排可视化对比。
class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.groupNo,
    required this.groupKey,
    required this.items,
    required this.keeperId,
    required this.participating,
    required this.strategyLabel,
    required this.toDelete,
    required this.fmt,
    required this.fmtTime,
    required this.veil,
    required this.onToggleItem,
    required this.onToggleParticipating,
    required this.onSetKeeper,
  });

  final int groupNo;
  final String groupKey;
  final List<Entry> items;

  /// 当前保留项 id（绿色边框 + 「保留」徽标，视觉上明确默认保留谁）。
  final String keeperId;
  final bool participating;
  final String strategyLabel;
  final Set<String> toDelete;
  final String Function(int) fmt;
  final String Function(Entry) fmtTime;
  final PreviewVeilMode veil;
  final void Function(Entry, bool) onToggleItem;
  final void Function(String, bool) onToggleParticipating;
  final void Function(List<Entry>, Entry) onSetKeeper;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, DsSpace.md, 0),
            child: Row(
              children: [
                Checkbox(
                  value: participating,
                  activeColor: DsColors.primary,
                  onChanged: (bool? v) =>
                      onToggleParticipating(groupKey, v ?? false),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n(context)
                            .dedup_group_header(items.length, groupNo),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l10n(context).dedup_group_strategy_line(
                          items.length - 1,
                          strategyLabel,
                        ),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(DsSpace.md),
            child: Wrap(
              spacing: DsSpace.md,
              runSpacing: DsSpace.md,
              children: <Widget>[
                for (final Entry e in items)
                  _ItemCell(
                    key: ValueKey('$groupKey-${e.id}'),
                    entry: e,
                    isKeeper: e.id == keeperId,
                    toRemove: toDelete.contains(e.id),
                    fmt: fmt,
                    fmtTime: fmtTime,
                    veil: veil,
                    onToggle: onToggleItem,
                    onSetKeeper: () => onSetKeeper(items, e),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 组内单条：缩略图并排格。保留项绿色高亮，将移除项红色边框 + 勾选；
/// 非保留项提供「保留这个」点选切换。
class _ItemCell extends StatelessWidget {
  const _ItemCell({
    super.key,
    required this.entry,
    required this.isKeeper,
    required this.toRemove,
    required this.fmt,
    required this.fmtTime,
    required this.veil,
    required this.onToggle,
    required this.onSetKeeper,
  });

  final Entry entry;
  final bool isKeeper;
  final bool toRemove;
  final String Function(int) fmt;
  final String Function(Entry) fmtTime;
  final PreviewVeilMode veil;
  final void Function(Entry, bool) onToggle;
  final VoidCallback onSetKeeper;

  @override
  Widget build(BuildContext context) {
    final Color border = isKeeper
        ? DsColors.success
        : toRemove
        ? DsColors.danger
        : DsColors.outline;
    return Container(
      width: 112,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: isKeeper ? DsColors.successSoft : DsColors.surfaceAlt,
        borderRadius: BorderRadius.circular(DsRadius.sm),
        border: Border.all(
          color: border,
          width: isKeeper || toRemove ? 1.5 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 46,
              height: 46,
              // 统一走 CbxThumb → PreviewVeiledImage：异步读缩略图 +
              // 按当前预览遮挡档位渲染，禁止裸显清晰缩略图。
              child: CbxThumb(
                key: ValueKey('thumb-${entry.id}'),
                entry: entry,
                veil: veil,
                fit: BoxFit.cover,
                placeholder: Container(
                  color: DsColors.surfaceAlt,
                  child: Icon(
                    Icons.insert_drive_file_outlined,
                    color: DsColors.textTertiary,
                    size: 20,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            entry.fileName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            '${fmt(entry.plainSize)}${fmtTime(entry)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10.5, color: DsColors.textSecondary),
          ),
          const SizedBox(height: 4),
          if (isKeeper)
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle_rounded, size: 14, color: DsColors.success),
                const SizedBox(width: 4),
                Text(
                  l10n(context).dedup_keeper_badge,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: DsColors.success,
                  ),
                ),
              ],
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 32,
                  height: 32,
                  child: Checkbox(
                    value: toRemove,
                    activeColor: DsColors.danger,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onChanged: (bool? v) => onToggle(entry, v ?? false),
                  ),
                ),
                Text(
                  l10n(context).dedup_to_remove,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: DsColors.danger,
                  ),
                ),
              ],
            ),
          if (!isKeeper)
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: DsColors.primary,
              ),
              onPressed: onSetKeeper,
              child: Text(
                l10n(context).dedup_keep_this,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}
