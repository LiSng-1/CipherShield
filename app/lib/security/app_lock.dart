/// 自动锁相关纯逻辑（A4，docs/02 §3）：
/// - [AppLockGuard]：导入 / 导出等关键流程的 in-flight 闸门，闸门内的自动锁会被延后；
/// - [autoLockDelay]：根据设置计算切后台后的自动锁延迟。
library;

/// 导入 / 导出 / 备份等关键流程的 in-flight 闸门。
///
/// 使用 [begin] / [end] 必须成对（建议使用 [protect] / [protectAsync]）。
/// 闸门只是「体验层」保护：进程被杀时仍由系统回收会话，不能作为安全边界。
class AppLockGuard {
  AppLockGuard._();

  static int _inFlight = 0;

  static bool get inFlight => _inFlight > 0;
  static int get depth => _inFlight;

  static void begin() => _inFlight++;

  static void end() {
    if (_inFlight > 0) _inFlight--;
  }

  /// 同步执行的临界区。
  static T protect<T>(T Function() body) {
    begin();
    try {
      return body();
    } finally {
      end();
    }
  }

  /// 异步执行的临界区（异常/取消也会释放闸门）。
  static Future<T> protectAsync<T>(Future<T> Function() body) async {
    begin();
    try {
      return await body();
    } finally {
      end();
    }
  }

  /// 仅测试用：清空计数，避免测试间相互污染。
  static void resetForTest() => _inFlight = 0;
}

/// 切后台后的自动锁延迟（秒）。
///
/// - [instantLockOnBackground] 为真时返回 0（立即锁）；
/// - [autoLockSeconds] 非法（<=0）时回退到默认 30 秒；
/// - 合成值有上限（1 天）防御极端设置。
int autoLockDelaySeconds({
  required int autoLockSeconds,
  required bool instantLockOnBackground,
}) {
  if (instantLockOnBackground) return 0;
  final int base = autoLockSeconds <= 0 ? 30 : autoLockSeconds;
  return base > 86400 ? 86400 : base;
}
