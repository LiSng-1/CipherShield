import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/media_actions.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_card.dart';
import '../file_type_icons.dart';
import '../theme/ds_tokens.dart';
import '../widgets/export_sheet.dart';
import '../widgets/pdf_pane.dart';
import '../widgets/rename_dialog.dart';

/// 文件查看器：PDF（.pdf 扩展名或 `%PDF-` 魔数）用 pdfrx 内置渲染
/// （内存数据源，多页滚动/捏合缩放/页码角标）；文本（UTF-8 ≤256KiB）
/// 直接内置预览；其他类型显示元数据与 SHA-256 校验值。
class FileViewerPage extends ConsumerWidget {
  const FileViewerPage({super.key, required this.entry});
  final Entry entry;

  String _fmt(int n) => n < 1024
      ? '$n B'
      : n < 1024 * 1024
      ? '${(n / 1024).toStringAsFixed(1)} KB'
      : '${(n / 1024 / 1024).toStringAsFixed(2)} MB';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final LibraryState lib = ref.watch(libraryProvider);
    final Entry current = lib.entries.firstWhere(
      (e) => e.id == entry.id,
      orElse: () => entry,
    );
    Uint8List? bytes;
    String? err;
    try {
      bytes = ref.read(libraryProvider.notifier).readObject(current);
      if (bytes == null) err = l10n(context).viewer_item_undecryptable;
    } catch (e) {
      err = l10n(context).viewer_decrypt_error(e.toString());
    }
    final String? text = bytes == null ? null : previewText(bytes);
    final bool isPdf =
        bytes != null && (isPdfFileName(current.fileName) || isPdfBytes(bytes));
    final FileTypeVisual visual = fileTypeVisualFor(current.fileName);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          current.fileName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: l10n(context).viewer_rename,
            onPressed: () => showRenameDialog(context, ref, current),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: l10n(context).viewer_export_file_tooltip,
            onPressed: () => exportEntryWithUi(context, ref, current),
            icon: const Icon(Icons.file_download_outlined),
          ),
        ],
      ),
      body: err != null
          ? Center(
              child: Text(err, style: TextStyle(color: DsColors.danger)),
            )
          : isPdf
          ? PdfPane(data: bytes, sourceName: current.fileName)
          : text != null
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.sm,
                DsSpace.lg,
                DsSpace.xxl,
              ),
              child: DsCard(
                child: SelectableText(
                  text,
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.55,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(DsSpace.lg),
              children: [
                DsCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: visual.color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(visual.icon, color: visual.color),
                          ),
                          const SizedBox(width: DsSpace.md),
                          Expanded(
                            child: Text(
                              current.fileName,
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: DsSpace.lg),
                      _row(
                        l10n(context).viewer_info_type,
                        l10n(context).viewer_info_binary_preview,
                      ),
                      _row(l10n(context).viewer_info_size, _fmt(current.plainSize)),
                      if (current.relPath != null)
                        _row(
                          l10n(context).viewer_info_source_path,
                          current.relPath!,
                        ),
                      _row(
                        l10n(context).viewer_info_import_time,
                        DateTime.fromMillisecondsSinceEpoch(current.importedAt)
                            .toString()
                            .substring(0, 16),
                      ),
                      _row('SHA-256', current.plainSha256),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  Widget _row(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            k,
            style: TextStyle(fontSize: 13, color: DsColors.textSecondary),
          ),
        ),
        Expanded(
          child: SelectableText(v, style: const TextStyle(fontSize: 13)),
        ),
      ],
    ),
  );
}
