import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import 'album_sheets.dart';

/// 重命名条目（使用系统输入法）。仅修改索引中的显示文件名，不改已加密对象内容。
Future<void> showRenameDialog(
  BuildContext context,
  WidgetRef ref,
  Entry entry,
) async {
  final String? name = await showTextPromptDialog(
    context,
    title: '重命名',
    initial: entry.fileName,
    hint: '新的文件名',
  );
  if (name == null) return;
  await ref.read(libraryProvider.notifier).renameEntry(entry.id, name);
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已重命名为「$name」')));
  }
}
