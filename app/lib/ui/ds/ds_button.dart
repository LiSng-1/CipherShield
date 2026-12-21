import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;
import 'package:material_ui/material_ui.dart';

import '../theme/ds_tokens.dart';

enum DsButtonTone { primary, tonal, ghost, danger }

/// 操作按钮：primary 用实心玻璃按钮；其余用 plain 玻璃按钮 + 语义色。
class DsButton extends StatelessWidget {
  const DsButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.tone = DsButtonTone.primary,
    this.loading = false,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final DsButtonTone tone;
  final bool loading;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final bool disabled = onPressed == null || loading;
    final Color fg = switch (tone) {
      DsButtonTone.primary => Colors.white,
      DsButtonTone.danger => const Color(0xFFE5484D),
      _ => DsColors.primary,
    };
    final Widget content = loading
        ? SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: fg),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: disabled ? fg.withValues(alpha: 0.45) : fg,
                ),
              ),
            ],
          );
    final Widget padded = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
      child: content,
    );
    final VoidCallback handler = disabled ? () {} : onPressed!;
    final Widget btn = g.GlassButton.custom(
      onTap: handler,
      enabled: !disabled,
      style: tone == DsButtonTone.primary
          ? g.GlassButtonStyle.prominent
          : g.GlassButtonStyle.transparent,
      shape: const g.LiquidRoundedRectangle(borderRadius: 14),
      // glass 表面模式下 color 会被忽略，主色需通过 tintColor 注入（默认主色 #007AFF）。
      tintColor: tone == DsButtonTone.primary ? DsColors.primary : null,
      child: padded,
    );
    final Widget wrapped = IgnorePointer(
      ignoring: disabled,
      child: Opacity(
        opacity: disabled ? 0.55 : 1,
        child: expand ? SizedBox(width: double.infinity, child: btn) : btn,
      ),
    );
    return wrapped;
  }
}

/// 筛选胶囊 → `g.GlassChip`。
class DsFilterChip extends StatelessWidget {
  const DsFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return g.GlassToggle.button(
      value: selected,
      onChanged: (_) => onTap(),
      label: count == null ? label : '$label $count',
      activeColor: DsColors.primary,
    );
  }
}
