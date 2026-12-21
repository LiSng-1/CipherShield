import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;
import 'package:material_ui/material_ui.dart';

import '../theme/ds_tokens.dart';

/// 液态玻璃卡片：DsCard 参数保持兼容，视觉由 `g.GlassCard` 提供。
class DsCard extends StatelessWidget {
  const DsCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(DsSpace.xl),
    this.onTap,
    this.color = const Color(0xFFFFFFFF),
    this.radius = DsRadius.lg,
    this.border = true,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color color;
  final double radius;
  final bool border;

  @override
  Widget build(BuildContext context) {
    final Widget inner = Padding(padding: padding, child: child);
    final Widget card = g.GlassContainer.card(
      padding: EdgeInsets.zero,
      shape: g.LiquidRoundedRectangle(borderRadius: radius),
      child: inner,
    );
    if (onTap == null) return card;
    return GestureDetector(onTap: onTap, child: card);
  }
}

/// 分组标题 + 玻璃卡片列表（子项之间自动加分隔线）。
class DsSection extends StatelessWidget {
  const DsSection({
    super.key,
    required this.title,
    required this.children,
    this.caption,
  });

  final String title;
  final String? caption;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ColorScheme cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: DsSpace.md, bottom: DsSpace.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
              if (caption != null) ...[
                const SizedBox(width: DsSpace.sm),
                Text(
                  caption!,
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ],
          ),
        ),
        DsCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsets.only(left: 60),
                    child: Divider(height: 1),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }
}
