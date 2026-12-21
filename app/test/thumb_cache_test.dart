import 'dart:typed_data';

import 'package:cipher_shield/data/thumb_cache.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(int n, [int fill = 7]) => Uint8List(n)..fillRange(0, n, fill);

void main() {
  group('ThumbCache 字节计量', () {
    test('getOrLoad 入缓存后 byteLength/length 累计准确', () {
      final ThumbCache c = ThumbCache();
      c.getOrLoad('a', () => _bytes(100));
      expect(c.byteLength, 100);
      expect(c.length, 1);
      c.getOrLoad('b', () => _bytes(50));
      expect(c.byteLength, 150);
      expect(c.length, 2);
    });

    test('命中不重复加载、不增加字节', () {
      final ThumbCache c = ThumbCache();
      int loads = 0;
      Uint8List? load() {
        loads++;
        return _bytes(64);
      }

      final Uint8List? first = c.getOrLoad('k', load);
      final Uint8List? second = c.getOrLoad('k', load);
      expect(loads, 1);
      expect(identical(first, second), true);
      expect(c.byteLength, 64);
      expect(c.length, 1);
    });
  });

  group('ThumbCache LRU 淘汰', () {
    test('超预算从最旧开始级联淘汰', () {
      final ThumbCache c = ThumbCache(maxBytes: 250);
      c.getOrLoad('a', () => _bytes(100));
      c.getOrLoad('b', () => _bytes(100));
      c.getOrLoad('c', () => _bytes(100)); // 300 > 250 → 淘汰 a
      expect(c.containsKey('a'), false);
      expect(c.containsKey('b'), true);
      expect(c.containsKey('c'), true);
      expect(c.byteLength, 200);
    });

    test('命中刷新 LRU 位次，旧键优先淘汰', () {
      final ThumbCache c = ThumbCache(maxBytes: 250);
      c.getOrLoad('a', () => _bytes(100));
      c.getOrLoad('b', () => _bytes(100));
      c.getOrLoad('a', () => _bytes(1)); // 命中 a → a 移到队尾
      c.getOrLoad('c', () => _bytes(100)); // 超预算 → 淘汰 b（最旧）
      expect(c.containsKey('a'), true);
      expect(c.containsKey('b'), false);
      expect(c.containsKey('c'), true);
    });

    test('预算边界：恰好等于预算不淘汰，超出 1 字节即淘汰', () {
      final ThumbCache c = ThumbCache(maxBytes: 100);
      c.getOrLoad('a', () => _bytes(60));
      c.getOrLoad('b', () => _bytes(40));
      expect(c.length, 2);
      expect(c.byteLength, 100);
      c.getOrLoad('c', () => _bytes(1));
      expect(c.containsKey('a'), false);
      expect(c.byteLength, 41);
    });

    test('单值超预算：入后即淘汰，缓存归零', () {
      final ThumbCache c = ThumbCache(maxBytes: 50);
      c.getOrLoad('big', () => _bytes(100));
      expect(c.containsKey('big'), false);
      expect(c.byteLength, 0);
      expect(c.length, 0);
    });
  });

  group('ThumbCache 负缓存', () {
    test('loader 返回 null 记 miss，重复键不再调 loader', () {
      final ThumbCache c = ThumbCache();
      int loads = 0;
      Uint8List? load() {
        loads++;
        return null;
      }

      expect(c.getOrLoad('m', load), null);
      expect(c.getOrLoad('m', load), null);
      expect(loads, 1);
      expect(c.missLength, 1);
      expect(c.byteLength, 0);
    });

    test('misses 有界：超出 maxMisses 淘汰最旧', () {
      final ThumbCache c = ThumbCache(maxMisses: 2);
      for (final String k in <String>['m1', 'm2', 'm3']) {
        c.getOrLoad(k, () => null);
      }
      expect(c.missLength, 2);
      int loads = 0;
      c.getOrLoad('m1', () {
        loads++;
        return null;
      });
      expect(loads, 1, reason: 'm1 已被挤出 miss 集合，会重新调用 loader');
    });

    test('miss 负缓存生效：miss 期间不重复调用 loader', () {
      final ThumbCache c = ThumbCache();
      expect(c.getOrLoad('k', () => null), null);
      expect(c.missLength, 1);
      int loads = 0;
      expect(
        c.getOrLoad('k', () {
          loads++;
          return _bytes(10);
        }),
        isNull,
        reason: '主线 C11 语义：miss 期间直接返回 null，不重复解密重试',
      );
      expect(loads, 0);
      expect(c.missLength, 1);
    });

    test('miss 被挤出后可重新加载并入库', () {
      final ThumbCache c = ThumbCache(maxMisses: 1);
      expect(c.getOrLoad('k', () => null), null);
      c.getOrLoad('other', () => null); // 挤出 k
      expect(c.missLength, 1);
      final Uint8List? v = c.getOrLoad('k', () => _bytes(10));
      expect(v, isNotNull);
      expect(c.byteLength, 10);
    });
  });

  test('clear 清空数据与 miss', () {
    final ThumbCache c = ThumbCache();
    c.getOrLoad('a', () => _bytes(10));
    c.getOrLoad('m', () => null);
    c.clear();
    expect(c.length, 0);
    expect(c.byteLength, 0);
    expect(c.missLength, 0);
    expect(c.containsKey('a'), false);
  });

  test('异步路径：peek 命中刷新 LRU，put/recordMiss 与同步路径共享预算', () {
    final ThumbCache c = ThumbCache(maxBytes: 200, maxMisses: 1);
    expect(c.peek('a'), isNull);
    c.put('a', _bytes(100));
    c.put('b', _bytes(50));
    expect(c.peek('a'), isNotNull);
    c.put('c', _bytes(60)); // a 最近使用 → 淘汰 b
    expect(c.containsKey('a'), isTrue);
    expect(c.containsKey('b'), isFalse);
    expect(c.containsKey('c'), isTrue);

    c.recordMiss('m1');
    expect(c.isMiss('m1'), isTrue);
    c.recordMiss('m2'); // maxMisses=1 → m1 被挤出
    expect(c.isMiss('m1'), isFalse);
    expect(c.isMiss('m2'), isTrue);
    c.put('m2', _bytes(10));
    expect(c.isMiss('m2'), isFalse);
    expect(c.peek('m2'), isNotNull);
  });
}
