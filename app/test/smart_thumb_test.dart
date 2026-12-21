import 'dart:typed_data';

import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/smart_albums.dart';
import 'package:cipher_shield/data/thumb_cache.dart';
import 'package:flutter_test/flutter_test.dart';

Entry _e(
  String id,
  String name, {
  String? relPath,
  int takenAt = 0,
  int size = 10,
}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  relPath: relPath,
  plainSize: size,
  plainSha256: 'sha',
  takenAt: takenAt,
  importedAt: takenAt,
  objSalt: '',
);

Uint8List _bytes(int n) => Uint8List(n);

void main() {
  group('C8 智能相簿（启发式即时筛选，不进索引）', () {
    final int now = DateTime(2026, 12, 18).millisecondsSinceEpoch;
    final List<Entry> all = <Entry>[
      _e(
        '1',
        'IMG_20261210_001.jpg',
        relPath: 'DCIM/Camera/IMG_20261210_001.jpg',
        takenAt: now - 2 * 86400000,
      ),
      _e(
        '2',
        'Screenshot_20261101.png',
        relPath: 'Pictures/Screenshots/Screenshot_20261101.png',
        takenAt: now - 47 * 86400000,
      ),
      _e('3', '屏幕截图_20261217.png', takenAt: now - 86400000),
      _e(
        '4',
        'movie.mp4',
        relPath: 'Download/movie.mp4',
        takenAt: now - 40 * 86400000,
      ),
      _e(
        '5',
        'holiday.jpg',
        relPath: 'Trip/holiday.jpg',
        takenAt: now - 90 * 86400000,
      ),
      _e('6', 'DSC_0001.JPG', takenAt: 0),
    ];

    test('recent30 picks entries within 30 days by takenAt', () {
      final List<String> ids = filterSmartAlbum(
        all,
        SmartAlbumKind.recent30,
        nowMs: now,
      ).map((e) => e.id).toList();
      expect(ids, <String>['3', '1']);
      expect(ids.contains('6'), isFalse);
    });

    test('screenshots matches name and path heuristics', () {
      final Set<String> ids = filterSmartAlbum(
        all,
        SmartAlbumKind.screenshots,
        nowMs: now,
      ).map((e) => e.id).toSet();
      expect(ids, <String>{'2', '3'});
    });

    test('camera matches IMG_/DSC_/DCIM path', () {
      final Set<String> ids = filterSmartAlbum(
        all,
        SmartAlbumKind.camera,
        nowMs: now,
      ).map((e) => e.id).toSet();
      expect(ids, <String>{'1', '6'});
    });

    test('downloads matches path and filename', () {
      final Set<String> ids = filterSmartAlbum(
        all,
        SmartAlbumKind.downloads,
        nowMs: now,
      ).map((e) => e.id).toSet();
      expect(ids, <String>{'4'});
    });

    test('kSmartAlbums has the four virtual albums', () {
      expect(
        kSmartAlbums.map((a) => a.kind).toSet(),
        SmartAlbumKind.values.toSet(),
      );
    });
  });

  group('C11 缩略图内存 LRU（按字节计量）', () {
    test('evicts least recently used by byte budget and refreshes on hit', () {
      final ThumbCache cache = ThumbCache(maxBytes: 100);
      int loads = 0;
      Uint8List? load(String k, int n) => cache.getOrLoad(k, () {
        loads++;
        return _bytes(n);
      });
      load('a', 40);
      load('b', 40);
      load('c', 20);
      expect(cache.byteLength, 100);
      // 命中 a 刷新顺序（b 变为最旧）
      expect(load('a', 40), isNotNull);
      expect(cache.length, 3);
      // 新增 d(30) 超预算：淘汰 b(40) → 剩 a40+c20+d30 = 90
      expect(load('d', 30), isNotNull);
      expect(cache.byteLength, 90);
      expect(cache.containsKey('a'), isTrue);
      expect(cache.containsKey('b'), isFalse);
      expect(cache.containsKey('c'), isTrue);
      expect(cache.containsKey('d'), isTrue);
      expect(loads, 4);
    });

    test(
      'oversized entry evicts everything and is not retained beyond budget',
      () {
        final ThumbCache cache = ThumbCache(maxBytes: 50);
        cache.getOrLoad('x', () => _bytes(30));
        cache.getOrLoad('huge', () => _bytes(80));
        expect(cache.containsKey('x'), isFalse);
        // 无法容纳单个超预算条目：put 后 while 循环将其淘汰
        expect(cache.byteLength, lessThanOrEqualTo(50));
      },
    );

    test('null loads are cached as misses (bounded) and clear() resets', () {
      final ThumbCache cache = ThumbCache(maxBytes: 100, maxMisses: 2);
      int calls = 0;
      Uint8List? loader() {
        calls++;
        return null;
      }

      cache.getOrLoad('m1', loader);
      cache.getOrLoad('m1', loader);
      expect(calls, 1);
      cache.getOrLoad('m2', loader);
      cache.getOrLoad('m3', loader); // 超过 maxMisses=2 淘汰 m1 的 miss
      cache.getOrLoad('m1', loader);
      expect(calls, 4);

      cache.getOrLoad('ok', () => _bytes(10));
      expect(cache.length, 1);
      cache.clear();
      expect(cache.length, 0);
      expect(cache.byteLength, 0);
      expect(cache.missLength, 0);
    });
  });
}
