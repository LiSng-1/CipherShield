import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';

/// 通用文本输入弹窗（系统输入法）。
Future<String?> showTextPromptDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String? confirmLabel,
}) async {
  final String? result = await showDialog<String>(
    context: context,
    builder: (_) => _TextPromptDialog(
      title: title,
      initial: initial,
      hint: hint,
      confirmLabel: confirmLabel ?? l10n(context).common_save,
    ),
  );
  final String trimmed = result?.trim() ?? '';
  return trimmed.isEmpty ? null : trimmed;
}

/// 自行持有 TextEditingController 生命周期（弹窗退场动画期间不会提前 dispose）。
class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.confirmLabel,
  });
  final String title;
  final String initial;
  final String hint;
  final String confirmLabel;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.initial.length,
        );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: g.GlassTextField(
        controller: _ctrl,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        placeholder: widget.hint,
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n(context).common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: Text(
            widget.confirmLabel,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

/// 新建相簿（输入名字；可同时把 [entryIds] 移入）。返回新相簿。
Future<Album?> showCreateAlbumDialog(
  BuildContext context,
  WidgetRef ref, {
  List<String> entryIds = const <String>[],
}) async {
  final String? name = await showTextPromptDialog(
    context,
    title: l10n(context).album_create,
    hint: l10n(context).album_name_hint,
    confirmLabel: l10n(context).album_create_action,
  );
  if (name == null) return null;
  final Album album = await ref
      .read(libraryProvider.notifier)
      .createAlbum(name, addEntryIds: entryIds);
  return album;
}

/// 重命名相簿（id 不变，不断链）。
Future<void> showRenameAlbumDialog(
  BuildContext context,
  WidgetRef ref,
  Album album,
) async {
  final String? name = await showTextPromptDialog(
    context,
    title: l10n(context).album_rename_title,
    initial: album.name,
    hint: l10n(context).album_name_hint,
  );
  if (name == null) return;
  await ref.read(libraryProvider.notifier).renameAlbum(album.id, name);
}

/// D4 移动弹窗：输入新名即建册并移入；列出已有相簿点选移入；
/// 当前册内（传入 [currentAlbumId]）显示「从「X」移除」。
Future<void> showMoveToAlbumSheet(
  BuildContext context,
  WidgetRef ref,
  List<Entry> entries, {
  String? currentAlbumId,
}) async {
  if (entries.isEmpty) return;
  final List<String> ids = entries.map((e) => e.id).toList();
  final TextEditingController ctrl = TextEditingController();

  await showDsSheet<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final LibraryState lib = ref.watch(libraryProvider);
        final LibraryController ctl = ref.read(libraryProvider.notifier);
        final List<Album> albums = ctl.sortedAlbums;
        final Album? current = currentAlbumId == null
            ? null
            : albums.where((a) => a.id == currentAlbumId).firstOrNull;

        Future<void> closeWith(String msg) async {
          Navigator.of(ctx).pop();
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(SnackBar(content: Text(msg)));
          }
        }

        return Padding(
          padding: EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.md,
            DsSpace.lg,
            DsSpace.xl + MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                child: Row(
                  children: [
                    Text(
                      l10n(ctx).album_add_to_title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      l10n(ctx).album_selected_count(entries.length),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: DsSpace.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: g.GlassTextField(
                        controller: ctrl,
                        autocorrect: false,
                        enableSuggestions: false,
                        onChanged: (_) => setSheetState(() {}),
                        placeholder: l10n(ctx).album_new_name_hint,
                      ),
                    ),
                    const SizedBox(width: DsSpace.sm),
                    DsButton(
                      label: l10n(ctx).album_create_and_move,
                      expand: false,
                      onPressed: ctrl.text.trim().isEmpty
                          ? null
                          : () async {
                              final String name = ctrl.text.trim();
                              await ctl.moveEntriesToNewAlbum(name, ids);
                              if (!ctx.mounted) return;
                              await closeWith(
                                l10n(ctx).album_created_moved_snack(
                                  ids.length,
                                  name,
                                ),
                              );
                            },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: DsSpace.md),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final Album a in albums)
                        if (a.id != currentAlbumId)
                          DsListTile(
                            icon: Icons.photo_album_outlined,
                            title: a.name,
                            subtitle: l10n(ctx).album_item_count(
                              lib.active
                                  .where((e) => e.albumIds.contains(a.id))
                                  .length,
                            ),
                            onTap: () async {
                              await ctl.addToAlbum(a.id, ids);
                              if (!ctx.mounted) return;
                              await closeWith(
                                l10n(ctx).album_moved_into_snack(a.name),
                              );
                            },
                          ),
                      if (current != null)
                        DsListTile(
                          icon: Icons.remove_circle_outline_rounded,
                          iconColor: DsColors.danger,
                          iconBg: DsColors.dangerSoft,
                          title: l10n(ctx)
                              .album_remove_from_named(current.name),
                          subtitle: l10n(ctx).album_remove_from_named_subtitle,
                          showChevron: false,
                          onTap: () async {
                            await ctl.removeFromAlbum(current.id, ids);
                            if (!ctx.mounted) return;
                            await closeWith(
                              l10n(ctx)
                                  .album_removed_from_named_snack(current.name),
                            );
                          },
                        ),
                      if (albums.isEmpty && current == null)
                        Padding(
                          padding: EdgeInsets.all(DsSpace.lg),
                          child: Text(
                            l10n(ctx).album_move_sheet_empty,
                            style: TextStyle(
                              fontSize: 13,
                              color: DsColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
  ctrl.dispose();
}

/// 删除相簿确认（只解绑，不删内容）。
Future<bool> confirmDeleteAlbum(
  BuildContext context,
  Album album,
  int count,
) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n(ctx).album_delete_confirm_title),
      content: Text(
        l10n(ctx).album_delete_confirm_message(count, album.name),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n(ctx).common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            l10n(ctx).album_delete,
            style: TextStyle(
              color: DsColors.danger,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// 相簿管理常用容器：白色卡片包裹操作项。
class AlbumMenuCard extends StatelessWidget {
  const AlbumMenuCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 60),
            children[i],
          ],
        ],
      ),
    );
  }
}
