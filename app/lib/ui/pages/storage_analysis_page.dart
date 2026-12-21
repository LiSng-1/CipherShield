import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/models.dart';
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
      appBar: AppBar(title: const Text('存储分析')),
      body: ListView(
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          Card(
            child: Column(
              children: [
                _row(
                  Icons.photo_library_outlined,
                  '图片（${images.length}）',
                  _fmt(sumOf(images)),
                ),
                _row(
                  Icons.video_library_outlined,
                  '视频（${videos.length}）',
                  _fmt(sumOf(videos)),
                ),
                _row(
                  Icons.insert_drive_file_outlined,
                  '文件（${files.length}）',
                  _fmt(sumOf(files)),
                ),
                const Divider(height: 1),
                _row(
                  Icons.data_usage_rounded,
                  '活动内容明文合计（${active.length} 项）',
                  _fmt(lib.totalPlainBytes),
                ),
                _row(
                  Icons.delete_outline_rounded,
                  '回收站（${lib.recycled.length} 项）',
                  _fmt(lib.recycledBytes),
                ),
                _row(
                  Icons.photo_album_outlined,
                  '相簿',
                  '${lib.albums.length} 个',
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
                  '缩略图内存缓存（LRU）',
                  _fmt(thumbCache),
                ),
                FutureBuilder<int>(
                  future: _diskBytes,
                  builder: (BuildContext context, AsyncSnapshot<int> snap) =>
                      _row(
                        Icons.sd_storage_outlined,
                        'vault 目录实际占盘（密文+meta）',
                        snap.hasData ? _fmt(snap.data!) : '计算中…',
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.md),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: DsSpace.sm),
            child: Text(
              '「明文合计」按解密后大小统计；实际写入磁盘的是 CBOX 密文对象与加密缩略图。',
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
              label: const Text('刷新'),
            ),
          ),
        ],
      ),
    );
  }
}
