import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/settings_provider.dart';

/// 读取 `hapticEnabled` / `hapticStrength`（light/medium/heavy）并触发一次触感反馈。
/// 关闭时直接返回；不抛异常（桌面/测试环境无触觉时 HapticFeedback 为 no-op）。
Future<void> appHaptic(WidgetRef ref) async {
  final s = ref.read(settingsProvider);
  if (!s.hapticEnabled) return;
  try {
    switch (s.hapticStrength) {
      case 'light':
        await HapticFeedback.lightImpact();
      case 'heavy':
        await HapticFeedback.heavyImpact();
      default:
        await HapticFeedback.mediumImpact();
    }
  } catch (_) {
    // ignore: 无触觉能力的平台
  }
}
