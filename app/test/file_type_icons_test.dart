import 'package:cipher_shield/ui/file_type_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('常见文件类型使用对应内置图标', () {
    expect(fileTypeVisualFor('合同.pdf').icon, Icons.picture_as_pdf_rounded);
    expect(fileTypeVisualFor('报告.DOCX').icon, Icons.description_rounded);
    expect(fileTypeVisualFor('账目.xlsx').icon, Icons.table_chart_rounded);
    expect(fileTypeVisualFor('汇报.pptx').icon, Icons.slideshow_rounded);
    expect(fileTypeVisualFor('notes.md').icon, Icons.text_snippet_outlined);
    expect(fileTypeVisualFor('archive.tar.gz').icon, Icons.folder_zip_rounded);
    expect(fileTypeVisualFor('release.apk').icon, Icons.android_rounded);
    expect(fileTypeVisualFor('main.dart').icon, Icons.code_rounded);
    expect(fileTypeVisualFor('movie.mkv').icon, Icons.movie_rounded);
    expect(fileTypeVisualFor('song.flac').icon, Icons.audio_file_rounded);
    expect(fileTypeVisualFor('photo.heic').icon, Icons.image_rounded);
    expect(fileTypeVisualFor('book.epub').icon, Icons.auto_stories_rounded);
    expect(fileTypeVisualFor('font.ttf').icon, Icons.font_download_outlined);
    expect(fileTypeVisualFor('data.sqlite').icon, Icons.storage_rounded);
    expect(fileTypeVisualFor('证书.pem').icon, Icons.key_rounded);
  });

  test('无扩展名 / 未知扩展名回退通用文档图标，且不同类别颜色不同', () {
    expect(fileTypeVisualFor('README').icon, Icons.insert_drive_file_outlined);
    expect(
      fileTypeVisualFor('unknown.zzz').icon,
      Icons.insert_drive_file_outlined,
    );
    expect(
      fileTypeVisualFor('a.pdf').color,
      isNot(fileTypeVisualFor('a.docx').color),
    );
  });
}
