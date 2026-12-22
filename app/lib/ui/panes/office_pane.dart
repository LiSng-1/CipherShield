// M3 · Office 轻量渲染（docs/21 §0 M3 / §1 红线 / §2 分发 / §6 依赖 / §7 i18n）
//
// - 明文不落盘（红线 1）：docx/xlsx/pptx 的 zip 解包与 XML 解析全部在内存完成，
//   不写任何临时文件。
// - 不引渲染库（红线 6）：`archive` 解包 + `xml` 解析 + 自绘轻量排版，
//   目标是「能读」，不追求与 Word/Excel/PowerPoint 一致的排版。
// - 中文文案硬编码（红线 3）：i18n 由 lead 在全部模块完成后统一提取。
// - 分发由 lead 统一接入 file_viewer_page.dart；本文件只提供 `OfficePane`。

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 打不开时的统一错误文案（zip 损坏 / XML 损坏 / 结构缺失）。
const String officeErrorCorruptText = '文件已损坏，或不是有效的 Office 文档';

/// 不是 docx/xlsx/pptx 任一 OOXML 容器。
const String officeErrorUnsupportedText = '暂不支持该 Office 文件类型';

/// 解析成功但没有可显示内容（空文档 / 空工作表 / 空演示）。
const String officeEmptyText = '该文件不包含可显示的内容';

/// 表格没有单元格时的占位文案。
const String officeSheetEmptyText = '该工作表没有内容';

/// pptx 页码导航文案（index 从 0 开始）。
String officePageIndicatorText(int index, int total) =>
    '第 ${index + 1} / $total 页';

const String officePrevPageText = '上一页';
const String officeNextPageText = '下一页';

/// OOXML 解析失败（损坏 / 非 OOXML / 关键条目缺失）。
class OfficeFormatException implements Exception {
  const OfficeFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 文件容器类型，按 zip 内关键条目判定（不依赖扩展名）。
enum OfficeFormat { docx, xlsx, pptx }

/// 解析结果：按 [format] 只有对应字段非空。
class OfficeDocument {
  const OfficeDocument({
    required this.format,
    this.paragraphs = const <DocxParagraph>[],
    this.sheets = const <XlsxSheet>[],
    this.slides = const <PptxSlide>[],
  });

  final OfficeFormat format;
  final List<DocxParagraph> paragraphs;
  final List<XlsxSheet> sheets;
  final List<PptxSlide> slides;
}

/// docx 一段内的连续同格式文本。
class DocxSpan {
  const DocxSpan({
    required this.text,
    this.bold = false,
    this.italic = false,
  });

  final String text;
  final bool bold;
  final bool italic;
}

/// docx 段落：标题级别（0=正文）、列表标记与缩进层级、富文本片段。
class DocxParagraph {
  const DocxParagraph({
    required this.spans,
    this.headingLevel = 0,
    this.listItem = false,
    this.indentLevel = 0,
  });

  final List<DocxSpan> spans;
  final int headingLevel;
  final bool listItem;
  final int indentLevel;

  bool get isEmpty => spans.every((DocxSpan s) => s.text.trim().isEmpty);
}

/// xlsx 工作表：已矩形化的行（每行列数一致，空单元格为 ''）。
class XlsxSheet {
  const XlsxSheet({required this.name, required this.rows});

  final String name;
  final List<List<String>> rows;
}

/// pptx 幻灯片：文本框内容块（已按文档顺序取非空文本）。
class PptxSlide {
  const PptxSlide({required this.blocks});

  final List<String> blocks;
}

// ---------------------------------------------------------------------------
// 解析
// ---------------------------------------------------------------------------

String? _readEntryText(Archive archive, String name) {
  final ArchiveFile? file = archive.findFile(name);
  if (file == null) return null;
  try {
    return utf8.decode(file.content, allowMalformed: true);
  } catch (_) {
    return null;
  }
}

/// 取 [parent] 的直接子元素中 local name 为 [local] 的第一个。
XmlElement? _firstByLocal(XmlNode parent, String local) {
  for (final XmlNode child in parent.children) {
    if (child is XmlElement && child.name.local == local) return child;
  }
  return null;
}

/// OOXML 开关属性：`<w:b/>` 缺省为开，`w:val="false"/0/off"` 为关。
bool _onOff(XmlElement? element) {
  if (element == null) return false;
  final String? raw = element.getAttribute('val', namespace: '*');
  if (raw == null) return true;
  final String v = raw.toLowerCase();
  return v != 'false' && v != '0' && v != 'off';
}

/// `Heading1..9` / `Title` / `Subtitle` → 标题级别；其他样式视为正文。
int _headingLevel(String? style) {
  if (style == null || style.isEmpty) return 0;
  final String s = style.toLowerCase();
  final Match? m = RegExp(r'^heading([1-9])$').firstMatch(s);
  if (m != null) return int.parse(m.group(1)!);
  if (s == 'title') return 1;
  if (s == 'subtitle') return 2;
  return 0;
}

/// 解析 `word/document.xml` → 段落列表（含标题/粗斜体/列表信息）。
List<DocxParagraph> _parseDocx(Archive archive) {
  final String? xmlText = _readEntryText(archive, 'word/document.xml');
  if (xmlText == null) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  final XmlDocument doc = XmlDocument.parse(xmlText);
  final XmlElement? body = _firstByLocal(doc.rootElement, 'body');
  if (body == null) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  final List<DocxParagraph> out = <DocxParagraph>[];
  for (final XmlElement p in body.findAllElements('p', namespace: '*')) {
    String? style;
    bool listItem = false;
    int indentLevel = 0;
    final XmlElement? pPr = _firstByLocal(p, 'pPr');
    if (pPr != null) {
      style = _firstByLocal(pPr, 'pStyle')?.getAttribute('val', namespace: '*');
      final XmlElement? numPr = _firstByLocal(pPr, 'numPr');
      if (numPr != null) {
        listItem = true;
        final String? rawLevel = _firstByLocal(
          numPr,
          'ilvl',
        )?.getAttribute('val', namespace: '*');
        indentLevel = (int.tryParse(rawLevel ?? '') ?? 0).clamp(0, 8);
      }
    }
    final List<DocxSpan> spans = <DocxSpan>[];
    for (final XmlElement r in p.findAllElements('r', namespace: '*')) {
      final XmlElement? rPr = _firstByLocal(r, 'rPr');
      final bool bold = _onOff(rPr == null ? null : _firstByLocal(rPr, 'b'));
      final bool italic = _onOff(rPr == null ? null : _firstByLocal(rPr, 'i'));
      final StringBuffer buf = StringBuffer();
      for (final XmlNode node in r.children) {
        if (node is XmlText) {
          buf.write(node.value);
          continue;
        }
        if (node is! XmlElement) continue;
        switch (node.name.local) {
          case 't':
            buf.write(node.innerText);
          case 'br':
          case 'cr':
            buf.write('\n');
          case 'tab':
            buf.write('\t');
          default:
            break;
        }
      }
      final String text = buf.toString();
      if (text.isEmpty) continue;
      spans.add(DocxSpan(text: text, bold: bold, italic: italic));
    }
    out.add(
      DocxParagraph(
        spans: spans,
        headingLevel: _headingLevel(style),
        listItem: listItem,
        indentLevel: indentLevel,
      ),
    );
  }
  return out;
}

/// `xl/_rels/workbook.xml.rels` → {rId: 相对 xl/ 的 target}。
Map<String, String> _parseWorkbookRels(String xmlText) {
  final XmlDocument doc = XmlDocument.parse(xmlText);
  final Map<String, String> out = <String, String>{};
  for (final XmlElement rel in doc.rootElement.findAllElements(
    'Relationship',
    namespace: '*',
  )) {
    final String? id = rel.getAttribute('Id', namespace: '*');
    final String? target = rel.getAttribute('Target', namespace: '*');
    if (id != null && target != null && target.isNotEmpty) out[id] = target;
  }
  return out;
}

/// 把 rels 里的相对 target 解析成 zip 内路径（相对 `xl/`，支持 `../`）。
String _resolvePartPath(String baseDir, String target) {
  if (target.startsWith('/')) return target.substring(1);
  final List<String> out = <String>[];
  for (final String part in <String>[
    ...baseDir.split('/'),
    ...target.split('/'),
  ]) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(part);
  }
  return out.join('/');
}

/// rels/workbook 缺失时的兜底：按 `sheetN.xml` 数字顺序收集。
List<String> _fallbackSheetPaths(Archive archive) {
  final RegExp re = RegExp(r'^xl/worksheets/sheet(\d+)\.xml$');
  final List<({int n, String path})> found = <({int n, String path})>[];
  for (final ArchiveFile f in archive.files) {
    final Match? m = re.firstMatch(f.name);
    if (m != null) {
      found.add((n: int.parse(m.group(1)!), path: f.name));
    }
  }
  found.sort((a, b) => a.n.compareTo(b.n));
  return <String>[for (final ({int n, String path}) e in found) e.path];
}

/// 单元格文本：共享字符串 / 内联字符串 / 公式结果 / 数值 / 布尔。
String _cellText(XmlElement c, List<String> shared) {
  final String? type = c.getAttribute('t', namespace: '*');
  if (type == 'inlineStr') {
    final StringBuffer buf = StringBuffer();
    for (final XmlElement t in c.findAllElements('t', namespace: '*')) {
      buf.write(t.innerText);
    }
    return buf.toString();
  }
  final String? raw = _firstByLocal(c, 'v')?.innerText;
  if (raw == null) return '';
  if (type == 's') {
    final int? i = int.tryParse(raw);
    if (i == null || i < 0 || i >= shared.length) return '';
    return shared[i];
  }
  if (type == 'b') {
    return raw == '1' || raw.toLowerCase() == 'true' ? 'TRUE' : 'FALSE';
  }
  return raw;
}

/// A→0、B→1、…、AA→26；ref 缺失或非法返回 -1。
int _columnIndex(String? ref) {
  if (ref == null || ref.isEmpty) return -1;
  int idx = 0;
  for (final int code in ref.codeUnits) {
    if (code >= 0x41 && code <= 0x5A) {
      idx = idx * 26 + (code - 0x40);
    } else if (code >= 0x61 && code <= 0x7A) {
      idx = idx * 26 + (code - 0x60);
    } else {
      break;
    }
  }
  return idx <= 0 ? -1 : idx - 1;
}

/// 解析 `xl/sharedStrings.xml` + 全部工作表 → 工作表列表。
List<XlsxSheet> _parseXlsx(Archive archive) {
  final List<String> shared = <String>[];
  final String? sharedXml = _readEntryText(archive, 'xl/sharedStrings.xml');
  if (sharedXml != null) {
    final XmlDocument doc = XmlDocument.parse(sharedXml);
    for (final XmlElement si in doc.rootElement.findAllElements(
      'si',
      namespace: '*',
    )) {
      final StringBuffer buf = StringBuffer();
      for (final XmlElement t in si.findAllElements('t', namespace: '*')) {
        buf.write(t.innerText);
      }
      shared.add(buf.toString());
    }
  }

  // 工作表名称与路径：优先 workbook.xml + rels，缺失时按文件名兜底。
  final List<String> names = <String>[];
  final List<String> paths = <String>[];
  final String? wbXml = _readEntryText(archive, 'xl/workbook.xml');
  final String? relsXml = _readEntryText(
    archive,
    'xl/_rels/workbook.xml.rels',
  );
  Map<String, String> rels = <String, String>{};
  if (relsXml != null) {
    try {
      rels = _parseWorkbookRels(relsXml);
    } catch (_) {
      rels = <String, String>{};
    }
  }
  if (wbXml != null) {
    try {
      final XmlDocument wb = XmlDocument.parse(wbXml);
      for (final XmlElement s in wb.rootElement.findAllElements(
        'sheet',
        namespace: '*',
      )) {
        final String? rid = s.getAttribute('id', namespace: '*');
        final String? target = rid == null ? null : rels[rid];
        names.add(s.getAttribute('name', namespace: '*') ?? '');
        paths.add(
          target == null ? '' : _resolvePartPath('xl', target),
        );
      }
    } catch (_) {
      names.clear();
      paths.clear();
    }
  }
  if (paths.isEmpty || paths.any((String p) => p.isEmpty)) {
    final List<String> fallback = _fallbackSheetPaths(archive);
    paths
      ..clear()
      ..addAll(fallback);
    names
      ..clear()
      ..addAll(<String>[
        for (int i = 0; i < fallback.length; i++)
          gL10n?.office_sheet_default_name(i + 1) ?? '工作表 ${i + 1}',
      ]);
  }
  // 名称与路径数量不齐时按路径补齐（保底始终有名字可显示）。
  while (names.length < paths.length) {
    names.add(
      gL10n?.office_sheet_default_name(names.length + 1) ??
          '工作表 ${names.length + 1}',
    );
  }

  final List<XlsxSheet> out = <XlsxSheet>[];
  for (int i = 0; i < paths.length; i++) {
    final String? sheetXml = paths[i].isEmpty
        ? null
        : _readEntryText(archive, paths[i]);
    final String name = names[i].isEmpty
        ? gL10n?.office_sheet_default_name(i + 1) ?? '工作表 ${i + 1}'
        : names[i];
    if (sheetXml == null) {
      out.add(XlsxSheet(name: name, rows: const <List<String>>[]));
      continue;
    }
    out.add(
      XlsxSheet(name: name, rows: _parseSheetRows(sheetXml, shared)),
    );
  }
  return out;
}

/// `sheetN.xml` → 矩形行数组（按 r 属性定位行、按 ref 定位列，稀疏补齐）。
List<List<String>> _parseSheetRows(String xmlText, List<String> shared) {
  final XmlDocument doc = XmlDocument.parse(xmlText);
  final XmlElement? sheetData = _firstByLocal(doc.rootElement, 'sheetData');
  if (sheetData == null) return const <List<String>>[];

  final List<Map<int, String>> rowMaps = <Map<int, String>>[];
  int maxCol = 0;
  for (final XmlElement row in sheetData.findElements('row', namespace: '*')) {
    final int declared =
        int.tryParse(row.getAttribute('r', namespace: '*') ?? '') ?? -1;
    final int rowIndex = declared > 0 ? declared - 1 : rowMaps.length;
    while (rowMaps.length <= rowIndex) {
      rowMaps.add(<int, String>{});
    }
    final Map<int, String> cells = rowMaps[rowIndex];
    for (final XmlElement c in row.findElements('c', namespace: '*')) {
      int col = _columnIndex(c.getAttribute('r', namespace: '*'));
      if (col < 0) {
        col = cells.isEmpty ? 0 : cells.keys.reduce(math.max) + 1;
      }
      cells[col] = _cellText(c, shared);
      if (col + 1 > maxCol) maxCol = col + 1;
    }
  }
  if (maxCol == 0) return const <List<String>>[];
  return <List<String>>[
    for (final Map<int, String> cells in rowMaps)
      <String>[for (int c = 0; c < maxCol; c++) cells[c] ?? ''],
  ];
}

/// 解析 `ppt/slides/slideN.xml` → 按页码排序的文本块列表。
List<PptxSlide> _parsePptx(Archive archive) {
  final RegExp re = RegExp(r'^ppt/slides/slide(\d+)\.xml$');
  final List<({int n, String path})> found = <({int n, String path})>[];
  for (final ArchiveFile f in archive.files) {
    final Match? m = re.firstMatch(f.name);
    if (m != null) {
      found.add((n: int.parse(m.group(1)!), path: f.name));
    }
  }
  found.sort((a, b) => a.n.compareTo(b.n));

  final List<PptxSlide> out = <PptxSlide>[];
  for (final ({int n, String path}) e in found) {
    final String? xmlText = _readEntryText(archive, e.path);
    if (xmlText == null) continue;
    final XmlDocument doc = XmlDocument.parse(xmlText);
    final List<String> blocks = <String>[];
    for (final XmlElement sp in doc.rootElement.findAllElements(
      'sp',
      namespace: '*',
    )) {
      final XmlElement? txBody = _firstByLocal(sp, 'txBody');
      if (txBody == null) continue;
      final StringBuffer buf = StringBuffer();
      for (final XmlElement p in txBody.findElements('p', namespace: '*')) {
        if (buf.isNotEmpty) buf.write('\n');
        for (final XmlNode node in p.children) {
          if (node is! XmlElement) continue;
          if (node.name.local == 'r') {
            for (final XmlElement t in node.findAllElements(
              't',
              namespace: '*',
            )) {
              buf.write(t.innerText);
            }
          } else if (node.name.local == 'br') {
            buf.write('\n');
          }
        }
      }
      final String text = buf.toString().trim();
      if (text.isNotEmpty) blocks.add(text);
    }
    out.add(PptxSlide(blocks: blocks));
  }
  return out;
}

/// 解析 docx/xlsx/pptx 字节（全内存）。
///
/// 失败抛 [OfficeFormatException]：zip 打不开/结构损坏 → 损坏文案；
/// 三种容器都不匹配 → 不支持文案。
OfficeDocument parseOfficeDocument(Uint8List bytes) {
  if (bytes.isEmpty) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, throwOnError: true);
  } catch (_) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  // 解不出任何条目：非 zip 或中心目录损坏，统一按损坏处理。
  if (archive.isEmpty) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  final bool hasDocx = archive.findFile('word/document.xml') != null;
  final bool hasXlsx =
      archive.findFile('xl/workbook.xml') != null ||
      archive.files.any((ArchiveFile f) => f.name.startsWith('xl/worksheets/'));
  final bool hasPptx =
      archive.findFile('ppt/presentation.xml') != null ||
      archive.files.any((ArchiveFile f) => f.name.startsWith('ppt/slides/'));
  try {
    if (hasDocx) {
      return OfficeDocument(
        format: OfficeFormat.docx,
        paragraphs: _parseDocx(archive),
      );
    }
    if (hasXlsx) {
      return OfficeDocument(
        format: OfficeFormat.xlsx,
        sheets: _parseXlsx(archive),
      );
    }
    if (hasPptx) {
      return OfficeDocument(
        format: OfficeFormat.pptx,
        slides: _parsePptx(archive),
      );
    }
  } on OfficeFormatException {
    rethrow;
  } catch (_) {
    throw OfficeFormatException(
      gL10n?.office_error_corrupt ?? officeErrorCorruptText,
    );
  }
  throw OfficeFormatException(
    gL10n?.office_error_unsupported ?? officeErrorUnsupportedText,
  );
}

// ---------------------------------------------------------------------------
// 渲染
// ---------------------------------------------------------------------------

/// Office 轻量渲染面板：docx 段落流 / xlsx 表格（多 sheet 切换）/
/// pptx 逐页幻灯片（页码导航）。
class OfficePane extends StatefulWidget {
  const OfficePane({
    super.key,
    required this.bytes,
    required this.sourceName,
  });

  /// 已解密的 Office 原文，仅驻内存，不写明文临时文件。
  final Uint8List bytes;

  /// 供展示的来源文件名。
  final String sourceName;

  @override
  State<OfficePane> createState() => _OfficePaneState();
}

class _OfficePaneState extends State<OfficePane> {
  OfficeDocument? _doc;
  String? _error;

  /// xlsx 当前工作表下标。
  int _sheetIndex = 0;

  /// pptx 当前幻灯片下标。
  int _slideIndex = 0;

  @override
  void initState() {
    super.initState();
    try {
      _doc = parseOfficeDocument(widget.bytes);
    } on OfficeFormatException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = gL10n?.office_error_corrupt ?? officeErrorCorruptText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? error = _error;
    if (error != null) {
      return _ErrorView(message: error, sourceName: widget.sourceName);
    }
    final OfficeDocument doc = _doc!;
    switch (doc.format) {
      case OfficeFormat.docx:
        return _buildDocx(doc);
      case OfficeFormat.xlsx:
        return _buildXlsx(doc);
      case OfficeFormat.pptx:
        return _buildPptx(doc);
    }
  }

  Widget _buildDocx(OfficeDocument doc) {
    final List<DocxParagraph> paragraphs = doc.paragraphs;
    if (paragraphs.every((DocxParagraph p) => p.isEmpty)) {
      return const _EmptyView();
    }
    return ColoredBox(
      color: DsColors.bg,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xxl,
        ),
        itemCount: paragraphs.length,
        itemBuilder: (BuildContext context, int i) =>
            _DocxParagraphView(paragraph: paragraphs[i]),
      ),
    );
  }

  Widget _buildXlsx(OfficeDocument doc) {
    final List<XlsxSheet> sheets = doc.sheets;
    if (sheets.isEmpty) return const _EmptyView();
    final int index = _sheetIndex.clamp(0, sheets.length - 1);
    return ColoredBox(
      color: DsColors.bg,
      child: Column(
        children: <Widget>[
          if (sheets.length > 1)
            _SheetTabs(
              sheets: sheets,
              index: index,
              onSelect: (int i) => setState(() => _sheetIndex = i),
            ),
          Expanded(child: _SheetTable(sheet: sheets[index])),
        ],
      ),
    );
  }

  Widget _buildPptx(OfficeDocument doc) {
    final List<PptxSlide> slides = doc.slides;
    if (slides.isEmpty) return const _EmptyView();
    final int index = _slideIndex.clamp(0, slides.length - 1);
    return ColoredBox(
      color: DsColors.bg,
      child: Column(
        children: <Widget>[
          Expanded(
            child: Center(
              child: _SlideCard(slide: slides[index]),
            ),
          ),
          _SlideNav(
            index: index,
            total: slides.length,
            onPrev: index > 0
                ? () => setState(() => _slideIndex = index - 1)
                : null,
            onNext: index + 1 < slides.length
                ? () => setState(() => _slideIndex = index + 1)
                : null,
          ),
        ],
      ),
    );
  }
}

/// docx 段落视图：标题/正文样式 + 粗斜体片段 + 列表缩进前缀。
class _DocxParagraphView extends StatelessWidget {
  const _DocxParagraphView({required this.paragraph});

  final DocxParagraph paragraph;

  static const List<double> _headingSizes = <double>[
    0,
    20,
    17.5,
    15.5,
    14.5,
    14,
    13.5,
    13,
    13,
    13,
  ];

  @override
  Widget build(BuildContext context) {
    final DocxParagraph p = paragraph;
    if (p.isEmpty) return const SizedBox(height: 8);

    final int level = p.headingLevel;
    final TextStyle base = level > 0
        ? TextStyle(
            fontSize: level < _headingSizes.length
                ? _headingSizes[level]
                : 13,
            height: 1.35,
            fontWeight: level <= 2 ? FontWeight.w800 : FontWeight.w700,
            color: DsColors.text,
          )
        : TextStyle(
            fontSize: 14,
            height: 1.6,
            color: DsColors.text,
          );

    final List<InlineSpan> children = <InlineSpan>[
      if (p.listItem)
        TextSpan(
          text: '• ',
          style: TextStyle(color: DsColors.textSecondary),
        ),
      for (final DocxSpan s in p.spans)
        TextSpan(
          text: s.text,
          style: TextStyle(
            fontWeight: s.bold ? FontWeight.w700 : null,
            fontStyle: s.italic ? FontStyle.italic : null,
          ),
        ),
    ];

    return Padding(
      padding: EdgeInsets.only(
        top: 5,
        bottom: 5,
        left: p.listItem ? DsSpace.sm + p.indentLevel * 18.0 : 0,
      ),
      child: Text.rich(
        TextSpan(style: base, children: children),
        textAlign: level > 0 ? TextAlign.left : TextAlign.justify,
      ),
    );
  }
}

/// xlsx 顶部工作表切换（多 sheet 时显示）。
class _SheetTabs extends StatelessWidget {
  const _SheetTabs({
    required this.sheets,
    required this.index,
    required this.onSelect,
  });

  final List<XlsxSheet> sheets;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: DsColors.surface,
      child: SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
          itemCount: sheets.length,
          separatorBuilder: (BuildContext context, int _) =>
              const SizedBox(width: DsSpace.sm),
          itemBuilder: (BuildContext context, int i) {
            final bool selected = i == index;
            return InkWell(
              onTap: () => onSelect(i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: selected ? DsColors.primary : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
                ),
                child: Text(
                  sheets[i].name,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? DsColors.primary : DsColors.textSecondary,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// xlsx 表格：列宽按内容自适应（CJK 记 2 宽），横向滚动。
class _SheetTable extends StatelessWidget {
  const _SheetTable({required this.sheet});

  final XlsxSheet sheet;

  /// 估算显示宽度单位（CJK/全角记 2，其余记 1）。
  static int _displayUnits(String s) {
    int units = 0;
    for (final int rune in s.runes) {
      units += rune > 0x2E7F ? 2 : 1;
    }
    return units;
  }

  static double _columnWidth(List<List<String>> rows, int col) {
    int units = 0;
    for (final List<String> row in rows) {
      if (col >= row.length) continue;
      units = math.max(units, _displayUnits(row[col]));
    }
    return (units * 7.6 + 22).clamp(76.0, 320.0);
  }

  @override
  Widget build(BuildContext context) {
    final List<List<String>> rows = sheet.rows;
    if (rows.isEmpty) {
      return _EmptyView(text: l10n(context).office_sheet_empty);
    }
    final int columns = rows.fold<int>(
      0,
      (int acc, List<String> row) => math.max(acc, row.length),
    );
    if (columns == 0) {
      return _EmptyView(text: l10n(context).office_sheet_empty);
    }
    final List<double> widths = List<double>.generate(
      columns,
      (int c) => _columnWidth(rows, c),
    );
    return ColoredBox(
      color: DsColors.bg,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (int r = 0; r < rows.length; r++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (int c = 0; c < columns; c++)
                      _Cell(
                        text: c < rows[r].length ? rows[r][c] : '',
                        width: widths[c],
                        header: r == 0,
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({
    required this.text,
    required this.width,
    required this.header,
  });

  final String text;
  final double width;
  final bool header;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: header ? DsColors.surface : null,
        border: Border.all(color: DsColors.outline, width: 0.5),
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          height: 1.35,
          fontWeight: header ? FontWeight.w700 : FontWeight.w400,
          color: header ? DsColors.text : DsColors.textSecondary,
        ),
      ),
    );
  }
}

/// pptx 单页幻灯片卡片（16:9，内容可滚动）。
class _SlideCard extends StatelessWidget {
  const _SlideCard({required this.slide});

  final PptxSlide slide;

  @override
  Widget build(BuildContext context) {
    final PptxSlide s = slide;
    return Padding(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: DsColors.surface,
            borderRadius: BorderRadius.circular(DsRadius.md),
            border: Border.all(color: DsColors.outline),
          ),
          clipBehavior: Clip.antiAlias,
              child: s.blocks.isEmpty
                  ? Center(
                      child: Text(
                        l10n(context).office_empty,
                        style: TextStyle(
                          fontSize: 13,
                          color: DsColors.textTertiary,
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(DsSpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      for (final String block in s.blocks)
                        Padding(
                          padding: const EdgeInsets.only(bottom: DsSpace.md),
                          child: Text(
                            block,
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.5,
                              color: DsColors.text,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// pptx 底部页码导航：上一页 / 第 n / N 页 / 下一页。
class _SlideNav extends StatelessWidget {
  const _SlideNav({
    required this.index,
    required this.total,
    required this.onPrev,
    required this.onNext,
  });

  final int index;
  final int total;
  final VoidCallback? onPrev;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: DsColors.surface,
        border: Border(top: BorderSide(color: DsColors.outline, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
          child: Row(
            children: <Widget>[
              IconButton(
                tooltip: l10n(context).office_prev_page,
                onPressed: onPrev,
                icon: Icon(
                  Icons.chevron_left_rounded,
                  color: onPrev == null ? DsColors.textTertiary : DsColors.text,
                ),
              ),
              Expanded(
                  child: Center(
                    child: Text(
                      l10n(context).office_page_indicator(index + 1, total),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      color: DsColors.text,
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n(context).office_next_page,
                onPressed: onNext,
                icon: Icon(
                  Icons.chevron_right_rounded,
                  color: onNext == null ? DsColors.textTertiary : DsColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 无内容占位。
class _EmptyView extends StatelessWidget {
  const _EmptyView({this.text});

  final String? text;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DsColors.bg,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(DsSpace.xl),
          child: Text(
            text ?? l10n(context).office_empty,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: DsColors.textSecondary),
          ),
        ),
      ),
    );
  }
}

/// 打开失败占位（损坏 / 非 OOXML / 结构缺失）。
class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.sourceName});

  final String message;
  final String sourceName;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DsColors.bg,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(DsSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.error_outline, size: 44, color: DsColors.textTertiary),
              const SizedBox(height: DsSpace.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: DsColors.textSecondary),
              ),
              const SizedBox(height: DsSpace.sm),
              Text(
                sourceName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: DsColors.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
