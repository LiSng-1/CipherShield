import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/media_actions.dart';
import '../../data/models.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';

/// 查重清理：完全重复（plainSha256 分组）/ 相似图片（pHash 贪心聚类）。
/// 分组身份严格使用 hash 或首条目 id（逐组唯一，避免历史「串组」缺陷）。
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
  final Set<String> _toDelete = <String>{};
  bool _computed = false;
  bool _hashing = false;

  Future<void> _ensureSimilarHashes() async {
    if (_computed || _hashing) return;
    _hashing = true;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final List<Entry> imgs = lib.current.active
        .where(
          (e) =>
              (widget.albumId == null || e.albumIds.contains(widget.albumId)) &&
              e.kind == EntryKind.image &&
              e.phash == null,
        )
        .toList();
    final Map<String, String> hashes = <String, String>{};
    for (final Entry e in imgs) {
      final String? h = computePhash(lib.readThumb(e));
      if (h != null) hashes[e.id] = h;
    }
    await lib.setPhashBatch(hashes);
    _hashing = false;
    _computed = true;
    if (mounted) setState(() {});
  }

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    final List<Entry> active = widget.albumId == null
        ? lib.active
        : lib.active.where((e) => e.albumIds.contains(widget.albumId)).toList();
    final List<List<Entry>> groups = _mode == 0
        ? groupExactDuplicates(active)
        : groupSimilarImages(active);
    // 清理失效选择（条目可能已被删除）
    final Set<String> validIds = active.map((e) => e.id).toSet();
    _toDelete.removeWhere((id) => !validIds.contains(id));

    return Scaffold(
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.albumId == null ? '查重清理' : '相簿内查重',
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
                label: '完全重复',
                selected: _mode == 0,
                onTap: () => setState(() {
                  _mode = 0;
                  _toDelete.clear();
                }),
              ),
              const SizedBox(width: DsSpace.sm),
              DsFilterChip(
                label: '相似图片',
                selected: _mode == 1,
                onTap: () {
                  setState(() {
                    _mode = 1;
                    _toDelete.clear();
                  });
                  _ensureSimilarHashes();
                },
              ),
              const Spacer(),
              Flexible(
                child: Text(
                  widget.albumId == null
                      ? '全库范围'
                      : '相簿：${widget.albumName ?? ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: DsSpace.lg),
          if (_mode == 1 && _hashing)
            const Padding(
              padding: EdgeInsets.all(DsSpace.xl),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (groups.isEmpty)
            DsEmptyState(
              icon: Icons.cleaning_services_outlined,
              title: _mode == 0 ? '没有完全重复的条目' : '没有相似的图片',
              message: _mode == 0
                  ? '按文件内容 SHA-256 分组，内容字节完全相同的条目才会出现在这里。'
                  : '基于感知哈希（pHash，汉明距离 ≤ 12）聚类，相似图片会归入同一组。',
            )
          else ...[
            Padding(
              padding: const EdgeInsets.only(
                left: DsSpace.xs,
                bottom: DsSpace.sm,
              ),
              child: Text(
                '发现 ${groups.length} 组，已默认勾选每组除保留项外的条目',
                style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
              ),
            ),
            for (int gi = 0; gi < groups.length; gi++) ...[
              _GroupCard(
                groupKey: 'g$gi',
                items: groups[gi],
                toDelete: _toDelete,
                fmt: _fmt,
                thumbOf: (Entry e) =>
                    ref.read(libraryProvider.notifier).readThumb(e),
                onToggle: (Entry e, bool checked) => setState(() {
                  if (checked) {
                    _toDelete.add(e.id);
                  } else {
                    _toDelete.remove(e.id);
                  }
                }),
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
              child: DsButton(
                label: _toDelete.isEmpty
                    ? '未选择要删除的条目'
                    : '删除所选 ${_toDelete.length} 项（移入回收站）',
                icon: Icons.delete_outline_rounded,
                tone: DsButtonTone.danger,
                onPressed: _toDelete.isEmpty
                    ? null
                    : () async {
                        final List<String> ids = _toDelete.toList();
                        final ScaffoldMessengerState messenger =
                            ScaffoldMessenger.of(context);
                        await ref
                            .read(libraryProvider.notifier)
                            .moveToRecycle(ids);
                        if (!mounted) return;
                        setState(() {
                          _toDelete.clear();
                          _computed = false;
                        });
                        messenger.showSnackBar(
                          SnackBar(content: Text('已移入回收站 ${ids.length} 项')),
                        );
                      },
              ),
            ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.groupKey,
    required this.items,
    required this.toDelete,
    required this.fmt,
    required this.thumbOf,
    required this.onToggle,
  });

  final String groupKey;
  final List<Entry> items;
  final Set<String> toDelete;
  final String Function(int) fmt;
  final Uint8List? Function(Entry) thumbOf;
  final void Function(Entry, bool) onToggle;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (int i = 0; i < items.length; i++) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.only(left: 60),
                child: Divider(height: 1),
              ),
            Builder(
              builder: (context) {
                final Entry e = items[i];
                final bool del = toDelete.contains(e.id);
                final Uint8List? th = thumbOf(e);
                return InkWell(
                  onTap: () => onToggle(e, !del),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: DsSpace.md,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Checkbox(
                          value: del,
                          activeColor: DsColors.danger,
                          onChanged: (v) => onToggle(e, v ?? false),
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: SizedBox(
                            width: 46,
                            height: 46,
                            child: th != null
                                ? Image.memory(
                                    th,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    key: ValueKey('$groupKey-${e.id}'),
                                  )
                                : Container(
                                    color: DsColors.surfaceAlt,
                                    child: Icon(
                                      Icons.insert_drive_file_outlined,
                                      color: DsColors.textTertiary,
                                      size: 20,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: DsSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${fmt(e.plainSize)}${e.favorite ? ' · 已收藏（默认保留）' : ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: DsColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          del ? '删除' : '保留',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: del ? DsColors.danger : DsColors.success,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
