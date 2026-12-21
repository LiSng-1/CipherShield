// V1a 计时诊断（方案 §2.4 第 1 点）：仅 debug 构建输出到本机日志，
// 不做任何网络上传/持久化，release 构建完全为空操作。
//
// 计时点：open→loopbackStart、initialize、首帧/play、每次 seek 调用→位置稳定/缓冲结束、
// 拖动提交次数。用于后续 V3 调参（keep-alive/缓存/预读）前拿到真实设备数据。

import 'package:flutter/foundation.dart';

/// 输出一行视频链路诊断日志（kDebugMode 门控，release 无输出）。
void videoDiag(String message) {
  if (kDebugMode) {
    debugPrint('[video-diag] $message');
  }
}
