import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/share_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('sharedImportFileName', () {
    test('保留已有扩展名与正常文件名', () {
      expect(
        sharedImportFileName(
          name: 'IMG_20261219.JPG',
          mime: 'image/jpeg',
          uri: 'content://media/picker/1',
          index: 1,
        ),
        'IMG_20261219.JPG',
      );
      expect(
        sharedImportFileName(
          name: '演示视频.mp4',
          mime: 'video/mp4',
          uri: 'content://media/picker/2',
          index: 2,
        ),
        '演示视频.mp4',
      );
    });

    test('数字 ID / 无扩展名时按 MIME 补全，导入分类正确', () {
      final String jpg = sharedImportFileName(
        name: '1000000033',
        mime: 'image/jpeg',
        uri: 'content://media/picker/0/com.android.providers.media.photopicker/media/1000000033',
        index: 1,
      );
      expect(jpg, '1000000033.jpg');
      expect(ImportService.kindOf(jpg), EntryKind.image);

      final String mp4 = sharedImportFileName(
        name: '',
        mime: 'video/mp4; charset=binary',
        uri: 'content://media/picker/0/media/123',
        index: 3,
        nowMs: 42,
      );
      // 空显示名时先取 URI 末段（媒体库数字 ID），仍无可用名字才用时间戳兜底。
      expect(mp4, '123.mp4');
      expect(ImportService.kindOf(mp4), EntryKind.video);
      expect(
        sharedImportFileName(
          name: '',
          mime: 'image/jpeg',
          uri: 'content://media/',
          index: 3,
          nowMs: 42,
        ),
        'shared_42_3.jpg',
      );
    });

    test('剥除路径分隔符/控制字符，限制超长文件名', () {
      final String clean = sharedImportFileName(
        name: '../../evil/照片\u0000.png',
        mime: 'image/png',
        uri: 'content://media/1',
        index: 1,
      );
      expect(clean, '照片.png');
      expect(clean.contains('/'), isFalse);
      expect(clean.contains('\u0000'), isFalse);

      final String long = sharedImportFileName(
        name: '${'a' * 300}.mp4',
        mime: 'video/mp4',
        uri: 'content://media/1',
        index: 1,
      );
      expect(long.length, 180);
      expect(long.endsWith('.mp4'), isTrue);
      expect(ImportService.kindOf(long), EntryKind.video);
    });

    test('未知 MIME 不猜测扩展名', () {
      expect(
        sharedImportFileName(
          name: 'archive',
          mime: 'application/octet-stream',
          uri: 'content://x/archive',
          index: 4,
        ),
        'archive',
      );
    });
  });
}
