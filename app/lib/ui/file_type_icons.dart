import 'package:material_ui/material_ui.dart';

/// 文件类型对应的内置图标与识别色（全部来自 Material Icons 字体，随安装包内置，无网络请求）。
@immutable
class FileTypeVisual {
  const FileTypeVisual(this.icon, this.color, this.category);
  final IconData icon;
  final Color color;
  final String category;
}

/// 按扩展名映射到常见文件类型的图标；未知类型回退通用文档图标。
FileTypeVisual fileTypeVisualFor(String fileName) {
  final String name = fileName.trim().toLowerCase();
  final int slash = name.lastIndexOf('/');
  final int dot = name.lastIndexOf('.');
  final String ext = dot > slash + 1 && dot >= 0 ? name.substring(dot + 1) : '';
  switch (ext) {
    case 'pdf':
      return const FileTypeVisual(
        Icons.picture_as_pdf_rounded,
        Color(0xFFE5484D),
        'PDF 文档',
      );
    case 'doc':
    case 'docx':
    case 'odt':
    case 'wps':
    case 'rtf':
      return const FileTypeVisual(
        Icons.description_rounded,
        Color(0xFF2F6FEB),
        '文字文档',
      );
    case 'xls':
    case 'xlsx':
    case 'xlsm':
    case 'csv':
    case 'ods':
    case 'et':
      return const FileTypeVisual(
        Icons.table_chart_rounded,
        Color(0xFF1E9E6A),
        '表格',
      );
    case 'ppt':
    case 'pptx':
    case 'odp':
    case 'dps':
      return const FileTypeVisual(
        Icons.slideshow_rounded,
        Color(0xFFE67E22),
        '演示文稿',
      );
    case 'txt':
    case 'md':
    case 'markdown':
    case 'log':
    case 'note':
      return const FileTypeVisual(
        Icons.text_snippet_outlined,
        Color(0xFF64748B),
        '文本文档',
      );
    case 'zip':
    case 'rar':
    case '7z':
    case 'tar':
    case 'gz':
    case 'tgz':
    case 'bz2':
    case 'xz':
    case 'zst':
      return const FileTypeVisual(
        Icons.folder_zip_rounded,
        Color(0xFFD97706),
        '压缩包',
      );
    case 'apk':
    case 'aab':
    case 'xapk':
      return const FileTypeVisual(
        Icons.android_rounded,
        Color(0xFF1E9E6A),
        'Android 安装包',
      );
    case 'py':
    case 'pyw':
    case 'js':
    case 'jsx':
    case 'ts':
    case 'tsx':
    case 'json':
    case 'html':
    case 'htm':
    case 'css':
    case 'scss':
    case 'less':
    case 'xml':
    case 'yaml':
    case 'yml':
    case 'toml':
    case 'ini':
    case 'conf':
    case 'cfg':
    case 'sql':
    case 'sh':
    case 'bash':
    case 'zsh':
    case 'bat':
    case 'cmd':
    case 'ps1':
    case 'dart':
    case 'java':
    case 'kt':
    case 'kts':
    case 'go':
    case 'rs':
    case 'c':
    case 'h':
    case 'cc':
    case 'cpp':
    case 'hpp':
    case 'cs':
    case 'rb':
    case 'php':
    case 'swift':
    case 'lua':
    case 'vue':
    case 'svelte':
      return const FileTypeVisual(
        Icons.code_rounded,
        Color(0xFF5B5BD6),
        '代码 / 配置文件',
      );
    case 'mp3':
    case 'wav':
    case 'flac':
    case 'aac':
    case 'ogg':
    case 'opus':
    case 'm4a':
    case 'amr':
    case 'mid':
    case 'midi':
    case 'wma':
    case 'ape':
      return const FileTypeVisual(
        Icons.audio_file_rounded,
        Color(0xFF7C3AED),
        '音频',
      );
    case 'mp4':
    case 'mkv':
    case 'mov':
    case 'avi':
    case 'webm':
    case 'm4v':
    case '3gp':
    case 'flv':
    case 'wmv':
    case 'mpg':
    case 'mpeg':
      return const FileTypeVisual(Icons.movie_rounded, Color(0xFF0E9AA7), '视频');
    case 'jpg':
    case 'jpeg':
    case 'png':
    case 'gif':
    case 'webp':
    case 'bmp':
    case 'heic':
    case 'heif':
    case 'tif':
    case 'tiff':
    case 'svg':
      return const FileTypeVisual(Icons.image_rounded, Color(0xFF007AFF), '图片');
    case 'epub':
    case 'mobi':
    case 'azw':
    case 'azw3':
      return const FileTypeVisual(
        Icons.auto_stories_rounded,
        Color(0xFF0E9AA7),
        '电子书',
      );
    case 'ttf':
    case 'otf':
    case 'woff':
    case 'woff2':
      return const FileTypeVisual(
        Icons.font_download_outlined,
        Color(0xFF64748B),
        '字体',
      );
    case 'exe':
    case 'msi':
    case 'dmg':
    case 'iso':
    case 'img':
    case 'bin':
    case 'deb':
    case 'rpm':
      return const FileTypeVisual(
        Icons.terminal_rounded,
        Color(0xFF64748B),
        '安装包 / 镜像',
      );
    case 'db':
    case 'sqlite':
    case 'sqlite3':
    case 'dat':
      return const FileTypeVisual(
        Icons.storage_rounded,
        Color(0xFF0E9AA7),
        '数据文件',
      );
    case 'pem':
    case 'crt':
    case 'cer':
    case 'key':
    case 'p12':
    case 'pfx':
      return const FileTypeVisual(
        Icons.key_rounded,
        Color(0xFFD97706),
        '证书 / 密钥',
      );
    case 'psd':
    case 'ai':
    case 'sketch':
    case 'fig':
    case 'xd':
    case 'dwg':
    case 'dxf':
      return const FileTypeVisual(
        Icons.palette_outlined,
        Color(0xFFD946EF),
        '设计文件',
      );
    default:
      return const FileTypeVisual(
        Icons.insert_drive_file_outlined,
        Color(0xFF64748B),
        '文件',
      );
  }
}
