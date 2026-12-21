import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../data/smart_albums.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';
import '../widgets/album_sheets.dart';
import '../widgets/veiled_image.dart';
import '../widgets/preview_veil.dart';
import 'album_detail_page.dart';
import 'smart_album_page.dart';

/// D1 相簿总览：2 列卡片（封面 + 名称 + 数量）；长按/「⋯」上移/下移排序、重命名、删除；右上「+」新建。
class AlbumOverviewPage extends ConsumerStatefulWidget {
  const AlbumOverviewPage({super.key});

  @override
  ConsumerState<AlbumOverviewPage> createState() => _AlbumOverviewPageState();
}

class _AlbumOverviewPageState extends ConsumerState<AlbumOverviewPage> {
  final Map<String, Uint8List?> _thumbs = <String, Uint8List?>{};

  Uint8List? _thumb(Entry? e) {
    if (e == null) return null;
    if (_thumbs.containsKey(e.id)) return _thumbs[e.id];
    final Uint8List? t = ref.read(libraryProvider.notifier).readThumb(e);
    _thumbs[e.id] = t;
    return t;
  }

  Future<void> _createAlbum() async {
    final Album? album = await showCreateAlbumDialog(context, ref);
    if (album == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已创建相簿「${album.name}」')));
  }

  Future<void> _albumMenu(Album album) async {
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    final List<Album> sorted = ctl.sortedAlbums;
    final int idx = sorted.indexWhere((a) => a.id == album.id);
    final int count = ctl.albumEntries(album.id).length;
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
                '${album.name} · $count 项',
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
              title: '重命名',
              showChevron: false,
              onTap: () {
                Navigator.of(ctx).pop();
                showRenameAlbumDialog(context, ref, album);
              },
            ),
            DsListTile(
              icon: Icons.arrow_upward_rounded,
              title: '上移',
              showChevron: false,
              onTap: idx <= 0
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      ctl.moveAlbum(album.id, -1);
                    },
            ),
            DsListTile(
              icon: Icons.arrow_downward_rounded,
              title: '下移',
              showChevron: false,
              onTap: idx < 0 || idx >= sorted.length - 1
                  ? null
                  : () {
                      Navigator.of(ctx).pop();
                      ctl.moveAlbum(album.id, 1);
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
                final bool ok = await confirmDeleteAlbum(context, album, count);
                if (ok) await ctl.deleteAlbum(album.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(libraryProvider);
    final LibraryController ctl = ref.read(libraryProvider.notifier);
    final List<Album> albums = ctl.sortedAlbums;

    final PreviewVeilMode veil = previewVeilModeFrom(
      ref.watch(settingsProvider.select((s) => s.previewVeilMode)),
      ref.watch(settingsProvider.select((s) => s.blurPreviews)),
    );
    final LibraryState lib = ref.watch(libraryProvider);
    final List<_SmartInfo> smart = <_SmartInfo>[
      for (final SmartAlbum sa in kSmartAlbums)
        _SmartInfo(sa, filterSmartAlbum(lib.active, sa.kind)),
    ];

    return Scaffold(
      backgroundColor: DsColors.bg,
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '相簿',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '新建相簿',
            onPressed: _createAlbum,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.sm,
          DsSpace.lg,
          100,
        ),
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: DsSpace.xs),
            child: Text(
              '智能相簿',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: DsColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(height: DsSpace.sm),
          SizedBox(
            height: 112,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: smart.length,
              separatorBuilder: (_, _) => const SizedBox(width: DsSpace.sm),
              itemBuilder: (_, i) {
                final _SmartInfo info = smart[i];
                final Entry? cover = info.entries.isEmpty
                    ? null
                    : info.entries.firstWhere(
                        (e) => e.thumbRef != null,
                        orElse: () => info.entries.first,
                      );
                return _SmartCard(
                  album: info.album,
                  coverThumb: _thumb(cover),
                  count: info.entries.length,
                  veil: veil,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => SmartAlbumPage(kind: info.album.kind),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: DsSpace.xl),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.xs,
              vertical: DsSpace.xs,
            ),
            child: Row(
              children: [
                Text(
                  '我的相簿',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: DsColors.textSecondary,
                  ),
                ),
                const Spacer(),
                if (albums.isNotEmpty)
                  Text(
                    '长按卡片可排序 / 重命名 / 删除',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: DsColors.textTertiary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.sm),
          if (albums.isEmpty)
            DsEmptyState(
              icon: Icons.photo_album_outlined,
              title: '还没有相簿',
              message: '新建相簿后可把图片、视频加入其中；也可以先用上方智能相簿即时浏览。',
              action: DsButton(
                label: '新建相簿',
                icon: Icons.add_rounded,
                expand: false,
                onPressed: _createAlbum,
              ),
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: albums.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: DsSpace.md,
                crossAxisSpacing: DsSpace.md,
                childAspectRatio: 0.88,
              ),
              itemBuilder: (_, i) {
                final Album a = albums[i];
                return _AlbumCard(
                  album: a,
                  coverThumb: _thumb(ctl.albumCover(a)),
                  count: ctl.albumEntries(a.id).length,
                  veil: veil,
                  onOpen: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => AlbumDetailPage(albumId: a.id),
                    ),
                  ),
                  onMenu: () => _albumMenu(a),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _SmartInfo {
  const _SmartInfo(this.album, this.entries);
  final SmartAlbum album;
  final List<Entry> entries;
}

/// 封面遮挡渲染：统一委托 [PreviewVeiledImage]——零成本档（马赛克/软边/色块）
/// 走解码端降采样、涂抹/油画/半色调走一次性后处理、blur 小纹理模糊。
Widget _veiledCover(Uint8List bytes, PreviewVeilMode veil, double blurSigma) {
  return PreviewVeiledImage(
    bytes: bytes,
    veil: veil,
    fit: BoxFit.cover,
    blurSigma: blurSigma,
  );
}

class _SmartCard extends StatelessWidget {
  const _SmartCard({
    required this.album,
    required this.coverThumb,
    required this.count,
    required this.veil,
    required this.onTap,
  });

  final SmartAlbum album;
  final Uint8List? coverThumb;
  final int count;
  final PreviewVeilMode veil;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 128,
        decoration: BoxDecoration(
          color: DsColors.primarySoft,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (coverThumb != null)
              _veiledCover(coverThumb!, veil, 10)
            else
              const Center(
                child: Icon(
                  Icons.auto_awesome_outlined,
                  color: DsColors.primary,
                  size: 28,
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(
                      alpha: coverThumb != null ? 0.58 : 0.0,
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 10,
              right: 8,
              bottom: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    album.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: coverThumb != null
                          ? Colors.white
                          : DsColors.primary,
                    ),
                  ),
                  Text(
                    '$count 项',
                    style: TextStyle(
                      fontSize: 11,
                      color: coverThumb != null
                          ? Colors.white70
                          : DsColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({
    required this.album,
    required this.coverThumb,
    required this.count,
    required this.veil,
    required this.onOpen,
    required this.onMenu,
  });

  final Album album;
  final Uint8List? coverThumb;
  final int count;
  final PreviewVeilMode veil;
  final VoidCallback onOpen;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(DsRadius.lg),
        onTap: onOpen,
        onLongPress: onMenu,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(DsRadius.lg),
                    ),
                    child: coverThumb != null
                        ? _veiledCover(coverThumb!, veil, 12)
                        : Container(
                            color: DsColors.primarySoft,
                            child: Icon(
                              Icons.photo_album_outlined,
                              size: 36,
                              color: DsColors.primary.withValues(alpha: 0.55),
                            ),
                          ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.32),
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: onMenu,
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(
                            Icons.more_horiz_rounded,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    album.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: DsColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$count 项',
                    style: TextStyle(
                      fontSize: 12,
                      color: DsColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
