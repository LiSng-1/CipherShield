// M5 · EPUB 电子书阅读器（docs/21 §0 M5 / §1 红线 / §2 分发 / §7 i18n）
//
// - 明文不落盘（红线 1）：zip 解包、container/OPF/nav/ncx 解析、XHTML 子集
//   渲染全部在内存完成，不写任何临时文件。
// - 不引 webview（红线 2）：章节 XHTML 用 `xml` 包解析为 Widget 树自绘。
// - 中文文案硬编码（红线 3）：i18n 由 lead 在全部模块完成后统一提取。
// - 分发由 lead 接入 file_viewer_page.dart；本文件只提供 `EpubPane`。

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 打开失败时的统一错误态文案（损坏 / 非 EPUB / 结构缺失）。
const String epubErrorText = '文件损坏或不是有效的 EPUB 文件';

/// 章节文件缺失时的占位文案。
const String epubChapterMissingText = '章节内容缺失';

/// 空章节占位文案。
const String epubChapterEmptyText = '本章没有内容';

/// EPUB 阅读器面板：解包 → container.xml → OPF → 目录(nav/ncx) + spine 章节，
/// 按章渲染 HTML 子集（段落/标题/粗斜体/列表/引用/内嵌图片/链接文本）。
class EpubPane extends StatefulWidget {
  const EpubPane({super.key, required this.bytes, required this.sourceName});

  /// 已解密的 EPUB 原文，仅驻内存，不写明文临时文件。
  final Uint8List bytes;

  /// 供展示的来源文件名。
  final String sourceName;

  @override
  State<EpubPane> createState() => _EpubPaneState();
}

class _EpubPaneState extends State<EpubPane> {
  EpubBook? _book;
  String? _error;

  /// 当前章节下标（spine 顺序）。
  int _index = 0;

  /// 正文字号（pt），A-/A+ 以 2 为步进在 12~28 间调节。
  double _fontSize = 16;

  /// 有封面时先显示封面页，点「开始阅读」进入正文。
  bool _showCover = false;

  final ScrollController _scroll = ScrollController();

  /// 章节 XHTML 解析结果缓存（字号变化只重渲染，不重复解析 XML）。
  final Map<int, XmlDocument?> _docCache = <int, XmlDocument?>{};

  /// Scaffold 句柄：目录按钮需要 openEndDrawer（build 的 context 在
  /// Scaffold 之上，不能直接 Scaffold.of(context)）。
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    try {
      final EpubBook book = parseEpub(widget.bytes);
      _book = book;
      _showCover = book.coverPath != null;
    } catch (e) {
      _error = epubErrorText;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _goto(int index) {
    final EpubBook book = _book!;
    if (index < 0 || index >= book.chapters.length || index == _index) return;
    setState(() => _index = index);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _adjustFont(double delta) {
    final double next = (_fontSize + delta).clamp(12, 28).toDouble();
    if (next == _fontSize) return;
    setState(() => _fontSize = next);
  }

  /// 目录条目：优先 nav/ncx；缺失时回退为「第 n 章」。
  List<EpubTocEntry> get _toc {
    final EpubBook book = _book!;
    if (book.toc.isNotEmpty) return book.toc;
    return <EpubTocEntry>[
      for (int i = 0; i < book.chapters.length; i++)
        EpubTocEntry(
          title: l10n(context).epub_chapter_fallback_title(i + 1),
          path: book.chapters[i].path,
        ),
    ];
  }

  String get _chapterTitle {
    final EpubBook book = _book!;
    final String path = book.chapters[_index].path;
    for (final EpubTocEntry e in _toc) {
      if (e.path == path && e.title.isNotEmpty) return e.title;
    }
    return l10n(context).epub_chapter_fallback_title(_index + 1);
  }

  @override
  Widget build(BuildContext context) {
    final String? error = _error;
    if (error != null) return _ErrorView(message: l10n(context).epub_error);

    final EpubBook book = _book!;
    if (_showCover) {
      return _CoverPane(
        book: book,
        sourceName: widget.sourceName,
        onStart: () => setState(() => _showCover = false),
      );
    }

    final int total = book.chapters.length;
    final _RenderContext ctx = _RenderContext(
      fontSize: _fontSize,
      resources: book.resources,
      baseDir: _bookBaseDir(book),
    );

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: DsColors.bg,
      endDrawer: _TocDrawer(
        entries: _toc,
        selectedPath: book.chapters[_index].path,
        onSelect: (EpubTocEntry e) {
          final int i = book.chapters.indexWhere((c) => c.path == e.path);
          if (i >= 0) {
            _goto(i);
            Navigator.of(context).maybePop();
          }
        },
      ),
      appBar: AppBar(
        backgroundColor: DsColors.bg,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: l10n(context).epub_toc,
          icon: const Icon(Icons.menu),
          onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
        ),
        title: Text(
          _chapterTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: _fontSize > 12 ? () => _adjustFont(-2) : null,
            child: Text(l10n(context).epub_font_decrease),
          ),
          TextButton(
            onPressed: _fontSize < 28 ? () => _adjustFont(2) : null,
            child: Text(l10n(context).epub_font_increase),
          ),
          IconButton(
            tooltip: l10n(context).epub_prev_chapter,
            onPressed: _index > 0 ? () => _goto(_index - 1) : null,
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: l10n(context).epub_next_chapter,
            onPressed: _index < total - 1 ? () => _goto(_index + 1) : null,
            icon: const Icon(Icons.chevron_right),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(30),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(DsSpace.lg, 0, DsSpace.lg, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                ClipRRect(
                  borderRadius: BorderRadius.circular(DsRadius.pill),
                  child: LinearProgressIndicator(
                    value: (_index + 1) / total,
                    minHeight: 3,
                    backgroundColor: DsColors.outline,
                    color: DsColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  l10n(context).epub_chapter_progress(_index + 1, total),
                  style: TextStyle(fontSize: 11, color: DsColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xxxl,
        ),
        child: _buildChapter(ctx),
      ),
    );
  }

  /// 当前章渲染：XML 可解析走子集渲染，解析失败降级为纯文本段落。
  Widget _buildChapter(_RenderContext ctx) {
    final EpubBook book = _book!;
    final EpubChapter chapter = book.chapters[_index];
    final ArchiveFile? file = book.resources[chapter.path];
    if (file == null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: DsSpace.xxl),
          child: Text(
            l10n(context).epub_chapter_missing,
            style: const TextStyle(fontSize: 14),
          ),
        ),
      );
    }

    final XmlDocument? doc = _docCache[_index] ??= _parseXhtml(_textOf(file));
    if (doc == null) {
      final List<String> lines = _textFallbackLines(_textOf(file));
      if (lines.isEmpty) return _emptyChapter();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final String line in lines)
            _paragraph(_paragraphSpans(<String>[line], ctx), ctx),
        ],
      );
    }

    final XmlElement root = doc.rootElement;
    final XmlElement body =
        root.findAllElements('body', namespace: '*').firstOrNull ?? root;
    final List<Widget> blocks = _blocks(body.children, ctx);
    if (blocks.isEmpty) return _emptyChapter();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }

  Widget _emptyChapter() => Center(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: DsSpace.xxl),
      child: Text(
        l10n(context).epub_chapter_empty,
        style: const TextStyle(fontSize: 14),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// 错误态 / 封面页 / 目录抽屉
// ---------------------------------------------------------------------------

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message});

  final String message;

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
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverPane extends StatelessWidget {
  const _CoverPane({
    required this.book,
    required this.sourceName,
    required this.onStart,
  });

  final EpubBook book;
  final String sourceName;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final Uint8List? cover = book.coverPath == null
        ? null
        : book.resources[book.coverPath!]?.content;
    return ColoredBox(
      color: DsColors.bg,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(DsSpace.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              if (cover != null)
                Flexible(
                  child: Image.memory(
                    cover,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.menu_book, size: 72),
                  ),
                ),
              const SizedBox(height: DsSpace.lg),
              Text(
                book.title.isEmpty ? sourceName : book.title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: DsSpace.xxl),
              FilledButton(
                onPressed: onStart,
                child: Text(l10n(context).epub_start_reading),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TocDrawer extends StatelessWidget {
  const _TocDrawer({
    required this.entries,
    required this.selectedPath,
    required this.onSelect,
  });

  final List<EpubTocEntry> entries;
  final String selectedPath;
  final ValueChanged<EpubTocEntry> onSelect;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: DsColors.surface,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.lg,
                DsSpace.lg,
                DsSpace.sm,
              ),
              child: Text(
                l10n(context).epub_toc,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: entries.length,
                itemBuilder: (BuildContext context, int i) {
                  final EpubTocEntry e = entries[i];
                  final bool selected = e.path == selectedPath;
                  return ListTile(
                    dense: true,
                    selected: selected,
                    title: Text(
                      e.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                        color: selected ? DsColors.primary : DsColors.text,
                      ),
                    ),
                    onTap: () => onSelect(e),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// EPUB 解析（全部内存内完成）
// ---------------------------------------------------------------------------

/// 打开失败异常；UI 统一显示 [epubErrorText]。
class EpubException implements Exception {
  EpubException([String? reason])
    : reason = reason ?? gL10n?.epub_error ?? epubErrorText;

  final String reason;

  @override
  String toString() => reason;
}

class EpubChapter {
  const EpubChapter({required this.path, required this.title});

  /// zip 内归一化绝对路径（相对 OPF 目录已解析）。
  final String path;

  /// 章节标题（来自 nav/ncx；无目录时由 UI 回退「第 n 章」）。
  final String title;
}

class EpubTocEntry {
  const EpubTocEntry({required this.title, required this.path});

  final String title;

  /// 已解析为 zip 内绝对路径的链接目标（可为 ''，表示无锚点条目）。
  final String path;
}

class EpubBook {
  EpubBook({
    required this.title,
    required this.chapters,
    required this.toc,
    required this.resources,
    required this.opfDir,
    this.coverPath,
  });

  final String title;
  final List<EpubChapter> chapters;
  final List<EpubTocEntry> toc;

  /// zip 内归一化路径 → 解压后的内存文件。
  final Map<String, ArchiveFile> resources;

  /// OPF 所在目录（章节内图片相对解析的基准）。
  final String opfDir;

  final String? coverPath;
}

/// OPF 目录基准（供渲染上下文使用）。
String _bookBaseDir(EpubBook book) => book.opfDir;

/// 章节内图片占位文本（无 context 的渲染辅助层：走 gL10n，未同步回退中文）。
String _imageAltText(String alt) => alt.isEmpty
    ? (gL10n?.epub_image_placeholder ?? '[图片]')
    : (gL10n?.epub_image_alt(alt) ?? '[图片: $alt]');

/// 解析 EPUB；任何结构缺失/损坏都抛 [EpubException]。
///
/// 链路：zip 解包 → META-INF/container.xml 定位 OPF → manifest/spine/cover
/// → 目录（EPUB3 nav / EPUB2 NCX）→ spine 章节顺序。
EpubBook parseEpub(Uint8List bytes) {
  if (bytes.isEmpty) throw EpubException();
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw EpubException();
  }

  final Map<String, ArchiveFile> files = <String, ArchiveFile>{};
  for (final ArchiveFile f in archive) {
    if (f.isFile) files[_normPath(f.name)] = f;
  }

  final ArchiveFile? containerFile = files['META-INF/container.xml'];
  if (containerFile == null) throw EpubException();
  final XmlDocument containerDoc;
  try {
    containerDoc = XmlDocument.parse(_textOf(containerFile));
  } catch (_) {
    throw EpubException();
  }
  final String opfPath = containerDoc
      .findAllElements('rootfile', namespace: '*')
      .map((XmlElement e) => e.getAttribute('full-path'))
      .whereType<String>()
      .firstWhere((String p) => p.trim().isNotEmpty, orElse: () => '');
  if (opfPath.isEmpty || !files.containsKey(_normPath(opfPath))) {
    throw EpubException();
  }
  final String normOpf = _normPath(opfPath);
  final String opfDir = _dirname(normOpf);

  final XmlDocument opf;
  try {
    opf = XmlDocument.parse(_textOf(files[normOpf]!));
  } catch (_) {
    throw EpubException();
  }

  // metadata → dc:title（local name 匹配，容忍 dc 前缀）。
  String title = '';
  final XmlElement? metadata = opf
      .findAllElements('metadata', namespace: '*')
      .firstOrNull;
  if (metadata != null) {
    title =
        metadata
            .findAllElements('title', namespace: '*')
            .firstOrNull
            ?.innerText
            .trim() ??
        '';
  }

  // manifest：id → item。
  final Map<String, _ManifestItem> manifest = <String, _ManifestItem>{};
  final XmlElement? manifestEl = opf
      .findAllElements('manifest', namespace: '*')
      .firstOrNull;
  if (manifestEl != null) {
    for (final XmlElement item in manifestEl.findAllElements(
      'item',
      namespace: '*',
    )) {
      final String? id = item.getAttribute('id');
      final String? href = item.getAttribute('href');
      if (id == null || href == null || href.trim().isEmpty) continue;
      manifest[id] = _ManifestItem(
        path: _resolveHref(opfDir, href),
        properties: (item.getAttribute('properties') ?? '').split(
          RegExp(r'\s+'),
        ),
        mediaType: item.getAttribute('media-type') ?? '',
      );
    }
  }

  // spine → 章节顺序。
  final XmlElement? spineEl = opf
      .findAllElements('spine', namespace: '*')
      .firstOrNull;
  final List<EpubChapter> chapters = <EpubChapter>[];
  if (spineEl != null) {
    for (final XmlElement ref in spineEl.findAllElements(
      'itemref',
      namespace: '*',
    )) {
      final String? idref = ref.getAttribute('idref');
      if (idref == null) continue;
      final _ManifestItem? item = manifest[idref];
      if (item == null) continue;
      chapters.add(EpubChapter(path: item.path, title: ''));
    }
  }
  if (chapters.isEmpty) throw EpubException();

  // 封面：properties=cover-image → meta[name=cover] → guide[type=cover]。
  String? coverPath;
  for (final _ManifestItem item in manifest.values) {
    if (item.properties.contains('cover-image')) {
      coverPath = item.path;
      break;
    }
  }
  coverPath ??= _coverViaMeta(opf, manifest, opfDir);
  coverPath ??= _coverViaGuide(opf, opfDir);
  if (coverPath != null && !files.containsKey(coverPath)) coverPath = null;

  // 目录：EPUB3 nav 优先，其次 EPUB2 NCX。
  final List<EpubTocEntry> toc = <EpubTocEntry>[];
  _collectNavToc(manifest, files, toc);
  if (toc.isEmpty && spineEl != null) {
    _collectNcxToc(spineEl.getAttribute('toc'), manifest, files, toc);
  }

  return EpubBook(
    title: title,
    chapters: chapters,
    toc: toc,
    resources: files,
    opfDir: opfDir,
    coverPath: coverPath,
  );
}

class _ManifestItem {
  const _ManifestItem({
    required this.path,
    required this.properties,
    required this.mediaType,
  });

  final String path;
  final List<String> properties;
  final String mediaType;
}

String? _coverViaMeta(
  XmlDocument opf,
  Map<String, _ManifestItem> manifest,
  String opfDir,
) {
  final XmlElement? metadata = opf
      .findAllElements('metadata', namespace: '*')
      .firstOrNull;
  if (metadata == null) return null;
  for (final XmlElement meta in metadata.findAllElements('meta')) {
    if ((meta.getAttribute('name') ?? '').toLowerCase() == 'cover') {
      final String content = meta.getAttribute('content') ?? '';
      final _ManifestItem? item = manifest[content];
      if (item != null) return item.path;
    }
  }
  return null;
}

String? _coverViaGuide(XmlDocument opf, String opfDir) {
  final XmlElement? guide = opf
      .findAllElements('guide', namespace: '*')
      .firstOrNull;
  if (guide == null) return null;
  for (final XmlElement ref in guide.findAllElements('reference')) {
    if ((ref.getAttribute('type') ?? '').toLowerCase() == 'cover') {
      final String? href = ref.getAttribute('href');
      if (href != null && href.isNotEmpty) return _resolveHref(opfDir, href);
    }
  }
  return null;
}

/// EPUB3 nav 文档目录收集（nav[epub:type=toc] → ol/li/a）。
void _collectNavToc(
  Map<String, _ManifestItem> manifest,
  Map<String, ArchiveFile> files,
  List<EpubTocEntry> out,
) {
  _ManifestItem? navItem;
  for (final _ManifestItem item in manifest.values) {
    if (item.properties.contains('nav')) {
      navItem = item;
      break;
    }
  }
  if (navItem == null) return;
  final ArchiveFile? file = files[navItem.path];
  if (file == null) return;
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(_textOf(file));
  } catch (_) {
    return;
  }
  XmlElement? navEl;
  for (final XmlElement nav in doc.findAllElements('nav', namespace: '*')) {
    final bool isToc = nav.attributes.any(
      (XmlAttribute a) =>
          a.name.qualified.toLowerCase().contains('type') &&
          a.value.toLowerCase().contains('toc'),
    );
    if (isToc) {
      navEl = nav;
      break;
    }
  }
  navEl ??= doc.findAllElements('nav', namespace: '*').firstOrNull;
  if (navEl == null) return;
  final XmlElement list =
      navEl.findElements('ol', namespace: '*').firstOrNull ?? navEl;
  _collectNavList(list, _dirname(navItem.path), out);
}

void _collectNavList(XmlElement list, String baseDir, List<EpubTocEntry> out) {
  for (final XmlElement li in list.findElements('li', namespace: '*')) {
    final XmlElement? a = li.findElements('a', namespace: '*').firstOrNull;
    if (a != null) {
      final String href = a.getAttribute('href') ?? '';
      out.add(
        EpubTocEntry(
          title: a.innerText.replaceAll(RegExp(r'\s+'), ' ').trim(),
          path: href.isEmpty ? '' : _resolveHref(baseDir, href),
        ),
      );
    }
    final XmlElement? nested = li
        .findElements('ol', namespace: '*')
        .firstOrNull;
    if (nested != null) _collectNavList(nested, baseDir, out);
  }
}

/// EPUB2 NCX 目录收集（navMap/navPoint/navLabel/content@src）。
void _collectNcxToc(
  String? tocId,
  Map<String, _ManifestItem> manifest,
  Map<String, ArchiveFile> files,
  List<EpubTocEntry> out,
) {
  if (tocId == null) return;
  final _ManifestItem? item = manifest[tocId];
  if (item == null) return;
  final ArchiveFile? file = files[item.path];
  if (file == null) return;
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(_textOf(file));
  } catch (_) {
    return;
  }
  final XmlElement? navMap = doc
      .findAllElements('navMap', namespace: '*')
      .firstOrNull;
  if (navMap == null) return;
  _collectNavPoints(navMap, _dirname(item.path), out);
}

void _collectNavPoints(
  XmlElement parent,
  String baseDir,
  List<EpubTocEntry> out,
) {
  for (final XmlElement np in parent.findElements('navPoint', namespace: '*')) {
    final String label =
        np
            .findElements('navLabel', namespace: '*')
            .firstOrNull
            ?.findElements('text', namespace: '*')
            .firstOrNull
            ?.innerText
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim() ??
        '';
    final String src =
        np
            .findElements('content', namespace: '*')
            .firstOrNull
            ?.getAttribute('src') ??
        '';
    out.add(
      EpubTocEntry(
        title: label,
        path: src.isEmpty ? '' : _resolveHref(baseDir, src),
      ),
    );
    _collectNavPoints(np, baseDir, out);
  }
}

// ---------------------------------------------------------------------------
// 路径与文本工具
// ---------------------------------------------------------------------------

String _normPath(String p) => _resolveHref('', p);

String _dirname(String path) {
  final int i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// 相对路径解析：去 fragment、URL 解码、处理 `.`/`..`、统一 `/`。
String _resolveHref(String baseDir, String href) {
  String h = href;
  final int hash = h.indexOf('#');
  if (hash >= 0) h = h.substring(0, hash);
  try {
    h = Uri.decodeFull(h);
  } catch (_) {
    // 非法转义序列按原样处理。
  }
  if (h.trim().isEmpty) return '';
  final String combined = h.startsWith('/')
      ? h.substring(1)
      : baseDir.isEmpty
      ? h
      : '$baseDir/$h';
  final List<String> parts = <String>[];
  for (final String seg in combined.split('/')) {
    if (seg.isEmpty || seg == '.') continue;
    if (seg == '..') {
      if (parts.isNotEmpty) parts.removeLast();
      continue;
    }
    parts.add(seg);
  }
  return parts.join('/');
}

String _textOf(ArchiveFile file) {
  String s = utf8.decode(file.content, allowMalformed: true);
  if (s.isNotEmpty && s.codeUnitAt(0) == 0xFEFF) {
    s = s.substring(1);
  }
  return s;
}

// ---------------------------------------------------------------------------
// HTML（XHTML）子集渲染
// ---------------------------------------------------------------------------

/// 渲染上下文：字号 + 资源解析（章节图片按章节目录解析相对路径）。
class _RenderContext {
  _RenderContext({
    required this.fontSize,
    required this.resources,
    required this.baseDir,
  });

  final double fontSize;
  final Map<String, ArchiveFile> resources;
  final String baseDir;

  /// 解析 `src`：data URI 直接解码；相对路径按 [baseDir] 解析到 zip 内资源。
  Uint8List? resolve(String src) {
    if (src.isEmpty) return null;
    if (src.startsWith('data:')) {
      final int comma = src.indexOf(',');
      if (comma < 0) return null;
      final String head = src.substring(0, comma);
      final String payload = src.substring(comma + 1);
      try {
        if (head.contains(';base64')) {
          return Uint8List.fromList(base64.decode(payload));
        }
        return Uint8List.fromList(utf8.encode(Uri.decodeFull(payload)));
      } catch (_) {
        return null;
      }
    }
    return resources[_resolveHref(baseDir, src)]?.content;
  }
}

/// 解析章节 XHTML；失败返回 null（调用方降级为纯文本）。
XmlDocument? _parseXhtml(String raw) {
  try {
    return XmlDocument.parse(raw);
  } catch (_) {}
  try {
    return XmlDocument.parse(_softenHtml(raw));
  } catch (_) {
    return null;
  }
}

/// 宽容化：命名实体替换 + HTML void 元素补自闭合，尽力让非严格 XHTML 可解析。
String _softenHtml(String html) {
  const Map<String, String> entities = <String, String>{
    'nbsp': '\u00a0',
    'mdash': '\u2014',
    'ndash': '\u2013',
    'ldquo': '\u201c',
    'rdquo': '\u201d',
    'hellip': '\u2026',
    'copy': '\u00a9',
    'reg': '\u00ae',
    'trade': '\u2122',
    'deg': '\u00b0',
    'plusmn': '\u00b1',
    'times': '\u00d7',
    'divide': '\u00f7',
    'lsquo': '\u2018',
    'rsquo': '\u2019',
    'bull': '\u2022',
    'middot': '\u00b7',
  };
  String out = html.replaceAllMapped(
    RegExp(r'&([a-zA-Z]+);'),
    (Match m) => entities[m[1] as String] ?? m[0] as String,
  );
  // void 元素：`<br>` `<img ...>` 等补 `/` 成自闭合。
  out = out.replaceAllMapped(
    RegExp(
      r'<(br|hr|img|meta|link|input|col)([^<>]*?)/?>',
      caseSensitive: false,
    ),
    (Match m) {
      final String attrs = (m[2] ?? '').trimRight();
      if (attrs.endsWith('/')) return '<${m[1]}$attrs>';
      return '<${m[1]}$attrs />';
    },
  );
  return out;
}

/// XML 解析失败时的纯文本降级：去脚本/样式与标签，块级标签变换行。
List<String> _textFallbackLines(String html) {
  String s = html.replaceAll(
    RegExp(
      r'<(script|style)[^>]*>.*?</\s*(script|style)\s*>',
      caseSensitive: false,
      dotAll: true,
    ),
    '',
  );
  s = s.replaceAll(
    RegExp(r'<head[^>]*>.*?</\s*head\s*>', caseSensitive: false, dotAll: true),
    '',
  );
  s = s.replaceAllMapped(
    RegExp(
      r'</?\s*(p|div|h[1-6]|li|br|tr|blockquote|section|article|figure|figcaption|table|ul|ol)\b[^>]*>',
      caseSensitive: false,
    ),
    (_) => '\n',
  );
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  s = s.replaceAllMapped(
    RegExp(r'&#x([0-9a-fA-F]+);'),
    (Match m) => String.fromCharCode(int.parse(m[1] as String, radix: 16)),
  );
  s = s.replaceAllMapped(
    RegExp(r'&#(\d+);'),
    (Match m) => String.fromCharCode(int.parse(m[1] as String)),
  );
  return s
      .split(RegExp(r'\n+'))
      .map((String l) => l.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
      .where((String l) => l.isNotEmpty)
      .toList();
}

/// 块级渲染入口。
List<Widget> _blocks(Iterable<XmlNode> nodes, _RenderContext ctx) {
  final List<Widget> out = <Widget>[];
  for (final XmlNode node in nodes) {
    if (node is XmlComment || node is XmlProcessing || node is XmlDeclaration) {
      continue;
    }
    if (node is XmlText) {
      final String t = node.value.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty) {
        out.add(_paragraph(_paragraphSpans(<String>[t], ctx), ctx));
      }
      continue;
    }
    if (node is XmlElement) {
      final Widget? w = _blockOf(node, ctx);
      if (w != null) out.add(w);
    }
  }
  return out;
}

Widget? _blockOf(XmlElement el, _RenderContext ctx) {
  switch (el.name.local.toLowerCase()) {
    case 'html':
    case 'body':
      return _column(_blocks(el.children, ctx));
    case 'head':
    case 'title':
    case 'style':
    case 'script':
    case 'meta':
    case 'link':
      return null; // 不渲染文档头与脚本。
    case 'p':
      return _paragraph(_inlineChildren(el, ctx, _bodyStyle(ctx)), ctx);
    case 'h1':
    case 'h2':
    case 'h3':
    case 'h4':
    case 'h5':
    case 'h6':
      final int level = int.parse(el.name.local.substring(1));
      const List<double> factors = <double>[2.0, 1.7, 1.45, 1.25, 1.1, 1.0];
      return Padding(
        padding: EdgeInsets.only(
          top: ctx.fontSize * 0.9,
          bottom: ctx.fontSize * 0.35,
        ),
        child: Text.rich(
          TextSpan(
            style: TextStyle(
              fontSize: ctx.fontSize * factors[level - 1],
              fontWeight: level >= 5 ? FontWeight.w600 : FontWeight.w700,
              height: 1.3,
              color: DsColors.text,
            ),
            children: _inlines(el.children, ctx, const TextStyle()),
          ),
        ),
      );
    case 'ul':
      return _list(el, ctx, ordered: false);
    case 'ol':
      return _list(el, ctx, ordered: true);
    case 'blockquote':
      return Container(
        margin: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.4),
        padding: EdgeInsets.fromLTRB(
          ctx.fontSize * 0.8,
          ctx.fontSize * 0.3,
          ctx.fontSize * 0.5,
          ctx.fontSize * 0.3,
        ),
        decoration: BoxDecoration(
          color: DsColors.surfaceAlt,
          border: const Border(
            left: BorderSide(color: DsColors.primary, width: 3),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _blocks(el.children, ctx),
        ),
      );
    case 'pre':
      return Container(
        width: double.infinity,
        margin: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.4),
        padding: const EdgeInsets.all(DsSpace.md),
        decoration: BoxDecoration(
          color: DsColors.surfaceAlt,
          borderRadius: BorderRadius.circular(DsRadius.sm),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            el.innerText,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: ctx.fontSize * 0.92,
              height: 1.5,
              color: DsColors.text,
            ),
          ),
        ),
      );
    case 'hr':
      return Padding(
        padding: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.6),
        child: const Divider(height: 1),
      );
    case 'img':
      return _blockImage(el, ctx);
    case 'table':
    case 'thead':
    case 'tbody':
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _blocks(el.children, ctx),
      );
    case 'tr':
      final List<String> cells = <String>[
        for (final XmlNode child in el.children)
          if (child is XmlElement &&
              (child.name.local == 'td' || child.name.local == 'th'))
            child.innerText.replaceAll(RegExp(r'\s+'), ' ').trim(),
      ];
      if (cells.isEmpty) return null;
      return _paragraph(_paragraphSpans(<String>[cells.join(' | ')], ctx), ctx);
    case 'td':
    case 'th':
      return null; // 由 tr 统一处理。
    case 'br':
    case 'wbr':
      return null;
    case 'figure':
    case 'div':
    case 'section':
    case 'article':
    case 'main':
    case 'aside':
    case 'header':
    case 'footer':
    case 'nav':
      return _column(_blocks(el.children, ctx));
    case 'figcaption':
      return Padding(
        padding: EdgeInsets.only(
          top: ctx.fontSize * 0.2,
          bottom: ctx.fontSize * 0.4,
        ),
        child: Text.rich(
          TextSpan(
            style: TextStyle(
              fontSize: ctx.fontSize * 0.85,
              color: DsColors.textSecondary,
            ),
            children: _inlines(el.children, ctx, const TextStyle()),
          ),
        ),
      );
    default:
      // 未知块级标签：有子节点按容器递归，否则按段落兜底。
      if (el.children.isEmpty) {
        final String t = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
        return t.isEmpty
            ? null
            : _paragraph(_paragraphSpans(<String>[t], ctx), ctx);
      }
      final List<Widget> inner = _blocks(el.children, ctx);
      if (inner.isEmpty) {
        final String t = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
        return t.isEmpty
            ? null
            : _paragraph(_paragraphSpans(<String>[t], ctx), ctx);
      }
      return _column(inner);
  }
}

Widget? _column(List<Widget> children) {
  if (children.isEmpty) return null;
  if (children.length == 1) return children.first;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: children,
  );
}

Widget _paragraph(List<InlineSpan> spans, _RenderContext ctx) {
  if (spans.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.35),
    child: Text.rich(TextSpan(style: _bodyStyle(ctx), children: spans)),
  );
}

/// 段落里把纯字符串包装成 span（降级路径用）。
List<InlineSpan> _paragraphSpans(List<String> texts, _RenderContext ctx) =>
    <InlineSpan>[for (final String t in texts) TextSpan(text: t)];

TextStyle _bodyStyle(_RenderContext ctx) =>
    TextStyle(fontSize: ctx.fontSize, height: 1.75, color: DsColors.text);

Widget _list(XmlElement el, _RenderContext ctx, {required bool ordered}) {
  int n = 0;
  final List<Widget> items = <Widget>[];
  for (final XmlNode child in el.children) {
    if (child is! XmlElement || child.name.local != 'li') continue;
    n++;
    final String marker = ordered ? '$n.' : '•';
    items.add(
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: ctx.fontSize * 1.7,
            child: Text(
              marker,
              style: TextStyle(
                fontSize: ctx.fontSize,
                height: 1.75,
                fontWeight: ordered ? FontWeight.w600 : FontWeight.w700,
                color: ordered ? DsColors.textSecondary : DsColors.primary,
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _blocks(child.children, ctx),
            ),
          ),
        ],
      ),
    );
  }
  if (items.isEmpty) return const SizedBox.shrink();
  return Padding(
    padding: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: items,
    ),
  );
}

Widget _blockImage(XmlElement el, _RenderContext ctx) {
  final String src = el.getAttribute('src') ?? '';
  final String alt = el.getAttribute('alt') ?? '';
  final Uint8List? bytes = ctx.resolve(src);
  if (bytes == null) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.3),
      child: Text(
        _imageAltText(alt),
        style: TextStyle(
          fontSize: ctx.fontSize * 0.9,
          color: DsColors.textTertiary,
        ),
      ),
    );
  }
  return Padding(
    padding: EdgeInsets.symmetric(vertical: ctx.fontSize * 0.4),
    child: Center(
        child: Image.memory(
          bytes,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => Text(
            _imageAltText(alt),
            style: TextStyle(
              fontSize: ctx.fontSize * 0.9,
              color: DsColors.textTertiary,
          ),
        ),
      ),
    ),
  );
}

/// 行内子节点 → span 列表。
List<InlineSpan> _inlineChildren(
  XmlElement el,
  _RenderContext ctx,
  TextStyle base,
) => _inlines(el.children, ctx, base);

/// 行内渲染：文本 + 粗体/斜体/下划线/删除线/行内代码/链接文本/换行/内嵌图。
List<InlineSpan> _inlines(
  Iterable<XmlNode> nodes,
  _RenderContext ctx,
  TextStyle base,
) {
  final List<InlineSpan> children = <InlineSpan>[];
  for (final XmlNode node in nodes) {
    if (node is XmlComment || node is XmlProcessing || node is XmlDeclaration) {
      continue;
    }
    if (node is XmlText) {
      final String t = node.value.replaceAll(RegExp(r'\s+'), ' ');
      if (t.trim().isEmpty) continue;
      children.add(TextSpan(text: t));
      continue;
    }
    if (node is! XmlElement) continue;
    final String tag = node.name.local.toLowerCase();
    final List<InlineSpan> inner = _inlines(node.children, ctx, base);
    switch (tag) {
      case 'br':
        children.add(const TextSpan(text: '\n'));
      case 'strong':
      case 'b':
        children.add(
          TextSpan(
            style: base.copyWith(fontWeight: FontWeight.w700),
            children: inner,
          ),
        );
      case 'em':
      case 'i':
        children.add(
          TextSpan(
            style: base.copyWith(fontStyle: FontStyle.italic),
            children: inner,
          ),
        );
      case 'u':
        children.add(
          TextSpan(
            style: base.copyWith(decoration: TextDecoration.underline),
            children: inner,
          ),
        );
      case 's':
      case 'del':
      case 'strike':
        children.add(
          TextSpan(
            style: base.copyWith(decoration: TextDecoration.lineThrough),
            children: inner,
          ),
        );
      case 'code':
        children.add(
          TextSpan(
            style: base.copyWith(
              fontFamily: 'monospace',
              fontSize: (base.fontSize ?? ctx.fontSize) * 0.95,
              background: Paint()..color = DsColors.surfaceAlt,
            ),
            children: inner,
          ),
        );
      case 'a':
        // 链接不跳转（无 webview），仅显示链接文本。
        children.add(
          TextSpan(
            style: base.copyWith(
              color: DsColors.primary,
              decoration: TextDecoration.underline,
            ),
            children: inner,
          ),
        );
      case 'sup':
        children.add(
          TextSpan(
            style: base.copyWith(
              fontSize: (base.fontSize ?? ctx.fontSize) * 0.75,
            ),
            children: inner,
          ),
        );
      case 'sub':
        children.add(
          TextSpan(
            style: base.copyWith(
              fontSize: (base.fontSize ?? ctx.fontSize) * 0.75,
            ),
            children: inner,
          ),
        );
      case 'img':
        final Uint8List? bytes = ctx.resolve(node.getAttribute('src') ?? '');
        final String alt = node.getAttribute('alt') ?? '';
        if (bytes == null) {
          if (alt.isNotEmpty) children.add(TextSpan(text: '[$alt]'));
        } else {
          children.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Image.memory(
                bytes,
                  width: ctx.fontSize * 14,
                  height: ctx.fontSize * 9,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Text(
                    _imageAltText(alt),
                    style: TextStyle(fontSize: ctx.fontSize * 0.9),
                  ),
              ),
            ),
          );
        }
      case 'svg':
      case 'script':
      case 'style':
        break; // 忽略。
      default:
        children.add(TextSpan(style: base, children: inner));
    }
  }
  return children;
}
