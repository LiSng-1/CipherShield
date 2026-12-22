import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';

/// 顶部安全告警条（`startupTamperWarning` 驱动，红条）：
/// **支持关闭**——点「×」立即隐藏本次提醒（置空 notifier）；下次冷启动
/// 重新检测到环境/篡改特征时仍会再次提醒（安全提示不永久失明）。
///
/// 与锁屏页 [RootRiskNotice] 的区别：锁屏环境提示**常驻不可关闭**
/// （安全提醒必须在场），本条是随检测结果出现的横幅提醒，允许用户收起。
class TamperWarningBanner extends StatelessWidget {
  const TamperWarningBanner({
    super.key,
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFB91C1C),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: Colors.white,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Colors.white, fontSize: 12.5),
            ),
          ),
          IconButton(
            key: const ValueKey('tamperWarning.dismiss'),
            tooltip: l10n(context).security_tamper_dismiss_tooltip,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            icon: const Icon(
              Icons.close_rounded,
              color: Colors.white,
              size: 18,
            ),
            onPressed: onDismiss,
          ),
        ],
      ),
    );
  }
}
