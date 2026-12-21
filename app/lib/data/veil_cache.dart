import 'dart:collection';
import 'dart:typed_data';

/// 预览遮挡后处理结果缓存（C11，按字节计量 LRU）：
/// - 存涂抹/油画/半色调处理后的 PNG 字节（每张极小），key = `entryId|style|width`；
/// - 命中项移到队尾；超预算从队首淘汰；锁定/登出可 [clear]；
/// - 与 `ThumbCache` 解耦：遮挡效果可切换，不同 style 结果互不串味。
class VeilCache {
  VeilCache({this.maxBytes = 8 * 1024 * 1024});

  final int maxBytes;
  final LinkedHashMap<String, Uint8List> _map = LinkedHashMap<String, Uint8List>();
  int _bytes = 0;
  int _epoch = 0;

  int get byteLength => _bytes;
  int get length => _map.length;

  /// 清空代际：每次 [clear] 递增。在途后处理渲染发起时记录此值，
  /// 完成时若代际已变化（锁定/切库/登出已清空缓存）则不得再回填明文结果。
  int get epoch => _epoch;

  /// 命中返回并刷新 LRU 顺序；未命中返回 null。
  Uint8List? peek(String key) {
    final Uint8List? hit = _map.remove(key);
    if (hit == null) return null;
    _map[key] = hit;
    return hit;
  }

  /// 写入处理结果；超预算时从队首（最旧）淘汰。
  void put(String key, Uint8List value) {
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

  /// 移除单个完整 key（`entryId|style|width`）。
  void remove(String key) {
    final Uint8List? old = _map.remove(key);
    if (old != null) _bytes -= old.length;
  }

  /// 移除某个条目派生出的全部遮挡预览结果（key 为 `entryId|...` 或裸 entryId）。
  void removeByEntry(String entryId) {
    final String prefix = '$entryId|';
    final List<String> stale = _map.keys
        .where((String k) => k == entryId || k.startsWith(prefix))
        .toList(growable: false);
    for (final String k in stale) {
      remove(k);
    }
  }

  void clear() {
    _map.clear();
    _bytes = 0;
    _epoch++;
  }
}

/// 全局后处理结果缓存（缩略图/查看器/封面共享）。
final VeilCache veilCache = VeilCache();
