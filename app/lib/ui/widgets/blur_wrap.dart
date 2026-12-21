import 'dart:ui';

import 'package:material_ui/material_ui.dart';

/// 一键模糊预览（C11 `blurPreviews`）：缩略图/查看器统一包裹，覆盖层同样生效。
class BlurWrap extends StatelessWidget {
  const BlurWrap({
    super.key,
    required this.enabled,
    required this.child,
    this.sigma = 14,
  });

  final bool enabled;
  final Widget child;
  final double sigma;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return ImageFiltered(
      imageFilter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    );
  }
}
