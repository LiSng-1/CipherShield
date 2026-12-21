/// 解锁失败延迟（A2）：**递增模式 v2，联动「连续失败处置次数」**。
///
/// 这是体验层限速，不是安全边界（真正 KDF 成本由 Argon2id 提供）。
///
/// 延迟曲线（[unlockRetryDelayMs]）：
/// - **第 1–3 次**：固定 `base`（等长）——前几次是误触高发区，不立即重罚；
/// - **第 4 次起**：`base × 2^(6×(n-3)/(N-3))` 按次数递增，其中 `N` 是处置阈值：
///   - 处置次数设得**少**（如 5 次，快速锁定）→ 陡升（第 4 次即 8×base、第 5 次 64×base）；
///   - 处置次数设得**多**（如 20 次，慢速锁定）→ 稀疏（第 4 次约 1.3×base，缓慢爬升）；
///   - 两条曲线在**第 N 次都收敛到 `base × 64`**（处置触发前的最后一次等待）；
/// - **封顶** [maxUnlockRetryDelayMs]：联动处置次数给出合理时长上限
///   （「仅延迟」档不锁定、次数长跑不封顶会无限涨，必须有上限）。
library;

import 'dart:math' as math;

/// 解锁失败基础延迟（设置项）允许的最大值（毫秒）。实际等待按递增曲线计算。
const int kMaxUnlockFailDelayMs = 60000;

/// 自定义输入只接受 0–60000 的十进制整数毫秒；空串、负数、小数、超界返回 null。
int? parseCustomUnlockFailDelayMs(String raw) {
  final String value = raw.trim();
  if (value.isEmpty || !RegExp(r'^\d{1,5}$').hasMatch(value)) return null;
  final int? parsed = int.tryParse(value);
  if (parsed == null || parsed < 0 || parsed > kMaxUnlockFailDelayMs) {
    return null;
  }
  return parsed;
}

/// 读取旧设置/备份 JSON 时把值钳制到合法范围，避免异常值造成不可用。
int clampUnlockFailDelayMs(int value) => value.clamp(0, kMaxUnlockFailDelayMs);

/// 递增延迟封顶（毫秒），联动处置次数 [threshold]：
/// - ≤6 次（快速锁定档）：2 分钟——罚时短而陡，快速到位；
/// - ≤12 次（中速锁定档）：10 分钟；
/// - >12 次（慢速锁定档，如 20 次）：30 分钟——次数多意味着更长的猜解窗口，
///   上限也给到更长。
int maxUnlockRetryDelayMs(int threshold) {
  if (threshold <= 6) return 2 * 60 * 1000;
  if (threshold <= 12) return 10 * 60 * 1000;
  return 30 * 60 * 1000;
}

/// 解锁失败递增延迟（毫秒）：
/// - 第 1–3 次：[baseDelayMs] 等长；
/// - 第 4 次起：`base × 2^(6×(n-3)/(N-3))`（[threshold] = N，处置次数）；
/// - 第 N 次恰好 `base × 64`；之后（「仅延迟」长跑）继续按曲线增长直至封顶
///   [maxUnlockRetryDelayMs]。
///
/// [threshold] 非法（≤3 或与 0「关闭处置」语义冲突）时按 10 次档的稀疏曲线计算。
int unlockRetryDelayMs({
  required int baseDelayMs,
  required int failCount,
  required int threshold,
}) {
  if (baseDelayMs <= 0 || failCount <= 0) return 0;
  final int cap = maxUnlockRetryDelayMs(threshold);
  if (failCount <= 3) return math.min(baseDelayMs, cap);
  final int n = threshold > 3 ? threshold : 10;
  // 指数（以 2 为底）：6×(failCount-3)/(N-3)。超过 40 早已远超任何 cap，直接封顶。
  final double exponent = 6.0 * (failCount - 3) / (n - 3);
  if (exponent >= 40) return cap;
  final double grown = baseDelayMs * math.pow(2.0, exponent).toDouble();
  return math.min(grown.round(), cap);
}
