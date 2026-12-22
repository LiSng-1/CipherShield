import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';
import 'ds_card.dart';

/// 空态占位卡。
class DsEmptyState extends StatelessWidget {
  const DsEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return DsCard(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpace.xxl,
        vertical: 36,
      ),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: DsColors.primarySoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 30, color: DsColors.primary),
          ),
          const SizedBox(height: DsSpace.lg),
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: DsSpace.sm),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: DsColors.textSecondary,
              height: 1.5,
            ),
          ),
          if (action != null) ...[const SizedBox(height: DsSpace.xl), action!],
        ],
      ),
    );
  }
}

/// 只读搜索框外观（搜索逻辑在 M2 接线）。
class DsSearchField extends StatelessWidget {
  const DsSearchField({
    super.key,
    this.hint,
    this.controller,
    this.onChanged,
    this.readOnly = false,
    this.onTap,
  });

  /// 输入提示；null 时回退通用「搜索」（common_search）。
  final String? hint;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool readOnly;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return g.GlassTextField(
      controller: controller,
      onChanged: onChanged,
      placeholder: hint ?? l10n(context).common_search,
      readOnly: readOnly,
      prefixIcon: const Icon(Icons.search_rounded, size: 20),
    );
  }
}

/// 局部玻璃质感（仅用于封面/角标/HUD，不做全屏模糊）。
class DsGlass extends StatelessWidget {
  const DsGlass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(DsSpace.md),
    this.radius = DsRadius.lg,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: DsColors.isDark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.white.withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: DsColors.isDark
                  ? Colors.white.withValues(alpha: 0.16)
                  : Colors.white.withValues(alpha: 0.7),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 统一底部弹层 → liquid glass `GlassModalSheet.show`。
/// 弹层位于 Overlay 中不在 Material 子树内，必须包一层透明 Material 提供默认文字样式，
/// 否则 Text 会落回 Flutter 兜底样式（黄色双下划线）。
Future<T?> showDsSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return g.GlassModalSheet.show<T>(
    context: context,
    builder: (BuildContext ctx) =>
        Material(type: MaterialType.transparency, child: builder(ctx)),
  );
}
