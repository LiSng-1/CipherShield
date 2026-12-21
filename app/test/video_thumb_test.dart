import 'dart:io';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/bridge/video_thumb_bridge.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 打开宿主原生库；宿主没有 libcbx_core 时相关用例跳过（与 cbx_core_test 同策略）。
CbxCore? _tryOpenCore() {
  try {
    return CbxCore.instance();
  } catch (_) {
    return null;
  }
}

Entry _entry(
  String id,
  EntryKind kind, {
  String? thumbRef,
  int width = 0,
  int height = 0,
}) => Entry(
  id: id,
  kind: kind,
  fileName: kind == EntryKind.video ? '$id.mp4' : '$id.jpg',
  plainSize: 4,
  plainSha256: 'x',
  takenAt: 0,
  importedAt: 0,
  objSalt: '',
  thumbRef: thumbRef,
  width: width,
  height: height,
);

/// 轮询等待该 loopback 地址真正停止监听（Rust 停止标志约 15ms 才被服务线程看到）。
/// RawSocket 不受 flutter_test 对 HttpClient 的 mock 影响。
Future<bool> _waitLoopbackStopped(
  String url, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final Uri u = Uri.parse(url);
  final DateTime deadline = DateTime.now().add(timeout);
  while (true) {
    RawSocket? s;
    try {
      s = await RawSocket.connect(
        InternetAddress.loopbackIPv4,
        u.port,
        timeout: const Duration(milliseconds: 200),
      );
    } on SocketException {
      return true;
    } finally {
      s?.close();
    }
    if (DateTime.now().isAfter(deadline)) return false;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('cbx/video_thumb');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final List<MethodCall> calls = <MethodCall>[];

  void mock(Future<Object?>? Function(MethodCall call)? handler) {
    messenger.setMockMethodCallHandler(
      channel,
      handler == null
          ? null
          : (MethodCall c) {
              calls.add(c);
              return handler(c);
            },
    );
  }

  setUp(calls.clear);
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('video_thumb_bridge', () {
    test(
      '原生返回 Map{bytes,width,height} → 解析 JPEG 字节与帧宽高，并传 url/maxWidth',
      () async {
        final Uint8List jpeg = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x00,
          0x10,
          0xFF,
          0xD9,
        ]);
        mock(
          (MethodCall call) async => <String, Object?>{
            'bytes': jpeg,
            'width': 1920,
            'height': 1080,
          },
        );
        final VideoThumbFrame? frame = await extractVideoFrameData(
          'http://127.0.0.1:4321/abc',
          maxWidth: 256,
        );
        expect(frame, isNotNull);
        expect(frame!.bytes, orderedEquals(jpeg));
        expect(frame.width, 1920);
        expect(frame.height, 1080);
        expect(calls, hasLength(1));
        expect(calls.single.method, 'extractFrame');
        expect(calls.single.arguments, <String, Object?>{
          'url': 'http://127.0.0.1:4321/abc',
          'maxWidth': 256,
        });

        // 简版 API 返回同样的字节，默认 maxWidth=512。
        expect(
          await extractVideoFrame('http://127.0.0.1:4321/abc'),
          orderedEquals(jpeg),
        );
        expect(calls.last.arguments, <String, Object?>{
          'url': 'http://127.0.0.1:4321/abc',
          'maxWidth': 512,
        });
      },
    );

    test('原生直接返回 ByteArray → 兼容，宽高为 0', () async {
      final Uint8List jpeg = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xD9]);
      mock((MethodCall call) async => jpeg);
      final VideoThumbFrame? frame = await extractVideoFrameData(
        'http://127.0.0.1:1/t',
      );
      expect(frame, isNotNull);
      expect(frame!.bytes, orderedEquals(jpeg));
      expect(frame.width, 0);
      expect(frame.height, 0);
    });

    test('通道缺失（MissingPluginException）→ null，不抛', () async {
      mock(
        (MethodCall call) async => throw MissingPluginException('no channel'),
      );
      expect(await extractVideoFrame('http://127.0.0.1:1/t'), isNull);
      expect(await extractVideoFrameData('http://127.0.0.1:1/t'), isNull);
    });

    test('PlatformException / 普通异常 / null / 非法返回 → null，不抛', () async {
      mock(
        (MethodCall call) async =>
            throw PlatformException(code: 'boom', message: 'decode failed'),
      );
      expect(await extractVideoFrame('http://127.0.0.1:1/t'), isNull);

      mock((MethodCall call) async => throw StateError('unexpected'));
      expect(await extractVideoFrameData('http://127.0.0.1:1/t'), isNull);

      mock((MethodCall call) async => null);
      expect(await extractVideoFrame('http://127.0.0.1:1/t'), isNull);

      mock(
        (MethodCall call) async => <String, Object?>{
          'bytes': <int>[],
          'width': 1,
          'height': 1,
        },
      );
      expect(await extractVideoFrame('http://127.0.0.1:1/t'), isNull);

      mock((MethodCall call) async => <String, Object?>{'width': 10});
      expect(await extractVideoFrameData('http://127.0.0.1:1/t'), isNull);

      mock((MethodCall call) async => 'not-bytes');
      expect(await extractVideoFrame('http://127.0.0.1:1/t'), isNull);
    });
  });

  group('ImportService.attachVideoThumbnails', () {
    test('空列表 / 非视频 / 已有 thumbRef 的视频：立即原样返回，不触碰通道', () async {
      final CbxCore? core = _tryOpenCore();
      if (core == null) {
        markTestSkipped('libcbx_core not available on this host');
        return;
      }
      final Directory tmp = Directory.systemTemp.createTempSync(
        'cbx_vthumb_skip',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      try {
        final ImportService svc = ImportService(
          core: core,
          vaultDir: tmp.path,
          handle: created.handle,
        );
        expect(await svc.attachVideoThumbnails(<Entry>[]), isEmpty);
        final Entry img = _entry('ent-img', EntryKind.image);
        final Entry hasThumb = _entry(
          'ent-v',
          EntryKind.video,
          thumbRef: 'old',
          width: 12,
          height: 34,
        );
        final Entry file = _entry('ent-f', EntryKind.file);
        final List<Entry> list = <Entry>[img, hasThumb, file];
        final List<Entry> back = await svc.attachVideoThumbnails(list);
        expect(identical(back, list), isTrue);
        expect(hasThumb.thumbRef, 'old');
        expect(hasThumb.width, 12);
        expect(hasThumb.height, 34);
        expect(img.thumbRef, isNull);
        expect(file.thumbRef, isNull);
        expect(calls, isEmpty);
      } finally {
        core.close(created.handle);
      }
    });

    test('loopback → 抽帧 → 加密写 thumbs/<id>.cbox → 回填 thumbRef/width/height，finally 停代理', () async {
      final CbxCore? core = _tryOpenCore();
      if (core == null) {
        markTestSkipped('libcbx_core not available on this host');
        return;
      }
      final Directory tmp = Directory.systemTemp.createTempSync(
        'cbx_vthumb_flow',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      try {
        Directory('${tmp.path}/objects').createSync(recursive: true);
        final Entry video = _entry('ent-video1', EntryKind.video);
        final Entry photo = _entry('ent-img1', EntryKind.image);
        File('${tmp.path}/objects/${video.id}.cbox').writeAsBytesSync(
          core.encryptBytes(
            created.handle,
            'ent-video1.mp4',
            Uint8List.fromList(<int>[1, 2, 3, 4]),
          ),
        );
        final Uint8List jpeg = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x01,
          0x02,
          0xFF,
          0xD9,
        ]);
        String? seenUrl;
        mock((MethodCall call) async {
          seenUrl = (call.arguments as Map<Object?, Object?>)['url'] as String?;
          return <String, Object?>{
            'bytes': jpeg,
            'width': 1920,
            'height': 1080,
          };
        });
        final ImportService svc = ImportService(
          core: core,
          vaultDir: tmp.path,
          handle: created.handle,
          thumbPx: 320,
        );
        final List<Entry> list = <Entry>[video, photo];
        final List<Entry> back = await svc.attachVideoThumbnails(list);

        expect(identical(back, list), isTrue);
        expect(video.thumbRef, video.id);
        expect(video.width, 1920);
        expect(video.height, 1080);
        expect(photo.thumbRef, isNull);
        expect(svc.readThumb(video), orderedEquals(jpeg));
        expect(
          File('${tmp.path}/thumbs/${video.id}.cbox').existsSync(),
          isTrue,
        );
        expect(
          File('${tmp.path}/thumbs/${video.id}.cbox.part').existsSync(),
          isFalse,
        );
        expect(calls, hasLength(1));
        expect(calls.single.method, 'extractFrame');
        expect(
          (calls.single.arguments as Map<Object?, Object?>)['maxWidth'],
          320,
        );
        expect(seenUrl, startsWith('http://127.0.0.1:'));
        expect(Uri.parse(seenUrl!).host, '127.0.0.1');
        expect(
          await _waitLoopbackStopped(seenUrl!),
          isTrue,
          reason: '抽帧结束后必须 loopbackStop',
        );

        // 再调一次：已有 thumbRef 的视频跳过，不再走通道。
        await svc.attachVideoThumbnails(list);
        expect(calls, hasLength(1));
      } finally {
        core.close(created.handle);
      }
    });

    test('单条抽帧失败（null）静默跳过，不影响后续视频；成功/失败两条的代理都已停止', () async {
      final CbxCore? core = _tryOpenCore();
      if (core == null) {
        markTestSkipped('libcbx_core not available on this host');
        return;
      }
      final Directory tmp = Directory.systemTemp.createTempSync(
        'cbx_vthumb_partial',
      );
      addTearDown(() => tmp.deleteSync(recursive: true));
      final ({String metaJson, int handle}) created = core.createVault(
        'abcdefghij',
        mKib: 1024,
        t: 1,
        p: 1,
      );
      try {
        Directory('${tmp.path}/objects').createSync(recursive: true);
        final Entry bad = _entry('ent-bad', EntryKind.video);
        final Entry good = _entry('ent-good', EntryKind.video);
        for (final Entry e in <Entry>[bad, good]) {
          File('${tmp.path}/objects/${e.id}.cbox').writeAsBytesSync(
            core.encryptBytes(
              created.handle,
              '${e.id}.mp4',
              Uint8List.fromList(<int>[1, 2, 3, 4]),
            ),
          );
        }
        final Uint8List jpeg = Uint8List.fromList(<int>[
          0xFF,
          0xD8,
          0xFF,
          0xD9,
        ]);
        final List<String> urls = <String>[];
        mock((MethodCall call) async {
          urls.add((call.arguments as Map<Object?, Object?>)['url'] as String);
          if (urls.length == 1) return null; // 第一条：无有效帧
          return <String, Object?>{'bytes': jpeg, 'width': 640, 'height': 360};
        });
        final ImportService svc = ImportService(
          core: core,
          vaultDir: tmp.path,
          handle: created.handle,
        );
        final List<Entry> list = <Entry>[bad, good];
        final List<Entry> back = await svc.attachVideoThumbnails(list);

        expect(identical(back, list), isTrue);
        expect(urls, hasLength(2));
        expect(bad.thumbRef, isNull);
        expect(bad.width, 0);
        expect(bad.height, 0);
        expect(File('${tmp.path}/thumbs/${bad.id}.cbox').existsSync(), isFalse);
        expect(good.thumbRef, good.id);
        expect(good.width, 640);
        expect(good.height, 360);
        expect(svc.readThumb(good), orderedEquals(jpeg));
        for (final String u in urls) {
          expect(
            await _waitLoopbackStopped(u),
            isTrue,
            reason: '异常/空帧路径也必须在 finally 停代理',
          );
        }
      } finally {
        core.close(created.handle);
      }
    });
  });
}
