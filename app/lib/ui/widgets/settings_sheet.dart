import 'package:material_ui/material_ui.dart';

import '../theme/ds_tokens.dart';

/// 设置类底部弹层的统一外壳：不透明 surface、顶部 22dp 圆角、固定把手留白。
/// 所有设置选择、数值选项与自定义输入都通过这里展示，避免不同页面各用一套
/// 玻璃弹层导致标题贴顶、背景透出或交互不一致。
Future<T?> showSettingsBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (BuildContext ctx) => Material(
      color: DsColors.surface,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      child: SafeArea(top: false, child: builder(ctx)),
    ),
  );
}

/// 设置弹层统一标题区：拖动把手 + 18dp 标题 + 可选说明。
class SettingSheetHeader extends StatelessWidget {
  const SettingSheetHeader({
    super.key,
    required this.title,
    this.description,
    this.trailing,
  });

  final String title;
  final String? description;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final Widget? headerTrailing = trailing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: 10),
        Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: DsColors.textTertiary.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            0,
            DsSpace.lg,
            DsSpace.xs,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: DsSpace.xs),
                      Text(
                        description!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (headerTrailing case final Widget t) t,
            ],
          ),
        ),
      ],
    );
  }
}

/// 设置选择器的一个候选项。
class SettingOption {
  const SettingOption(this.value, this.label, {this.subtitle});
  final String value;
  final String label;
  final String? subtitle;
}

/// 单个选项行（供统一选项弹层与少量自定义弹层复用）。
class SettingOptionTile extends StatelessWidget {
  const SettingOptionTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String label;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        color: selected ? DsColors.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(DsRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(DsRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: DsSpace.md,
              vertical: DsSpace.md,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? DsColors.primary : DsColors.text,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: DsColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    color: DsColors.primary,
                    size: 22,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 数值/枚举设置统一用底部选择弹层：明确列出候选项、当前项打勾，
/// 点选后立即写回设置并关闭。替代旧的「点一下轮询下一个值」。
Future<void> showSettingOptionsSheet({
  required BuildContext context,
  required String title,
  String? description,
  required String current,
  required List<SettingOption> options,
  required ValueChanged<String> onSelected,
}) {
  return showSettingsBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingSheetHeader(title: title, description: description),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(
                  DsSpace.md,
                  DsSpace.sm,
                  DsSpace.md,
                  DsSpace.xl,
                ),
                itemCount: options.length,
                itemBuilder: (BuildContext _, int i) {
                  final SettingOption option = options[i];
                  return SettingOptionTile(
                    label: option.label,
                    subtitle: option.subtitle,
                    selected: option.value == current,
                    onTap: () {
                      onSelected(option.value);
                      Navigator.of(ctx).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}
