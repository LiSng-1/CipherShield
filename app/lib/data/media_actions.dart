import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../bridge/cbx_core.dart';
import 'models.dart';

/// 查重分组：按 plainSha256 完全重复（每组 >= 2 项）。
List<List<Entry>> groupExactDuplicates(List<Entry> entries) {
  final Map<String, List<Entry>> map = <String, List<Entry>>{};
  for (final Entry e in entries) {
    if (e.plainSha256.isEmpty) continue;
    map.putIfAbsent(e.plainSha256, () => <Entry>[]).add(e);
  }
  return map.values.where((g) => g.length > 1).toList();
  // 注意：分组身份用 plainSha256 本身（唯一），不得写死常量（历史 pHash 串组教训）。
}

/// 感知哈希 pHash（64-bit hex）：32×32 灰度 → 2D DCT → 左上 8×8 → 去 DC 中位数 → 位串。
String? computePhash(Uint8List? bytes) {
  if (bytes == null) return null;
  final img.Image? decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final img.Image small = img.copyResize(
    img.grayscale(decoded),
    width: 32,
    height: 32,
    interpolation: img.Interpolation.average,
  );
  final List<double> px = List<double>.filled(1024, 0);
  for (int y = 0; y < 32; y++) {
    for (int x = 0; x < 32; x++) {
      px[y * 32 + x] = small.getPixel(x, y).r.toDouble();
    }
  }
  final List<double> cos = List<double>.generate(32 * 32, (i) {
    final int k = i ~/ 32, n = i % 32;
    return math.cos(math.pi * (2 * n + 1) * k / 64);
  });
  double c(int k, int n) => cos[k * 32 + n];
  // 只需要 8x8 低频频域
  final List<double> low = List<double>.filled(64, 0);
  for (int v = 0; v < 8; v++) {
    for (int u = 0; u < 8; u++) {
      double sum = 0;
      for (int y = 0; y < 32; y++) {
        final double cy = c(v, y);
        for (int x = 0; x < 32; x++) {
          sum += px[y * 32 + x] * c(u, x) * cy;
        }
      }
      low[v * 8 + u] = sum;
    }
  }
  final List<double> ac = low.sublist(1)..sort();
  final double median = ac[ac.length ~/ 2];
  int bits = 0;
  for (int i = 0; i < 64; i++) {
    if (low[i] > median) bits |= (1 << (63 - i));
  }
  // 拆成两个 32 位无符号段转 hex（Dart 64 位有符号 int 避免负号）
  final int hi = (bits >> 32) & 0xFFFFFFFF;
  final int lo = bits & 0xFFFFFFFF;
  return hi.toRadixString(16).padLeft(8, '0') +
      lo.toRadixString(16).padLeft(8, '0');
}

int hammingDistanceHex(String a, String b) {
  if (a.length != b.length) return 999;
  int bits = 0;
  for (int i = 0; i < a.length; i++) {
    final int x = int.tryParse(a[i], radix: 16) ?? 0;
    final int y = int.tryParse(b[i], radix: 16) ?? 0;
    int v = x ^ y;
    while (v != 0) {
      bits += v & 1;
      v >>= 1;
    }
  }
  return bits;
}

/// 相似图片贪心聚类（汉明距离 <= maxDistance）；分组身份 = 组内首个条目 id（逐组唯一）。
/// 仅纳入已有 phash 的条目。
List<List<Entry>> groupSimilarImages(
  List<Entry> entries, {
  int maxDistance = 12,
}) {
  final List<List<Entry>> groups = <List<Entry>>[];
  for (final Entry e in entries) {
    final String? h = e.phash;
    if (h == null) continue;
    List<Entry>? target;
    for (final List<Entry> g in groups) {
      if (g.any(
        (m) =>
            m.phash != null && hammingDistanceHex(m.phash!, h) <= maxDistance,
      )) {
        target = g;
        break;
      }
    }
    if (target != null) {
      target.add(e);
    } else {
      groups.add(<Entry>[e]);
    }
  }
  return groups.where((g) => g.length > 1).toList();
}

/// 条目"有效时间"（毫秒）：拍摄/内容时间（takenAt > 0）优先，否则回落导入时间。
/// 一键清除的保留策略统一用它比较"最早"，避免混用两种时间口径。
int entryEffectiveTime(Entry e) => e.takenAt > 0 ? e.takenAt : e.importedAt;

/// 条目排序路径：库内相对路径，缺失时回退显示文件名（同时间时的字典序依据）。
String entrySortPath(Entry e) => e.relPath ?? e.fileName;

/// 一键清除——完全重复组的保留项：字节完全相同，保留**最早**时间的条目
/// （时间口径见 [entryEffectiveTime]）；时间相同则保留路径字典序第一个。
/// 空组无保留项，抛 [ArgumentError]。
Entry pickExactKeeper(List<Entry> group) {
  if (group.isEmpty) throw ArgumentError('pickExactKeeper: 组不能为空');
  Entry best = group.first;
  for (final Entry e in group.skip(1)) {
    final int t = entryEffectiveTime(e);
    final int bt = entryEffectiveTime(best);
    if (t < bt ||
        (t == bt && entrySortPath(e).compareTo(entrySortPath(best)) < 0)) {
      best = e;
    }
  }
  return best;
}

/// 一键清除——相似图片组的保留项：保留**分辨率最高**（width×height）的条目；
/// 同分辨率保留最早时间（[entryEffectiveTime]）；再相同则路径字典序第一个。
/// 空组无保留项，抛 [ArgumentError]。
Entry pickSimilarKeeper(List<Entry> group) {
  if (group.isEmpty) throw ArgumentError('pickSimilarKeeper: 组不能为空');
  Entry best = group.first;
  for (final Entry e in group.skip(1)) {
    final int area = e.width * e.height;
    final int barea = best.width * best.height;
    final bool better;
    if (area != barea) {
      better = area > barea;
    } else {
      final int t = entryEffectiveTime(e);
      final int bt = entryEffectiveTime(best);
      better =
          t < bt || (t == bt && entrySortPath(e).compareTo(entrySortPath(best)) < 0);
    }
    if (better) best = e;
  }
  return best;
}

/// 一键清除的移除目标：组内除保留项 [keeper] 外的全部条目（保留项永不进入）。
List<Entry> bulkClearTargets(List<Entry> group, Entry keeper) =>
    group.where((e) => e.id != keeper.id).toList();

/// 导出目录：Android 使用应用外部目录 exports（无需权限）；桌面/测试使用临时目录。
Future<Directory> resolveExportDir() async {
  Directory dir;
  if (Platform.isAndroid) {
    dir = Directory(
      '/storage/emulated/0/Android/data/com.ciphershield.app/files/exports',
    );
  } else {
    dir = Directory('${Directory.systemTemp.path}/cipher_shield_exports');
  }
  if (!dir.existsSync()) dir.createSync(recursive: true);
  return dir;
}

/// 导出条目原文文件：图片且开启剥离 EXIF 时重编码为 JPEG（去除 EXIF/定位）。
/// 返回导出后的文件路径。
String writeExport({
  required Entry entry,
  required Uint8List bytes,
  required bool stripExif,
  required Directory dir,
}) {
  String name = entry.fileName;
  Uint8List out = bytes;
  if (stripExif && entry.kind == EntryKind.image) {
    try {
      final img.Image? decoded = img.decodeImage(bytes);
      if (decoded != null) {
        out = Uint8List.fromList(
          img.encodeJpg(img.bakeOrientation(decoded), quality: 92),
        );
        final int dot = name.lastIndexOf('.');
        name = '${dot > 0 ? name.substring(0, dot) : name}.jpg';
      }
    } catch (_) {}
  }
  final String target = _dedupTarget(dir, name);
  File(target).writeAsBytesSync(out, flush: true);
  return target;
}

/// 流式导出（内存 O(块)）：大文件/非图片走流式解密 -> 直接写出。
/// 图片且开启 EXIF 剥离、且在 [imageDecodeMaxBytes] 解码上限内走内存重编码
/// （与 [writeExport] 语义一致：转 JPEG 并去除 EXIF/定位）；
/// 超出上限的大图走流式原样导出（⚠️ 此时 EXIF 保留）。
/// 同名自动 ` (n)` 去重；失败删除半成品并抛出。
String writeExportStreamed({
  required Entry entry,
  required CbxCore core,
  required int handle,
  required String cboxPath,
  required bool stripExif,
  required Directory dir,
  int chunkSize = 256 * 1024,
  int imageDecodeMaxBytes = 64 * 1024 * 1024,
}) {
  if (stripExif &&
      entry.kind == EntryKind.image &&
      entry.plainSize <= imageDecodeMaxBytes) {
    // 小图：解码重编码剥离 EXIF（沿用 writeExport 语义）
    final Uint8List bytes = core.decryptBytes(
      handle,
      File(cboxPath).readAsBytesSync(),
    );
    return writeExport(entry: entry, bytes: bytes, stripExif: true, dir: dir);
  }
  final String target = _dedupTarget(dir, entry.fileName);
  final ({int stream, int size}) dec = core.streamDecryptBegin(
    handle,
    cboxPath,
  );
  RandomAccessFile? raf;
  try {
    raf = File(target).openSync(mode: FileMode.write);
    while (true) {
      final Uint8List chunk = core.streamDecryptRead(dec.stream, chunkSize);
      if (chunk.isEmpty) break;
      raf.writeFromSync(chunk);
    }
    raf.flushSync();
  } catch (e) {
    core.streamClose(dec.stream);
    raf?.closeSync();
    final File f = File(target);
    if (f.existsSync()) f.deleteSync();
    rethrow;
  }
  core.streamClose(dec.stream);
  raf.closeSync();
  return target;
}

/// 同名去重：返回目录内首个可用目标路径（`stem (n).ext`）。
String _dedupTarget(Directory dir, String name) {
  String target = '${dir.path}/$name';
  int n = 1;
  while (File(target).existsSync()) {
    final int dot = name.lastIndexOf('.');
    final String stem = dot > 0 ? name.substring(0, dot) : name;
    final String ext = dot > 0 ? name.substring(dot) : '';
    target = '${dir.path}/$stem ($n)$ext';
    n++;
  }
  return target;
}

/// 文本文件预览：合法 UTF-8 且大小 <= 256 KiB 返回内容，否则 null。
String? previewText(Uint8List bytes, {int maxBytes = 256 * 1024}) {
  if (bytes.isEmpty || bytes.length > maxBytes) return null;
  if (bytes.contains(0)) return null;
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return null;
  }
}
