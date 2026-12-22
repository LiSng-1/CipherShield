import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';
import 'album_sheets.dart';

/// M8 文件页文件夹弹层（docs/21 §5）。文案按 §7 先硬编码中文，i18n 由 lead
/// 在全部模块完成后统一提取。风格沿用 Ds 组件 / showDsSheet 液态玻璃。
///
/// [showMoveToFolderSheet] 即设计文档中给 M1 解压用的 `folderPicker` 组件：
/// 列出根目录与全部文件夹供点选，文件 Tab 的批量移动与文件夹改父级共用。

void _snack(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// 新建文件夹（输入名字）。返回新文件夹；取消/空名返回 null。
Future<Folder?> showCreateFolderDialog(
  BuildContext context,
  WidgetRef ref, {
  String parentId = '',
}) async {
  final String? name = await showTextPromptDialog(
    context,
    title: l10n(context).folder_create,
    hint: l10n(context).folder_name_hint,
    confirmLabel: l10n(context).album_create_action,
  );
  if (name == null) return null;
  try {
    return await ref
        .read(libraryProvider.notifier)
        .createFolder(name, parentId: parentId);
  } catch (e) {
    if (context.mounted) {
      _snack(context, l10n(context).folder_create_failed('$e'));
    }
    return null;
  }
}

/// 重命名文件夹（id 不变，条目绑定不断链）。
Future<void> showRenameFolderDialog(
  BuildContext context,
  WidgetRef ref,
  Folder folder,
) async {
  final String? name = await showTextPromptDialog(
    context,
    title: l10n(context).folder_rename_title,
    initial: folder.name,
    hint: l10n(context).folder_name_hint,
    confirmLabel: l10n(context).common_save,
  );
  if (name == null) return;
  try {
    await ref.read(libraryProvider.notifier).renameFolder(folder.id, name);
  } catch (e) {
    if (context.mounted) _snack(context, l10n(context).folder_rename_failed('$e'));
  }
}

/// 非空文件夹删除确认：列出内容规模，明确「条目随入回收站」的安全语义。
/// 返回 true 表示用户确认删除。
Future<bool> confirmDeleteFolder(
  BuildContext context,
  Folder folder, {
  required int fileCount,
  required int subfolderCount,
}) async {
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(l10n(ctx).folder_delete_title),
      content: Text(
        l10n(ctx).folder_delete_message(fileCount, folder.name, subfolderCount),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n(ctx).common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            l10n(ctx).folder_delete_confirm,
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

/// 删除文件夹流程：空文件夹直接删；非空先确认，确认后整棵子树移除、
/// 其中条目随入回收站（复用 moveToRecycle 的软删除语义）。
Future<void> deleteFolderFlow(
  BuildContext context,
  WidgetRef ref,
  Folder folder,
) async {
  final LibraryController ctl = ref.read(libraryProvider.notifier);
  final int fileCount = ctl.entriesOfFolder(folder.id).length;
  final int subfolderCount = ctl.childFolders(folder.id).length;
  if (fileCount > 0 || subfolderCount > 0) {
    final bool ok = await confirmDeleteFolder(
      context,
      folder,
      fileCount: fileCount,
      subfolderCount: subfolderCount,
    );
    if (!ok || !context.mounted) return;
  }
  try {
    await ctl.deleteFolder(folder.id);
    if (context.mounted) {
      _snack(context, l10n(context).folder_deleted_snack(folder.name));
    }
  } catch (e) {
    if (context.mounted) {
      _snack(context, l10n(context).folder_delete_failed('$e'));
    }
  }
}

/// 文件夹卡长按菜单：重命名 / 移动（改父级）/ 删除。
Future<void> showFolderActionsSheet(
  BuildContext context,
  WidgetRef ref,
  Folder folder,
) async {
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
            child: Text(
              folder.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(height: DsSpace.md),
          DsListTile(
            icon: Icons.drive_file_rename_outline_rounded,
            title: l10n(ctx).album_rename,
            showChevron: false,
            onTap: () {
              Navigator.of(ctx).pop();
              showRenameFolderDialog(context, ref, folder);
            },
          ),
          DsListTile(
            icon: Icons.drive_file_move_outline,
            title: l10n(ctx).folder_move_to,
            showChevron: false,
            onTap: () {
              Navigator.of(ctx).pop();
              showMoveToFolderSheet(context, ref, movingFolderId: folder.id);
            },
          ),
          DsListTile(
            icon: Icons.delete_outline_rounded,
            title: l10n(ctx).folder_delete_title,
            iconColor: DsColors.danger,
            iconBg: DsColors.dangerSoft,
            showChevron: false,
            onTap: () {
              Navigator.of(ctx).pop();
              deleteFolderFlow(context, ref, folder);
            },
          ),
        ],
      ),
    ),
  );
}

/// 文件夹选择弹层（`folderPicker`）：列出根目录与全部文件夹点选移动。
///
/// - 移动条目：传 [entryIds]（多选批量）；
/// - 移动文件夹（改父级）：传 [movingFolderId]，自身与子树不会出现在候选里
///   （防止成环），选「根目录」即移到根。
Future<void> showMoveToFolderSheet(
  BuildContext context,
  WidgetRef ref, {
  List<String> entryIds = const <String>[],
  String? movingFolderId,
}) async {
  final bool movingFolder = movingFolderId != null;
  if (!movingFolder && entryIds.isEmpty) return;

  await showDsSheet<void>(
    context: context,
    builder: (ctx) => Padding(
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
                  l10n(ctx).folder_move_to,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                Text(
                  movingFolder
                      ? l10n(ctx).folder_pick_parent_hint
                      : l10n(ctx).home_count_items(entryIds.length),
                  style: TextStyle(
                    fontSize: 12.5,
                    color: DsColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.md),
          Flexible(
            child: SingleChildScrollView(
              child: _FolderPickerList(
                ref: ref,
                // 弹层关闭后仍要给调用方上下文发 SnackBar（弹层自身 context 已失效）。
                snackContext: context,
                movingFolderId: movingFolderId,
                entryIds: entryIds,
                onPicked: () => Navigator.of(ctx).pop(),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// 逐级展开的文件夹候选列表（缩进表示层级，标题文本保持原名便于点选）。
class _FolderPickerList extends StatelessWidget {
  const _FolderPickerList({
    required this.ref,
    required this.snackContext,
    required this.movingFolderId,
    required this.entryIds,
    required this.onPicked,
  });

  final WidgetRef ref;

  /// 弹层外层调用方上下文：弹层 pop 之后仍可用它展示结果 SnackBar。
  final BuildContext snackContext;
  final String? movingFolderId;
  final List<String> entryIds;
  final VoidCallback onPicked;

  Future<void> _pick(String targetId) async {
    onPicked();
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    try {
      if (movingFolderId != null) {
        await ctl.moveFolder(movingFolderId!, targetId);
      } else {
        await ctl.moveEntriesToFolder(entryIds, targetId);
      }
      if (snackContext.mounted) {
        final String label = targetId.isEmpty
            ? l10n(snackContext).folder_root
            : (ctl.folderById(targetId)?.name ??
                  l10n(snackContext).folder_default_name);
        _snack(snackContext, l10n(snackContext).folder_moved_snack(label));
      }
    } catch (e) {
      if (snackContext.mounted) {
        _snack(snackContext, l10n(snackContext).folder_move_failed('$e'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    // 移动文件夹时排除自身与整棵子树（防环）；条目移动不排除任何目录。
    final Set<String>? excluded = movingFolderId == null
        ? null
        : ctl.subtreeFolderIds(movingFolderId!);

    final List<Widget> rows = <Widget>[
      DsListTile(
        key: const ValueKey<String>('folder.pick.root'),
        icon: Icons.home_outlined,
        title: l10n(context).folder_root,
        showChevron: false,
        onTap: () => _pick(''),
      ),
    ];

    void visit(String parentId, int depth) {
      for (final Folder f in ctl.childFolders(parentId)) {
        if (excluded != null && excluded.contains(f.id)) continue;
        rows.add(
          Padding(
            padding: EdgeInsets.only(left: depth * 14.0),
            child: DsListTile(
              key: ValueKey<String>('folder.pick.${f.id}'),
              icon: Icons.folder_rounded,
              title: f.name,
              showChevron: false,
              onTap: () => _pick(f.id),
            ),
          ),
        );
        visit(f.id, depth + 1);
      }
    }

    visit('', 1);
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }
}
