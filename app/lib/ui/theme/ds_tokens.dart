import 'package:material_ui/material_ui.dart';

/// 一套完整的语义色板（浅色 / 深色各一份）。
/// 参考 gpsli_flutter 的 Palette 思路：颜色集中派生，页面只读语义色。
@immutable
class DsPalette {
  const DsPalette({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.text,
    required this.textSecondary,
    required this.textTertiary,
    required this.outline,
    required this.primarySoft,
    required this.success,
    required this.successSoft,
    required this.danger,
    required this.dangerSoft,
    required this.warning,
    required this.warningSoft,
  });

  final Color bg;
  final Color surface;
  final Color surfaceAlt;
  final Color text;
  final Color textSecondary;
  final Color textTertiary;
  final Color outline;
  final Color primarySoft;
  final Color success;
  final Color successSoft;
  final Color danger;
  final Color dangerSoft;
  final Color warning;
  final Color warningSoft;

  /// 浅色：纯白底（用户要求默认背景白色）。
  static const DsPalette light = DsPalette(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFF1F4F9),
    text: Color(0xFF111827),
    textSecondary: Color(0xFF5B6472),
    textTertiary: Color(0xFF96A0AE),
    outline: Color(0xFFE2E8F0),
    primarySoft: Color(0xFFE6F2FF),
    success: Color(0xFF1E9E6A),
    successSoft: Color(0xFFE3F5EC),
    danger: Color(0xFFE5484D),
    dangerSoft: Color(0xFFFCEAEA),
    warning: Color(0xFFD97706),
    warningSoft: Color(0xFFFDF1DF),
  );

  /// 深色：纯黑底（用户要求深色默认背景黑色），卡片略微提亮以便分层。
  static const DsPalette dark = DsPalette(
    bg: Color(0xFF000000),
    surface: Color(0xFF121214),
    surfaceAlt: Color(0xFF1C1F26),
    text: Color(0xFFF2F4F7),
    textSecondary: Color(0xFFA1A8B3),
    textTertiary: Color(0xFF6B7280),
    outline: Color(0xFF262B34),
    primarySoft: Color(0xFF0D2A4A),
    success: Color(0xFF34C77B),
    successSoft: Color(0xFF0F2A1E),
    danger: Color(0xFFE5484D),
    dangerSoft: Color(0xFF33141A),
    warning: Color(0xFFF5A623),
    warningSoft: Color(0xFF332410),
  );
}

/// Design tokens（FlClash 蓝色主题：iOS 系统蓝 #007AFF 作 seed，白底 + 无 emoji）。
/// 除 [seed]/[primary] 外均为运行时颜色，随 [apply] 切换浅色/深色。
abstract final class DsColors {
  static const Color seed = Color(0xFF007AFF);
  static const Color primary = Color(0xFF007AFF);
  static const Color primaryPressed = Color(0xFF0062CC);

  static DsPalette _palette = DsPalette.light;
  static Brightness _brightness = Brightness.light;

  /// 色板切换通知：页面外壳监听后重建整树，刷新静态读取的 DsColors 值。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Brightness get brightness => _brightness;
  static bool get isDark => _brightness == Brightness.dark;
  static DsPalette get palette => _palette;

  /// 在根节点构建子树前应用亮度对应的色板；变化时帧末通知外壳重建。
  static void apply(Brightness brightness) {
    if (_brightness == brightness) return;
    _brightness = brightness;
    _palette = brightness == Brightness.dark ? DsPalette.dark : DsPalette.light;
    WidgetsBinding.instance.addPostFrameCallback((_) => revision.value++);
  }

  static Color get bg => _palette.bg;
  static Color get surface => _palette.surface;
  static Color get surfaceAlt => _palette.surfaceAlt;
  static Color get text => _palette.text;
  static Color get textSecondary => _palette.textSecondary;
  static Color get textTertiary => _palette.textTertiary;
  static Color get outline => _palette.outline;
  static Color get primarySoft => _palette.primarySoft;
  static Color get success => _palette.success;
  static Color get successSoft => _palette.successSoft;
  static Color get danger => _palette.danger;
  static Color get dangerSoft => _palette.dangerSoft;
  static Color get warning => _palette.warning;
  static Color get warningSoft => _palette.warningSoft;
}

abstract final class DsSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
}

abstract final class DsRadius {
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 28;
  static const double pill = 999;
}

abstract final class DsMotion {
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 420);

  /// 减少动效 / 系统关闭动画时的极短淡化（不位移、不缩放）。
  static const Duration reduced = Duration(milliseconds: 100);

  /// 主导航 Tab 业务页淡入淡出（背景淡化：淡出 83ms → 换页 → 淡入 177ms）。
  static const Duration tab = Duration(milliseconds: 260);

  /// 二级页面 push / pop 转场。
  static const Duration routeIn = Duration(milliseconds: 300);
  static const Duration routeOut = Duration(milliseconds: 260);

  /// 全屏图片查看器打开 / 关闭。
  static const Duration viewerIn = Duration(milliseconds: 240);
  static const Duration viewerOut = Duration(milliseconds: 220);

  /// 查看器左右翻页（按钮 / 超边手势 / 胶片条）。
  static const Duration pageTurn = Duration(milliseconds: 280);
}

/// 全局动效曲线：进入强调、退出加速；页面/Tab 的淡入淡出都由此派生。
abstract final class DsEasing {
  /// 收尾稳定、不弹跳的强调曲线（接近 easeOutCubic）。
  static const Curve emphasized = Cubic(0.22, 1.0, 0.36, 1.0);

  /// 柔和加速退出，避免线性/标准曲线尾段突然停住。
  static const Curve exit = Cubic(0.4, 0.0, 1.0, 1.0);
}
