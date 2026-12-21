import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';

/// 应用运行内存快照（口径对齐 gpsli 的运存详情卡片，不做估算填充）：
///
/// - [rssBytes]：进程常驻内存（ProcessInfo.currentRss），含 Flutter 引擎、图形库等
///   公共映射，通常比系统设置里显示的“应用占用”偏大；
/// - [pssBytes]：按比例共享内存（PSS），Android 读 `/proc/self/smaps_rollup`；
///   读不到时为 null，界面不显示估算值；
/// - [privateBytes] / [sharedBytes]：smaps_rollup 的 Private_Clean+Dirty /
///   Shared_Clean+Dirty，用于卡片两段条回答“这些内存都花在哪”；
/// - [peakBytes]：进程生命周期峰值（ProcessInfo.maxRss，缺失时用 VmHWM）；
/// - [imageCacheBytes]/[imageCacheCount]：Flutter `ImageCache` 解码位图缓存；
/// - [thumbCacheBytes]：密盾 32MB 加密缩略图内存 LRU 当前占用（LibraryController）。
class MemUsage {
  const MemUsage({
    this.rssBytes = 0,
    this.peakBytes = 0,
    this.pssBytes,
    this.privateBytes,
    this.sharedBytes,
    this.imageCacheBytes = 0,
    this.imageCacheCount = 0,
    this.thumbCacheBytes = 0,
  });

  final int rssBytes;
  final int peakBytes;
  final int? pssBytes;
  final int? privateBytes;
  final int? sharedBytes;
  final int imageCacheBytes;
  final int imageCacheCount;
  final int thumbCacheBytes;

  static const MemUsage empty = MemUsage();

  bool get hasBreakdown =>
      pssBytes != null && privateBytes != null && sharedBytes != null;

  /// 卡片第二段条：峰值高于当前时的余量；峰值不应低于当前。
  int get peakHeadroomBytes => peakBytes > rssBytes ? peakBytes - rssBytes : 0;

  static Future<MemUsage> measure({int thumbCacheBytes = 0}) async {
    int rss = 0;
    int peak = 0;
    try {
      rss = ProcessInfo.currentRss;
      peak = ProcessInfo.maxRss;
    } catch (_) {
      // 平台不支持时保持 0，下面再尝试 /proc。
    }
    String? smaps;
    String? status;
    try {
      final File smapsFile = File('/proc/self/smaps_rollup');
      if (await smapsFile.exists()) smaps = await smapsFile.readAsString();
    } catch (_) {}
    try {
      final File statusFile = File('/proc/self/status');
      if (await statusFile.exists()) status = await statusFile.readAsString();
    } catch (_) {}
    int imageBytes = 0;
    int imageCount = 0;
    try {
      final ImageCache cache = PaintingBinding.instance.imageCache;
      imageBytes = cache.currentSizeBytes;
      imageCount = cache.currentSize;
    } catch (_) {}
    return parseProc(
      smaps: smaps,
      status: status,
      processRss: rss,
      processMaxRss: peak,
      imageCacheBytes: imageBytes,
      imageCacheCount: imageCount,
      thumbCacheBytes: thumbCacheBytes,
    );
  }

  /// 纯解析（供单测）：不读真实系统文件；拿不到的字段保持 null/0。
  static MemUsage parseProc({
    String? smaps,
    String? status,
    int processRss = 0,
    int processMaxRss = 0,
    int imageCacheBytes = 0,
    int imageCacheCount = 0,
    int thumbCacheBytes = 0,
  }) {
    int rss = processRss;
    int peak = processMaxRss;
    int? pss;
    int? priv;
    int? shared;
    if (smaps != null && smaps.isNotEmpty) {
      final double p = kbOf(smaps, 'Pss:');
      if (p > 0) {
        pss = p.round();
        priv = (kbOf(smaps, 'Private_Clean:') + kbOf(smaps, 'Private_Dirty:'))
            .round();
        shared = (kbOf(smaps, 'Shared_Clean:') + kbOf(smaps, 'Shared_Dirty:'))
            .round();
      }
    }
    if (status != null && status.isNotEmpty) {
      final double vmRss = kbOf(status, 'VmRSS:');
      if (rss == 0 && vmRss > 0) rss = vmRss.round();
      final double hwm = kbOf(status, 'VmHWM:');
      if (hwm > peak) peak = hwm.round();
    }
    if (peak < rss) peak = rss;
    return MemUsage(
      rssBytes: rss,
      peakBytes: peak,
      pssBytes: pss,
      privateBytes: priv,
      sharedBytes: shared,
      imageCacheBytes: imageCacheBytes,
      imageCacheCount: imageCacheCount,
      thumbCacheBytes: thumbCacheBytes,
    );
  }

  /// 解析 `/proc` 的 `Key:   1234 kB` 行；返回字节数，找不到返回 0。
  static double kbOf(String text, String key) {
    for (final String line in const LineSplitter().convert(text)) {
      if (!line.startsWith(key)) continue;
      final List<String> parts = line
          .substring(key.length)
          .trim()
          .split(RegExp(r'\s+'));
      if (parts.isEmpty) return 0;
      final double v = double.tryParse(parts.first) ?? 0;
      return v * 1024;
    }
    return 0;
  }
}

/// 大数字卡片用：拆成数值 + 单位（例如 412 / MB）。
({String value, String unit}) splitMemBytes(int bytes) {
  final int b = bytes < 0 ? 0 : bytes;
  const int kb = 1024;
  const int mb = 1024 * 1024;
  const int gb = 1024 * 1024 * 1024;
  if (b < kb) return (value: '$b', unit: 'B');
  if (b < mb) return (value: (b / kb).toStringAsFixed(0), unit: 'KB');
  if (b < gb) {
    return (value: (b / mb).toStringAsFixed(b >= 100 * mb ? 0 : 1), unit: 'MB');
  }
  return (value: (b / gb).toStringAsFixed(2), unit: 'GB');
}

String formatMemBytes(int bytes) {
  final ({String value, String unit}) p = splitMemBytes(bytes);
  return '${p.value} ${p.unit}';
}
