import '../l10n/l10n.dart';
import 'models.dart';

/// 智能相簿（C8）：虚似相簿，按文件名/路径启发式即时筛选；不进索引、不可管理。
enum SmartAlbumKind { recent30, screenshots, camera, downloads }

class SmartAlbum {
  const SmartAlbum(this.kind, this.label);
  final SmartAlbumKind kind;
  final String label;
}

List<SmartAlbum> get kSmartAlbums => <SmartAlbum>[
  SmartAlbum(
    SmartAlbumKind.recent30,
    gL10n?.data_smart_album_recent30 ?? '最近30天',
  ),
  SmartAlbum(
    SmartAlbumKind.screenshots,
    gL10n?.data_smart_album_screenshots ?? '截图',
  ),
  SmartAlbum(SmartAlbumKind.camera, gL10n?.data_smart_album_camera ?? '相机'),
  SmartAlbum(
    SmartAlbumKind.downloads,
    gL10n?.data_smart_album_downloads ?? '下载',
  ),
];

bool matchesSmartAlbum(Entry e, SmartAlbumKind kind, {int? nowMs}) {
  final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  final String name = e.fileName.toLowerCase();
  final String path = (e.relPath ?? '').toLowerCase();
  switch (kind) {
    case SmartAlbumKind.recent30:
      if (e.takenAt <= 0) return false;
      return now - e.takenAt <= 30 * 86400000 && now >= e.takenAt - 86400000;
    case SmartAlbumKind.screenshots:
      return name.contains('screenshot') ||
          name.contains('screen_shot') ||
          name.contains('截屏') ||
          name.contains('屏幕截图') ||
          path.contains('screenshot/') ||
          path.contains('screenshots/');
    case SmartAlbumKind.camera:
      return name.startsWith('img_') ||
          name.startsWith('dsc_') ||
          name.startsWith('pxl_') ||
          path.contains('dcim/') ||
          path.contains('camera/');
    case SmartAlbumKind.downloads:
      return path.contains('download/') ||
          path.contains('downloads/') ||
          name.contains('download');
  }
}

/// 按智能相簿筛选活动条目（按拍摄时间倒序）。
List<Entry> filterSmartAlbum(
  List<Entry> active,
  SmartAlbumKind kind, {
  int? nowMs,
}) {
  final List<Entry> list = active
      .where((e) => matchesSmartAlbum(e, kind, nowMs: nowMs))
      .toList();
  list.sort((a, b) => b.takenAt.compareTo(a.takenAt));
  return list;
}
