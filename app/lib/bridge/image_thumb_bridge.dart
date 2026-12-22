import 'dart:async';

import 'package:flutter/services.dart';

/// 原生图片缩略图解码结果：原图方向校正后的完整尺寸 + 缩略 JPEG。
class ImageThumbResult {
  const ImageThumbResult({
    required this.width,
    required this.height,
    required this.jpeg,
  });

  final int width;
  final int height;
  final Uint8List? jpeg;
}

/// Android 原生图片缩略图桥（`cbx/image_thumb`）。
///
/// 批量导入时纯 Dart 全尺寸解码是主要耗时项。Android 侧用 BitmapFactory
/// 按 inSampleSize 采样，再按 EXIF 方向校正，生成与旧实现同规格的 JPEG 缩略图。
/// 非 Android / 通道缺失 / 系统解码失败返回 null，由调用方回退纯 Dart 解码。
class ImageThumbBridge {
  static const MethodChannel _ch = MethodChannel('cbx/image_thumb');
  static final ImageThumbBridge instance = ImageThumbBridge._();
  ImageThumbBridge._();

  Future<ImageThumbResult?> makeThumbnail(
    Uint8List bytes, {
    required int maxPx,
  }) async {
    if (bytes.isEmpty) return null;
    try {
      final Object? raw = await _ch
          .invokeMethod<Object?>('makeThumbnail', <String, dynamic>{
            'bytes': bytes,
            'maxPx': maxPx,
          })
          .timeout(const Duration(seconds: 30));
      if (raw is! Map) return null;
      final int width = (raw['width'] as num?)?.toInt() ?? 0;
      final int height = (raw['height'] as num?)?.toInt() ?? 0;
      if (width <= 0 || height <= 0) return null;
      Object? jpegRaw = raw['jpeg'];
      jpegRaw ??= raw['bytes'];
      final Uint8List? jpeg = jpegRaw is Uint8List
          ? jpegRaw
          : jpegRaw is List<int>
          ? Uint8List.fromList(jpegRaw)
          : null;
      return ImageThumbResult(width: width, height: height, jpeg: jpeg);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 查看器全尺寸解码（`decodeFull`）：按 [maxWidth]×[maxHeight] 包围盒**不放大**
  /// 等比缩放，返回可直接显示的 JPEG（质量 92）与方向校正后的完整原图尺寸。
  ///
  /// 用途：HEIC/HEIF 等 Dart 侧 `dart:ui` 无法直接解码的格式，交给 Android
  /// `BitmapFactory`（原生支持 HEIF）解码。非 Android / 通道缺失 / 解码失败
  /// 返回 null，由调用方回退或给出错误态。
  Future<ImageThumbResult?> decodeFull(
    Uint8List bytes, {
    required int maxWidth,
    required int maxHeight,
  }) async {
    if (bytes.isEmpty || maxWidth <= 0 || maxHeight <= 0) return null;
    try {
      final Object? raw = await _ch
          .invokeMethod<Object?>('decodeFull', <String, dynamic>{
            'bytes': bytes,
            'maxW': maxWidth,
            'maxH': maxHeight,
          })
          .timeout(const Duration(seconds: 30));
      if (raw is! Map) return null;
      final int width = (raw['width'] as num?)?.toInt() ?? 0;
      final int height = (raw['height'] as num?)?.toInt() ?? 0;
      if (width <= 0 || height <= 0) return null;
      Object? jpegRaw = raw['jpeg'];
      jpegRaw ??= raw['bytes'];
      final Uint8List? jpeg = jpegRaw is Uint8List
          ? jpegRaw
          : jpegRaw is List<int>
          ? Uint8List.fromList(jpegRaw)
          : null;
      if (jpeg == null || jpeg.isEmpty) return null;
      return ImageThumbResult(width: width, height: height, jpeg: jpeg);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
