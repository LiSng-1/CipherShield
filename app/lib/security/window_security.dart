/// 窗口安全组合规则（纯函数，供 app.dart 与单测共用）。
///
/// - `sensitiveWindow`：当前是锁屏/创建/恢复等解锁前界面，或保险箱尚未进入
///   unlocked/decoy 状态。
/// - FLAG_SECURE：用户开启截屏保护时全 App 生效；即使用户关闭，敏感窗口也强制生效。
/// - 隐藏悬浮窗/过滤遮挡触摸：只在敏感窗口启用，进入正常业务壳后释放。
bool shouldApplySecureWindow({
  required bool screenshotProtection,
  required bool sensitiveWindow,
}) => screenshotProtection || sensitiveWindow;

bool isSensitiveWindow({
  required bool inShellStage,
  required bool unlockedOrDecoy,
}) => !inShellStage || !unlockedOrDecoy;
