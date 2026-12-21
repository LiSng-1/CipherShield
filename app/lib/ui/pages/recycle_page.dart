import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/biometric_bridge.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../ds/ds_card.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';
import '../widgets/async_thumb.dart';
import '../widgets/preview_veil.dart';

/// 回收站：保留期倒计时 + 恢复 + 彻底删除（密文对象/缩略图三遍覆写后删除）。
class RecyclePage extends ConsumerWidget {
  const RecyclePage({super.key});

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(1)} MB';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LibraryState lib = ref.watch(libraryProvider);
    if (lib.loadFailed) {
      return Scaffold(
        appBar: AppBar(
          backgroundColor: DsColors.bg,
          surfaceTintColor: Colors.transparent,
          title: const Text(
            '回收站',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(DsSpace.lg),
          children: <Widget>[
            DsEmptyState(
              icon: Icons.error_outline_rounded,
              title: '索引读取失败',
              message:
                  '${lib.error ?? '索引文件无法解密或已损坏。'}\n'
                  '已保护原始索引不被覆盖，请重新解锁重试或从备份恢复。',
            ),
          ],
        ),
      );
    }
    final int days = ref.watch(
      settingsProvider.select((s) => s.recycleRetentionDays),
    );
    final PreviewVeilMode veil = previewVeilModeFrom(
      ref.watch(settingsProvider.select((s) => s.previewVeilMode)),
      ref.watch(settingsProvider.select((s) => s.blurPreviews)),
    );
    final List<Entry> items = lib.recycled;
    final int now = DateTime.now().millisecondsSinceEpoch;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '回收站',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: () => _confirmPurgeAll(context, ref, items),
              child: Text(
                '清空',
                style: TextStyle(
                  color: DsColors.danger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
      body: items.isEmpty
          ? ListView(
              padding: const EdgeInsets.all(DsSpace.lg),
              children: const [
                DsEmptyState(
                  icon: Icons.delete_outline_rounded,
                  title: '回收站是空的',
                  message: '移入回收站的内容会保留一段时间，到期后下次解锁时自动彻底清理；也可以在这里手动恢复或彻底删除。',
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.sm,
                DsSpace.lg,
                DsSpace.xxl,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(
                    left: DsSpace.xs,
                    bottom: DsSpace.sm,
                  ),
                  child: Text(
                    '${items.length} 项 · ${_fmt(lib.recycledBytes)} · 保留 $days 天 · 覆写删除（3 遍）',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                    ),
                  ),
                ),
                for (final Entry e in items) ...[
                  _RecycleTile(
                    entry: e,
                    daysLeft:
                        ((e.recycledAt! + days * 86400000 - now) / 86400000)
                            .ceil()
                            .clamp(0, days),
                    fmt: _fmt,
                    veil: veil,
                    onRestore: () => ref.read(libraryProvider.notifier).restore(
                      <String>[e.id],
                    ),
                    onPurge: () => _confirmPurge(context, ref, e),
                  ),
                  const SizedBox(height: DsSpace.md),
                ],
              ],
            ),
    );
  }

  Future<void> _confirmPurge(
    BuildContext context,
    WidgetRef ref,
    Entry e,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('彻底删除'),
        content: Text(
          '「${e.fileName}」将被永久删除：先从索引移除并落盘，再对密文对象与缩略图做 3 遍覆写'
          '（随机→零→随机）后删除，无法恢复。\n\n'
          '说明：Android 闪存磨损均衡下覆写为 best-effort，但普通数据恢复工具无法再取回完整文件。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              '永久删除',
              style: TextStyle(
                color: DsColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // 生物识别会话内二次确认（D9）：永久删除前验证；取消/失败则不删除。
    if (!await BiometricBridge.instance.confirmSensitive('确认永久删除该内容？')) return;
    try {
      final LibraryPurgeResult res = await ref
          .read(libraryProvider.notifier)
          .purge(<String>[e.id]);
      if (!res.ok && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '已从索引移除，但安全覆写失败 ${res.failures.length} 项；'
                '请重试彻底删除。',
              ),
            ),
          );
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('彻底删除失败：$err')));
      }
    }
  }

  Future<void> _confirmPurgeAll(
    BuildContext context,
    WidgetRef ref,
    List<Entry> items,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空回收站'),
        content: Text(
          '将永久删除 ${items.length} 项内容：先从索引移除并落盘，再对密文对象/缩略图做 3 遍覆写'
          '（随机→零→随机）后删除，无法恢复。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              '清空',
              style: TextStyle(
                color: DsColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // 生物识别会话内二次确认（D9）：清空回收站前验证；取消/失败则不删除。
    if (!await BiometricBridge.instance.confirmSensitive('确认清空回收站？')) return;
    try {
      final LibraryPurgeResult res = await ref
          .read(libraryProvider.notifier)
          .purge(items.map((e) => e.id).toList());
      if (!res.ok && context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                '已从索引移除 ${res.removed} 项，但安全覆写失败 ${res.failures.length} 项；'
                '请重试彻底删除。',
              ),
            ),
          );
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('清空回收站失败：$err')));
      }
    }
  }
}

class _RecycleTile extends StatelessWidget {
  const _RecycleTile({
    required this.entry,
    required this.daysLeft,
    required this.fmt,
    required this.veil,
    required this.onRestore,
    required this.onPurge,
  });

  final Entry entry;
  final int daysLeft;
  final String Function(int) fmt;
  final PreviewVeilMode veil;
  final VoidCallback onRestore;
  final VoidCallback onPurge;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.md),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 56,
              height: 56,
              child: ColoredBox(
                color: DsColors.surfaceAlt,
                child: CbxThumb(
                  entry: entry,
                  veil: veil,
                  placeholder: Icon(switch (entry.kind) {
                    EntryKind.image => Icons.image_outlined,
                    EntryKind.video => Icons.movie_outlined,
                    EntryKind.file => Icons.insert_drive_file_outlined,
                  }, color: DsColors.textTertiary),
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
                  entry.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${fmt(entry.plainSize)} · 剩余 $daysLeft 天',
                  style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '恢复',
            onPressed: onRestore,
            icon: const Icon(Icons.restore_rounded, color: DsColors.primary),
          ),
          IconButton(
            tooltip: '彻底删除',
            onPressed: onPurge,
            icon: Icon(Icons.delete_forever_outlined, color: DsColors.danger),
          ),
        ],
      ),
    );
  }
}
