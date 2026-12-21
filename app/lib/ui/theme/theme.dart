import 'package:material_ui/material_ui.dart';

import 'ds_tokens.dart';
import 'page_transitions.dart';

ColorScheme _schemeFor(DsPalette p, Brightness brightness) {
  return ColorScheme.fromSeed(
    seedColor: DsColors.seed,
    brightness: brightness,
  ).copyWith(
    primary: DsColors.primary,
    onPrimary: Colors.white,
    surface: p.surface,
    onSurface: p.text,
    onSurfaceVariant: p.textSecondary,
    outline: p.outline,
    outlineVariant: p.outline,
    surfaceContainer: p.surface,
    surfaceContainerLow: p.surface,
    surfaceContainerHigh: p.surfaceAlt,
    surfaceContainerHighest: p.surfaceAlt,
    primaryContainer: p.primarySoft,
    onPrimaryContainer: DsColors.primary,
    error: p.danger,
    errorContainer: p.dangerSoft,
  );
}

TextTheme _textThemeFor(DsPalette p, Brightness brightness) {
  final TextTheme base = brightness == Brightness.dark
      ? Typography.material2021().white
      : Typography.material2021().black;
  final TextTheme text = base.apply(bodyColor: p.text, displayColor: p.text);
  return text.copyWith(
    headlineMedium: text.headlineMedium?.copyWith(
      fontSize: 28,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.4,
    ),
    titleLarge: text.titleLarge?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w700,
    ),
    titleMedium: text.titleMedium?.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w600,
    ),
    bodyMedium: text.bodyMedium?.copyWith(fontSize: 14, height: 1.4),
    bodySmall: text.bodySmall?.copyWith(color: p.textSecondary, fontSize: 12.5),
  );
}

ThemeData _buildTheme(DsPalette p, Brightness brightness) {
  final bool dark = brightness == Brightness.dark;
  final ColorScheme scheme = _schemeFor(p, brightness);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: DsFadeThroughPageTransitionsBuilder(),
        TargetPlatform.fuchsia: DsFadeThroughPageTransitionsBuilder(),
        TargetPlatform.iOS: DsFadeThroughPageTransitionsBuilder(),
        TargetPlatform.linux: DsFadeThroughPageTransitionsBuilder(),
        TargetPlatform.macOS: DsFadeThroughPageTransitionsBuilder(),
        TargetPlatform.windows: DsFadeThroughPageTransitionsBuilder(),
      },
    ),
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.surface,
    cardColor: p.surface,
    textTheme: _textThemeFor(p, brightness),
    dividerTheme: DividerThemeData(color: p.outline, thickness: 1, space: 1),
    dialogTheme: DialogThemeData(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: p.text,
      ),
      contentTextStyle: TextStyle(fontSize: 13.5, height: 1.5, color: p.text),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surface,
      modalBackgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: dark ? p.surfaceAlt : p.text,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(DsRadius.md),
      ),
    ),
  );
}

/// 浅色主题：纯白背景（FlClash 蓝主色）。
ThemeData buildLightTheme() => _buildTheme(DsPalette.light, Brightness.light);

/// 深色主题：纯黑背景 + 深灰卡片（FlClash 蓝主色）。
ThemeData buildDarkTheme() => _buildTheme(DsPalette.dark, Brightness.dark);
