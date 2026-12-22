import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/biometric_bridge.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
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
          title: Text(
            l10n(context).trash_title,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.all(DsSpace.lg),
          children: <Widget>[
            DsEmptyState(
              icon: Icons.error_outline_rounded,
              title: l10n(context).trash_load_failed_title,
              message:
                  '${lib.error ?? l10n(context).trash_load_failed_fallback}\n'
                  '${l10n(context).trash_load_failed_hint}',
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
        title: Text(
          l10n(context).trash_title,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          if (items.isNotEmpty)
            TextButton(
              onPressed: () => _confirmPurgeAll(context, ref, items),
              child: Text(
                l10n(context).trash_clear,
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
              children: [
                DsEmptyState(
                  icon: Icons.delete_outline_rounded,
                  title: l10n(context).trash_empty_title,
                  message: l10n(context).trash_empty_message,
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
                    l10n(context).trash_stats_line(
                      items.length,
                      days,
                      _fmt(lib.recycledBytes),
                    ),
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
        title: Text(l10n(ctx).trash_purge),
        content: Text(l10n(ctx).trash_purge_message(e.fileName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(ctx).common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              l10n(ctx).trash_purge_confirm,
              style: TextStyle(
                color: DsColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // 生物识别会话内二次确认（D9）：永久删除前验证；取消/失败则不删除。
    if (!await BiometricBridge.instance.confirmSensitive(
      l10n(context).trash_biometric_purge_prompt,
    )) {
      return;
    }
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
                l10n(context).trash_purge_partial_fail(res.failures.length),
              ),
            ),
          );
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(l10n(context).trash_purge_failed(err))),
          );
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
        title: Text(l10n(ctx).trash_clear_confirm_title),
        content: Text(l10n(ctx).trash_clear_confirm_message(items.length)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(ctx).common_cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              l10n(ctx).trash_clear,
              style: TextStyle(
                color: DsColors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // 生物识别会话内二次确认（D9）：清空回收站前验证；取消/失败则不删除。
    if (!await BiometricBridge.instance.confirmSensitive(
      l10n(context).trash_biometric_clear_prompt,
    )) {
      return;
    }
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
                l10n(context).trash_clear_partial_fail(
                  res.failures.length,
                  res.removed,
                ),
              ),
            ),
          );
      }
    } catch (err) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(l10n(context).trash_clear_failed(err))),
          );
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
                  l10n(context).trash_item_meta(
                    daysLeft,
                    fmt(entry.plainSize),
                  ),
                  style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l10n(context).trash_restore,
            onPressed: onRestore,
            icon: const Icon(Icons.restore_rounded, color: DsColors.primary),
          ),
          IconButton(
            tooltip: l10n(context).trash_purge,
            onPressed: onPurge,
            icon: Icon(Icons.delete_forever_outlined, color: DsColors.danger),
          ),
        ],
      ),
    );
  }
}
