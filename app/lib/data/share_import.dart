/// 系统分享入参的文件名整理（纯函数）：分享方经常只给数字 ID 或没有扩展名，
/// 而导入分类依赖扩展名。优先保留原文件名；缺失/无已知扩展名时按 MIME 补全。
library;

const Map<String, String> _mimeExtensions = <String, String>{
  'image/jpeg': '.jpg',
  'image/jpg': '.jpg',
  'image/png': '.png',
  'image/webp': '.webp',
  'image/gif': '.gif',
  'image/bmp': '.bmp',
  'image/heic': '.heic',
  'image/heif': '.heif',
  'video/mp4': '.mp4',
  'video/quicktime': '.mov',
  'video/x-matroska': '.mkv',
  'video/webm': '.webm',
  'video/3gpp': '.3gp',
  'video/x-msvideo': '.avi',
  'audio/mpeg': '.mp3',
  'audio/mp4': '.m4a',
  'audio/ogg': '.ogg',
  'audio/aac': '.aac',
  'audio/flac': '.flac',
  'audio/x-flac': '.flac',
  'image/svg+xml': '.svg',
  'application/zip': '.zip',
  'application/x-tar': '.tar',
  'application/gzip': '.gz',
  'application/x-gzip': '.gz',
  'application/epub+zip': '.epub',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document': '.docx',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet': '.xlsx',
  'application/vnd.openxmlformats-officedocument.presentationml.presentation': '.pptx',
  'application/pdf': '.pdf',
};

const Set<String> _knownExtensions = <String>{
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
  '.heic',
  '.heif',
  '.mp4',
  '.mkv',
  '.mov',
  '.avi',
  '.webm',
  '.m4v',
  '.3gp',
  '.mp3',
  '.m4a',
  '.ogg',
  '.wav',
  '.flac',
  '.aac',
  '.svg',
  '.tar',
  '.gz',
  '.tgz',
  '.epub',
  '.docx',
  '.xlsx',
  '.pptx',
  '.pdf',
  '.txt',
  '.md',
  '.zip',
  '.7z',
  '.rar',
  '.apk',
};

/// MIME → 导入分类需要的扩展名；未知返回 null（不猜）。
String? extensionForMime(String mime) {
  final String normalized = mime.split(';').first.trim().toLowerCase();
  return _mimeExtensions[normalized];
}

String _cleanBaseName(String raw) {
  final String last = raw.trim().split(RegExp(r'[/\\]')).last;
  final String cleaned = last.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
  if (cleaned == '.' || cleaned == '..') return '';
  return cleaned;
}

/// 对分享项生成安全、带可用扩展名的显示名。
///
/// - 保留发送方 DISPLAY_NAME 的主名与已有已知扩展名；
/// - 没有扩展名（例如相册/聊天软件只给数字 ID）时按 MIME 补 `.jpg/.mp4/...`；
/// - 名字内的路径分隔符/控制字符被剥除；空名回退 `shared_<时间>_<序号>`。
String sharedImportFileName({
  required String name,
  required String mime,
  required String uri,
  required int index,
  int? nowMs,
}) {
  String base = _cleanBaseName(name);
  if (base.isEmpty) {
    try {
      final Uri? parsed = Uri.tryParse(uri);
      final String? last = parsed?.pathSegments.isNotEmpty == true
          ? parsed!.pathSegments.last
          : null;
      if (last != null) base = _cleanBaseName(Uri.decodeComponent(last));
    } catch (_) {
      // 非法转义等：走时间戳兜底。
    }
  }
  final int dot = base.lastIndexOf('.');
  final String existingExt = dot > 0 ? base.substring(dot).toLowerCase() : '';
  final bool hasKnownExt = _knownExtensions.contains(existingExt);
  if (base.isEmpty) {
    final String ext = extensionForMime(mime) ?? '';
    base = 'shared_${nowMs ?? DateTime.now().millisecondsSinceEpoch}_$index';
    return '$base$ext';
  }
  if (!hasKnownExt) {
    final String ext = extensionForMime(mime) ?? '';
    if (ext.isNotEmpty) base = '$base$ext';
  }
  if (base.length <= 180) return base;
  final int extDot = base.lastIndexOf('.');
  final String ext = extDot > 0 && base.length - extDot <= 10
      ? base.substring(extDot)
      : '';
  return '${base.substring(0, 180 - ext.length)}$ext';
}
