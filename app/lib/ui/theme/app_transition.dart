import 'package:material_ui/material_ui.dart';

/// 页面切换动效档位（底部 Tab 切换 + 二级页进入/返回统一）：
/// - [fade] 淡入淡出（交叉淡化，默认）——旧页淡出、新页淡入叠加，无纯背景跳变；
/// - [slide] 滑动切换——新页从右滑入、旧页左移淡出；
/// - [zoom] 缩放淡入——新页轻微缩放（0.95→1）+ 淡入。
/// reduceMotion / 系统关闭动画时统一退化为纯淡化（无障碍优先）。
enum AppTransitionMode { fade, slide, zoom }

/// 兼容解析：合法值 'fade'|'slide'|'zoom'（宽松匹配），缺失/非法→fade（默认）。
AppTransitionMode appTransitionModeFrom(String? s) {
  return switch (s?.trim().toLowerCase()) {
    'slide' => AppTransitionMode.slide,
    'zoom' => AppTransitionMode.zoom,
    _ => AppTransitionMode.fade,
  };
}

/// 存储串：与 [appTransitionModeFrom] 一一对应（roundtrip 稳定）。
String appTransitionModeToJson(AppTransitionMode m) => m.name;

/// 把切换动效档位下发到路由子树，供二级页转场 `buildTransitions` 读取
/// （路由 context 无法访问 riverpod，改用 InheritedWidget 传递）。
class AppTransitionScope extends InheritedWidget {
  const AppTransitionScope({
    super.key,
    required this.mode,
    required super.child,
  });

  final AppTransitionMode mode;

  /// 读取最近的切换动效档位；未注入时回退 [AppTransitionMode.fade]。
  static AppTransitionMode maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppTransitionScope>()?.mode ??
      AppTransitionMode.fade;

  @override
  bool updateShouldNotify(AppTransitionScope oldWidget) =>
      oldWidget.mode != mode;
}
