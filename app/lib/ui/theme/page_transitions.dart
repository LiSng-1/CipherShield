import 'package:material_ui/material_ui.dart';

import 'app_transition.dart';
import 'ds_tokens.dart';

/// 全 App 统一的二级页面转场（MaterialPageRoute 通过 PageTransitionsTheme 自动套用）。
///
/// 三档动效（[AppTransitionMode]，由 `AppTransitionScope` 下发，与底部 Tab 切换统一）：
/// - fade：淡入淡出 + 12px 级轻位移 + 极轻缩放（Material FadeThrough 质感）；
/// - slide：新页从右滑入、被覆盖页左移淡出；
/// - zoom：新页轻微缩放（0.95→1）+ 淡入。
///
/// 「减少动效」/系统关闭动画时统一退化为纯淡化（无障碍优先）。进入 300ms、
/// 返回 260ms，使用统一强调曲线。不修改页面内部布局/滚动/手势；底部 Sheet、
/// Dialog、SnackBar 不走这里。
class DsFadeThroughPageTransitionsBuilder extends PageTransitionsBuilder {
  const DsFadeThroughPageTransitionsBuilder();

  @override
  Duration get transitionDuration => DsMotion.routeIn;

  @override
  Duration get reverseTransitionDuration => DsMotion.routeOut;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 「减少动效」或系统关闭动画：只保留纯淡化，不做位移/缩放。
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      final CurvedAnimation fade = CurvedAnimation(
        parent: animation,
        curve: DsEasing.emphasized,
        reverseCurve: DsEasing.exit,
      );
      return FadeTransition(opacity: fade, child: child);
    }
    final AppTransitionMode mode = AppTransitionScope.maybeOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[animation, secondaryAnimation]),
      child: child,
      builder: (BuildContext context, Widget? page) {
        final double raw = animation.value.clamp(0.0, 1.0);
        final bool reversing = animation.status == AnimationStatus.reverse;
        final double primary = (reversing ? DsEasing.exit : DsEasing.emphasized)
            .transform(raw)
            .clamp(0.0, 1.0);
        final double s = DsEasing.emphasized
            .transform(secondaryAnimation.value.clamp(0.0, 1.0))
            .clamp(0.0, 1.0);
        switch (mode) {
          case AppTransitionMode.slide:
            final double width = MediaQuery.of(context).size.width;
            final double dx = (1 - primary) * width * 0.28 - s * width * 0.22;
            final double slideOpacity = (primary * (1 - 0.08 * s)).clamp(
              0.0,
              1.0,
            );
            return Transform.translate(
              offset: Offset(dx, 0),
              child: Opacity(opacity: slideOpacity, child: page),
            );
          case AppTransitionMode.zoom:
            final double scale = (0.95 + 0.05 * primary) * (1 - 0.03 * s);
            final double zoomOpacity = (primary * (1 - 0.12 * s)).clamp(
              0.0,
              1.0,
            );
            return Transform.scale(
              scale: scale,
              child: Opacity(opacity: zoomOpacity, child: page),
            );
          case AppTransitionMode.fade:
            // 淡入淡出 + 右侧 12px 进入；被覆盖时淡到 0.93 并缩到 0.988。
            final double opacity = (primary * (1 - 0.07 * s)).clamp(0.0, 1.0);
            final double dx = (1 - primary) * 12.0 - 4.0 * s;
            final double scale = (0.992 + 0.008 * primary) * (1 - 0.012 * s);
            return Transform.translate(
              offset: Offset(dx, 0),
              child: Transform.scale(
                scale: scale,
                child: Opacity(
                  opacity: opacity,
                  alwaysIncludeSemantics: false,
                  child: page,
                ),
              ),
            );
        }
      },
    );
  }
}
