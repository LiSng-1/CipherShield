import 'package:material_ui/material_ui.dart';

import '../../bridge/security_posture_bridge.dart';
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
                    '检测到设备可能存在 root 风险',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: DsColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '发现 su / Magisk / test-keys 等特征。检测结果仅供参考，'
                    '不保证 100% 准确，可能误报或漏报。Root 设备可能降低本机防护效果，'
                    '请确认设备可信后再输入主密码。',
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
      text = '设备环境检测中…检测结果仅供参考，不保证 100% 准确。';
    } else if (!p.available) {
      text = '安全提示：暂时无法确认设备环境；检测结果仅供参考，不保证 100% 准确。';
    } else {
      text = '安全提示：未发现 root 迹象；检测结果仅供参考，不保证 100% 准确，可能漏报。';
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
