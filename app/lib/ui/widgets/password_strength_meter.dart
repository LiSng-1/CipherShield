import 'package:material_ui/material_ui.dart';

import '../../security/password_policy.dart';
import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 主密码强度条 + 档位徽标（SetupPage / ChangePasswordSheet 共用同一口径）。
///
/// - 只展示 [MasterPasswordAssessment] 的结果，不做任何 gating/拦截；
/// - 按 `band` 上色：rejected/weak → danger，fair → warning，strong → success；
/// - 空输入显示中性占位（0 进度 + “强度”），不显示“弱/不符合要求”；
/// - 无障碍：整块给一个 `密码强度：xxx` 语义标签（不播报口令本身）。
class PasswordStrengthMeter extends StatelessWidget {
  const PasswordStrengthMeter({
    super.key,
    required this.assessment,
    this.isEmpty = false,
  });

  final MasterPasswordAssessment assessment;

  /// 字段为空（仅空态样式；否则按 assessment 展示）。
  final bool isEmpty;

  @override
  Widget build(BuildContext context) {
    final bool empty = isEmpty;
    final double value = empty ? 0 : assessment.strength;
    final Color color = empty
        ? DsColors.textTertiary
        : switch (assessment.band) {
            PasswordStrengthBand.rejected ||
            PasswordStrengthBand.weak => DsColors.danger,
            PasswordStrengthBand.fair => DsColors.warning,
            PasswordStrengthBand.strong => DsColors.success,
          };
    final String label = empty
        ? l10n(context).password_strength_empty_label
        : assessment.strengthLabel;
    final String semanticLabel = empty
        ? l10n(context).password_strength_semantic_empty
        : l10n(context).password_strength_semantic(label);
    return Semantics(
      container: true,
      label: semanticLabel,
      child: ExcludeSemantics(
        child: Row(
          children: <Widget>[
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: value,
                  minHeight: 6,
                  backgroundColor: DsColors.outline,
                  color: color,
                ),
              ),
            ),
            const SizedBox(width: DsSpace.md),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
