import 'package:flutter/services.dart';

/// 视频真帧缩略图结果：JPEG 字节 + 抽出帧的像素尺寸（显示方向，缩放前）。
typedef VideoThumbFrame = ({Uint8List bytes, int width, int height});

const MethodChannel _channel = MethodChannel('cbx/video_thumb');

/// C11：经原生 `cbx/video_thumb` 通道抽取视频首帧，返回 JPEG 字节；失败返回 null，不抛。
///
/// [url] 必须是 Rust loopback 地址 `http://127.0.0.1:<port>/<token>`（同 video_player），
/// 原生侧会拒绝其它地址；[maxWidth] 为缩略图最大宽度（等比缩放，默认 512）。
/// 非 Android / 测试环境 / 无有效帧 / 不支持的编码一律返回 null（MissingPluginException、
/// PlatformException 与其它异常都被吞掉）。
Future<Uint8List?> extractVideoFrame(String url, {int maxWidth = 512}) async {
  final VideoThumbFrame? frame = await extractVideoFrameData(
    url,
    maxWidth: maxWidth,
  );
  return frame?.bytes;
}

/// 同 [extractVideoFrame]，另返回抽出帧的宽高（供 Entry.width/height 记录）。
/// 任何异常（MissingPluginException / PlatformException / 非法返回）→ null，从不抛。
Future<VideoThumbFrame?> extractVideoFrameData(
  String url, {
  int maxWidth = 512,
}) async {
  try {
    final Object? raw = await _channel.invokeMethod<Object?>(
      'extractFrame',
      <String, dynamic>{'url': url, 'maxWidth': maxWidth},
    );
    if (raw == null) return null;
    if (raw is Map) {
      final Uint8List? bytes = _asBytes(raw['bytes']);
      if (bytes == null) return null;
      final Object? w = raw['width'];
      final Object? h = raw['height'];
      return (
        bytes: bytes,
        width: w is num ? w.toInt() : 0,
        height: h is num ? h.toInt() : 0,
      );
    }
    // 兼容只回 JPEG 字节的原生实现：宽高为 0，由调用方按 JPEG 尺寸兜底。
    final Uint8List? bytes = _asBytes(raw);
    if (bytes == null) return null;
    return (bytes: bytes, width: 0, height: 0);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } catch (_) {
    return null;
  }
}

/// 把原生返回的字节形态（`Uint8List` / `ByteData` / `List<int>`）统一为 Uint8List；空或其它类型 → null。
Uint8List? _asBytes(Object? v) {
  if (v is Uint8List) return v.isEmpty ? null : v;
  if (v is ByteData) {
    final Uint8List bytes = v.buffer.asUint8List(
      v.offsetInBytes,
      v.lengthInBytes,
    );
    return bytes.isEmpty ? null : bytes;
  }
  if (v is List<int>) {
    final Uint8List bytes = Uint8List.fromList(v);
    return bytes.isEmpty ? null : bytes;
  }
  return null;
}
