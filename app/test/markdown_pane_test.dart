// M7 Markdown 渲染测试（docs/21 §8.3）。
//
// markdown 包解析 AST → MarkdownPane 自绘渲染：断言标题字号、粗/斜体 span、
// 行内代码与代码块等宽、列表、引用、分割线、链接仅显示文本、源码切换与空态。

import 'dart:convert';
import 'dart:typed_data';

import 'package:cipher_shield/ui/panes/markdown_pane.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _src = '''
# 一级标题

这是**加粗**与*斜体*的段落，含`行内代码`。

- 甲
- 乙

1. 一
2. 二

> 引用句

```dart
void main() {}
```

---

[站点](https://example.com)
''';

/// 收集整棵树所有 TextSpan（含嵌套子 span）。
Iterable<TextSpan> _allSpans(WidgetTester tester) {
  final List<TextSpan> out = <TextSpan>[];
  void walk(InlineSpan span) {
    if (span is! TextSpan) return;
    out.add(span);
    for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
      walk(child);
    }
  }

  for (final RichText r in tester.widgetList<RichText>(find.byType(RichText))) {
    walk(r.text);
  }
  return out;
}

/// 是否存在「样式满足 [pred] 且直接子 span 文本为 [text]」的 span。
bool _hasStyledSpan(
  WidgetTester tester,
  String text,
  bool Function(TextStyle style) pred,
) {
  return _allSpans(tester).any(
    (TextSpan s) =>
        s.style != null &&
        pred(s.style!) &&
        (s.children ?? const <InlineSpan>[]).any(
          (InlineSpan c) => c is TextSpan && c.text == text,
        ),
  );
}

/// 正文中 toPlainText 等于 [plain] 的最大字号（标题 vs 其他文本消歧）。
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

Future<void> _pump(
  WidgetTester tester, {
  Uint8List? bytes,
  String name = 'README.md',
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: MarkdownPane(
        bytes: bytes ?? Uint8List.fromList(utf8.encode(_src)),
        sourceName: name,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('标题/段落渲染：h1 字号大于正文，粗体与斜体成 span', (WidgetTester tester) async {
    await _pump(tester);

    // h1 标题：存在且字号显著大于正文（16×2.0=32）。
    final double heading = _maxFontSizeOf(tester, '一级标题');
    expect(heading, greaterThan(16));

    // 段落文本在（含粗体/斜体/行内代码的完整句子）。
    expect(find.textContaining('这是', findRichText: true), findsWidgets);

    // 粗体 → w700 span；斜体 → italic span；行内代码 → monospace span。
    expect(
      _hasStyledSpan(
        tester,
        '加粗',
        (TextStyle s) => s.fontWeight == FontWeight.w700,
      ),
      isTrue,
      reason: '**加粗** 应渲染为 w700',
    );
    expect(
      _hasStyledSpan(
        tester,
        '斜体',
        (TextStyle s) => s.fontStyle == FontStyle.italic,
      ),
      isTrue,
      reason: '*斜体* 应渲染为 italic',
    );
    expect(
      _hasStyledSpan(
        tester,
        '行内代码',
        (TextStyle s) => s.fontFamily == 'monospace',
      ),
      isTrue,
      reason: '`行内代码` 应渲染为等宽 span',
    );
  });

  testWidgets('列表/引用/代码块/分割线渲染', (WidgetTester tester) async {
    await _pump(tester);

    // 无序与有序列表项。
    expect(find.text('甲', findRichText: true), findsWidgets);
    expect(find.text('乙', findRichText: true), findsWidgets);
    expect(find.text('一', findRichText: true), findsWidgets);
    expect(find.text('二', findRichText: true), findsWidgets);

    // 引用。
    expect(find.text('引用句', findRichText: true), findsWidgets);

    // 代码块：等宽 Text。
    final Text code = tester
        .widgetList<Text>(find.byType(Text))
        .firstWhere(
          (Text t) => (t.data ?? '').contains('void main()'),
          orElse: () => const Text(''),
        );
    expect(code.data, contains('void main()'));
    expect(code.style?.fontFamily, 'monospace');

    // 分割线 + 顶部切换栏分隔线 = 2 个 Divider。
    expect(find.byType(Divider), findsNWidgets(2));
  });

  testWidgets('链接仅显示文本，源码/渲染可切换', (WidgetTester tester) async {
    await _pump(tester);

    expect(find.text('站点', findRichText: true), findsWidgets);
    expect(
      find.textContaining('example.com', findRichText: true),
      findsNothing,
      reason: '链接 URL 不应出现在渲染视图',
    );

    // 切到源码视图：显示原始 Markdown 全文。
    await tester.tap(find.text('源码'));
    await tester.pumpAndSettle();
    expect(find.text(_src), findsOneWidget);
    expect(find.text('渲染'), findsOneWidget);
    expect(find.text('一级标题', findRichText: true), findsNothing);

    // 切回渲染视图。
    await tester.tap(find.text('渲染'));
    await tester.pumpAndSettle();
    expect(find.text('一级标题', findRichText: true), findsWidgets);
    expect(find.text('源码'), findsOneWidget);
  });

  testWidgets('GFM 任务列表复选框与删除线', (WidgetTester tester) async {
    await _pump(
      tester,
      bytes: Uint8List.fromList(
        utf8.encode('- [x] 完成项\n- [ ] 待办项\n\n~~旧文本~~\n'),
      ),
    );
    expect(find.textContaining('☑ 完成项', findRichText: true), findsWidgets);
    expect(find.textContaining('☐ 待办项', findRichText: true), findsWidgets);
    expect(
      _hasStyledSpan(
        tester,
        '旧文本',
        (TextStyle s) => s.decoration == TextDecoration.lineThrough,
      ),
      isTrue,
      reason: '~~删除线~~ 应渲染为 lineThrough span',
    );
  });

  testWidgets('空文档显示占位文案', (WidgetTester tester) async {
    await _pump(tester, bytes: Uint8List(0));
    expect(find.text(markdownEmptyText), findsOneWidget);
  });
}
