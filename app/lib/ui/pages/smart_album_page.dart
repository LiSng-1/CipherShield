import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../data/smart_albums.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_misc.dart';
import '../overlays/image_viewer.dart';
import '../theme/ds_tokens.dart';
import '../widgets/async_thumb.dart';
import '../widgets/preview_veil.dart';
import 'file_viewer_page.dart';
import 'video_player_page.dart';

/// C8 智能相簿视图：即时筛选（不写索引、不可管理）；网格/查看器排序与筛选结果一致。
class SmartAlbumPage extends ConsumerStatefulWidget {
  const SmartAlbumPage({super.key, required this.kind});

  final SmartAlbumKind kind;

  @override
  ConsumerState<SmartAlbumPage> createState() => _SmartAlbumPageState();
}

class _SmartAlbumPageState extends ConsumerState<SmartAlbumPage> {
  String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  /// 显示名由 UI 按 kind 取 data-io 分片的 data_smart_album_* key；
  /// data/smart_albums.dart 的 label 常量不参与 UI 渲染（data 层无 context）。
  String get _label => switch (widget.kind) {
    SmartAlbumKind.recent30 => l10n(context).data_smart_album_recent30,
    SmartAlbumKind.screenshots => l10n(context).data_smart_album_screenshots,
    SmartAlbumKind.camera => l10n(context).data_smart_album_camera,
    SmartAlbumKind.downloads => l10n(context).data_smart_album_downloads,
  };

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    final PreviewVeilMode veil = previewVeilModeFrom(
      ref.watch(settingsProvider.select((s) => s.previewVeilMode)),
      ref.watch(settingsProvider.select((s) => s.blurPreviews)),
    );
    final List<Entry> items = filterSmartAlbum(lib.active, widget.kind);
    final int totalBytes = items.fold(0, (s, e) => s + e.plainSize);

    return Scaffold(
      backgroundColor: DsColors.bg,
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          l10n(context).album_smart_title(_label),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
      ),
      body: items.isEmpty
          ? ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.xxl,
                DsSpace.lg,
                100,
              ),
              children: [
                DsEmptyState(
                  icon: Icons.auto_awesome_outlined,
                  title: l10n(context).album_smart_empty_title,
                  message: l10n(context).album_smart_empty_message,
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.md,
                DsSpace.sm,
                DsSpace.md,
                100,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: DsSpace.xs,
                    vertical: DsSpace.xs,
                  ),
                  child: Row(
                    children: [
                      Text(
                        l10n(context).album_stats_line(
                          items.length,
                          _fmtBytes(totalBytes),
                        ),
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        l10n(context).album_smart_badge,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: DsColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: DsSpace.sm),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: items.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 1,
                  ),
                  itemBuilder: (_, i) {
                    final Entry e = items[i];
                    return GestureDetector(
                      onTap: () {
                        if (e.kind == EntryKind.image) {
                          // 只把图片条目交给查看器并重算初始下标，避免相邻的
                          // 视频/文件被预取解密或当图片解码。
                          final ({List<Entry> entries, int index})? sel =
                              selectViewerEntries(items, i, EntryKind.image);
                          if (sel != null) {
                            openImageViewer(context, sel.entries, sel.index);
                          }
                        } else if (e.kind == EntryKind.video) {
                          // 视频播放器同样只接收视频条目（避免把图片/文件当视频切集）。
                          final ({List<Entry> entries, int index})? sel =
                              selectViewerEntries(items, i, EntryKind.video);
                          if (sel != null) {
                            Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => VideoPlayerPage(
                                  entries: sel.entries,
                                  initialIndex: sel.index,
                                ),
                              ),
                            );
                          }
                        } else {
                          Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => FileViewerPage(entry: e),
                            ),
                          );
                        }
                      },
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(DsRadius.sm),
                        child: ColoredBox(
                          color: DsColors.surfaceAlt,
                          child: CbxThumb(
                            entry: e,
                            veil: veil,
                            placeholder: Icon(
                              e.kind == EntryKind.video
                                  ? Icons.movie_outlined
                                  : Icons.image_outlined,
                              color: DsColors.textTertiary,
                              size: 26,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
    );
  }
}
