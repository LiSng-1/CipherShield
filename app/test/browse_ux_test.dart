import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/ui/widgets/pinch_column_detector.dart';
import 'package:cipher_shield/ui/widgets/pinch_columns.dart';
import 'package:cipher_shield/ui/widgets/sel_selection.dart';
import 'package:cipher_shield/ui/widgets/timeline_grouping.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Entry _entry(
  String id, {
  bool favorite = false,
  String name = 'a.png',
  String note = '',
}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  plainSize: 100,
  plainSha256: 'sha-$id',
  takenAt: 1000,
  importedAt: 1000,
  favorite: favorite,
  note: note,
  objSalt: '',
);

int _ms(DateTime d) => d.millisecondsSinceEpoch;

List<int> _flat(List<TimelineYearSection> years) => <int>[
  for (final TimelineYearSection y in years)
    for (final TimelineDaySection d in y.days)
      for (int i = d.start; i < d.end; i++) i,
];

void main() {
  group('C2 时间轴分组（年 → 日，不改变 C5 排序）', () {
    test('日级标签：今天 / 昨天 / M月d日（跨月、跨年与未来日期）', () {
      final DateTime now = DateTime(2026, 3, 1, 9, 30);
      String label(DateTime d) => timelineDayLabel(_ms(d), now: now);

      expect(label(DateTime(2026, 3, 1)), '今天');
      expect(label(DateTime(2026, 3, 1, 23, 59)), '今天');
      expect(label(DateTime(2026, 2, 28, 23, 59)), '昨天');
      expect(label(DateTime(2026, 2, 27)), '2月27日');
      expect(label(DateTime(2025, 12, 31)), '12月31日');
      expect(label(DateTime(2026, 3, 2)), '3月2日');

      final DateTime jan1 = DateTime(2026, 1, 1, 8);
      expect(
        timelineDayLabel(_ms(DateTime(2025, 12, 31, 22)), now: jan1),
        '昨天',
      );
    });

    test('年 → 日层级、计数与下标区间；按原顺序拼接严格等于 0..n-1', () {
      final DateTime now = DateTime(2026, 3, 1, 12);
      final List<int> times = <int>[
        _ms(DateTime(2026, 3, 1, 10)),
        _ms(DateTime(2026, 3, 1, 8)),
        _ms(DateTime(2026, 2, 28, 23)),
        _ms(DateTime(2025, 12, 31, 20)),
        _ms(DateTime(2025, 12, 31, 9)),
        _ms(DateTime(2024, 1, 1, 9)),
      ];
      final List<TimelineYearSection> years = buildTimelineYears(
        times,
        now: now,
      );

      expect(years.map((TimelineYearSection y) => y.year).toList(), <int>[
        2026,
        2025,
        2024,
      ]);
      expect(
        years[0].days.map((TimelineDaySection d) => d.label).toList(),
        <String>['今天', '昨天'],
      );
      expect(
        years[0].days.map((TimelineDaySection d) => d.count).toList(),
        <int>[2, 1],
      );
      expect(years[0].count, 3);
      expect(years[0].days[0].start, 0);
      expect(years[0].days[0].end, 2);
      expect(years[0].days[1].start, 2);
      expect(years[0].days[1].end, 3);
      expect(years[1].days.single.label, '12月31日');
      expect(years[1].days.single.count, 2);
      expect(years[2].days.single.label, '1月1日');
      expect(years[2].days.single.count, 1);
      expect(_flat(years), <int>[0, 1, 2, 3, 4, 5]);
    });

    test('非日期排序（如名称/大小）下只切连续段：不重排、不合并相同日期', () {
      final DateTime now = DateTime(2027, 1, 1);
      final List<int> times = <int>[
        _ms(DateTime(2025, 5, 1)),
        _ms(DateTime(2026, 1, 1)),
        _ms(DateTime(2025, 5, 1)),
        _ms(DateTime(2026, 1, 1)),
      ];
      final List<TimelineYearSection> years = buildTimelineYears(
        times,
        now: now,
      );

      expect(_flat(years), <int>[0, 1, 2, 3]);
      expect(years.map((TimelineYearSection y) => y.year).toList(), <int>[
        2025,
        2026,
        2025,
        2026,
      ]);
      expect(
        <int>[
          for (final TimelineYearSection y in years)
            for (final TimelineDaySection d in y.days) d.count,
        ],
        <int>[1, 1, 1, 1],
      );
      expect(
        <String>[
          for (final TimelineYearSection y in years)
            for (final TimelineDaySection d in y.days) d.label,
        ],
        <String>['5月1日', '1月1日', '5月1日', '1月1日'],
      );
    });

    test('空列表、跨午夜、跨年昨天与同一天合并', () {
      expect(buildTimelineYears(<int>[], now: DateTime(2026, 3, 1)), isEmpty);

      final List<TimelineYearSection> midnight = buildTimelineYears(<int>[
        _ms(DateTime(2026, 3, 1, 23, 59, 59)),
        _ms(DateTime(2026, 3, 1, 0, 0, 1)),
        _ms(DateTime(2026, 2, 28, 23, 59, 59)),
      ], now: DateTime(2026, 3, 1, 12));
      expect(midnight.length, 1);
      expect(midnight.single.year, 2026);
      expect(
        midnight.single.days.map((TimelineDaySection d) => d.label).toList(),
        <String>['今天', '昨天'],
      );
      expect(
        midnight.single.days.map((TimelineDaySection d) => d.count).toList(),
        <int>[2, 1],
      );
      expect(_flat(midnight), <int>[0, 1, 2]);

      final List<TimelineYearSection> rollover = buildTimelineYears(<int>[
        _ms(DateTime(2026, 1, 1, 0, 5)),
        _ms(DateTime(2025, 12, 31, 23, 55)),
      ], now: DateTime(2026, 1, 1, 8));
      expect(rollover.map((TimelineYearSection y) => y.year).toList(), <int>[
        2026,
        2025,
      ]);
      expect(rollover[0].days.single.label, '今天');
      expect(rollover[1].days.single.label, '昨天');
    });
  });

  group('C7 选择规则（sel_selection）', () {
    test('pruneSelectionIds 只保留当前可见 id，且不修改入参', () {
      final Set<String> selected = <String>{'a', 'b', 'c'};
      final Set<String> next = pruneSelectionIds(selected, <String>{
        'b',
        'c',
        'd',
      });
      expect(next, <String>{'b', 'c'});
      expect(selected, <String>{'a', 'b', 'c'});
      expect(pruneSelectionIds(<String>{}, <String>{'a'}), isEmpty);
      expect(pruneSelectionIds(<String>{'x'}, <String>{'a'}), isEmpty);
    });

    test('toggleSelectionId 点按切换选中，不影响原集合', () {
      final Set<String> base = <String>{'a'};
      expect(toggleSelectionId(base, 'b'), <String>{'a', 'b'});
      expect(toggleSelectionId(base, 'a'), isEmpty);
      expect(toggleSelectionId(const <String>{}, 'a'), <String>{'a'});
      expect(base, <String>{'a'});
    });

    test('applyBrushSelection：未选→统一选中，再刷已选项→统一取消，其余选中保留', () {
      final Set<String> base = <String>{'a'};
      final Set<String> added = applyBrushSelection(base, <String>[
        'b',
        'c',
      ], select: true);
      expect(added, <String>{'a', 'b', 'c'});
      expect(base, <String>{'a'});
      final Set<String> cleared = applyBrushSelection(added, <String>[
        'a',
        'c',
      ], select: false);
      expect(cleared, <String>{'b'});
      expect(
        applyBrushSelection(cleared, const <String>[], select: true),
        <String>{'b'},
      );
    });

    test('sameSelection 比较集合内容而非顺序', () {
      expect(sameSelection(<String>{'a', 'b'}, <String>{'b', 'a'}), isTrue);
      expect(sameSelection(<String>{'a'}, <String>{'a', 'b'}), isFalse);
      expect(sameSelection(<String>{}, <String>{}), isTrue);
    });

    test('批量按钮可用态：无选中/提交中全禁用；全收藏禁收藏；混合两者可用', () {
      final SelectionCapabilities none = selectionCapabilitiesFor(
        const <Entry>[],
      );
      expect(none.count, 0);
      expect(none.canFavorite, isFalse);
      expect(none.canUnfavorite, isFalse);
      expect(none.canAddToAlbum, isFalse);
      expect(none.canRecycle, isFalse);

      final SelectionCapabilities fresh = selectionCapabilitiesFor(<Entry>[
        _entry('a'),
        _entry('b'),
      ]);
      expect(fresh.count, 2);
      expect(fresh.canFavorite, isTrue);
      expect(fresh.canUnfavorite, isFalse);
      expect(fresh.canAddToAlbum, isTrue);
      expect(fresh.canRecycle, isTrue);

      final SelectionCapabilities allFav = selectionCapabilitiesFor(<Entry>[
        _entry('a', favorite: true),
      ]);
      expect(allFav.canFavorite, isFalse);
      expect(allFav.canUnfavorite, isTrue);
      expect(allFav.canAddToAlbum, isTrue);
      expect(allFav.canRecycle, isTrue);

      final SelectionCapabilities mixed = selectionCapabilitiesFor(<Entry>[
        _entry('a', favorite: true),
        _entry('b'),
      ]);
      expect(mixed.canFavorite, isTrue);
      expect(mixed.canUnfavorite, isTrue);

      final SelectionCapabilities busy = selectionCapabilitiesFor(<Entry>[
        _entry('a'),
      ], busy: true);
      expect(busy.count, 1);
      expect(busy.canFavorite, isFalse);
      expect(busy.canUnfavorite, isFalse);
      expect(busy.canAddToAlbum, isFalse);
      expect(busy.canRecycle, isFalse);
    });
  });

  group('C7 边缘自动滚动几何（browseAutoScrollStep）', () {
    test('顶部区域向上滚、底部区域向下滚、中间不滚', () {
      expect(
        browseAutoScrollStep(
          pointerY: 400,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 172,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 628,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 150,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        lessThan(0),
      );
      expect(
        browseAutoScrollStep(
          pointerY: 650,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        greaterThan(0),
      );
      expect(
        browseAutoScrollStep(
          pointerY: 100,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        -12,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 136,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        closeTo(-6, 0.001),
      );
      expect(
        browseAutoScrollStep(
          pointerY: 700,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        12,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 664,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        closeTo(6, 0.001),
      );
    });

    test('越贴边越快并钳制在最大步长；视口外继续同向', () {
      final double shallow = browseAutoScrollStep(
        pointerY: 165,
        viewportTop: 100,
        viewportBottom: 700,
      ).abs();
      final double deeper = browseAutoScrollStep(
        pointerY: 140,
        viewportTop: 100,
        viewportBottom: 700,
      ).abs();
      final double deepest = browseAutoScrollStep(
        pointerY: 110,
        viewportTop: 100,
        viewportBottom: 700,
      ).abs();
      expect(shallow, lessThan(deeper));
      expect(deeper, lessThan(deepest));
      expect(
        browseAutoScrollStep(
          pointerY: -200,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        -12,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 2000,
          viewportTop: 100,
          viewportBottom: 700,
        ),
        12,
      );
    });

    test('退化视口/非法参数返回 0', () {
      expect(
        browseAutoScrollStep(
          pointerY: 50,
          viewportTop: 100,
          viewportBottom: 100,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 50,
          viewportTop: 200,
          viewportBottom: 100,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 50,
          viewportTop: 100,
          viewportBottom: 700,
          edge: 0,
        ),
        0,
      );
      expect(
        browseAutoScrollStep(
          pointerY: 50,
          viewportTop: 100,
          viewportBottom: 700,
          maxStep: 0,
        ),
        0,
      );
    });
  });

  group('C6 捏合调列数（2/3/4）', () {
    test('阈值死区内不变；张开减列、捏合加列；钳制在 2..4', () {
      for (final int c in <int>[2, 3, 4]) {
        expect(pinchColumnsAfter(columns: c, scale: 1.0), c);
        expect(pinchColumnsAfter(columns: c, scale: 1.1), c);
        expect(pinchColumnsAfter(columns: c, scale: 0.9), c);
      }
      expect(pinchColumnsAfter(columns: 3, scale: pinchColumnsThreshold), 2);
      expect(
        pinchColumnsAfter(columns: 3, scale: 1 / pinchColumnsThreshold),
        4,
      );
      expect(pinchColumnsAfter(columns: 3, scale: 2.0), 2);
      expect(pinchColumnsAfter(columns: 3, scale: 0.5), 4);
      expect(pinchColumnsAfter(columns: 2, scale: 3.0), 2);
      expect(pinchColumnsAfter(columns: 2, scale: 0.3), 3);
      expect(pinchColumnsAfter(columns: 3, scale: 0.3), 4);
      expect(pinchColumnsAfter(columns: 4, scale: 3.0), 3);
      expect(pinchColumnsAfter(columns: 4, scale: 0.1), 4);
    });

    test('非法倍率不变（NaN / 0 / 负数）', () {
      expect(pinchColumnsAfter(columns: 3, scale: double.nan), 3);
      expect(pinchColumnsAfter(columns: 3, scale: 0), 3);
      expect(pinchColumnsAfter(columns: 3, scale: -2), 3);
    });

    testWidgets('PinchColumnDetector：双指张开→减列、捏合→加列，单指拖动不触发', (
      WidgetTester tester,
    ) async {
      final List<int> changes = <int>[];
      final List<int> counts = <int>[];
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: PinchColumnDetector(
                columns: 3,
                onColumnsChanged: changes.add,
                onPointerCountChanged: counts.add,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );

      // 默认测试视口 800×600 → 手势区 (200,100)-(600,500)，以下坐标都在区内。
      final TestGesture g1 = await tester.startGesture(
        const Offset(300, 300),
        pointer: 1,
      );
      final TestGesture g2 = await tester.startGesture(
        const Offset(400, 300),
        pointer: 2,
      );
      await tester.pump();
      expect(counts, <int>[1, 2]);
      await g2.moveTo(const Offset(460, 300)); // 160 / 100 = 1.6 → 3 列减为 2 列
      await tester.pump();
      expect(changes, <int>[2]);
      await g2.moveTo(const Offset(520, 300)); // 220 / 160 = 1.375，但 2 列已是下界
      await tester.pump();
      expect(changes, <int>[2]);
      await g2.up();
      await g1.up();
      await tester.pump();
      expect(counts.last, 0);

      changes.clear();
      final TestGesture h1 = await tester.startGesture(
        const Offset(250, 300),
        pointer: 3,
      );
      final TestGesture h2 = await tester.startGesture(
        const Offset(450, 300),
        pointer: 4,
      );
      await tester.pump();
      await h2.moveTo(const Offset(290, 300)); // 40 / 200 = 0.2 → 3 列加为 4 列
      await tester.pump();
      expect(changes, <int>[4]);
      await h2.up();
      await h1.up();
      await tester.pump();

      changes.clear();
      final TestGesture single = await tester.startGesture(
        const Offset(300, 300),
        pointer: 5,
      );
      await single.moveTo(const Offset(500, 300));
      await tester.pump();
      await single.up();
      await tester.pump();
      expect(changes, isEmpty);
    });
  });
}
