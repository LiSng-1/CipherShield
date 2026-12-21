import 'package:flutter/foundation.dart';

/// 全局「当前被窥视遮挡」信号（接近感应触发）：
/// App 根级据此显示遮罩，播放器据此暂停音频，避免遮罩下仍出声。
final ValueNotifier<bool> privacySignal = ValueNotifier<bool>(false);

/// 媒体保活信号：PIP 小窗中，或开启「后台播放」且正在播放时为 true。
/// App 根级自动锁定时延迟评估（避免小窗/后台播放在自动锁时间到达时被会话关闭打断）；
/// PIP 小窗中隐私遮罩也不覆盖小窗画面（内容仍在用户眼前）。
final ValueNotifier<bool> mediaKeepAlive = ValueNotifier<bool>(false);
