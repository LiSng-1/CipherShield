import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

import '../theme/ds_tokens.dart';

/// 设置项：左侧着色圆角图标 + 标题/副标题 + 右侧 trailing（默认 chevron）。
class DsListTile extends StatelessWidget {
  const DsListTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.iconColor = DsColors.primary,
    this.iconBg,
    this.showChevron = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final Color iconColor;
  final Color? iconBg;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final Widget? tail =
        trailing ??
        (showChevron
            ? Icon(
                Icons.chevron_right_rounded,
                color: DsColors.textTertiary,
                size: 22,
              )
            : null);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpace.lg,
          vertical: 13,
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: iconBg ?? DsColors.primarySoft,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 19, color: iconColor),
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: DsColors.text,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (tail != null) ...[const SizedBox(width: DsSpace.sm), tail],
          ],
        ),
      ),
    );
  }
}

/// 带开关的设置项。
class DsSwitchTile extends StatelessWidget {
  const DsSwitchTile({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.iconColor = DsColors.primary,
    this.iconBg,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color iconColor;
  final Color? iconBg;

  @override
  Widget build(BuildContext context) {
    return DsListTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      iconColor: iconColor,
      iconBg: iconBg,
      onTap: () => onChanged(!value),
      showChevron: false,
      trailing: g.GlassSwitch(value: value, onChanged: onChanged),
    );
  }
}
