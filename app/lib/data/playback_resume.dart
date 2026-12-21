// 「记忆播放位置」的纯计算规则（与播放器/状态存储解耦，便于单测）。
//
// 约定：
// - 位置以毫秒计，0 表示从头；
// - 距结尾不足 [resumeEndGuardMs] 或越界的位置视为已看完，下次从头（或只跳片头）；
// - 续播位置优先于「跳过片头」；没有可续播位置时按原有规则跳片头。

/// 距结尾不足该时长时视为已看完，不记录/不恢复续播点。
const int resumeEndGuardMs = 1000;

/// 写入索引前归一化：负数、0、已到结尾（含尾偏差保护内）的进度都记 0。
int playbackPositionToSave(int positionMs, int durationMs) {
  if (positionMs <= 0 || durationMs <= 0) return 0;
  if (positionMs >= durationMs - resumeEndGuardMs) return 0;
  return positionMs;
}

/// 打开/切集时是否需要先 seek 到起始位置（方案 §2.4 第 4 点：减少打开时不必要的 seek）：
/// 目标为 0（从头）或当前位置已处于合法起始位置（与目标差 ≤ [toleranceMs]，默认 300ms）
/// 时不 seek，省掉一次解码器 flush/取数往返。
bool shouldSeekToStart(int currentMs, int targetMs, {int toleranceMs = 300}) {
  if (targetMs <= 0) return false;
  return (currentMs - targetMs).abs() > toleranceMs;
}

/// 打开视频时决定的起始位置（毫秒）：
/// 有合法续播点用续播点，否则在满足原有“片头后仍余 >1s”条件时跳片头，最后回退 0。
int resumeStartPositionMs({
  required int savedMs,
  required int durationMs,
  int introSkipMs = 0,
}) {
  if (durationMs <= 0) return 0;
  if (savedMs > 0 && savedMs < durationMs - resumeEndGuardMs) return savedMs;
  if (introSkipMs > 0 && durationMs > introSkipMs + 1000) return introSkipMs;
  return 0;
}
