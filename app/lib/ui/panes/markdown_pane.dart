// M7 · Markdown 渲染面板（docs/21 §0 M7 / §1 红线 / §2 分发 / §7 i18n）
//
// - 明文不落盘（红线 1）：字节 → UTF-8 → markdown AST → Widget，全程内存。
// - 中文文案硬编码（红线 3）：i18n 由 lead 统一提取接线。
// - 分发由 lead 接入 file_viewer_page.dart；本文件只提供 `MarkdownPane`。
//
// 覆盖元素：标题 h1-h6 / 段落 / 粗体 / 斜体 / 删除线 / 行内代码 / 代码块（等宽）/
// 无序与有序列表 / 引用 / 分割线 / 链接（仅显示文本）/ 图片（仅显示 alt）/ 表格（降级行文本）。

import 'dart:convert';
import 'dart:typed_data';

import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 空文档占位文案。
const String markdownEmptyText = '暂无内容';

/// Markdown 面板：`.md` 字节 → markdown 包 AST → 自绘 Widget。
class MarkdownPane extends StatefulWidget {
  const MarkdownPane({
    super.key,
    required this.bytes,
    required this.sourceName,
  });

  /// 已解密的 Markdown 原文，仅驻内存。
  final Uint8List bytes;

  /// 供展示的来源文件名。
  final String sourceName;

  @override
  State<MarkdownPane> createState() => _MarkdownPaneState();
}

class _MarkdownPaneState extends State<MarkdownPane> {
  late final String _source;
  List<md.Node>? _nodes;
  bool _showSource = false;

  @override
  void initState() {
    super.initState();
    _source = utf8.decode(widget.bytes, allowMalformed: true);
    try {
      _nodes = md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      ).parse(_source);
    } catch (_) {
      _nodes = null; // 解析失败 → 源码视图仍可用。
    }
  }

  void _toggle() => setState(() => _showSource = !_showSource);

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DsColors.bg,
      // Material 提供 DefaultTextStyle（bodyMedium）：否则面板文本会继承
      // MaterialApp 的 _errorTextStyle（红色 48px 等宽兜底样式）。
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: DsSpace.sm,
                vertical: DsSpace.xs,
              ),
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _toggle,
                child: Text(
                  _showSource
                      ? l10n(context).markdown_action_render
                      : l10n(context).markdown_action_source,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _showSource ? _sourceView() : _renderedView()),
          ],
        ),
      ),
    );
  }

  Widget _sourceView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Text(
        _source,
        style: const TextStyle(
          fontSize: 13,
          height: 1.6,
          fontFamily: 'monospace',
        ),
      ),
    );
  }

  Widget _renderedView() {
    final List<md.Node>? nodes = _nodes;
    if (nodes == null || nodes.isEmpty) {
      return Center(
        child: Text(
          l10n(context).markdown_empty,
          style: TextStyle(fontSize: 14, color: DsColors.textTertiary),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        DsSpace.lg,
        DsSpace.sm,
        DsSpace.lg,
        DsSpace.xxxl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: _blocks(nodes),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 块级渲染
  // -------------------------------------------------------------------------

  List<Widget> _blocks(List<md.Node> nodes) {
    final List<Widget> out = <Widget>[];
    for (final md.Node node in nodes) {
      final Widget? w = _blockOf(node);
      if (w != null) out.add(w);
    }
    return out;
  }

  Widget? _blockOf(md.Node node) {
    if (node is md.Text) {
      final String t = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      return t.isEmpty ? null : _paragraph(<md.Text>[node]);
    }
    if (node is! md.Element) return null;
    final String tag = node.tag;
    final List<md.Node> children = node.children ?? const <md.Node>[];

    switch (tag) {
      case 'p':
        if (children.isEmpty) return null;
        return _paragraph(children);
      case 'h1':
      case 'h2':
      case 'h3':
      case 'h4':
      case 'h5':
      case 'h6':
        final int level = int.parse(tag.substring(1));
        const List<double> factors = <double>[2.0, 1.7, 1.45, 1.25, 1.1, 1.0];
        return Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 6),
          child: Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: 16 * factors[level - 1],
                fontWeight: level >= 5 ? FontWeight.w600 : FontWeight.w700,
                height: 1.35,
                color: DsColors.text,
              ),
              children: _inlines(children, const TextStyle()),
            ),
          ),
        );
      case 'ul':
        return _list(children, ordered: false);
      case 'ol':
        return _list(children, ordered: true);
      case 'blockquote':
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          decoration: BoxDecoration(
            color: DsColors.surfaceAlt,
            border: const Border(
              left: BorderSide(color: DsColors.primary, width: 3),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _blocks(children),
          ),
        );
      case 'pre':
        // 代码块：pre > code（code 带 language-* class）。
        final String code = node.textContent;
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          padding: const EdgeInsets.all(DsSpace.md),
          decoration: BoxDecoration(
            color: DsColors.surfaceAlt,
            borderRadius: BorderRadius.circular(DsRadius.sm),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Text(
              code,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ),
        );
      case 'hr':
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Divider(height: 1),
        );
      case 'table':
        return _table(node);
      case 'footnote_def':
      case 'alert':
        // GFM 脚注定义/告警块：按段落文本降级。
        final String t = node.textContent
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        return t.isEmpty ? null : _paragraph(<md.Text>[md.Text(t)]);
      default:
        // 未知块级元素：有子节点按容器递归，否则按段落兜底。
        if (children.isNotEmpty) {
          final List<Widget> inner = _blocks(children);
          if (inner.isNotEmpty) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: inner,
            );
          }
        }
        final String t = node.textContent
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        return t.isEmpty ? null : _paragraph(<md.Text>[md.Text(t)]);
    }
  }

  static const EdgeInsets _paraPad = EdgeInsets.symmetric(vertical: 6);

  Widget _paragraph(List<md.Node> children) {
    return Padding(
      padding: _paraPad,
      child: Text.rich(
        TextSpan(style: _bodyStyle, children: _inlines(children, _bodyStyle)),
      ),
    );
  }

  static final TextStyle _bodyStyle = TextStyle(
    fontSize: 15,
    height: 1.7,
    color: DsColors.text,
  );

  Widget _list(List<md.Node> children, {required bool ordered}) {
    int n = 0;
    final List<Widget> items = <Widget>[];
    for (final md.Node child in children) {
      if (child is! md.Element || child.tag != 'li') continue;
      n++;
      final String marker = ordered ? '$n.' : '•';
      final List<Widget> liBlocks = <Widget>[];
      final List<md.Node> inlineBuf = <md.Node>[];
      void flushInline() {
        if (inlineBuf.isEmpty) return;
        liBlocks.add(_paragraph(List<md.Node>.of(inlineBuf)));
        inlineBuf.clear();
      }

      for (final md.Node part in child.children ?? const <md.Node>[]) {
        if (part is md.Element && (part.tag == 'ul' || part.tag == 'ol')) {
          flushInline();
          liBlocks.add(
            _list(
              part.children ?? const <md.Node>[],
              ordered: part.tag == 'ol',
            ),
          );
        } else {
          inlineBuf.add(part);
        }
      }
      flushInline();
      if (liBlocks.isEmpty) continue;
      items.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 24,
              child: Text(
                marker,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.7,
                  fontWeight: ordered ? FontWeight.w600 : FontWeight.w700,
                  color: ordered ? DsColors.textSecondary : DsColors.primary,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: liBlocks,
              ),
            ),
          ],
        ),
      );
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: items,
      ),
    );
  }

  /// GFM 表格降级：每行一段，单元格以 ` | ` 连接。
  Widget _table(md.Element table) {
    final List<Widget> rows = <Widget>[];
    for (final md.Node row in table.children ?? const <md.Node>[]) {
      if (row is! md.Element) continue;
      final List<String> cells = <String>[
        for (final md.Node cell in row.children ?? const <md.Node>[])
          if (cell is md.Element && (cell.tag == 'td' || cell.tag == 'th'))
            cell.textContent.replaceAll(RegExp(r'\s+'), ' ').trim(),
      ];
      if (cells.isEmpty) continue;
      rows.add(_paragraph(<md.Text>[md.Text(cells.join(' | '))]));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(DsSpace.sm),
      decoration: BoxDecoration(
        color: DsColors.surfaceAlt,
        borderRadius: BorderRadius.circular(DsRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 行内渲染
  // -------------------------------------------------------------------------

  List<InlineSpan> _inlines(List<md.Node> nodes, TextStyle base) {
    final List<InlineSpan> out = <InlineSpan>[];
    for (final md.Node node in nodes) {
      if (node is md.Text) {
        out.add(TextSpan(text: node.text));
        continue;
      }
      if (node is! md.Element) continue;
      final String tag = node.tag;
      final List<md.Node> children = node.children ?? const <md.Node>[];
      switch (tag) {
        case 'strong':
        case 'b':
          out.add(
            TextSpan(
              style: base.copyWith(fontWeight: FontWeight.w700),
              children: _inlines(children, base),
            ),
          );
        case 'em':
        case 'i':
          out.add(
            TextSpan(
              style: base.copyWith(fontStyle: FontStyle.italic),
              children: _inlines(children, base),
            ),
          );
        case 'del':
        case 's':
          out.add(
            TextSpan(
              style: base.copyWith(decoration: TextDecoration.lineThrough),
              children: _inlines(children, base),
            ),
          );
        case 'code':
          out.add(
            TextSpan(
              style: base.copyWith(
                fontFamily: 'monospace',
                fontSize: (base.fontSize ?? 15) * 0.93,
                background: Paint()..color = DsColors.surfaceAlt,
              ),
              children: _inlines(children, base),
            ),
          );
        case 'a':
          // 链接不跳转，仅显示链接文本。
          out.add(
            TextSpan(
              style: base.copyWith(
                color: DsColors.primary,
                decoration: TextDecoration.underline,
              ),
              children: _inlines(children, base),
            ),
          );
        case 'img':
          // 无网络加载：仅显示 alt 文本。
          final String alt = node.attributes['alt'] ?? '';
          if (alt.isNotEmpty) out.add(TextSpan(text: '[$alt]'));
        case 'br':
          out.add(const TextSpan(text: '\n'));
        case 'input':
          // GFM 任务列表复选框。
          final bool checked = node.attributes.containsKey('checked');
          out.add(TextSpan(text: checked ? '☑ ' : '☐ '));
        case 'sup':
        case 'sub':
          out.add(
            TextSpan(
              style: base.copyWith(fontSize: (base.fontSize ?? 15) * 0.75),
              children: _inlines(children, base),
            ),
          );
        default:
          out.add(TextSpan(style: base, children: _inlines(children, base)));
      }
    }
    return out;
  }
}
