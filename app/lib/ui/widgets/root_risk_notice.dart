import 'package:material_ui/material_ui.dart';

import '../../bridge/security_posture_bridge.dart';
import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 密码输入页（锁屏）的 root 风险提示。
///
/// 只读、不阻断输入、不影响解锁或数据；检测是 best-effort，永远明确告知
/// “不保证 100% 准确”，不能把它当成安全认证或自动防护承诺。
class RootRiskNotice extends StatelessWidget {
  const RootRiskNotice({super.key, required this.posture});

  /// null = 检测中；available=false = 无法确认设备环境。
  final DevicePosture? posture;

  @override
  Widget build(BuildContext context) {
    final DevicePosture? p = posture;
    if (p != null && p.available && p.rootSuspected) {
      return Container(
        key: const ValueKey('lock.rootWarning'),
        width: double.infinity,
        padding: const EdgeInsets.all(DsSpace.md),
        decoration: BoxDecoration(
          color: DsColors.warningSoft,
          border: Border.all(
            color: DsColors.warning.withValues(alpha: 0.75),
          ),
          borderRadius: BorderRadius.circular(DsRadius.md),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.warning_amber_rounded,
              color: DsColors.warning,
              size: 20,
            ),
            const SizedBox(width: DsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    l10n(context).lock_root_warning_title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: DsColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    l10n(context).lock_root_warning_desc,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: DsColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final String text;
    if (p == null) {
      text = l10n(context).lock_root_checking;
    } else if (!p.available) {
      text = l10n(context).lock_root_unavailable;
    } else {
      text = l10n(context).lock_root_none_found;
    }
    return Text(
      text,
      key: const ValueKey('lock.rootCaution'),
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.45,
        color: DsColors.textTertiary,
      ),
    );
  }
}
