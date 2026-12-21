import 'dart:collection';
import 'dart:typed_data';

/// 缩略图内存 LRU（C11，按字节计量）：
/// - 命中项移到队尾；超预算时从队首淘汰直到 <= [maxBytes]；
/// - 解密失败（null）记入有界 misses，避免每帧重复尝试；
/// - 键使用条目 id（全局唯一），锁定时清空。
class ThumbCache {
  ThumbCache({this.maxBytes = 32 * 1024 * 1024, this.maxMisses = 512});

  final int maxBytes;
  final int maxMisses;
  final LinkedHashMap<String, Uint8List> _map =
      LinkedHashMap<String, Uint8List>();
  final LinkedHashSet<String> _misses = LinkedHashSet<String>();
  int _bytes = 0;

  int get byteLength => _bytes;
  int get length => _map.length;
  int get missLength => _misses.length;

  /// 命中返回并刷新 LRU 顺序；未命中调用 [loader]，null 记为 miss（有界）。
  Uint8List? getOrLoad(String key, Uint8List? Function() loader) {
    final Uint8List? hit = _map.remove(key);
    if (hit != null) {
      _map[key] = hit; // 移到队尾（最近使用）
      return hit;
    }
    if (_misses.contains(key)) return null;
    final Uint8List? value = loader();
    if (value == null) {
      recordMiss(key);
      return null;
    }
    _misses.remove(key);
    _put(key, value);
    return value;
  }

  void _put(String key, Uint8List value) {
    final Uint8List? old = _map.remove(key);
    if (old != null) _bytes -= old.length;
    _map[key] = value;
    _bytes += value.length;
    while (_bytes > maxBytes && _map.isNotEmpty) {
      final String oldest = _map.keys.first;
      final Uint8List removed = _map.remove(oldest)!;
      _bytes -= removed.length;
    }
  }

  bool containsKey(String key) => _map.containsKey(key);

  /// 仅探缓存命中并刷新 LRU；不触发同步加载。异步加载路径用。
  Uint8List? peek(String key) {
    final Uint8List? hit = _map.remove(key);
    if (hit == null) return null;
    _map[key] = hit;
    return hit;
  }

  bool isMiss(String key) => _misses.contains(key);

  /// 异步路径写入已解码密文；与 [getOrLoad] 共用字节预算与负缓存。
  void put(String key, Uint8List value) {
    _misses.remove(key);
    _put(key, value);
  }

  /// 异步路径记录缺失（有界负缓存，避免滚动时反复尝试不存在的缩略图）。
  void recordMiss(String key) {
    _misses.add(key);
    while (_misses.length > maxMisses) {
      _misses.remove(_misses.first);
    }
  }

  /// 精确移除单个条目的正/负缓存（永久删除后避免旧缩略图仍驻留内存）。
  void remove(String key) {
    final Uint8List? old = _map.remove(key);
    if (old != null) _bytes -= old.length;
    _misses.remove(key);
  }

  void clear() {
    _map.clear();
    _misses.clear();
    _bytes = 0;
  }
}
