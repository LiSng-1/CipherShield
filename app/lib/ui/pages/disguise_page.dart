import 'package:material_ui/material_ui.dart';

import '../../bridge/security_bridge.dart';
import '../../data/disguise_apps.g.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';

/// 伪装壳选择：默认入口 + 10 个内置通用图标 + 从导出清单嵌入的 306 个真实应用
/// 名称/图标。所有选择都先在预览弹窗里确认，再切换 Android activity-alias；
/// 数据与保险箱完全不受影响。
class DisguisePage extends StatefulWidget {
  const DisguisePage({super.key});

  @override
  State<DisguisePage> createState() => _DisguisePageState();
}

class _DisguisePageState extends State<DisguisePage> {
  final TextEditingController _search = TextEditingController();
  String? _current;
  String _query = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final String? cur = await SecurityBridge.instance.getDisguise();
    if (mounted) setState(() => _current = cur ?? kDefaultDisguiseId);
  }

  DisguiseAppOption? _appById(String? id) {
    if (id == null) return null;
    for (final DisguiseAppOption a in kDisguiseApps) {
      if (a.id == id) return a;
    }
    return null;
  }

  DisguiseShell? _builtinById(String? id) {
    if (id == null) return null;
    for (final DisguiseShell s in kDisguiseShells) {
      if (s.id == id) return s;
    }
    return null;
  }

  String _currentLabel() {
    final String id = _current ?? kDefaultDisguiseId;
    if (id == kDefaultDisguiseId) return kDefaultDisguiseLabel;
    return _builtinById(id)?.label ?? _appById(id)?.label ?? id;
  }

  String _currentSubtitle() {
    final String id = _current ?? kDefaultDisguiseId;
    if (id == kDefaultDisguiseId) {
      return l10n(context).disguise_default_subtitle;
    }
    final DisguiseShell? s = _builtinById(id);
    if (s != null) return l10n(context).disguise_builtin_subtitle;
    final DisguiseAppOption? a = _appById(id);
    return a == null
        ? l10n(context).disguise_current_fallback
        : a.packageName;
  }

  Widget _currentIcon(double size) {
    final DisguiseAppOption? a = _appById(_current);
    if (a != null) {
      return _AppIconImage(asset: a.iconAsset, size: size, radius: size * 0.24);
    }
    final bool isDefault =
        (_current ?? kDefaultDisguiseId) == kDefaultDisguiseId;
    return _GlyphIconBox(
      size: size,
      radius: size * 0.24,
      icon: isDefault ? Icons.shield_rounded : Icons.apps_rounded,
      colors: isDefault
          ? const <Color>[Color(0xFF4FA3FF), DsColors.primary]
          : <Color>[DsColors.primarySoft, DsColors.surfaceAlt],
      iconColor: isDefault ? Colors.white : DsColors.primary,
    );
  }

  Future<void> _select(String id, String label) async {
    if (_busy || id == _current) return;
    setState(() => _busy = true);
    final bool ok = await SecurityBridge.instance.setDisguise(id);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _current = id;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? l10n(context).disguise_switched_snack(label)
              : l10n(context).disguise_switch_failed,
        ),
      ),
    );
  }

  Future<void> _preview({
    required String id,
    required String label,
    required String subtitle,
    required Widget icon,
  }) async {
    if (_busy) return;
    final bool? apply = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _DisguisePreviewDialog(
        id: id,
        label: label,
        subtitle: subtitle,
        icon: icon,
        isCurrent: id == _current,
      ),
    );
    if (apply == true && mounted) await _select(id, label);
  }

  Future<void> _previewCurrent() async {
    final String id = _current ?? kDefaultDisguiseId;
    await _preview(
      id: id,
      label: _currentLabel(),
      subtitle: _currentSubtitle(),
      icon: _currentIcon(104),
    );
  }

  Future<void> _previewApp(DisguiseAppOption app) async {
    await _preview(
      id: app.id,
      label: app.label,
      subtitle: app.packageName,
      icon: _AppIconImage(asset: app.iconAsset, size: 104, radius: 104 * 0.24),
    );
  }

  Future<void> _previewBuiltin(String id, String label, String subtitle) async {
    final bool isDefault = id == kDefaultDisguiseId;
    await _preview(
      id: id,
      label: label,
      subtitle: subtitle,
      icon: _GlyphIconBox(
        size: 104,
        radius: 104 * 0.24,
        icon: isDefault ? Icons.shield_rounded : Icons.apps_rounded,
        colors: isDefault
            ? const <Color>[Color(0xFF4FA3FF), DsColors.primary]
            : <Color>[DsColors.primarySoft, DsColors.surfaceAlt],
        iconColor: isDefault ? Colors.white : DsColors.primary,
      ),
    );
  }

  List<DisguiseAppOption> get _filtered {
    final String q = _query.trim().toLowerCase();
    if (q.isEmpty) return kDisguiseApps;
    return kDisguiseApps
        .where(
          (DisguiseAppOption a) =>
              a.label.toLowerCase().contains(q) ||
              a.packageName.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final List<DisguiseAppOption> filtered = _filtered;
    final double width = MediaQuery.sizeOf(context).width;
    final int cols = width >= 720 ? 6 : (width >= 520 ? 5 : 4);
    final double scaled = MediaQuery.textScalerOf(context).scale(12);
    final double tileExtent = 58 + 8 + 2 * scaled * 1.35 + 12;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n(context).disguise_title,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
      body: CustomScrollView(
        slivers: <Widget>[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              DsSpace.lg,
              DsSpace.sm,
              DsSpace.lg,
              DsSpace.md,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    l10n(context).disguise_intro,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.55,
                    ),
                  ),
                  const SizedBox(height: DsSpace.md),
                  DsCard(
                    key: const ValueKey('disguise.current'),
                    padding: const EdgeInsets.all(DsSpace.md),
                    child: Row(
                      children: <Widget>[
                        _currentIcon(50),
                        const SizedBox(width: DsSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                l10n(context).disguise_current_label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: DsColors.textTertiary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _current == null
                                    ? l10n(context).disguise_loading
                                    : _currentLabel(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                _current == null ? '' : _currentSubtitle(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: DsColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: DsSpace.sm),
                        TextButton(
                          key: const ValueKey('disguise.current.preview'),
                          onPressed: _current == null ? null : _previewCurrent,
                          child: Text(l10n(context).disguise_preview),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: DsSpace.md),
                  TextField(
                    key: const ValueKey('disguise.search'),
                    controller: _search,
                    enabled: !_busy,
                    textInputAction: TextInputAction.search,
                    onChanged: (String v) => setState(() => _query = v),
                    decoration: InputDecoration(
                      hintText: l10n(context).disguise_search_hint,
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              tooltip: l10n(context).disguise_search_clear,
                              onPressed: () {
                                _search.clear();
                                setState(() => _query = '');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            ),
                      filled: true,
                      fillColor: DsColors.surface,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        borderSide: BorderSide(color: DsColors.outline),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        borderSide: BorderSide(color: DsColors.outline),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(DsRadius.md),
                        borderSide: BorderSide(
                          color: DsColors.primary,
                          width: 1.4,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_query.trim().isEmpty) ...<Widget>[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.xs,
                DsSpace.lg,
                DsSpace.sm,
              ),
              sliver: SliverToBoxAdapter(
                child: _SectionHeader(
                  title: l10n(context).disguise_section_builtin,
                  trailing:
                      l10n(context).disguise_count(kDisguiseShells.length + 1),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 94,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg),
                  itemCount: kDisguiseShells.length + 1,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, int i) {
                    if (i == 0) {
                      return _BuiltinTile(
                        key: const ValueKey('disguise.builtin.default'),
                        label: kDefaultDisguiseLabel,
                        icon: Icons.shield_rounded,
                        selected: _current == kDefaultDisguiseId,
                        primaryStyle: true,
                        onTap: () => _previewBuiltin(
                          kDefaultDisguiseId,
                          kDefaultDisguiseLabel,
                          l10n(context).disguise_default_subtitle,
                        ),
                      );
                    }
                    final DisguiseShell s = kDisguiseShells[i - 1];
                    return _BuiltinTile(
                      key: ValueKey<String>('disguise.builtin.${s.id}'),
                      label: s.label,
                      icon: Icons.apps_rounded,
                      selected: _current == s.id,
                      onTap: () => _previewBuiltin(
                        s.id,
                        s.label,
                        l10n(context).disguise_builtin_subtitle,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              DsSpace.lg,
              _query.trim().isEmpty ? DsSpace.lg : DsSpace.xs,
              DsSpace.lg,
              DsSpace.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: _SectionHeader(
                title: _query.trim().isEmpty
                    ? l10n(context).disguise_section_apps
                    : l10n(context).disguise_section_results,
                trailing: '${filtered.length} / ${kDisguiseApps.length}',
              ),
            ),
          ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(DsSpace.xxl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.search_off_rounded,
                        size: 42,
                        color: DsColors.textTertiary,
                      ),
                      const SizedBox(height: DsSpace.sm),
                      Text(
                        l10n(context).disguise_search_empty(
                          _query.trim(),
                        ),
                        style: TextStyle(
                          fontSize: 13.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: DsSpace.xs),
                      Text(
                        l10n(context).disguise_search_empty_hint,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: DsColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                0,
                DsSpace.lg,
                DsSpace.xxxl,
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cols,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 8,
                  mainAxisExtent: tileExtent,
                ),
                delegate: SliverChildBuilderDelegate((
                  BuildContext context,
                  int index,
                ) {
                  final DisguiseAppOption app = filtered[index];
                  return _AppTile(
                    key: ValueKey<String>('disguise.tile.${app.id}'),
                    app: app,
                    selected: _current == app.id,
                    onTap: _busy ? null : () => _previewApp(app),
                  );
                }, childCount: filtered.length),
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.trailing});
  final String title;
  final String trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const Spacer(),
          Text(
            trailing,
            style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _AppTile extends StatelessWidget {
  const _AppTile({
    super.key,
    required this.app,
    required this.selected,
    required this.onTap,
  });

  final DisguiseAppOption app;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: '${app.label}，${app.packageName}',
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(DsRadius.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  _AppIconImage(
                    asset: app.iconAsset,
                    size: 56,
                    radius: 15,
                    border: selected
                        ? Border.all(color: DsColors.primary, width: 2)
                        : null,
                  ),
                  if (selected)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        decoration: BoxDecoration(
                          color: DsColors.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: DsColors.surface,
                            width: 1.5,
                          ),
                        ),
                        padding: const EdgeInsets.all(2),
                        child: const Icon(
                          Icons.check_rounded,
                          size: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                app.label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.25,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? DsColors.primary : DsColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BuiltinTile extends StatelessWidget {
  const _BuiltinTile({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.primaryStyle = false,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final bool primaryStyle;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: SizedBox(
        width: 74,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(DsRadius.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _GlyphIconBox(
                size: 46,
                radius: 13,
                icon: icon,
                colors: primaryStyle
                    ? const <Color>[Color(0xFF4FA3FF), DsColors.primary]
                    : <Color>[DsColors.primarySoft, DsColors.surfaceAlt],
                iconColor: primaryStyle ? Colors.white : DsColors.primary,
                border: selected
                    ? Border.all(color: DsColors.primary, width: 2)
                    : null,
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? DsColors.primary : DsColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AppIconImage extends StatelessWidget {
  const _AppIconImage({
    required this.asset,
    required this.size,
    required this.radius,
    this.border,
  });

  final String asset;
  final double size;
  final double radius;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: border,
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x1F17365D),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.asset(
          asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 2).round(),
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => Container(
            color: DsColors.primarySoft,
            alignment: Alignment.center,
            child: Icon(
              Icons.apps_rounded,
              color: DsColors.primary,
              size: size * 0.52,
            ),
          ),
        ),
      ),
    );
  }
}

class _GlyphIconBox extends StatelessWidget {
  const _GlyphIconBox({
    required this.size,
    required this.radius,
    required this.icon,
    required this.colors,
    required this.iconColor,
    this.border,
  });

  final double size;
  final double radius;
  final IconData icon;
  final List<Color> colors;
  final Color iconColor;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        border: border,
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x1F17365D),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: size * 0.5, color: iconColor),
    );
  }
}

class _DisguisePreviewDialog extends StatelessWidget {
  const _DisguisePreviewDialog({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.icon,
    required this.isCurrent,
  });

  final String id;
  final String label;
  final String subtitle;
  final Widget icon;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const ValueKey('disguise.preview'),
      backgroundColor: DsColors.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.xl,
            DsSpace.xl,
            DsSpace.xl,
            DsSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Text(
                    l10n(context).disguise_preview_title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: DsColors.textSecondary,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const Spacer(),
                  if (isCurrent)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: DsColors.successSoft,
                        borderRadius: BorderRadius.circular(DsRadius.pill),
                      ),
                      child: Text(
                        l10n(context).disguise_in_use,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: DsColors.success,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: DsSpace.lg),
              icon,
              const SizedBox(height: DsSpace.md),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: DsColors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: DsSpace.lg),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(DsSpace.md),
                decoration: BoxDecoration(
                  color: DsColors.surfaceAlt.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(DsRadius.md),
                  border: Border.all(
                    color: DsColors.outline.withValues(alpha: 0.65),
                  ),
                ),
                child: Text(
                  l10n(context).disguise_confirm_note,
                  style: TextStyle(
                    fontSize: 12,
                    color: DsColors.textSecondary,
                    height: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: DsSpace.lg),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(DsRadius.md),
                        ),
                      ),
                      child: Text(l10n(context).common_cancel),
                    ),
                  ),
                  const SizedBox(width: DsSpace.sm),
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('disguise.preview.confirm'),
                      onPressed: isCurrent
                          ? null
                          : () => Navigator.of(context).pop(true),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(DsRadius.md),
                        ),
                      ),
                      child: Text(
                        isCurrent
                            ? l10n(context).disguise_confirm_current
                            : l10n(context).disguise_confirm_use,
                      ),
                    ),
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
