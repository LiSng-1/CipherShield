// M5 EPUB 阅读器测试（docs/21 §8.3）。
//
// 用 archive 构造最小 EPUB 夹具：container.xml + OPF + nav 目录 + 2 章节 +
// 内嵌 PNG 图，断言封面/正文渲染/目录抽屉/章节切换/进度/字号/图片渲染与损坏态。
// 全程内存，不落盘。

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cipher_shield/ui/panes/epub_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 1×1 PNG（合法图片，供封面与章节内嵌图渲染）。
Uint8List _png1x1() => Uint8List.fromList(
  base64.decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
    'z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  ),
);

const String _containerXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''';

const String _opf = '''
<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>测试之书</dc:title>
    <dc:identifier id="uid">test-001</dc:identifier>
    <meta name="cover" content="cover-img"/>
  </metadata>
  <manifest>
    <item id="cover-img" href="images/cover.png" media-type="image/png" properties="cover-image"/>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="ch1"/>
    <itemref idref="ch2"/>
  </spine>
</package>
''';

const String _nav = '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head>
<body>
<nav epub:type="toc">
<ol>
<li><a href="ch1.xhtml">第一章 开始</a></li>
<li><a href="ch2.xhtml">第二章 继续</a></li>
</ol>
</nav>
</body>
</html>
''';

const String _ch1 = '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>ch1</title></head>
<body>
<h1>第一章 开始</h1>
<p>这是<b>粗体</b>与<i>斜体</i>的段落。</p>
<ul><li>甲</li><li>乙</li></ul>
<blockquote><p>引用句</p></blockquote>
<img src="images/cover.png" alt="插图"/>
<p>见<a href="https://example.com">示例链接</a>。</p>
</body>
</html>
''';

const String _ch2 = '''
<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
<head><title>ch2</title></head>
<body><h1>第二章 继续</h1><p>第二章正文内容。</p></body>
</html>
''';

/// 构造最小合法 EPUB（zip 容器，全内存）。
Uint8List buildEpub({bool withNav = true}) {
  final Archive archive = Archive();
  void addText(String name, String content) {
    final List<int> data = utf8.encode(content);
    archive.add(ArchiveFile(name, data.length, data));
  }

  addText('mimetype', 'application/epub+zip');
  addText('META-INF/container.xml', _containerXml);
  addText('OEBPS/content.opf', _opf);
  if (withNav) addText('OEBPS/nav.xhtml', _nav);
  addText('OEBPS/ch1.xhtml', _ch1);
  addText('OEBPS/ch2.xhtml', _ch2);
  final Uint8List png = _png1x1();
  archive.add(ArchiveFile('OEBPS/images/cover.png', png.length, png));
  return ZipEncoder().encodeBytes(archive);
}

/// 只含普通文件的合法 zip（非 EPUB）。
Uint8List buildPlainZip() {
  final Archive archive = Archive();
  final List<int> data = utf8.encode('hello');
  archive.add(ArchiveFile('readme.txt', data.length, data));
  return ZipEncoder().encodeBytes(archive);
}

/// 正文里文本为 [plain] 的 RichText 中最大的字号（heading vs AppBar 标题消歧）。
double _maxFontSizeOf(WidgetTester tester, String plain) {
  double max = 0;
  void walk(InlineSpan span) {
    if (span is! TextSpan) return;
    final double? fs = span.style?.fontSize;
    if (fs != null && fs > max) max = fs;
    for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
      walk(child);
    }
  }

  for (final RichText r in tester.widgetList<RichText>(find.byType(RichText))) {
    if (r.text.toPlainText() != plain) continue;
    walk(r.text);
  }
  return max;
}

Future<void> _openBook(WidgetTester tester, {Uint8List? bytes}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: EpubPane(bytes: bytes ?? buildEpub(), sourceName: '测试之书.epub'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('封面页 → 开始阅读 → 渲染标题/段落/列表/内嵌图片', (WidgetTester tester) async {
    await _openBook(tester);

    // 封面页：封面图 + 书名 + 入口按钮。
    expect(find.text('开始阅读'), findsOneWidget);
    expect(find.text('测试之书'), findsOneWidget);
    expect(find.byType(Image), findsAtLeastNWidgets(1));

    await tester.tap(find.text('开始阅读'));
    await tester.pumpAndSettle();

    // 第一章：h1 标题、粗斜体段落、列表、引用、内嵌图、链接文本。
    expect(find.text('第一章 开始', findRichText: true), findsWidgets);
    expect(find.textContaining('粗体', findRichText: true), findsWidgets);
    expect(find.text('甲', findRichText: true), findsWidgets);
    expect(find.text('引用句', findRichText: true), findsWidgets);
    expect(find.textContaining('示例链接', findRichText: true), findsWidgets);
    expect(find.byType(Image), findsAtLeastNWidgets(1)); // 章节内嵌图
    expect(find.text('第 1 / 2 章'), findsOneWidget);

    // 粗体/斜体/行内格式确实落在 RichText span 样式上。
    final Iterable<TextSpan> spans = _allSpans(tester);
    expect(
      spans.any(
        (TextSpan s) =>
            s.style?.fontWeight == FontWeight.w700 &&
            (s.children ?? const <InlineSpan>[]).any(
              (InlineSpan c) => c is TextSpan && c.text == '粗体',
            ),
      ),
      isTrue,
      reason: '粗体应渲染为 w700 span',
    );
    expect(
      spans.any(
        (TextSpan s) =>
            s.style?.fontStyle == FontStyle.italic &&
            (s.children ?? const <InlineSpan>[]).any(
              (InlineSpan c) => c is TextSpan && c.text == '斜体',
            ),
      ),
      isTrue,
      reason: '斜体应渲染为 italic span',
    );
  });

  testWidgets('目录抽屉打开并跳转第二章，进度同步', (WidgetTester tester) async {
    await _openBook(tester);
    await tester.tap(find.text('开始阅读'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('目录'));
    await tester.pumpAndSettle();
    expect(find.text('目录'), findsAtLeastNWidgets(1));
    expect(find.text('第一章 开始'), findsWidgets);
    expect(find.text('第二章 继续'), findsWidgets);

    await tester.tap(find.text('第二章 继续'));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(find.text('第二章正文内容。', findRichText: true), findsWidgets);
    expect(find.text('第 2 / 2 章'), findsOneWidget);
  });

  testWidgets('上一章/下一章切换与 A+/A- 字号调节', (WidgetTester tester) async {
    await _openBook(tester);
    await tester.tap(find.text('开始阅读'));
    await tester.pumpAndSettle();

    // 下一章 → 第 2 章；最后一章时按钮禁用。
    await tester.tap(find.byTooltip('下一章'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 / 2 章'), findsOneWidget);
    expect(find.text('第二章正文内容。', findRichText: true), findsWidgets);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip('下一章'),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNull,
    );

    // 上一章 → 回到第 1 章。
    await tester.tap(find.byTooltip('上一章'));
    await tester.pumpAndSettle();
    expect(find.text('第 1 / 2 章'), findsOneWidget);

    // 字号调节：A+ 放大标题，A- 复原。
    final double before = _maxFontSizeOf(tester, '第一章 开始');
    expect(before, greaterThan(16));
    await tester.tap(find.text('A+'));
    await tester.pumpAndSettle();
    final double after = _maxFontSizeOf(tester, '第一章 开始');
    expect(after, greaterThan(before));
    await tester.tap(find.text('A-'));
    await tester.pumpAndSettle();
    expect(_maxFontSizeOf(tester, '第一章 开始'), before);
  });

  testWidgets('损坏字节显示错误态', (WidgetTester tester) async {
    await _openBook(
      tester,
      bytes: Uint8List.fromList(const <int>[1, 2, 3, 4, 5, 6, 7, 8]),
    );
    expect(find.text(epubErrorText), findsOneWidget);
    expect(find.text('开始阅读'), findsNothing);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('合法 zip 但非 EPUB 显示错误态', (WidgetTester tester) async {
    await _openBook(tester, bytes: buildPlainZip());
    expect(find.text(epubErrorText), findsOneWidget);
  });

  testWidgets('空字节显示错误态', (WidgetTester tester) async {
    await _openBook(tester, bytes: Uint8List(0));
    expect(find.text(epubErrorText), findsOneWidget);
  });
}

/// 收集整棵树所有 TextSpan（含嵌套子 span）。
Iterable<TextSpan> _allSpans(WidgetTester tester) {
  final List<TextSpan> out = <TextSpan>[];
  void walk(InlineSpan span) {
    if (span is! TextSpan) return;
    out.add(span);
    for (final InlineSpan? child in span.children ?? const <InlineSpan>[]) {
      if (child != null) walk(child);
    }
  }

  for (final RichText r in tester.widgetList<RichText>(find.byType(RichText))) {
    walk(r.text);
  }
  return out;
}
