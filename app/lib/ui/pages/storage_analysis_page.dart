import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 存储分析（M5 / A9）：明文统计 + 密文占盘。
class StorageAnalysisPage extends ConsumerStatefulWidget {
  const StorageAnalysisPage({super.key});

  @override
  ConsumerState<StorageAnalysisPage> createState() =>
      _StorageAnalysisPageState();
}

class _StorageAnalysisPageState extends ConsumerState<StorageAnalysisPage> {
  Future<int>? _diskBytes;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    final String? dir = ref.read(libraryProvider.notifier).vaultDir;
    setState(() {
      _diskBytes = _calcDiskBytes(dir);
    });
  }

  Future<int> _calcDiskBytes(String? dir) async {
    if (dir == null) return 0;
    try {
      final Directory d = Directory(dir);
      if (!await d.exists()) return 0;
      int total = 0;
      await for (final FileSystemEntity e in d.list(
        recursive: true,
        followLinks: false,
      )) {
        if (e is File) {
          try {
            total += await e.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  Widget _row(IconData icon, String label, String value) => ListTile(
    leading: Icon(icon, color: DsColors.primary),
    title: Text(label),
    trailing: Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
  );

  @override
  Widget build(BuildContext context) {
    final LibraryState lib = ref.watch(libraryProvider);
    final List<Entry> active = lib.active;
    final List<Entry> images = lib.byKind(EntryKind.image);
    final List<Entry> videos = lib.byKind(EntryKind.video);
    final List<Entry> files = lib.byKind(EntryKind.file);
    int sumOf(List<Entry> e) => e.fold(0, (int s, Entry x) => s + x.plainSize);
    final int thumbCache = ref.read(libraryProvider.notifier).thumbCacheBytes;

    return Scaffold(
      appBar: AppBar(title: Text(l10n(context).storage_title)),
      body: ListView(
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          Card(
            child: Column(
              children: [
                _row(
                  Icons.photo_library_outlined,
                  l10n(context).storage_kind_images(images.length),
                  _fmt(sumOf(images)),
                ),
                _row(
                  Icons.video_library_outlined,
                  l10n(context).storage_kind_videos(videos.length),
                  _fmt(sumOf(videos)),
                ),
                _row(
                  Icons.insert_drive_file_outlined,
                  l10n(context).storage_kind_files(files.length),
                  _fmt(sumOf(files)),
                ),
                const Divider(height: 1),
                _row(
                  Icons.data_usage_rounded,
                  l10n(context).storage_active_total(active.length),
                  _fmt(lib.totalPlainBytes),
                ),
                _row(
                  Icons.delete_outline_rounded,
                  l10n(context).storage_trash_row(lib.recycled.length),
                  _fmt(lib.recycledBytes),
                ),
                _row(
                  Icons.photo_album_outlined,
                  l10n(context).album_title,
                  l10n(context).storage_album_count(lib.albums.length),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          Card(
            child: Column(
              children: [
                _row(
                  Icons.lock_outline_rounded,
                  l10n(context).storage_thumb_cache,
                  _fmt(thumbCache),
                ),
                FutureBuilder<int>(
                  future: _diskBytes,
                  builder: (BuildContext context, AsyncSnapshot<int> snap) =>
                      _row(
                        Icons.sd_storage_outlined,
                        l10n(context).storage_vault_disk,
                        snap.hasData
                            ? _fmt(snap.data!)
                            : l10n(context).storage_calculating,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.md),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: DsSpace.sm),
            child: Text(
              l10n(context).storage_note,
              style: TextStyle(
                fontSize: 12.5,
                color: DsColors.textSecondary,
                height: 1.5,
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _refresh,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(l10n(context).storage_refresh),
            ),
          ),
        ],
      ),
    );
  }
}
