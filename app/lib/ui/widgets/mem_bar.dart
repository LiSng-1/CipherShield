import 'package:material_ui/material_ui.dart';

import '../theme/ds_tokens.dart';

/// 运行内存两段构成条：私有（实色）+ 共享（浅色）；无 PSS 明细时只画 RSS 一段。
class MemUsageBar extends StatelessWidget {
  const MemUsageBar({
    super.key,
    required this.first,
    required this.second,
    this.height = 8,
  });

  final int first;
  final int second;
  final double height;

  @override
  Widget build(BuildContext context) {
    final int total = first + second;
    final int firstFlex = total <= 0
        ? 100
        : (first * 1000 ~/ total).clamp(1, 1000);
    final int secondFlex = total <= 0 || second <= 0
        ? 0
        : (second * 1000 ~/ total).clamp(1, 999);
    return ClipRRect(
      borderRadius: BorderRadius.circular(height),
      child: SizedBox(
        height: height,
        child: Row(
          children: <Widget>[
            Expanded(
              flex: firstFlex,
              child: ColoredBox(color: DsColors.primary),
            ),
            if (secondFlex > 0)
              Expanded(
                flex: secondFlex,
                child: ColoredBox(
                  color: DsColors.primary.withValues(alpha: 0.32),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
