// M3 Office 轻量渲染（docs/21 §0 M3 / §1 红线 / §6 依赖 / §7 i18n）
//
// 三格式夹具在测试内用 `archive` 打包 + 手写 OOXML 构造，覆盖：
// 解析断言（段落/标题/粗斜体/列表、多 sheet 表格、多页幻灯片）、
// 渲染断言（TextSpan 样式、表格单元格、页码导航）、sheet 切换/翻页，
// 以及损坏包 / 非 OOXML / 空文档的错误态（中文硬编码文案）。

import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cipher_shield/ui/panes/office_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 用 `archive` 把若干文本条目打成 zip 字节（模拟 OOXML 容器）。
Uint8List _zip(Map<String, String> entries) {
  final Archive archive = Archive();
  entries.forEach((String name, String content) {
    archive.addFile(ArchiveFile.string(name, content));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

// ---------------------------------------------------------------------------
// 夹具：docx
// ---------------------------------------------------------------------------

const String _docxXml =
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:body>'
    '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr>'
    '<w:r><w:t>一级标题</w:t></w:r></w:p>'
    '<w:p><w:r><w:rPr><w:b/></w:rPr><w:t>粗体片段</w:t></w:r>'
    '<w:r><w:rPr><w:i/></w:rPr><w:t>斜体片段</w:t></w:r></w:p>'
    '<w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="7"/></w:numPr></w:pPr>'
    '<w:r><w:t>列表项</w:t></w:r></w:p>'
    '<w:p><w:r><w:t>普通段落</w:t></w:r></w:p>'
    '</w:body></w:document>';

Uint8List _docxBytes() =>
    _zip(<String, String>{'word/document.xml': _docxXml});

// ---------------------------------------------------------------------------
// 夹具：xlsx（双 sheet：共享字符串 + 内联字符串）
// ---------------------------------------------------------------------------

const String _sharedStrings =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<sst xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'count="4" uniqueCount="4">'
    '<si><t>姓名</t></si><si><t>年龄</t></si>'
    '<si><t>张三</t></si><si><t>爱好</t></si>'
    '</sst>';

const String _workbook =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
    '<sheets>'
    '<sheet name="成绩表" sheetId="1" r:id="rId1"/>'
    '<sheet name="第二页" sheetId="2" r:id="rId2"/>'
    '</sheets></workbook>';

const String _workbookRels =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="t" Target="worksheets/sheet1.xml"/>'
    '<Relationship Id="rId2" Type="t" Target="worksheets/sheet2.xml"/>'
    '</Relationships>';

const String _sheet1 =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>'
    '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>'
    '<row r="2"><c r="A2" t="s"><v>2</v></c><c r="B2"><v>28</v></c></row>'
    '<row r="3"><c r="A3" t="s"><v>3</v></c></row>'
    '</sheetData></worksheet>';

const String _sheet2 =
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>'
    '<row r="1"><c r="A1" t="inlineStr"><is><t>内联文本</t></is></c></row>'
    '</sheetData></worksheet>';

Uint8List _xlsxBytes() => _zip(<String, String>{
  'xl/workbook.xml': _workbook,
  'xl/_rels/workbook.xml.rels': _workbookRels,
  'xl/sharedStrings.xml': _sharedStrings,
  'xl/worksheets/sheet1.xml': _sheet1,
  'xl/worksheets/sheet2.xml': _sheet2,
});

// ---------------------------------------------------------------------------
// 夹具：pptx（双页幻灯片）
// ---------------------------------------------------------------------------

String _slideXml(String text) =>
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
    'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
    '<p:cSld><p:spTree>'
    '<p:sp><p:nvSpPr><p:cNvPr id="2" name="文本框"/></p:nvSpPr>'
    '<p:txBody><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:txBody>'
    '</p:sp>'
    '</p:spTree></p:cSld></p:sld>';

Uint8List _pptxBytes() => _zip(<String, String>{
  'ppt/slides/slide1.xml': _slideXml('第一页标题'),
  'ppt/slides/slide2.xml': _slideXml('第二页内容'),
});

// ---------------------------------------------------------------------------
// 工具
// ---------------------------------------------------------------------------

Future<void> _pumpOffice(
  WidgetTester tester,
  Uint8List bytes, {
  String sourceName = '演示.docx',
}) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: OfficePane(bytes: bytes, sourceName: sourceName)),
    ),
  );
  await tester.pump();
}

/// 在已渲染的 `Text`（含 `Text.rich`）里找第一个包含 [needle] 的富文本。
Text _findRich(WidgetTester tester, String needle) {
  for (final Text t in tester.widgetList<Text>(find.byType(Text))) {
    final String plain = t.textSpan?.toPlainText() ?? t.data ?? '';
    if (plain.contains(needle)) return t;
  }
  fail('未找到包含「$needle」的文本');
}

void main() {
  group('docx 解析', () {
    test('段落/标题/粗斜体/列表全部解析出来', () {
      final OfficeDocument doc = parseOfficeDocument(_docxBytes());
      expect(doc.format, OfficeFormat.docx);
      expect(doc.paragraphs, hasLength(4));

      final DocxParagraph heading = doc.paragraphs[0];
      expect(heading.headingLevel, 1, reason: 'Heading1 → 1 级标题');
      expect(heading.spans.single.text, '一级标题');
      expect(heading.listItem, isFalse);

      final DocxParagraph rich = doc.paragraphs[1];
      expect(rich.spans, hasLength(2));
      expect(rich.spans[0].text, '粗体片段');
      expect(rich.spans[0].bold, isTrue);
      expect(rich.spans[0].italic, isFalse);
      expect(rich.spans[1].text, '斜体片段');
      expect(rich.spans[1].bold, isFalse);
      expect(rich.spans[1].italic, isTrue);

      final DocxParagraph item = doc.paragraphs[2];
      expect(item.listItem, isTrue, reason: 'numPr → 列表项');
      expect(item.indentLevel, 1);
      expect(item.spans.single.text, '列表项');

      expect(doc.paragraphs[3].headingLevel, 0);
      expect(doc.paragraphs[3].spans.single.text, '普通段落');
      expect(doc.paragraphs[3].listItem, isFalse);
    });

    test('标题级别与 body 缺失/损坏的表现', () {
      expect(
        () => parseOfficeDocument(
          _zip(<String, String>{'word/document.xml': 'not xml at all'}),
        ),
        throwsA(isA<OfficeFormatException>()),
        reason: 'XML 损坏必须抛 OfficeFormatException',
      );
      expect(
        () => parseOfficeDocument(
          _zip(<String, String>{
            'word/document.xml':
                '<w:document xmlns:w="http://x"></w:document>',
          }),
        ),
        throwsA(isA<OfficeFormatException>()),
        reason: '缺 w:body 视为结构损坏',
      );
    });
  });

  group('docx 渲染', () {
    testWidgets('标题/正文/列表都渲染出来，标题与粗体样式正确', (
      WidgetTester tester,
    ) async {
      await _pumpOffice(tester, _docxBytes(), sourceName: '笔记.docx');

      final Text heading = _findRich(tester, '一级标题');
      expect(heading.textSpan, isNotNull);
      expect(heading.textSpan!.style!.fontSize, 20);
      expect(heading.textSpan!.style!.fontWeight, FontWeight.w800);

      final Text rich = _findRich(tester, '粗体片段');
      final TextSpan root = rich.textSpan! as TextSpan;
      expect(root.toPlainText(), '粗体片段斜体片段');
      final TextSpan first = root.children!.first as TextSpan;
      final TextSpan second = root.children![1] as TextSpan;
      expect(first.text, '粗体片段');
      expect(first.style!.fontWeight, FontWeight.w700, reason: '粗体片段必须加粗');
      expect(second.text, '斜体片段');
      expect(second.style!.fontStyle, FontStyle.italic, reason: '斜体片段必须倾斜');

      expect(_findRich(tester, '列表项').textSpan!.toPlainText(), contains('列表项'));
      expect(_findRich(tester, '普通段落').textSpan!.style!.fontSize, 14);
      expect(tester.takeException(), isNull);
    });
  });

  group('xlsx 解析', () {
    test('共享字符串 + 数值 + 内联字符串，多 sheet 名称与矩形行', () {
      final OfficeDocument doc = parseOfficeDocument(_xlsxBytes());
      expect(doc.format, OfficeFormat.xlsx);
      expect(doc.sheets, hasLength(2), reason: '必须解析出两个 sheet');
      expect(doc.sheets[0].name, '成绩表');
      expect(doc.sheets[1].name, '第二页');

      expect(doc.sheets[0].rows, <List<String>>[
        <String>['姓名', '年龄'],
        <String>['张三', '28'],
        <String>['爱好', ''], // 稀疏行按列矩形化补齐
      ]);
      expect(doc.sheets[1].rows, <List<String>>[
        <String>['内联文本'],
      ]);
    });

    test('缺 sharedStrings 时数值仍可读，缺 rels 时按文件名兜底', () {
      final OfficeDocument doc = parseOfficeDocument(_zip(<String, String>{
        'xl/worksheets/sheet1.xml':
            '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
            '<sheetData><row r="1"><c r="A1"><v>42</v></c></row></sheetData>'
            '</worksheet>',
      }));
      expect(doc.format, OfficeFormat.xlsx);
      expect(doc.sheets, hasLength(1));
      expect(doc.sheets[0].rows, <List<String>>[
        <String>['42'],
      ]);
      expect(doc.sheets[0].name, '工作表 1', reason: '无 workbook 时用中文兜底名');
    });
  });

  group('xlsx 渲染', () {
    testWidgets('单元格渲染，多 sheet 顶部切换', (WidgetTester tester) async {
      await _pumpOffice(tester, _xlsxBytes(), sourceName: '表格.xlsx');

      expect(find.text('成绩表'), findsOneWidget);
      expect(find.text('第二页'), findsOneWidget, reason: '多 sheet 显示切换标签');
      expect(find.text('姓名'), findsWidgets);
      expect(find.text('张三'), findsOneWidget);
      expect(find.text('28'), findsOneWidget);

      await tester.tap(find.text('第二页'));
      await tester.pump();
      expect(
        find.text('内联文本'),
        findsOneWidget,
        reason: '点第二个 sheet 必须切到该表内容',
      );
      expect(find.text('张三'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('pptx 解析', () {
    test('按页码排序的幻灯片与文本块', () {
      final OfficeDocument doc = parseOfficeDocument(_pptxBytes());
      expect(doc.format, OfficeFormat.pptx);
      expect(doc.slides, hasLength(2));
      expect(doc.slides[0].blocks.single, '第一页标题');
      expect(doc.slides[1].blocks.single, '第二页内容');
    });

    test('乱序文件名按数字排序（slide10 不会排在 slide2 前）', () {
      final OfficeDocument doc = parseOfficeDocument(_zip(<String, String>{
        'ppt/slides/slide10.xml': _slideXml('第十页'),
        'ppt/slides/slide2.xml': _slideXml('第二页'),
        'ppt/slides/slide1.xml': _slideXml('第一页'),
      }));
      expect(doc.slides.map((PptxSlide s) => s.blocks.single), <String>[
        '第一页',
        '第二页',
        '第十页',
      ]);
    });
  });

  group('pptx 渲染', () {
    testWidgets('幻灯片内容 + 页码导航 + 翻页', (WidgetTester tester) async {
      await _pumpOffice(tester, _pptxBytes(), sourceName: '演示.pptx');

      expect(find.text('第一页标题'), findsOneWidget);
      expect(find.text(officePageIndicatorText(0, 2)), findsOneWidget);

      final Finder next = find.byTooltip(officeNextPageText);
      expect(next, findsOneWidget);
      await tester.tap(next);
      await tester.pump();

      expect(find.text('第二页内容'), findsOneWidget);
      expect(find.text(officePageIndicatorText(1, 2)), findsOneWidget);
      final Finder nextButton = find.byWidgetPredicate(
        (Widget w) => w is IconButton && w.tooltip == officeNextPageText,
      );
      expect(
        tester.widget<IconButton>(nextButton).onPressed,
        isNull,
        reason: '最后一页必须禁用下一页',
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('错误态（损坏 / 非 OOXML / 空文档）', () {
    testWidgets('非 zip 字节 → 文件损坏文案', (WidgetTester tester) async {
      await _pumpOffice(
        tester,
        Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]),
        sourceName: '坏文件.docx',
      );
      expect(find.text(officeErrorCorruptText), findsOneWidget);
      expect(find.text('坏文件.docx'), findsOneWidget, reason: '错误态显示来源文件名');
      expect(tester.takeException(), isNull);
    });

    testWidgets('空字节 → 文件损坏文案', (WidgetTester tester) async {
      await _pumpOffice(tester, Uint8List(0), sourceName: '空文件.docx');
      expect(find.text(officeErrorCorruptText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('有效 zip 但非 OOXML → 不支持文案', (WidgetTester tester) async {
      await _pumpOffice(
        tester,
        _zip(<String, String>{'readme.txt': '这不是 Office 文件'}),
        sourceName: 'readme.txt',
      );
      expect(find.text(officeErrorUnsupportedText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('zip 内 XML 损坏 → 文件损坏文案', (WidgetTester tester) async {
      await _pumpOffice(
        tester,
        _zip(<String, String>{'word/document.xml': 'not xml at all'}),
        sourceName: '坏文档.docx',
      );
      expect(find.text(officeErrorCorruptText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('docx 没有任何段落 → 空内容文案', (WidgetTester tester) async {
      await _pumpOffice(
        tester,
        _zip(<String, String>{
          'word/document.xml':
              '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
              '<w:body></w:body></w:document>',
        }),
        sourceName: '空文档.docx',
      );
      expect(find.text(officeEmptyText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
