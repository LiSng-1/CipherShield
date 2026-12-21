import 'dart:io';

import 'package:cipher_shield/app.dart';
import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/capsules.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/settings_provider.dart';
import 'package:cipher_shield/ui/theme/prism.dart';
import 'package:cipher_shield/ui/widgets/capsule_editor_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'support/isolated_vault_dir.dart';

/// 相册分类胶囊自定义（docs/18）：持久化默认值 / 损坏数据降级 /
/// 增删改排序 / 恢复默认 / 谓词等价 + 编辑面板 widget 冒烟。

Entry _e({
  String id = 'e1',
  String name = 'a.jpg',
  String? path,
  int size = 1024,
  int takenAt = 0,
  int importedAt = 0,
  bool favorite = false,
  bool inbox = false,
  String note = '',
  List<String> albums = const <String>[],
}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  relPath: path,
  plainSize: size,
  plainSha256: '',
  takenAt: takenAt,
  importedAt: importedAt,
  favorite: favorite,
  inbox: inbox,
  note: note,
  albumIds: albums,
  objSalt: '',
);

List<String> _ids(List<ResolvedCapsule> rows) =>
    <String>[for (final ResolvedCapsule r in rows) r.id];

List<String> _labels(List<ResolvedCapsule> rows) =>
    <String>[for (final ResolvedCapsule r in rows) r.label];

void main() {
  setUp(() {
    // 每个用例独立的测试库目录（support/isolated_vault_dir.dart），避免
    // 与其它测试文件互相读到旧密码/旧索引。
    startIsolatedVault('capsule_custom');
    final Directory d = isolatedVaultRoot;
    if (d.existsSync()) d.deleteSync(recursive: true);
    final Directory decoy = Directory('${d.path}_decoy');
    if (decoy.existsSync()) decoy.deleteSync(recursive: true);
  });

  tearDown(endIsolatedVault);

  group('持久化默认值与兼容', () {
    test('AppSettings 三字段默认值；老版本 JSON 读入取默认', () {
      final AppSettings d = AppSettings();
      expect(d.capsuleHiddenIds, isEmpty);
      expect(d.capsuleOrder, isEmpty);
      expect(d.customCapsulesJson, '[]');

      // 老版本配置（无这三个字段）读入不崩溃，取默认值。
      final AppSettings old = AppSettings.fromJson(<String, dynamic>{
        'themeMode': 'dark',
        'sortField': 'name',
      });
      expect(old.capsuleHiddenIds, isEmpty);
      expect(old.capsuleOrder, isEmpty);
      expect(old.customCapsulesJson, '[]');
      expect(old.themeMode, 'dark');
    });

    test('toJson 含三字段且 fromJson(toJson()) 往返一致', () {
      final AppSettings a = AppSettings(
        capsuleHiddenIds: <String>['inbox'],
        capsuleOrder: <String>['favorite', 'all', 'recent'],
        customCapsulesJson:
            '[{"id":"c1","label":"旅行","image":true,"video":false,'
            '"condition":"favorite","keyword":"trip","days":7,"minSizeMb":10}]',
      );
      final Map<String, dynamic> j = a.toJson();
      expect(
        j.keys,
        containsAll(<String>[
          'capsuleHiddenIds',
          'capsuleOrder',
          'customCapsulesJson',
        ]),
      );
      final AppSettings b = AppSettings.fromJson(j);
      expect(b.capsuleHiddenIds, <String>['inbox']);
      expect(b.capsuleOrder, <String>['favorite', 'all', 'recent']);
      expect(b.customCapsulesJson, a.customCapsulesJson);
      expect(b.toJson(), a.toJson());
    });

    test('默认胶囊顺序与旧硬编码 _imageChips/_videoChips 逐项一致', () {
      final AppSettings st = AppSettings();
      expect(
        _labels(resolveCapsules(st, image: true)),
        <String>[
          '全部',
          '最近添加',
          '收藏',
          '大文件',
          '收件箱',
          '上个月',
          '未收藏',
          '未整理',
        ],
      );
      expect(
        _labels(resolveCapsules(st, image: false)),
        <String>[
          '全部',
          '最近添加',
          '收藏',
          '大文件',
          '截图',
          '收件箱',
          '上个月',
          '未收藏',
        ],
      );
      expect(resolveCapsuleRows(st, image: null), hasLength(kCapsulePresets.length));
    });
  });

  group('损坏数据降级', () {
    test('三字段类型损坏：读入不崩溃并回默认值', () {
      final AppSettings s = AppSettings.fromJson(<String, dynamic>{
        'capsuleHiddenIds': 'oops',
        'capsuleOrder': 123,
        'customCapsulesJson': <dynamic>['not', 'a', 'string'],
      });
      expect(s.capsuleHiddenIds, isEmpty);
      expect(s.capsuleOrder, isEmpty);
      expect(s.customCapsulesJson, '[]');
      // 仍能解析出默认胶囊列表。
      expect(resolveCapsules(s, image: true), hasLength(8));
    });

    test('列表字段：非字符串元素丢弃，sanitize 再去空白', () {
      final AppSettings s = AppSettings.fromJson(<String, dynamic>{
        'capsuleOrder': <dynamic>['favorite', 1, null, ' recent ', 'inbox'],
      });
      // fromJson 只丢非字符串，原样保留；trim/去重在解析顺序时做。
      expect(s.capsuleOrder, <String>['favorite', ' recent ', 'inbox']);
      expect(resolveFullOrder(s).take(3), <String>[
        'favorite',
        'recent',
        'inbox',
      ]);
    });

    test('自定义 JSON：整串损坏/非数组 → 空数组', () {
      expect(decodeCustomCapsules('not-json'), isEmpty);
      expect(decodeCustomCapsules('{"a":1}'), isEmpty);
      expect(decodeCustomCapsules('[1, "x", null]'), isEmpty);
      expect(decodeCustomCapsules(''), isEmpty);
    });

    test('自定义数组：单条损坏/重复 id/撞预设 id/kinds 全 false 丢弃，其余保留', () {
      final List<CustomCapsule> list = decodeCustomCapsules(
        '[{"id":"c1","label":"旅行"},'
        '{"label":"没 id"},'
        '"garbage",'
        '{"id":"c1","label":"重复 id"},'
        '{"id":"all","label":"撞预设 id"},'
        '{"id":"c2","label":"范围全 false","image":false,"video":false},'
        '{"id":"c3","label":"钳制","days":-5,"minSizeMb":99999999999,'
        '"condition":"不存在的条件"}]',
      );
      expect(<String>[for (final CustomCapsule c in list) c.id], <String>[
        'c1',
        'c3',
      ]);
      expect(list[0].label, '旅行');
      expect(list[1].days, 0);
      expect(list[1].minSizeMb, 1048576);
      expect(list[1].condition, isNull);
    });

    test('顺序含未知/重复 id：丢弃并按目录默认补尾', () {
      final AppSettings st = AppSettings(
        capsuleOrder: <String>['ghost', 'favorite', 'favorite', 'all'],
      );
      final List<String> full = resolveFullOrder(st);
      expect(full.take(3), <String>['favorite', 'all', 'recent']);
      expect(full, isNot(contains('ghost')));
      expect(full, contains('unsorted')); // 缺失项补尾
      expect(full.toSet(), hasLength(full.length)); // 无重复
    });

    test('全部预设被隐藏：顶部回退为「全部」，列表永远有可点胶囊', () {
      final AppSettings st = AppSettings(
        capsuleHiddenIds: <String>[for (final CapsulePreset p in kCapsulePresets) p.id],
      );
      final List<ResolvedCapsule> rows = resolveCapsules(st, image: true);
      expect(rows, hasLength(1));
      expect(rows.single.id, 'all');
      // 面板仍能看到全部行（含隐藏项），可重新打开。
      // image 作用域只有 8 个预设（「截图」是视频专属），null = 两个 Tab 全量。
      expect(resolveCapsuleRows(st, image: null), hasLength(kCapsulePresets.length));
      expect(resolveCapsuleRows(st, image: true), hasLength(8));
    });
  });

  group('增删改排序', () {
    test('新建自定义：追加末尾，按适用范围出现在对应 Tab', () {
      final AppSettings st = AppSettings();
      addCustomCapsule(
        st,
        CustomCapsule(
          id: 'cImg',
          label: '我的大图',
          image: true,
          video: false,
          condition: CapsuleCondition.large,
        ),
      );
      addCustomCapsule(
        st,
        CustomCapsule(id: 'cBoth', label: '旅行', keyword: 'trip'),
      );
      final List<String> img = _ids(resolveCapsules(st, image: true));
      expect(img.last, 'cBoth');
      expect(img, contains('cImg'));
      final List<String> vid = _ids(resolveCapsules(st, image: false));
      expect(vid, isNot(contains('cImg')));
      expect(vid.last, 'cBoth');
    });

    test('改名/改条件：按 id 原位更新，不产生重复条目', () {
      final AppSettings st = AppSettings();
      addCustomCapsule(
        st,
        CustomCapsule(id: 'c1', label: '旧名', keyword: 'x'),
      );
      updateCustomCapsule(
        st,
        CustomCapsule(
          id: 'c1',
          label: '新名',
          condition: CapsuleCondition.favorite,
        ),
      );
      expect(decodeCustomCapsules(st.customCapsulesJson), hasLength(1));
      final ResolvedCapsule r = resolveCapsules(
        st,
        image: true,
      ).firstWhere((ResolvedCapsule x) => x.id == 'c1');
      expect(r.label, '新名');
      expect(r.custom!.condition, CapsuleCondition.favorite);
      expect(r.custom!.keyword, '');
    });

    test('隐藏/显示预设：隐藏即从顶部消失，取消隐藏回到原位', () {
      final AppSettings st = AppSettings(
        capsuleOrder: <String>['all', 'favorite', 'recent'],
      );
      setPresetHidden(st, 'favorite', true);
      expect(_ids(resolveCapsules(st, image: true)), isNot(contains('favorite')));
      // 面板行仍列出（带隐藏标记），可重新显示。
      final List<ResolvedCapsule> rows = resolveCapsuleRows(st, image: true);
      expect(_ids(rows), contains('favorite'));
      expect(st.capsuleHiddenIds, <String>['favorite']);

      setPresetHidden(st, 'favorite', false);
      expect(st.capsuleHiddenIds, isEmpty);
      // 取消隐藏恢复原位（仍是第 2 个），不是追加到末尾。
      expect(_ids(resolveCapsules(st, image: true))[1], 'favorite');
    });

    test('上移/下移：跳过另一 Tab 专属项但保留其占位', () {
      final AppSettings st = AppSettings();
      final List<String> displayed = _ids(
        resolveCapsuleRows(st, image: true),
      );
      // 大文件 下移一位：跳过视频专属的「截图」，与「收件箱」交换。
      expect(moveCapsule(st, displayed, 'large', 1), isTrue);
      expect(_ids(resolveCapsules(st, image: true)).take(5), <String>[
        'all',
        'recent',
        'favorite',
        'inbox',
        'large',
      ]);
      // 边界：第一个再上移 / 最后一个再下移 → 无操作。
      expect(moveCapsule(st, displayed, 'all', -1), isFalse);
      expect(moveCapsule(st, displayed, 'unsorted', 1), isFalse);
    });

    test('删除自定义：行与顺序同步出清', () {
      final AppSettings st = AppSettings();
      addCustomCapsule(st, CustomCapsule(id: 'c1', label: '待删'));
      addCustomCapsule(st, CustomCapsule(id: 'c2', label: '保留'));
      removeCustomCapsule(st, 'c1');
      expect(decodeCustomCapsules(st.customCapsulesJson).map((c) => c.id), [
        'c2',
      ]);
      expect(_ids(resolveCapsuleRows(st, image: true)), isNot(contains('c1')));
      expect(st.capsuleOrder, isNot(contains('c1')));
      expect(_ids(resolveCapsuleRows(st, image: true)), contains('c2'));
    });
  });

  group('恢复默认', () {
    test('恢复预设默认：清隐藏 + 顺序回默认，自定义胶囊保留', () {
      final AppSettings st = AppSettings();
      addCustomCapsule(st, CustomCapsule(id: 'c1', label: '保留我'));
      setPresetHidden(st, 'inbox', true);
      final List<String> displayed = _ids(
        resolveCapsuleRows(st, image: true),
      );
      moveCapsule(st, displayed, 'recent', 1);
      // 状态确实被打乱过。
      expect(st.capsuleHiddenIds, isNotEmpty);
      expect(st.capsuleOrder, isNotEmpty);

      restorePresetCapsuleDefaults(st);
      expect(st.capsuleHiddenIds, isEmpty);
      expect(st.capsuleOrder, isEmpty);
      final List<String> ids = _ids(resolveCapsules(st, image: true));
      expect(ids.take(8), <String>[
        'all',
        'recent',
        'favorite',
        'large',
        'inbox',
        'lastMonth',
        'unfavorite',
        'unsorted',
      ]);
      expect(ids, contains('c1')); // 自定义保留
      expect(ids.last, 'c1'); // 自定义排在预设之后
    });

    test('清除全部自定义：回到纯预设默认，预设顺序与隐藏态不受影响', () {
      final AppSettings st = AppSettings();
      addCustomCapsule(st, CustomCapsule(id: 'c1', label: '删我'));
      setPresetHidden(st, 'recent', true);

      clearCustomCapsules(st);
      expect(st.customCapsulesJson, '[]');
      expect(_ids(resolveCapsuleRows(st, image: true)), isNot(contains('c1')));
      // 预设隐藏态保持（清除只动自定义）。
      expect(_ids(resolveCapsules(st, image: true)), isNot(contains('recent')));
      expect(
        _ids(resolveCapsules(st, image: true)),
        <String>[
          'all',
          'favorite',
          'large',
          'inbox',
          'lastMonth',
          'unfavorite',
          'unsorted',
        ],
      );
    });
  });

  group('筛选谓词（与既有列表筛选逐字等价 / 只用可落地维度）', () {
    final AppSettings st = AppSettings(ruleLargeMb: 10);
    final int now = DateTime(2026, 12, 22, 12).millisecondsSinceEpoch;

    bool cond(CapsuleCondition c, Entry e) =>
        matchesCapsuleCondition(c, e, st, nowMs: now);

    test('预设谓词：收藏/未收藏/收件箱/未整理/大文件/最近添加/上个月', () {
      expect(cond(CapsuleCondition.favorite, _e(favorite: true)), isTrue);
      expect(cond(CapsuleCondition.favorite, _e()), isFalse);
      expect(cond(CapsuleCondition.unfavorite, _e()), isTrue);
      expect(cond(CapsuleCondition.inbox, _e(inbox: true)), isTrue);
      expect(cond(CapsuleCondition.unsorted, _e()), isTrue);
      expect(cond(CapsuleCondition.unsorted, _e(inbox: true)), isFalse);
      expect(
        cond(CapsuleCondition.unsorted, _e(albums: <String>['a1'])),
        isFalse,
      );
      // 大文件：阈值取设置项 ruleLargeMb（10 MB），边界含等号。
      expect(cond(CapsuleCondition.large, _e(size: 10 * 1024 * 1024)), isTrue);
      expect(cond(CapsuleCondition.large, _e(size: 10 * 1024 * 1024 - 1)),
          isFalse);
      // 最近添加：7 天内导入（只判上界，与旧 switch 一致）。
      expect(
        cond(CapsuleCondition.recentImport, _e(importedAt: now - 7 * 86400000)),
        isTrue,
      );
      expect(
        cond(
          CapsuleCondition.recentImport,
          _e(importedAt: now - 7 * 86400000 - 1),
        ),
        isFalse,
      );
      // 上个月：拍摄于上个自然月（now = 2026-12 → 2026-11）。
      final int nov = DateTime(2026, 11, 10).millisecondsSinceEpoch;
      final int oct = DateTime(2026, 10, 10).millisecondsSinceEpoch;
      final int dec = DateTime(2026, 12, 1).millisecondsSinceEpoch;
      expect(cond(CapsuleCondition.lastMonth, _e(takenAt: nov)), isTrue);
      expect(cond(CapsuleCondition.lastMonth, _e(takenAt: oct)), isFalse);
      expect(cond(CapsuleCondition.lastMonth, _e(takenAt: dec)), isFalse);
    });

    test('视频「截图」预设接智能相簿谓词（修复空谓词，lead 拍板）', () {
      final CapsulePreset p = presetById('screenshots')!;
      expect(p.condition, CapsuleCondition.screenshots);
      final ResolvedCapsule capsule = ResolvedCapsule.preset(p);
      expect(
        capsule.matches(
          _e(name: 'Screenshot_20261222.png'),
          st,
          nowMs: now,
        ),
        isTrue,
      );
      expect(
        capsule.matches(_e(name: 'IMG_0001.mp4'), st, nowMs: now),
        isFalse,
      );
      // 路径命中：DCIM/Screenshots/
      expect(
        capsule.matches(
          _e(name: 'screenrec.mp4', path: 'DCIM/Screenshots/rec.mp4'),
          st,
          nowMs: now,
        ),
        isTrue,
      );
      // 「全部」恒通过。
      expect(
        ResolvedCapsule.preset(presetById('all')!).matches(
          _e(name: '任意文件.xyz'),
          st,
          nowMs: now,
        ),
        isTrue,
      );
    });

    test('自定义：预设条件 × 关键词 × 时间 × 大小 全 AND', () {
      final CustomCapsule c = CustomCapsule(
        id: 'c1',
        label: '旅行视频',
        condition: CapsuleCondition.favorite,
        keyword: 'trip',
        days: 7,
        minSizeMb: 10,
      );
      Entry good({String name = 'trip_001.mp4', bool favorite = true,
          int takenAt = 0, int size = 11 * 1024 * 1024}) => _e(
        id: 'g',
        name: name,
        favorite: favorite,
        takenAt: takenAt > 0 ? takenAt : now - 86400000,
        size: size,
      );
      expect(c.matches(good(), st, nowMs: now), isTrue);
      expect(c.matches(good(favorite: false), st, nowMs: now), isFalse);
      expect(c.matches(good(name: 'other.mp4'), st, nowMs: now), isFalse);
      expect(
        c.matches(good(takenAt: now - 8 * 86400000), st, nowMs: now),
        isFalse,
      );
      expect(c.matches(good(size: 9 * 1024 * 1024), st, nowMs: now), isFalse);
    });

    test('关键词命中 文件名/路径/备注 且大小写不敏感；days 对无效拍摄时间返回 false', () {
      final CustomCapsule byPath = CustomCapsule(
        id: 'c2',
        label: 'l',
        keyword: 'Screenshots',
      );
      expect(
        byPath.matches(_e(path: 'DCIM/Screenshots/x.jpg'), st, nowMs: now),
        isTrue,
      );
      expect(byPath.matches(_e(path: 'DCIM/Camera/x.jpg'), st, nowMs: now),
          isFalse);

      final CustomCapsule byNote = CustomCapsule(
        id: 'c3',
        label: 'l',
        keyword: 'TRIP',
      );
      expect(byNote.matches(_e(note: 'trip 2026'), st, nowMs: now), isTrue);

      final CustomCapsule byDays = CustomCapsule(
        id: 'c4',
        label: 'l',
        days: 30,
      );
      expect(byDays.matches(_e(takenAt: 0), st, nowMs: now), isFalse);
      expect(
        byDays.matches(_e(takenAt: now + 3 * 86400000), st, nowMs: now),
        isFalse, // 超 1 天的未来时间（时钟偏差防御）
      );
      expect(
        byDays.matches(_e(takenAt: now - 29 * 86400000), st, nowMs: now),
        isTrue,
      );
    });
  });

  // ---------------------------------------------------------------------
  // Widget：编辑面板（与设置入口同一弹层）
  // ---------------------------------------------------------------------
  group('编辑面板 widget', () {
    testWidgets('开关预设 / 恢复默认 / 新建自定义 / 清除自定义确认', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: LiquidGlassWidgets.wrap(
            theme: liquidGlassTheme,
            adaptiveQuality: true,
            brightnessResolver: Theme.maybeBrightnessOf,
            child: MaterialApp(
              home: Scaffold(
                body: Center(
                  child: Builder(
                    builder: (BuildContext context) => TextButton(
                      key: const ValueKey<String>('open.capsuleSheet'),
                      onPressed: () => showCapsuleEditorSheet(context),
                      child: const Text('打开面板'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('open.capsuleSheet')));
      await tester.pumpAndSettle();

      // 弹层为半屏 detent + 内部滚动：下半屏的控件先滚进视口再点。
      Future<void> reveal(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
      }

      // 面板列出预设行与新建入口。
      expect(find.text('分类胶囊'), findsOneWidget);
      expect(find.text('全部'), findsOneWidget);
      expect(find.text('新建自定义胶囊'), findsOneWidget);

      // 隐藏预设「收藏」→ 写入 capsuleHiddenIds，行标记已隐藏。
      await tester.tap(find.byKey(const ValueKey<String>('capsule.toggle.favorite')));
      await tester.pumpAndSettle();
      expect(
        container.read(settingsProvider).capsuleHiddenIds,
        contains('favorite'),
      );
      expect(find.text('已隐藏 · 仅收藏的条目'), findsOneWidget);

      // 恢复预设默认 → 隐藏清空。
      await reveal(find.text('恢复预设默认'));
      await tester.tap(find.text('恢复预设默认'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).capsuleHiddenIds, isEmpty);

      // 新建自定义胶囊：名称 + 预设条件「收藏」，保存写入 JSON 并出现在列表。
      await reveal(find.byKey(const ValueKey<String>('capsule.create')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.create')));
      await tester.pumpAndSettle();
      expect(find.text('新建胶囊'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey<String>('capsule.form.name')),
        '旅行',
      );
      await tester.pump();
      await reveal(find.text('收藏'));
      await tester.tap(find.text('收藏'));
      await tester.pump();
      await reveal(find.byKey(const ValueKey<String>('capsule.form.save')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.form.save')));
      await tester.pumpAndSettle();
      expect(
        container.read(settingsProvider).customCapsulesJson,
        contains('旅行'),
      );
      expect(find.text('旅行'), findsOneWidget);

      // 无条件不允许保存：只填名称，保存后停留在表单并提示。
      await reveal(find.byKey(const ValueKey<String>('capsule.create')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('capsule.form.name')),
        '无条件胶囊',
      );
      await tester.pump();
      await reveal(find.byKey(const ValueKey<String>('capsule.form.save')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.form.save')));
      await tester.pump();
      expect(find.text('至少设置一个筛选条件'), findsOneWidget);
      expect(
        container.read(settingsProvider).customCapsulesJson,
        isNot(contains('无条件胶囊')),
      );
      await reveal(find.byKey(const ValueKey<String>('capsule.form.cancel')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.form.cancel')));
      await tester.pumpAndSettle();

      // 清除全部自定义：二次确认后 JSON 归零、行消失。
      await reveal(find.byKey(const ValueKey<String>('capsule.clearAll')));
      await tester.tap(find.byKey(const ValueKey<String>('capsule.clearAll')));
      await tester.pumpAndSettle();
      expect(find.text('清除全部自定义胶囊？'), findsOneWidget);
      await tester.tap(find.text('清除'));
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).customCapsulesJson, '[]');
      expect(find.text('旅行'), findsNothing);

      // 完成关闭弹层。
      await reveal(find.text('完成'));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('分类胶囊'), findsNothing);
    });

    testWidgets('长按相册分类胶囊打开编辑面板；点按只切换筛选不打开', (tester) async {
      // 整机解锁到图片 Tab（与 widget_test 同款建库流程）。
      tester.view.physicalSize = const Size(720, 2200);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final Directory dir = isolatedVaultRoot..createSync(recursive: true);
      final CbxCore core = CbxCore.instance();
      final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
      core.close(created.handle);
      File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);

      await tester.pumpWidget(const ProviderScope(child: CipherShieldApp()));
      Future<void> settle({int ms = 120}) async {
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pump();
        final DateTime deadline = DateTime.now().add(const Duration(seconds: 8));
        while (tester.binding.hasScheduledFrame &&
            DateTime.now().isBefore(deadline)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 16)),
          );
          await tester.pump(const Duration(milliseconds: 40));
        }
      }

      await settle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('secret.lock')),
        'abcdefghij',
      );
      await tester.pump();
      await tester.tap(find.text('解锁'));
      await settle(ms: 400);
      expect(find.text('图片'), findsWidgets);

      // 点按胶囊：只切换筛选，不开面板。
      await tester.tap(find.byKey(const ValueKey<String>('media.chip.all')));
      await tester.pumpAndSettle();
      expect(find.text('分类胶囊'), findsNothing);

      // 长按胶囊：打开编辑面板。
      await tester.longPress(
        find.byKey(const ValueKey<String>('media.chip.all')),
      );
      await tester.pumpAndSettle();
      expect(find.text('分类胶囊'), findsOneWidget);
      expect(find.text('新建自定义胶囊'), findsOneWidget);

      // 半屏 detent + 内部滚动：完成按钮在下半屏，先滚进视口再点。
      await tester.ensureVisible(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(find.text('分类胶囊'), findsNothing);
    });
  });
}
