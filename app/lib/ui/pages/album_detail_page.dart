import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/app_settings.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../ds/ds_button.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../overlays/image_viewer.dart';
import '../theme/ds_tokens.dart';
import '../widgets/album_sheets.dart';
import '../widgets/async_thumb.dart';
import '../widgets/preview_veil.dart';
import 'dedup_page.dart';
import 'file_viewer_page.dart';
import 'video_player_page.dart';

/// D2 册内视图：面包屑「相簿 › 名称」+ 统计 + 3 列网格 + 当前封面角标；
/// D3 相簿管理：长按条目（设为封面/移出本相簿/移动）；「⋯」（重命名/选封面/恢复自动封面/册内查重/删除相簿）。
class AlbumDetailPage extends ConsumerStatefulWidget {
  const AlbumDetailPage({super.key, required this.albumId});

  final String albumId;

  @override
  ConsumerState<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends ConsumerState<AlbumDetailPage> {
  String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    if (n < 1024 * 1024 * 1024) {
      return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _entryMenu(Album album, Entry e) async {
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    await showDsSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xl,
        ),
        child: AlbumMenuCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.md,
                DsSpace.lg,
                DsSpace.sm,
              ),
              child: Text(
                e.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: DsColors.textSecondary,
                ),
              ),
            ),
            DsListTile(
              icon: Icons.photo_size_select_actual_outlined,
              title: '设为封面',
              showChevron: false,
              onTap: () async {
                Navigator.of(ctx).pop();
                await ctl.setAlbumCover(album.id, e.id);
                _toast('已设为「${album.name}」的封面');
              },
            ),
            DsListTile(
              icon: Icons.drive_file_move_outline,
              title: '移动到其他相簿…',
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                showMoveToAlbumSheet(context, ref, <Entry>[
                  e,
                ], currentAlbumId: album.id);
              },
            ),
            DsListTile(
              icon: Icons.remove_circle_outline_rounded,
              title: '移出本相簿',
              subtitle: '不删除内容',
              showChevron: false,
              onTap: () async {
                Navigator.of(ctx).pop();
                await ctl.removeFromAlbum(album.id, <String>[e.id]);
                _toast('已从「${album.name}」移出');
              },
            ),
            DsListTile(
              icon: Icons.delete_outline_rounded,
              title: '移入回收站',
              iconColor: DsColors.danger,
              iconBg: DsColors.dangerSoft,
              showChevron: false,
              onTap: () async {
                Navigator.of(ctx).pop();
                await ctl.moveToRecycle(<String>[e.id]);
                _toast('已移入回收站');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCover(Album album, List<Entry> entries) async {
    if (entries.isEmpty) {
      _toast('相簿里还没有条目');
      return;
    }
    final AppSettings st = ref.read(settingsProvider);
    final PreviewVeilMode veil = previewVeilModeFrom(
      st.previewVeilMode,
      st.blurPreviews,
    );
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
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: DsSpace.sm,
                bottom: DsSpace.md,
              ),
              child: const Text(
                '从册内选封面',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            Flexible(
              child: GridView.builder(
                shrinkWrap: true,
                itemCount: entries.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisSpacing: DsSpace.sm,
                  crossAxisSpacing: DsSpace.sm,
                ),
                itemBuilder: (_, i) {
                  final Entry e = entries[i];
                  final bool isCover = album.coverId == e.id;
                  return GestureDetector(
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await ref
                          .read(libraryProvider.notifier)
                          .setAlbumCover(album.id, e.id);
                      _toast('已设为「${album.name}」的封面');
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        color: DsColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        border: isCover
                            ? Border.all(color: DsColors.primary, width: 2)
                            : null,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: CbxThumb(
                        entry: e,
                        veil: veil,
                        placeholder: Icon(
                          Icons.image_outlined,
                          color: DsColors.textTertiary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _manage(Album album, List<Entry> entries) async {
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    await showDsSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xl,
        ),
        child: AlbumMenuCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.md,
                DsSpace.lg,
                DsSpace.sm,
              ),
              child: Text(
                '${album.name} · ${entries.length} 项',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: DsColors.textSecondary,
                ),
              ),
            ),
            DsListTile(
              icon: Icons.edit_outlined,
              title: '重命名相簿',
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                showRenameAlbumDialog(context, ref, album);
              },
            ),
            DsListTile(
              icon: Icons.photo_size_select_actual_outlined,
              title: '从册内选封面',
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                _pickCover(album, entries);
              },
            ),
            DsListTile(
              icon: Icons.auto_awesome_mosaic_outlined,
              title: '恢复自动封面',
              showChevron: false,
              onTap: () async {
                Navigator.of(ctx).pop();
                await ctl.setAlbumCover(album.id, null);
                _toast('已恢复自动封面');
              },
            ),
            DsListTile(
              icon: Icons.cleaning_services_outlined,
              title: '对此相簿查重',
              subtitle: '仅检查本相簿内的条目',
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        DedupPage(albumId: album.id, albumName: album.name),
                  ),
                );
              },
            ),
            DsListTile(
              icon: Icons.delete_outline_rounded,
              title: '删除相簿',
              subtitle: '只解除关联，不删除内容',
              iconColor: DsColors.danger,
              iconBg: DsColors.dangerSoft,
              showChevron: false,
              onTap: () async {
                Navigator.of(ctx).pop();
                final bool ok = await confirmDeleteAlbum(
                  context,
                  album,
                  entries.length,
                );
                if (!ok) return;
                await ctl.deleteAlbum(album.id);
                if (mounted) Navigator.of(context).maybePop();
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    final PreviewVeilMode veil = previewVeilModeFrom(
      ref.watch(settingsProvider.select((s) => s.previewVeilMode)),
      ref.watch(settingsProvider.select((s) => s.blurPreviews)),
    );
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    Album? album;
    for (final Album a in lib.albums) {
      if (a.id == widget.albumId) {
        album = a;
        break;
      }
    }

    if (album == null) {
      return Scaffold(
        backgroundColor: DsColors.bg,
        appBar: AppBar(
          backgroundColor: DsColors.bg,
          surfaceTintColor: Colors.transparent,
          title: const Text(
            '相簿',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.xxl,
            DsSpace.lg,
            100,
          ),
          children: const [
            DsEmptyState(
              icon: Icons.photo_album_outlined,
              title: '相簿不存在',
              message: '该相簿可能已被删除。',
            ),
          ],
        ),
      );
    }

    final Album current = album;
    final List<Entry> entries = ctl.albumEntries(current.id);
    final Entry? cover = ctl.albumCover(current);
    final int totalBytes = entries.fold(0, (s, e) => s + e.plainSize);

    return Scaffold(
      backgroundColor: DsColors.bg,
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: Text(
          '相簿 › ${current.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '相簿管理',
            onPressed: () => _manage(current, entries),
            icon: const Icon(Icons.more_horiz_rounded),
          ),
        ],
      ),
      body: entries.isEmpty
          ? ListView(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.xxl,
                DsSpace.lg,
                100,
              ),
              children: [
                DsEmptyState(
                  icon: Icons.photo_album_outlined,
                  title: '相簿里还没有内容',
                  message: '在图片或视频页长按条目 →「添加到相簿」，或在查看器菜单里添加到该相簿。',
                  action: DsButton(
                    label: '返回相簿总览',
                    expand: false,
                    tone: DsButtonTone.tonal,
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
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
                        '${entries.length} 项 · ${_fmtBytes(totalBytes)}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '长按条目可设为封面 / 移出',
                        style: TextStyle(
                          fontSize: 12,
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
                  itemCount: entries.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 1,
                  ),
                  itemBuilder: (_, i) {
                    final Entry e = entries[i];
                    final bool isCover = cover?.id == e.id;
                    return GestureDetector(
                      onTap: () {
                        if (e.kind == EntryKind.image) {
                          // 只把图片条目交给查看器并重算初始下标，避免相邻的
                          // 视频/文件被预取解密或当图片解码。
                          final ({List<Entry> entries, int index})? sel =
                              selectViewerEntries(entries, i, EntryKind.image);
                          if (sel != null) {
                            openImageViewer(context, sel.entries, sel.index);
                          }
                        } else if (e.kind == EntryKind.video) {
                          // 视频播放器同样只接收视频条目（避免把图片/文件当视频切集）。
                          final ({List<Entry> entries, int index})? sel =
                              selectViewerEntries(entries, i, EntryKind.video);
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
                      onLongPress: () => _entryMenu(current, e),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(DsRadius.sm),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ColoredBox(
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
                            if (e.favorite)
                              const Positioned(
                                top: 5,
                                right: 5,
                                child: Icon(
                                  Icons.favorite_rounded,
                                  size: 15,
                                  color: Colors.white,
                                  shadows: [
                                    Shadow(
                                      blurRadius: 4,
                                      color: Colors.black45,
                                    ),
                                  ],
                                ),
                              ),
                            if (isCover)
                              Positioned(
                                left: 5,
                                bottom: 5,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.62),
                                    borderRadius: BorderRadius.circular(
                                      DsRadius.pill,
                                    ),
                                  ),
                                  child: const Text(
                                    '封面',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                          ],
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
