import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

import 'package:cipher_shield/bridge/saf_bridge.dart';

void main() {
  group('normalizeSafEntries（照片选择器/文件多选结果规范化）', () {
    test('非 List 返回空列表', () {
      expect(normalizeSafEntries(null), isEmpty);
      expect(normalizeSafEntries('nope'), isEmpty);
      expect(normalizeSafEntries(42), isEmpty);
    });

    test('解析多选结果：path/uri/size/mime 全字段', () {
      final List<SafEntry> out = normalizeSafEntries(<Object?>[
        <String, Object?>{
          'path': 'IMG_2026.jpg',
          'uri': 'content://media/picker/1',
          'size': 1234,
          'mime': 'image/jpeg',
        },
        <String, Object?>{
          'path': 'clip.mp4',
          'uri': 'content://media/picker/2',
          'size': 999999,
          'mime': 'video/mp4',
        },
      ]);
      expect(out.length, 2);
      expect(out[0].path, 'IMG_2026.jpg');
      expect(out[0].uri, 'content://media/picker/1');
      expect(out[0].size, 1234);
      expect(out[0].mime, 'image/jpeg');
      expect(out[0].fileName, 'IMG_2026.jpg');
      expect(out[1].fileName, 'clip.mp4');
    });

    test('缺字段兜底：size/mime 用 0/空串，不抛异常', () {
      final List<SafEntry> out = normalizeSafEntries(<Object?>[
        <String, Object?>{'uri': 'content://x/1'},
      ]);
      expect(out.length, 1);
      expect(out[0].path, '');
      expect(out[0].size, 0);
      expect(out[0].mime, '');
    });

    test('跳过非 Map 项与 uri 为空项', () {
      final List<SafEntry> out = normalizeSafEntries(<Object?>[
        'junk',
        3,
        <String, Object?>{'path': 'no-uri.jpg'},
        <String, Object?>{'path': 'ok.jpg', 'uri': 'content://x/2', 'size': 77},
      ]);
      expect(out.length, 1);
      expect(out[0].path, 'ok.jpg');
      expect(out[0].size, 77);
    });
  });

  group('原文件删除授权（系统删除确认）', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const MethodChannel channel = MethodChannel('cbx/saf');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('URI 分类：媒体系走系统删除确认，其余走 SAF 直接删除', () {
      // content://media/...（含 Photo Picker）→ MediaStore.createDeleteRequest。
      expect(
        isMediaStoreDeleteUri('content://media/picker/0/media/1000000033'),
        isTrue,
      );
      // MediaProvider 文档 URI（下载/QQ 目录里的 mp4 常见形态）→ 同样走媒体确认，
      // 但由原生侧先转回 MediaStore URI（回归：修复前该形态被漏掉、确认框不弹）。
      expect(
        isMediaDocumentsDeleteUri(
          'content://com.android.providers.media.documents/document/video%3A1000101920',
        ),
        isTrue,
      );
      expect(
        isMediaConsentDeleteUri(
          'content://com.android.providers.media.documents/document/video%3A1000101920',
        ),
        isTrue,
      );
      // DownloadProvider 的 msf: 文档指向 MediaStore files 表，同样走系统删除确认。
      expect(
        isDownloadMediaFileDeleteUri(
          'content://com.android.providers.downloads.documents/document/msf%3A1000101920',
        ),
        isTrue,
      );
      expect(
        isMediaConsentDeleteUri(
          'content://com.android.providers.downloads.documents/document/msf%3A1000101920',
        ),
        isTrue,
      );
      // 旧式 raw: 下载文档 / 外部存储文档树 → SAF 直接删除（无系统删除确认 API）。
      expect(
        isSafDocumentDeleteUri(
          'content://com.android.providers.downloads.documents/document/raw%3Adownload%2Fa.mp4',
        ),
        isTrue,
      );
      expect(
        isSafDocumentDeleteUri(
          'content://com.android.externalstorage.documents/tree/primary%3ADownload',
        ),
        isTrue,
      );
      expect(
        isMediaStoreDeleteUri(
          'content://com.android.externalstorage.documents/tree/primary%3ADownload',
        ),
        isFalse,
      );
      expect(
        isMediaConsentDeleteUri(
          'content://com.android.externalstorage.documents/document/primary%3ADownload%2Fa.mp4',
        ),
        isFalse,
      );
      expect(
        isDownloadMediaFileDeleteUri(
          'content://com.android.providers.downloads.documents/document/raw%3Ax',
        ),
        isFalse,
      );
      expect(isMediaStoreDeleteUri('not a uri'), isFalse);
      expect(isSafDocumentDeleteUri('not a uri'), isFalse);
    });

    test('媒体确认：请求携带 URI 列表，approved/cancelled/unavailable 三态如实回传', () async {
      List<Object?>? seenUris;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'deleteMediaWithConsent');
        seenUris = call.arguments['uris'] as List<Object?>?;
        return <String, Object?>{
          'approved': seenUris,
          'status': 'approved',
        };
      });
      const List<String> uris = <String>[
        'content://media/picker/0/media/1',
        'content://media/picker/0/media/2',
      ];
      final DeleteConsentResult ok = await SafBridge.instance
          .deleteMediaWithConsent(uris);
      expect(ok.status, DeleteConsentStatus.approved);
      expect(ok.approved, uris.toSet());
      expect(seenUris, uris);

      // 用户在系统确认框点取消：cancelled（调用方保留原文件，不再强删）。
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        return <String, Object?>{'approved': <String>[], 'status': 'cancelled'};
      });
      final DeleteConsentResult cancelled = await SafBridge.instance
          .deleteMediaWithConsent(uris);
      expect(cancelled.status, DeleteConsentStatus.cancelled);
      expect(cancelled.approved, isEmpty);
    });

    test('通道异常/未实现返回 unavailable，不抛异常', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        throw PlatformException(code: 'consent_unavailable');
      });
      expect(
        (await SafBridge.instance.deleteMediaWithConsent(<String>[
          'content://media/picker/0/media/1',
        ])).status,
        DeleteConsentStatus.unavailable,
      );
    });

    test('DeleteConsentResult.fromChannel 兼容旧纯列表格式与未知格式', () {
      // 旧格式：非空列表 = 已确认删除；空列表按「已取消」处理（保留原文件）。
      final DeleteConsentResult legacy = DeleteConsentResult.fromChannel(
        <String>['content://media/1'],
      );
      expect(legacy.status, DeleteConsentStatus.approved);
      expect(legacy.approved, <String>{'content://media/1'});
      expect(
        DeleteConsentResult.fromChannel(<String>[]).status,
        DeleteConsentStatus.cancelled,
      );
      // 未知格式 → unavailable（视为请求未能发起）。
      expect(
        DeleteConsentResult.fromChannel(null).status,
        DeleteConsentStatus.unavailable,
      );
      expect(
        DeleteConsentResult.fromChannel(42).status,
        DeleteConsentStatus.unavailable,
      );
      // Map 里 status 非法/缺失也回落 unavailable。
      expect(
        DeleteConsentResult.fromChannel(
          <String, Object?>{'approved': <String>['content://media/1']},
        ).status,
        DeleteConsentStatus.unavailable,
      );
    });

    test('空 URI 列表不发起通道调用，直接返回 unavailable', () async {
      bool called = false;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        called = true;
        return null;
      });
      expect(
        (await SafBridge.instance.deleteMediaWithConsent(
          const <String>[],
        )).status,
        DeleteConsentStatus.unavailable,
      );
      expect(called, isFalse);
    });
  });
}
