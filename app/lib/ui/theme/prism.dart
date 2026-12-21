import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as g;

/// 应用内液态玻璃主题（iOS 27 风格，standard 质量，适配 Material 明暗切换）。
/// 明暗由 [g.LiquidGlassWidgets.wrap] 的 brightnessResolver 跟随 Material ThemeMode。
final g.GlassThemeData liquidGlassTheme = g.GlassThemeData.ios27();

/// 主题模式字符串 → Material ThemeMode（由 app.dart 使用）。
ThemeMode cbxThemeMode(String mode) => switch (mode) {
  'dark' => ThemeMode.dark,
  'system' => ThemeMode.system,
  _ => ThemeMode.light,
};

/// 业务图标：原 prism 自绘 Glyph 改为 Flutter 原生 IconData。
/// 保持常量名不变，业务页面（home_shell）无需改动引用。
abstract final class CbxGlyphs {
  static const IconData photo = Icons.photo_library_rounded;
  static const IconData video = Icons.video_library_rounded;
  static const IconData folder = Icons.folder_rounded;
  static const IconData gear = Icons.settings_rounded;
  static const IconData folderOpen = Icons.folder_open_rounded;
  static const IconData photoLibrary = photo;
  static const IconData smartDisplay = video;
}

/// 兼容 prism 移除后的 `context.colorScheme` 用法：
/// Flutter 3.50 起 Material 改用 `ColorScheme.of(context)`，
/// 这里恢复便捷 getter，避免改动所有业务页面。
extension CbxColorSchemeContext on BuildContext {
  ColorScheme get colorScheme => ColorScheme.of(this);
}
