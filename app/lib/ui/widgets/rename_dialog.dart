import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import 'album_sheets.dart';

/// 重命名条目（使用系统输入法）。仅修改索引中的显示文件名，不改已加密对象内容。
Future<void> showRenameDialog(
  BuildContext context,
  WidgetRef ref,
  Entry entry,
) async {
  final String? name = await showTextPromptDialog(
    context,
    title: l10n(context).viewer_rename,
    initial: entry.fileName,
    hint: l10n(context).rename_hint,
  );
  if (name == null) return;
  await ref.read(libraryProvider.notifier).renameEntry(entry.id, name);
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n(context).rename_done(name))),
    );
  }
}
