import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;
import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../../data/capsules.dart';
import '../../data/settings_provider.dart';
import '../ds/ds_button.dart';
import '../ds/ds_misc.dart';
import '../ds/ds_list_tile.dart';
import '../theme/ds_tokens.dart';
import 'ds_snack_bar.dart';

/// 打开「分类胶囊」编辑面板（玻璃弹层，docs/18 §5.2）。
///
/// - [image] 传当前 Tab：只列该 Tab 相关的预设与自定义项（相册长按入口）；
/// - [image] 为 null：图片/视频项都列（设置页管理入口）。
Future<void> showCapsuleEditorSheet(BuildContext context, {bool? image}) {
  return showDsSheet<void>(
    context: context,
    builder: (_) => CapsuleEditorSheet(image: image),
  );
}

/// 分类胶囊编辑面板：预设显示/隐藏与排序、自定义增删改排序、恢复默认。
/// 同一弹层内切换「列表态 / 表单态」，不叠弹层。
class CapsuleEditorSheet extends ConsumerStatefulWidget {
  const CapsuleEditorSheet({super.key, this.image});

  /// null = 图片与视频项都显示（设置入口）。
  final bool? image;

  @override
  ConsumerState<CapsuleEditorSheet> createState() =>
      _CapsuleEditorSheetState();
}

class _CapsuleEditorSheetState extends ConsumerState<CapsuleEditorSheet> {
  // ---- 表单态（_formActive = false 时为列表态）----
  bool _formActive = false;
  bool _formIsNew = true;
  String _formId = '';
  bool _formImage = true;
  bool _formVideo = true;
  CapsuleCondition? _formCondition;
  int _formDays = 0;
  int _formMinSizeMb = 0;
  String? _formError;

  final TextEditingController _name = TextEditingController();
  final TextEditingController _keyword = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _keyword.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(buildDsSnackBar(message: message));
  }

  // ------------------------- 列表态 -------------------------

  @override
  Widget build(BuildContext context) {
    final AppSettings st = ref.watch(settingsProvider);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        DsSpace.lg,
        DsSpace.md,
        DsSpace.lg,
        DsSpace.xl,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.78,
        ),
        child: SingleChildScrollView(
          child: _formActive ? _buildForm() : _buildList(st),
        ),
      ),
    );
  }

  Widget _sectionTitle(String text) => Padding(
    padding: const EdgeInsets.only(bottom: DsSpace.sm),
    child: Text(
      text,
      style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
    ),
  );

  Widget _buildList(AppSettings st) {
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    final List<ResolvedCapsule> rows = resolveCapsuleRows(
      st,
      image: widget.image,
    );
    final List<ResolvedCapsule> presets = <ResolvedCapsule>[
      for (final ResolvedCapsule r in rows)
        if (r.preset != null) r,
    ];
    final List<ResolvedCapsule> customs = <ResolvedCapsule>[
      for (final ResolvedCapsule r in rows)
        if (r.custom != null) r,
    ];
    // 上移/下移只在各自分组的可见行范围内交换（另一 Tab 专属项跳过但占位保留）。
    final List<String> presetIds = <String>[
      for (final ResolvedCapsule r in presets) r.id,
    ];
    final List<String> customIds = <String>[
      for (final ResolvedCapsule r in customs) r.id,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const Text(
          '分类胶囊',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: DsSpace.xs),
        Text(
          '长按相册顶部胶囊可再次打开本面板；点按胶囊即切换筛选。预设不可删除，只可隐藏。',
          style: TextStyle(
            fontSize: 12,
            color: DsColors.textTertiary,
            height: 1.5,
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        _sectionTitle('预设胶囊 · 可显示/隐藏与排序'),
        for (final ResolvedCapsule r in presets)
          _buildRow(r, presetIds, st, notifier),
        const SizedBox(height: DsSpace.lg),
        _sectionTitle('自定义胶囊 · ${customs.length} 项'),
        if (customs.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.sm),
            child: Text(
              '还没有自定义胶囊；可复用预设条件、关键词、时间与大小维度组合筛选。',
              style: TextStyle(fontSize: 12, color: DsColors.textTertiary),
            ),
          ),
        for (final ResolvedCapsule r in customs)
          _buildRow(r, customIds, st, notifier),
        DsListTile(
          key: const ValueKey<String>('capsule.create'),
          icon: Icons.add_rounded,
          title: '新建自定义胶囊',
          subtitle: '预设条件 / 关键词 / 时间 / 大小任意组合',
          showChevron: false,
          onTap: _openCreate,
        ),
        const SizedBox(height: DsSpace.md),
        DsButton(
          label: '恢复预设默认',
          icon: Icons.restart_alt_rounded,
          tone: DsButtonTone.tonal,
          onPressed: () {
            notifier.set((AppSettings s) => restorePresetCapsuleDefaults(s));
            _snack('已恢复预设默认（自定义胶囊保留）');
          },
        ),
        if (customs.isNotEmpty) ...<Widget>[
          const SizedBox(height: DsSpace.sm),
          DsButton(
            key: const ValueKey<String>('capsule.clearAll'),
            label: '清除全部自定义',
            icon: Icons.delete_outline_rounded,
            tone: DsButtonTone.danger,
            onPressed: _confirmClearAll,
          ),
        ],
        const SizedBox(height: DsSpace.sm),
        DsButton(label: '完成', onPressed: () => Navigator.of(context).pop()),
      ],
    );
  }

  Widget _buildRow(
    ResolvedCapsule r,
    List<String> displayed,
    AppSettings st,
    SettingsNotifier notifier,
  ) {
    final bool isPreset = r.preset != null;
    final bool hidden =
        isPreset && sanitizeIdList(st.capsuleHiddenIds).contains(r.id);
    final int idx = displayed.indexOf(r.id);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm, vertical: 5),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  r.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: hidden ? DsColors.textTertiary : DsColors.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hidden ? '已隐藏 · ${r.summary}' : r.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          _miniButton(
            Icons.arrow_upward_rounded,
            key: ValueKey<String>('capsule.moveUp.${r.id}'),
            enabled: idx > 0,
            onTap: () => notifier.set((AppSettings s) {
              moveCapsule(s, displayed, r.id, -1);
            }),
          ),
          _miniButton(
            Icons.arrow_downward_rounded,
            key: ValueKey<String>('capsule.moveDown.${r.id}'),
            enabled: idx >= 0 && idx < displayed.length - 1,
            onTap: () => notifier.set((AppSettings s) {
              moveCapsule(s, displayed, r.id, 1);
            }),
          ),
          if (isPreset)
            Padding(
              padding: const EdgeInsets.only(left: DsSpace.xs),
              child: KeyedSubtree(
                key: ValueKey<String>('capsule.toggle.${r.id}'),
                child: g.GlassSwitch(
                  value: !hidden,
                  onChanged: (bool v) => notifier.set((AppSettings s) {
                    setPresetHidden(s, r.id, !v);
                  }),
                ),
              ),
            )
          else ...<Widget>[
            _miniButton(
              Icons.edit_outlined,
              key: ValueKey<String>('capsule.edit.${r.id}'),
              onTap: () => _openEdit(r.custom!),
            ),
            _miniButton(
              Icons.delete_outline_rounded,
              key: ValueKey<String>('capsule.delete.${r.id}'),
              color: DsColors.danger,
              onTap: () {
                final String label = r.custom!.label;
                notifier.set((AppSettings s) => removeCustomCapsule(s, r.id));
                _snack('已删除「$label」');
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniButton(
    IconData icon, {
    required ValueKey<String> key,
    required VoidCallback onTap,
    bool enabled = true,
    Color? color,
  }) {
    return IconButton(
      key: key,
      onPressed: enabled ? onTap : null,
      icon: Icon(
        icon,
        size: 18,
        color: enabled
            ? (color ?? DsColors.textSecondary)
            : DsColors.textTertiary.withValues(alpha: 0.35),
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      visualDensity: VisualDensity.compact,
    );
  }

  // ------------------------- 表单态 -------------------------

  void _openCreate() {
    setState(() {
      _formActive = true;
      _formIsNew = true;
      _formId = CustomCapsule.newId();
      // 从 Tab 进入默认只作用于当前 Tab；设置入口默认两者都作用。
      _formImage = widget.image ?? true;
      _formVideo = widget.image ?? false;
      _formCondition = null;
      _formDays = 0;
      _formMinSizeMb = 0;
      _formError = null;
      _name.clear();
      _keyword.clear();
    });
  }

  void _openEdit(CustomCapsule c) {
    setState(() {
      _formActive = true;
      _formIsNew = false;
      _formId = c.id;
      _formImage = c.image;
      _formVideo = c.video;
      _formCondition = c.condition;
      _formDays = c.days;
      _formMinSizeMb = c.minSizeMb;
      _formError = null;
      _name.text = c.label;
      _keyword.text = c.keyword;
    });
  }

  void _fail(String message) => setState(() => _formError = message);

  void _save(SettingsNotifier notifier) {
    final String name = _name.text.trim();
    final String kw = _keyword.text.trim();
    if (name.isEmpty) return _fail('请输入胶囊名称');
    if (name.length > 24) return _fail('名称最多 24 个字');
    if (!_formImage && !_formVideo) return _fail('至少选择一个适用范围（图片/视频）');
    if (_formCondition == null &&
        kw.isEmpty &&
        _formDays == 0 &&
        _formMinSizeMb == 0) {
      return _fail('至少设置一个筛选条件');
    }
    final CustomCapsule c = CustomCapsule(
      id: _formId,
      label: name,
      image: _formImage,
      video: _formVideo,
      condition: _formCondition,
      keyword: kw,
      days: _formDays,
      minSizeMb: _formMinSizeMb,
    );
    final bool isNew = _formIsNew;
    notifier.set((AppSettings s) {
      if (isNew) {
        addCustomCapsule(s, c);
      } else {
        updateCustomCapsule(s, c);
      }
    });
    setState(() {
      _formActive = false;
      _formError = null;
    });
    _snack(isNew ? '已新建「$name」' : '已保存「$name」');
  }

  Future<void> _confirmClearAll() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清除全部自定义胶囊？'),
        content: const Text('将删除所有自定义胶囊（不可恢复）；预设胶囊与顺序不受影响。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('清除', style: TextStyle(color: DsColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    ref.read(settingsProvider.notifier).set((AppSettings s) {
      clearCustomCapsules(s);
    });
    _snack('已清除全部自定义胶囊');
  }

  Widget _buildForm() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          _formIsNew ? '新建胶囊' : '编辑胶囊',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('名称'),
        g.GlassTextField(
          key: const ValueKey<String>('capsule.form.name'),
          controller: _name,
          placeholder: '胶囊名称（最多 24 字）',
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('适用范围（至少一项）'),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.sm,
          children: <Widget>[
            DsFilterChip(
              label: '图片',
              selected: _formImage,
              onTap: () => setState(() {
                _formImage = !_formImage;
                _formError = null;
              }),
            ),
            DsFilterChip(
              label: '视频',
              selected: _formVideo,
              onTap: () => setState(() {
                _formVideo = !_formVideo;
                _formError = null;
              }),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('预设筛选条件（复用既有筛选，可选「无」）'),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.sm,
          children: <Widget>[
            DsFilterChip(
              label: '无',
              selected: _formCondition == null,
              onTap: () => setState(() {
                _formCondition = null;
                _formError = null;
              }),
            ),
            for (final CapsuleCondition c in CapsuleCondition.values)
              DsFilterChip(
                label: kCapsuleConditionLabels[c] ?? c.name,
                selected: _formCondition == c,
                onTap: () => setState(() {
                  _formCondition = c;
                  _formError = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('关键词（可选）：文件名 / 路径 / 备注包含'),
        g.GlassTextField(
          key: const ValueKey<String>('capsule.form.keyword'),
          controller: _keyword,
          placeholder: '如 screenshot、旅行、IMG_',
          onChanged: (_) => setState(() => _formError = null),
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('时间范围（可选）：按拍摄时间'),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.sm,
          children: <Widget>[
            for (final int d in const <int>[0, 7, 30, 90])
              DsFilterChip(
                label: d == 0 ? '不限' : '近 $d 天',
                selected: _formDays == d,
                onTap: () => setState(() {
                  _formDays = d;
                  _formError = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: DsSpace.md),
        _sectionTitle('大小阈值（可选）'),
        Wrap(
          spacing: DsSpace.sm,
          runSpacing: DsSpace.sm,
          children: <Widget>[
            for (final int m in const <int>[0, 10, 50, 100])
              DsFilterChip(
                label: m == 0 ? '不限' : '≥ $m MB',
                selected: _formMinSizeMb == m,
                onTap: () => setState(() {
                  _formMinSizeMb = m;
                  _formError = null;
                }),
              ),
          ],
        ),
        if (_formError != null) ...<Widget>[
          const SizedBox(height: DsSpace.sm),
          Text(
            _formError!,
            style: TextStyle(fontSize: 12.5, color: DsColors.danger),
          ),
        ],
        const SizedBox(height: DsSpace.lg),
        DsButton(
          key: const ValueKey<String>('capsule.form.save'),
          label: '保存',
          onPressed: () => _save(ref.read(settingsProvider.notifier)),
        ),
        const SizedBox(height: DsSpace.sm),
        DsButton(
          key: const ValueKey<String>('capsule.form.cancel'),
          label: '取消',
          tone: DsButtonTone.tonal,
          onPressed: () => setState(() {
            _formActive = false;
            _formError = null;
          }),
        ),
      ],
    );
  }
}
