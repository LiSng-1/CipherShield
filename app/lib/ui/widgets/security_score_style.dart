import 'package:material_ui/material_ui.dart';

import '../theme/ds_tokens.dart';

/// 安全评分等级颜色（卡片/详情页共用）。
Color securityScoreColor(String grade) => switch (grade) {
  'excellent' => DsColors.success,
  'good' => DsColors.primary,
  'attention' => const Color(0xFFD97706),
  _ => DsColors.danger,
};
