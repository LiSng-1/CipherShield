// M2 HEIC/HEIF 解码 + M6 SVG 预渲染（docs/21 §1 红线 / §3 图片类 / §7 i18n）
//
// 覆盖：格式嗅探、SVG 预渲染尺寸与像素断言、白底缩略图、HEIC 走原生
// `ImageThumbChannel.decodeFull` 的通道 mock、查看器解码入口分支与
// 「缓存键含尺寸」的缓存语义。中文断言与硬编码文案一致。

import 'dart:convert';
import 'dart:ui' as ui;

import 'package:cipher_shield/data/special_image_decode.dart';
import 'package:cipher_shield/ui/overlays/image_viewer.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _thumbChannel = MethodChannel('cbx/image_thumb');

/// 纯红 SVG：viewBox 100×50，整幅填充 #ff0000。
const String _redSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="100" height="50" '
    'viewBox="0 0 100 50">'
    '<rect x="0" y="0" width="100" height="50" fill="#ff0000"/></svg>';

/// 透明 SVG（只有 viewBox，无内容），用于白底/透明断言。
const String _emptySvg =
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"></svg>';

Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// 构造 HEIF 容器魔数：`[size][ftyp][brand][minor][compatible...]`。
Uint8List heicBytes({
  String brand = 'heic',
  List<String> compat = const <String>[],
}) {
  final List<int> out = <int>[];
  void ascii(String s) => out.addAll(s.codeUnits);
  final int size = 16 + compat.length * 4;
  out.addAll(<int>[
    (size >> 24) & 0xFF,
    (size >> 16) & 0xFF,
    (size >> 8) & 0xFF,
    size & 0xFF,
  ]);
  ascii('ftyp');
  ascii(brand);
  out.addAll(<int>[0, 0, 0, 0]);
  for (final String c in compat) {
    ascii(c);
  }
  return Uint8List.fromList(out);
}

Future<ui.Image> _decodeImage(Uint8List bytes) async {
  final ui.Codec codec = await ui.instantiateImageCodec(bytes);
  final ui.FrameInfo frame = await codec.getNextFrame();
  return frame.image;
}

Future<Uint8List> _rgbaOf(ui.Image image) async {
  final ByteData? data = await image.toByteData(
    format: ui.ImageByteFormat.rawRgba,
  );
  expect(data, isNotNull);
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('格式嗅探', () {
    test('svg 命中：裸标签与带 XML 声明/注释的头部', () {
      expect(sniffSpecialImageFormat(_bytes(_redSvg)), SpecialImageFormat.svg);
      expect(
        sniffSpecialImageFormat(
          _bytes(
            '<?xml version="1.0" encoding="UTF-8"?>\n'
            '<svg xmlns="http://www.w3.org/2000/svg"/>',
          ),
        ),
        SpecialImageFormat.svg,
      );
      expect(
        sniffSpecialImageFormat(
          _bytes('<!-- 注释 -->\n<svg xmlns="http://www.w3.org/2000/svg"/>'),
        ),
        SpecialImageFormat.svg,
      );
    });

    test('heic/heif 命中：主 brand 与 mif1 容器 + compatible brand', () {
      expect(sniffSpecialImageFormat(heicBytes()), SpecialImageFormat.heic);
      expect(
        sniffSpecialImageFormat(heicBytes(brand: 'mif1')),
        isNull,
        reason: 'mif1 无 HEIC compatible brand 时不判定',
      );
      expect(
        sniffSpecialImageFormat(
          heicBytes(brand: 'mif1', compat: <String>['heic']),
        ),
        SpecialImageFormat.heic,
      );
      expect(
        sniffSpecialImageFormat(
          heicBytes(brand: 'avif', compat: <String>['mif1']),
        ),
        isNull,
        reason: 'AVIF 主 brand 不能误判为 HEIC',
      );
    });

    test('普通图片与垃圾数据返回 null（其余格式走既有解码路径）', () {
      expect(
        sniffSpecialImageFormat(
          Uint8List.fromList(
            <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
          ),
        ),
        isNull,
      );
      expect(
        sniffSpecialImageFormat(
          Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0]),
        ),
        isNull,
      );
      expect(sniffSpecialImageFormat(Uint8List(0)), isNull);
      expect(
        sniffSpecialImageFormat(_bytes('hello world, not a file')),
        isNull,
      );
    });
  });

  group('SVG 渲染尺寸（纯函数）', () {
    test('无目标尺寸时按 2048px 上限放大（viewBox 比例保持）', () {
      expect(svgRenderSize(const ui.Size(100, 50)), (
        width: 2048,
        height: 1024,
      ));
      expect(svgRenderSize(const ui.Size(4000, 2000)), (
        width: 2048,
        height: 1024,
      ));
      final ({int width, int height}) wide = svgRenderSize(
        const ui.Size(4000, 2000),
      );
      expect(
        wide.width / wide.height,
        closeTo(2, 0.01),
        reason: 'viewBox 比例必须保持',
      );
    });

    test('目标包围盒内等比缩放，矢量图允许无损放大', () {
      expect(
        svgRenderSize(const ui.Size(100, 50), maxWidth: 64, maxHeight: 64),
        (width: 64, height: 32),
      );
      expect(
        svgRenderSize(const ui.Size(100, 50), maxWidth: 400, maxHeight: 400),
        (width: 400, height: 200),
      );
      expect(
        svgRenderSize(
          const ui.Size(4000, 2000),
          maxWidth: 1000,
          maxHeight: 2000,
        ),
        (width: 1000, height: 500),
      );
    });

    test('无效 viewBox 兜底为 2048 正方形', () {
      expect(svgRenderSize(const ui.Size(0, 0)), (width: 2048, height: 2048));
      expect(
        svgRenderSize(const ui.Size(-5, 10), maxWidth: 128, maxHeight: 128),
        (width: 128, height: 128),
      );
    });
  });

  group('SVG 预渲染', () {
    test('按 viewBox 内容尺寸 + 目标包围盒栅格化，中心像素为红色', () async {
      final SpecialImageBitmap? bmp = await prerenderSvg(
        _bytes(_redSvg),
        maxWidth: 64,
        maxHeight: 64,
      );
      expect(bmp, isNotNull, reason: 'SVG 必须能预渲染成位图');
      expect(bmp!.format, SpecialImageFormat.svg);
      expect(bmp.contentWidth, 100, reason: '内容尺寸取 viewBox');
      expect(bmp.contentHeight, 50);
      expect(bmp.pixelWidth, 64);
      expect(bmp.pixelHeight, 32);

      final ui.Image image = await _decodeImage(bmp.bytes);
      expect(image.width, 64);
      expect(image.height, 32);
      final Uint8List rgba = await _rgbaOf(image);
      final int i = ((image.height ~/ 2) * image.width + image.width ~/ 2) * 4;
      expect(rgba[i], greaterThan(200), reason: 'R 应接近 255');
      expect(rgba[i + 1], lessThan(60), reason: 'G 应接近 0');
      expect(rgba[i + 2], lessThan(60), reason: 'B 应接近 0');
      expect(rgba[i + 3], greaterThan(200), reason: 'A 应不透明');
      image.dispose();
    });

    test('背景铺白（缩略图用）：角落为不透明白色', () async {
      final SpecialImageBitmap? bmp = await prerenderSvg(
        _bytes(_emptySvg),
        maxWidth: 40,
        maxHeight: 40,
        background: true,
      );
      expect(bmp, isNotNull);
      final ui.Image image = await _decodeImage(bmp!.bytes);
      expect(image.width, 40);
      expect(image.height, 40);
      final Uint8List rgba = await _rgbaOf(image);
      expect(
        <int>[rgba[0], rgba[1], rgba[2], rgba[3]],
        <int>[255, 255, 255, 255],
      );
      image.dispose();
    });

    test('损坏的 SVG 返回 null（调用方给错误态）', () async {
      expect(
        await prerenderSvg(
          _bytes('<svg xmlns="http://www.w3.org/2000/svg"><rect'),
        ),
        isNull,
      );
      expect(await prerenderSvg(Uint8List(0)), isNull);
    });
  });

  group('HEIC 走原生 ImageThumbChannel', () {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<MethodCall> calls = <MethodCall>[];
    final Uint8List fakeJpeg = Uint8List.fromList(
      <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9],
    );

    setUp(() {
      calls.clear();
      messenger.setMockMethodCallHandler(_thumbChannel, (
        MethodCall call,
      ) async {
        calls.add(call);
        if (call.method == 'decodeFull') {
          return <String, dynamic>{
            'width': 3024,
            'height': 4032,
            'jpeg': fakeJpeg,
          };
        }
        return null;
      });
    });

    tearDown(() => messenger.setMockMethodCallHandler(_thumbChannel, null));

    test('decodeFull 按包围盒调用，回填位图与原图尺寸', () async {
      final Uint8List heic = heicBytes();
      final SpecialImageBitmap? bmp = await decodeSpecialImage(
        heic,
        maxWidth: 100,
        maxHeight: 200,
      );
      expect(bmp, isNotNull, reason: 'HEIC 必须经原生通道解出位图');
      expect(bmp!.format, SpecialImageFormat.heic);
      expect(bmp.bytes, fakeJpeg);
      expect(bmp.contentWidth, 3024, reason: '内容尺寸取原图完整宽高');
      expect(bmp.contentHeight, 4032);

      expect(calls, hasLength(1));
      final MethodCall call = calls.single;
      expect(call.method, 'decodeFull');
      final dynamic args = call.arguments;
      expect(args['maxW'], 100);
      expect(args['maxH'], 200);
      expect(args['bytes'], heic, reason: '原字节必须原样交给原生通道');
    });

    test('通道缺失（无处理器）返回 null，由调用方给错误态', () async {
      messenger.setMockMethodCallHandler(_thumbChannel, null);
      final SpecialImageBitmap? bmp = await decodeSpecialImage(
        heicBytes(),
        maxWidth: 10,
        maxHeight: 10,
      );
      expect(bmp, isNull);
    });

    test('原生返回错误（解码失败）时返回 null', () async {
      messenger.setMockMethodCallHandler(_thumbChannel, (
        MethodCall call,
      ) async {
        throw PlatformException(code: 'decode', message: 'OutOfMemoryError');
      });
      expect(
        await decodeSpecialImage(heicBytes(), maxWidth: 10, maxHeight: 10),
        isNull,
      );
    });
  });

  group('查看器解码入口（image_viewer 分支）', () {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<String> methods = <String>[];

    setUp(() {
      clearSpecialImageDecodeCache();
      methods.clear();
      messenger.setMockMethodCallHandler(_thumbChannel, (MethodCall call) async {
        methods.add(call.method);
        return <String, dynamic>{
          'width': 640,
          'height': 480,
          'jpeg': Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xD9]),
        };
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(_thumbChannel, null);
      clearSpecialImageDecodeCache();
    });

    test('普通格式返回 null（保持既有 MemoryImage/ResizeImage 路径）', () async {
      final Uint8List png = Uint8List.fromList(
        <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );
      expect(
        await viewerSpecialDecode(
          png,
          cacheKey: 'e1',
          target: (width: 64, height: 64),
        ),
        isNull,
      );
      expect(await viewerSpecialDecode(Uint8List(0), cacheKey: 'e1'), isNull);
    });

    test('svg 与 heic 分支分别走预渲染与原生通道', () async {
      final SpecialImageBitmap? svg = await viewerSpecialDecode(
        _bytes(_redSvg),
        cacheKey: 'svg-1',
        target: (width: 64, height: 64),
      );
      expect(svg, isNotNull);
      expect(svg!.format, SpecialImageFormat.svg);
      expect(svg.pixelWidth, 64);

      final SpecialImageBitmap? heic = await viewerSpecialDecode(
        heicBytes(),
        cacheKey: 'heic-1',
        target: (width: 100, height: 100),
      );
      expect(heic, isNotNull);
      expect(heic!.format, SpecialImageFormat.heic);
      expect(methods, contains('decodeFull'), reason: 'HEIC 必须走原生通道');
    });

    test('缓存键含尺寸：同条目不同目标尺寸各自缓存，同尺寸命中同一实例', () async {
      final Uint8List svg = _bytes(_redSvg);
      final SpecialImageBitmap? small = await viewerSpecialDecode(
        svg,
        cacheKey: 'k',
        target: (width: 64, height: 64),
      );
      final SpecialImageBitmap? large = await viewerSpecialDecode(
        svg,
        cacheKey: 'k',
        target: (width: 256, height: 256),
      );
      expect(small!.pixelWidth, 64);
      expect(large!.pixelWidth, 256, reason: '不同尺寸必须各自解码');

      final SpecialImageBitmap? again = await viewerSpecialDecode(
        svg,
        cacheKey: 'k',
        target: (width: 64, height: 64),
      );
      expect(
        identical(again, small),
        isTrue,
        reason: '同缓存键 + 同尺寸应命中缓存',
      );
    });

    test('无缓存键时退化为字节身份，不同条目不串缓存', () async {
      final SpecialImageBitmap? a = await viewerSpecialDecode(
        _bytes(_redSvg),
        target: (width: 64, height: 64),
      );
      final SpecialImageBitmap? b = await viewerSpecialDecode(
        _bytes(_emptySvg),
        target: (width: 64, height: 64),
      );
      expect(a, isNotNull);
      expect(b, isNotNull);
      expect(identical(a, b), isFalse);
    });
  });
}
