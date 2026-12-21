import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/data/backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// 辅助：按 docs/03 §3 手工拼 CBBX v1（独立于 BackupService，用于字节对照）
// ---------------------------------------------------------------------------

void _addU16(BytesBuilder builder, int value) {
  builder.addByte((value >> 8) & 0xff);
  builder.addByte(value & 0xff);
}

void _addU32(BytesBuilder builder, int value) {
  for (int shift = 24; shift >= 0; shift -= 8) {
    builder.addByte((value >> shift) & 0xff);
  }
}

void _addU64(BytesBuilder builder, int value) {
  for (int shift = 56; shift >= 0; shift -= 8) {
    builder.addByte((value >> shift) & 0xff);
  }
}

Uint8List _manualCbbx(List<(String, List<int>)> entries) {
  final BytesBuilder builder = BytesBuilder();
  int dataBytes = 0;
  for (int i = 0; i < entries.length; i++) {
    dataBytes += entries[i].$2.length;
  }
  builder.add(ascii.encode('CBBX'));
  _addU16(builder, 1);
  _addU32(builder, entries.length);
  _addU64(builder, dataBytes);
  for (final (String path, List<int> data) in entries) {
    final List<int> pathBytes = utf8.encode(path);
    _addU16(builder, pathBytes.length);
    _addU64(builder, data.length);
    builder.add(pathBytes);
    builder.add(data);
  }
  builder.add(ascii.encode('CBXE'));
  _addU16(builder, 1);
  _addU32(builder, entries.length);
  _addU64(builder, dataBytes);
  return builder.toBytes();
}

Directory _temp([String label = 'cs_backup_test_']) {
  final Directory dir = Directory.systemTemp.createTempSync(label);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

File _put(Directory root, String relative, List<int> bytes) {
  final File file = File('${root.path}/$relative');
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes, flush: true);
  return file;
}

Uint8List _pattern(int length, int seed) {
  final Uint8List out = Uint8List(length);
  for (int i = 0; i < length; i++) {
    out[i] = (i * 31 + seed * 17 + (i >> 8)) & 0xff;
  }
  return out;
}

Uint8List _patched(Uint8List source, void Function(ByteData view) mutate) {
  final Uint8List copy = Uint8List.fromList(source);
  mutate(ByteData.sublistView(copy));
  return copy;
}

String _repeat(String unit, int count) =>
    List<String>.filled(count, unit).join();

/// 文件树快照：相对路径（'/'）→ 内容 base64。目录本身不在快照内。
Map<String, String> _tree(Directory root) {
  final Map<String, String> out = <String, String>{};
  if (!root.existsSync()) return out;
  final String prefix = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';
  for (final FileSystemEntity entity in root.listSync(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is! File) continue;
    final String rel = entity.path
        .substring(prefix.length)
        .replaceAll(Platform.pathSeparator, '/');
    out[rel] = base64Encode(entity.readAsBytesSync());
  }
  return out;
}

/// 所有文件 / 目录 / 链接（用于验证失败后没有任何残留，包括空暂存目录）。
Map<String, String> _entities(Directory root) {
  final Map<String, String> out = <String, String>{};
  if (!root.existsSync()) return out;
  final String prefix = root.path.endsWith(Platform.pathSeparator)
      ? root.path
      : '${root.path}${Platform.pathSeparator}';
  for (final FileSystemEntity entity in root.listSync(
    recursive: true,
    followLinks: false,
  )) {
    final String rel = entity.path
        .substring(prefix.length)
        .replaceAll(Platform.pathSeparator, '/');
    out[rel] = entity is Directory
        ? 'd'
        : entity is Link
        ? 'l'
        : 'f';
  }
  return out;
}

/// 目标父目录下的内部临时物（暂存 / 旧库备份目录）残留名。
List<String> _leftovers(Directory parent) {
  final List<String> names = <String>[];
  final String prefix = parent.path.endsWith(Platform.pathSeparator)
      ? parent.path
      : '${parent.path}${Platform.pathSeparator}';
  for (final FileSystemEntity entity in parent.listSync(followLinks: false)) {
    final String name = entity.path.substring(prefix.length);
    if (name.startsWith('.cipher_shield_')) names.add(name);
  }
  return names;
}

int _fillBlock(RandomAccessFile file, Uint8List buffer) {
  int offset = 0;
  while (offset < buffer.length) {
    final int n = file.readIntoSync(buffer, offset, buffer.length);
    if (n <= 0) break;
    offset += n;
  }
  return offset;
}

/// 分块比较两个文件（不把 12 MiB 整体读入内存 / 不做 1200 万元素 matcher）。
bool _sameFileBytes(File a, File b) {
  if (a.lengthSync() != b.lengthSync()) return false;
  final RandomAccessFile fa = a.openSync();
  final RandomAccessFile fb = b.openSync();
  try {
    final Uint8List ba = Uint8List(64 * 1024);
    final Uint8List bb = Uint8List(64 * 1024);
    while (true) {
      final int na = _fillBlock(fa, ba);
      final int nb = _fillBlock(fb, bb);
      if (na != nb) return false;
      if (na == 0) return true;
      for (int i = 0; i < na; i++) {
        if (ba[i] != bb[i]) return false;
      }
    }
  } finally {
    fa.closeSync();
    fb.closeSync();
  }
}

final Matcher _truncatedError = isA<BackupTruncatedException>().having(
  (BackupTruncatedException e) => e.message,
  'message',
  contains('backup truncated'),
);

Matcher _malformedError(Object messageMatcher) =>
    isA<BackupMalformedException>().having(
      (BackupMalformedException e) => e.message,
      'message',
      messageMatcher,
    );

/// 进度契约：起点 (0,total)、终点 (total,total)、total 恒定、done 单调不减且不越界。
void _expectProgress(List<(int, int)> events, int total, {int minEvents = 2}) {
  expect(events, isNotEmpty);
  expect(events.first, (0, total));
  expect(events.last, (total, total));
  int previous = -1;
  for (final (int done, int nextTotal) in events) {
    expect(nextTotal, total);
    expect(done, greaterThanOrEqualTo(previous));
    expect(done, inInclusiveRange(0, total));
    previous = done;
  }
  expect(events.length, greaterThanOrEqualTo(minEvents));
  expect(events.map((e) => e.$1).toSet().length, greaterThan(1));
}

void main() {
  test('CBBX v1 往返：objects/thumbs/index/meta 目录树逐字节一致，字节布局对齐规格', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    final Map<String, List<int>> durable = <String, List<int>>{
      'vault.meta': utf8.encode('{"schema":1,"vault_id":"v-test"}'),
      'index.enc': _pattern(257, 3),
      'objects/ent-1.cbox': _pattern(4096, 7),
      'objects/ent-2.cbox': <int>[],
      'objects/a..b.cbox': _pattern(5, 13),
      'thumbs/ent-1.cbox': _pattern(777, 11),
      'objects/相簿 旅行/照片 1.jpg': _pattern(123, 19),
      '.hidden': <int>[1, 2, 3],
    };
    durable.forEach((String rel, List<int> data) {
      _put(vault, rel, data);
    });
    // 进行中的临时物不进入备份。
    _put(vault, 'index.enc.tmp', <int>[9, 9, 9]);
    _put(vault, 'vault.meta.tmp', <int>[8, 8]);
    _put(vault, 'objects/ent-3.cbox.part', <int>[7]);
    _put(vault, 'thumbs/ent-9.cbox.TMP', <int>[6]);

    final File backup = File('${root.path}/out/full.cbbx'); // 父目录不存在 → 自动创建
    final List<(int, int)> created = <(int, int)>[];
    final BackupSummary summary = await createBackup(
      vaultDir: vault,
      output: backup,
      onProgress: (int done, int total) => created.add((done, total)),
    );
    final int expectedData = durable.values.fold(
      0,
      (int sum, List<int> b) => sum + b.length,
    );
    final List<(String, List<int>)> sorted =
        durable.entries
            .map((MapEntry<String, List<int>> e) => (e.key, e.value))
            .toList()
          ..sort((a, b) => a.$1.compareTo(b.$1));
    final Uint8List manual = _manualCbbx(sorted);
    final Uint8List actual = backup.readAsBytesSync();
    expect(actual, manual); // 整份容器（header / entries / tail 及顺序）字节一致
    expect(summary.version, 1);
    expect(summary.fileCount, durable.length);
    expect(summary.dataBytes, expectedData);
    expect(summary.backupBytes, manual.length);
    expect(backup.lengthSync(), manual.length);
    expect(File('${backup.path}.tmp').existsSync(), false);

    // 独立检查头尾字段（u16 / u32 / u64 大端）。
    final ByteData view = ByteData.sublistView(actual);
    expect(view.getUint16(4, Endian.big), 1);
    expect(view.getUint32(6, Endian.big), durable.length);
    expect(view.getUint64(10, Endian.big), expectedData);
    expect(
      actual.sublist(actual.length - 18, actual.length - 14),
      ascii.encode('CBXE'),
    );
    expect(view.getUint32(actual.length - 12, Endian.big), durable.length);
    expect(view.getUint64(actual.length - 8, Endian.big), expectedData);
    _expectProgress(created, expectedData);

    final BackupSummary info = await readBackupInfo(backup);
    expect(info.version, 1);
    expect(info.fileCount, summary.fileCount);
    expect(info.dataBytes, summary.dataBytes);
    expect(info.backupBytes, summary.backupBytes);
    final BackupSummary verified = await verifyBackup(backup);
    expect(verified.fileCount, summary.fileCount);
    expect(verified.dataBytes, summary.dataBytes);
    expect(verified.backupBytes, summary.backupBytes);

    final Directory restored = Directory('${root.path}/restore/deep/vault');
    final List<(int, int)> restoredProgress = <(int, int)>[];
    final RestoreResult result = await restoreBackup(
      backup: backup,
      vaultDir: restored,
      onProgress: (int done, int total) => restoredProgress.add((done, total)),
    );
    expect(result.fileCount, durable.length);
    expect(result.dataBytes, expectedData);
    expect(result.backupBytes, summary.backupBytes);
    final Map<String, String> expectedTree = <String, String>{
      for (final MapEntry<String, List<int>> e in durable.entries)
        e.key: base64Encode(e.value),
    };
    expect(_tree(restored), expectedTree);
    expect(_tree(restored).keys.toSet(), durable.keys.toSet()); // 临时物未被恢复
    for (final String tempName in <String>[
      'index.enc.tmp',
      'vault.meta.tmp',
      'objects/ent-3.cbox.part',
      'thumbs/ent-9.cbox.TMP',
    ]) {
      expect(File('${restored.path}/$tempName').existsSync(), false);
    }
    expect(File('${restored.path}/objects/ent-2.cbox').existsSync(), true);
    expect(File('${restored.path}/objects/ent-2.cbox').lengthSync(), 0);
    _expectProgress(restoredProgress, expectedData);
    // 原库未改动（临时物仍在原处）。
    expect(_tree(vault)['index.enc'], base64Encode(durable['index.enc']!));
    expect(File('${vault.path}/index.enc.tmp').existsSync(), true);
    expect(_leftovers(root), isEmpty);
  });

  test('与 Rust backup.rs 向量字节一致；手工 CBBX（含逆序 entry）可正常恢复', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    final List<(String, List<int>)> entries = <(String, List<int>)>[
      ('index.enc', ascii.encode('INDEXDATA')),
      ('objects/ent-1.cbox', ascii.encode('OBJ1')),
      ('thumbs/th-1.cbox', ascii.encode('THUMB1')),
    ];
    for (final (String path, List<int> data) in entries) {
      _put(vault, path, data);
    }
    final File backup = File('${root.path}/vector.cbbx');
    final BackupSummary summary = await createBackup(
      vaultDir: vault,
      output: backup,
    );
    // 与 rust/cbx_core/tests/vectors.rs 的 backup_roundtrip_basic 同一组 entries / 顺序。
    expect(backup.readAsBytesSync(), _manualCbbx(entries));
    expect(summary.fileCount, 3);
    expect(summary.dataBytes, 19);

    final File hand = File('${root.path}/hand.cbbx')
      ..writeAsBytesSync(_manualCbbx(entries), flush: true);
    final BackupSummary info = await readBackupInfo(hand);
    expect(info.version, 1);
    expect(info.fileCount, 3);
    expect(info.dataBytes, 19);
    expect(info.backupBytes, hand.lengthSync());
    final Directory restored = Directory('${root.path}/restored');
    final RestoreResult result = await restoreBackup(
      backup: hand,
      vaultDir: restored,
    );
    expect(result.fileCount, 3);
    expect(result.dataBytes, 19);
    expect(_tree(restored), _tree(vault));

    // 条目顺序不属于格式约束：逆序的合法容器同样能恢复。
    final File reversed = File('${root.path}/reversed.cbbx')
      ..writeAsBytesSync(_manualCbbx(entries.reversed.toList()), flush: true);
    final Directory restored2 = Directory('${root.path}/restored2');
    await restoreBackup(backup: reversed, vaultDir: restored2);
    expect(_tree(restored2), _tree(vault));
  });

  test('空库 / 空文件：最小 36 字节容器、0 字节 entry 往返、允许恢复到空目录', () async {
    final Directory root = _temp();
    // A. 没有任何文件的 vault（含一个空子目录，目录本身不进 CBBX）。
    final Directory emptyVault = Directory('${root.path}/empty_vault')
      ..createSync(recursive: true);
    Directory('${emptyVault.path}/objects').createSync();
    final File emptyBackup = File('${root.path}/empty.cbbx');
    final List<(int, int)> pc = <(int, int)>[];
    final BackupSummary s0 = await createBackup(
      vaultDir: emptyVault,
      output: emptyBackup,
      onProgress: (int done, int total) => pc.add((done, total)),
    );
    final Uint8List raw0 = emptyBackup.readAsBytesSync();
    expect(raw0, _manualCbbx(<(String, List<int>)>[]));
    expect(raw0.length, 36);
    expect(ascii.decode(raw0.sublist(0, 4)), 'CBBX');
    expect(
      ascii.decode(raw0.sublist(18, 22)),
      'CBXE',
    ); // 36B 最小容器：18B header + 18B tail
    expect(s0.version, 1);
    expect(s0.fileCount, 0);
    expect(s0.dataBytes, 0);
    expect(s0.backupBytes, 36);
    expect(pc, <(int, int)>[(0, 0)]);
    expect((await readBackupInfo(emptyBackup)).fileCount, 0);
    expect((await verifyBackup(emptyBackup)).dataBytes, 0);
    final Directory r0 = Directory('${root.path}/restored_empty');
    final List<(int, int)> pr = <(int, int)>[];
    final RestoreResult rr0 = await restoreBackup(
      backup: emptyBackup,
      vaultDir: r0,
      onProgress: (int done, int total) => pr.add((done, total)),
    );
    expect(rr0.fileCount, 0);
    expect(rr0.dataBytes, 0);
    expect(r0.existsSync(), true);
    expect(r0.listSync(), isEmpty);
    expect(pr, <(int, int)>[(0, 0)]);
    // 已存在的空目录也允许（replaceExisting=false）。
    final Directory existingEmpty = Directory('${root.path}/existing_empty')
      ..createSync();
    final RestoreResult rr0b = await restoreBackup(
      backup: emptyBackup,
      vaultDir: existingEmpty,
    );
    expect(rr0b.fileCount, 0);
    expect(existingEmpty.existsSync(), true);
    expect(existingEmpty.listSync(), isEmpty);

    // B. 只有 0 字节文件：条目仍保留（fileCount=2, dataBytes=0）。
    final Directory vault = Directory('${root.path}/vault_empty_files')
      ..createSync();
    _put(vault, 'vault.meta', <int>[]);
    _put(vault, 'objects/empty.cbox', <int>[]);
    final File backup = File('${root.path}/empty_files.cbbx');
    final BackupSummary s1 = await createBackup(
      vaultDir: vault,
      output: backup,
    );
    final List<(String, List<int>)> sorted = <(String, List<int>)>[
      ('objects/empty.cbox', <int>[]),
      ('vault.meta', <int>[]),
    ];
    expect(backup.readAsBytesSync(), _manualCbbx(sorted));
    expect(s1.fileCount, 2);
    expect(s1.dataBytes, 0);
    expect(s1.backupBytes, backup.lengthSync());
    final Directory r1 = Directory('${root.path}/restored_empty_files');
    final RestoreResult rr1 = await restoreBackup(backup: backup, vaultDir: r1);
    expect(rr1.fileCount, 2);
    expect(rr1.dataBytes, 0);
    expect(_tree(r1), <String, String>{
      'objects/empty.cbox': '',
      'vault.meta': '',
    });
    expect(File('${r1.path}/objects/empty.cbox').lengthSync(), 0);
    expect(File('${r1.path}/vault.meta').lengthSync(), 0);
    // 格式只描述文件：空子目录不会保留（空库恢复后目标目录本身为空）。
    expect(Directory('${r1.path}/objects/nonexistent').existsSync(), false);
  });

  test(
    '截断 / 改字节：tail 与计数不符报 backup truncated；bad magic / 不支持的版本有明确错误',
    () async {
      final Directory root = _temp();
      final Uint8List raw = _manualCbbx(<(String, List<int>)>[
        ('a.txt', _pattern(100, 1)),
        ('b/c.bin', _pattern(257, 2)),
      ]);
      final File valid = File('${root.path}/valid.cbbx')
        ..writeAsBytesSync(raw, flush: true);
      expect((await readBackupInfo(valid)).fileCount, 2);
      final File bad = File('${root.path}/bad.cbbx');

      Future<void> rejects(Uint8List bytes, Matcher matcher) async {
        bad.writeAsBytesSync(bytes, flush: true);
        await expectLater(readBackupInfo(bad), throwsA(matcher));
      }

      // 尾截断 1..17 字节：18B tail 不完整 / 错位 → backup truncated。
      for (int cut = 1; cut <= 17; cut++) {
        await rejects(raw.sublist(0, raw.length - cut), _truncatedError);
      }
      // 头部不完整 / 小于 36B 最小容器。
      for (final int keep in <int>[0, 1, 4, 17, 18, 35]) {
        await rejects(raw.sublist(0, keep), _truncatedError);
      }
      // 截半。
      await rejects(raw.sublist(0, raw.length ~/ 2), _truncatedError);

      // header 计数 / header dataBytes / tail 计数 / tail dataBytes 各改 1 字节 → 账目不符 → truncated。
      final List<Uint8List> mismatches = <Uint8List>[
        _patched(raw, (ByteData v) => v.setUint32(6, 3, Endian.big)),
        _patched(
          raw,
          (ByteData v) =>
              v.setUint64(10, v.getUint64(10, Endian.big) + 1, Endian.big),
        ),
        _patched(
          raw,
          (ByteData v) => v.setUint32(raw.length - 12, 3, Endian.big),
        ),
        _patched(
          raw,
          (ByteData v) => v.setUint64(
            raw.length - 8,
            v.getUint64(raw.length - 8, Endian.big) + 1,
            Endian.big,
          ),
        ),
        _patched(
          raw,
          (ByteData v) => v.setUint16(raw.length - 14, 2, Endian.big),
        ), // tail version 1 → 2
        _patched(
          raw,
          (ByteData v) => v.setUint8(raw.length - 18, 0x58),
        ), // tail magic 'C' → 'X'
      ];
      for (final Uint8List bytes in mismatches) {
        await rejects(bytes, _truncatedError);
      }
      // 尾部再追加垃圾字节：tail 不再位于文件末尾 → truncated。
      await rejects(
        Uint8List.fromList(<int>[...raw, 1, 2, 3]),
        _truncatedError,
      );

      // header magic 改坏 → malformed 'bad magic'（对应 Rust BackupMalformed）。
      final Uint8List badMagic = _patched(
        raw,
        (ByteData v) => v.setUint8(0, 0x58),
      );
      await rejects(
        badMagic,
        isA<BackupMalformedException>().having(
          (BackupMalformedException e) => e.message,
          'message',
          contains('magic'),
        ),
      );
      // header version 改为 2 → 明确的不支持版本（BackupUnsupportedVersionException 属 BackupMalformedException）。
      final Uint8List badVersion = _patched(
        raw,
        (ByteData v) => v.setUint16(4, 2, Endian.big),
      );
      await rejects(
        badVersion,
        isA<BackupUnsupportedVersionException>().having(
          (BackupUnsupportedVersionException e) => e.message,
          'message',
          allOf(contains('unsupported'), contains('version')),
        ),
      );
      await rejects(badVersion, isA<BackupMalformedException>());

      // restore 对截断 1 字节同样在写盘前报 backup truncated，目标不产生。
      bad.writeAsBytesSync(raw.sublist(0, raw.length - 1), flush: true);
      final Directory target = Directory('${root.path}/to_restore');
      await expectLater(
        restoreBackup(backup: bad, vaultDir: target),
        throwsA(_truncatedError),
      );
      expect(target.existsSync(), false);
      // verifyBackup 同样拒绝（先读 tail 再走 entry）。
      await expectLater(verifyBackup(bad), throwsA(_truncatedError));
    },
  );

  test(
    '损坏 entry 被拒：dataLen 越界 / 空路径 / 坏 UTF-8 / 尾随字节；replaceExisting 下旧库保持原样',
    () async {
      final Directory root = _temp();
      final Uint8List raw = _manualCbbx(<(String, List<int>)>[
        ('a.txt', ascii.encode('1234')),
        ('b.txt', ascii.encode('5678')),
      ]);
      // 布局：header[0..18)；entry1 head[18..28) path[28..33) data[33..37)；
      //       entry2 head[37..47) path[47..52) data[52..56)；tail[56..74)。
      expect(raw.length, 74);
      final List<(String, Uint8List, Matcher)>
      cases = <(String, Uint8List, Matcher)>[
        (
          'entry dataLen 越过 dataEnd',
          _patched(raw, (ByteData v) => v.setUint64(20, 1 << 20, Endian.big)),
          _truncatedError,
        ),
        (
          'entry pathLen=0',
          _patched(raw, (ByteData v) => v.setUint16(18, 0, Endian.big)),
          _malformedError(contains('empty entry path')),
        ),
        (
          'entry 路径坏 UTF-8',
          _patched(raw, (ByteData v) => v.setUint8(28, 0xff)),
          _malformedError(contains('utf8')),
        ),
        (
          'header+tail fileCount 比实际少 1（留下 19 字节尾随）',
          _patched(raw, (ByteData v) {
            v.setUint32(6, 1, Endian.big);
            v.setUint32(raw.length - 12, 1, Endian.big);
          }),
          _malformedError(contains('length mismatch')),
        ),
        (
          'header+tail dataBytes 比 entry 总和小 1',
          _patched(raw, (ByteData v) {
            v.setUint64(10, 7, Endian.big);
            v.setUint64(raw.length - 8, 7, Endian.big);
          }),
          _truncatedError,
        ),
        (
          'header+tail dataBytes 比 entry 总和大 1',
          _patched(raw, (ByteData v) {
            v.setUint64(10, 9, Endian.big);
            v.setUint64(raw.length - 8, 9, Endian.big);
          }),
          _truncatedError,
        ),
        (
          'entry 数据与 tail 之间多 1 字节',
          Uint8List.fromList(<int>[
            ...raw.sublist(0, raw.length - 18),
            0,
            ...raw.sublist(raw.length - 18),
          ]),
          _malformedError(contains('length mismatch')),
        ),
        (
          'entry 2 的 dataLen 越过 dataEnd',
          _patched(raw, (ByteData v) => v.setUint64(39, 0xffff, Endian.big)),
          _truncatedError,
        ),
      ];
      final File bad = File('${root.path}/bad.cbbx');
      final Directory oldVault = Directory('${root.path}/old_vault')
        ..createSync();
      _put(oldVault, 'vault.meta', utf8.encode('old-meta'));
      _put(oldVault, 'objects/old.cbox', _pattern(64, 5));
      final Map<String, String> oldTree = _tree(oldVault);
      for (final (String name, Uint8List bytes, Matcher matcher) in cases) {
        bad.writeAsBytesSync(bytes, flush: true);
        await expectLater(verifyBackup(bad), throwsA(matcher), reason: name);
        // 这些损坏都在 entry 区，18B 头尾账目仍自洽：readBackupInfo 只做前置校验会放行。
        await expectLater(
          readBackupInfo(bad),
          completes,
          reason: '$name：readBackupInfo 只校验 header/tail',
        );
        await expectLater(
          restoreBackup(backup: bad, vaultDir: oldVault, replaceExisting: true),
          throwsA(matcher),
          reason: name,
        );
        expect(_tree(oldVault), oldTree, reason: '$name：旧库不得被改动');
        expect(_leftovers(root), isEmpty, reason: '$name：不得残留暂存 / 旧目录');
      }
    },
  );

  test('路径穿越 / 绝对路径 / 盘符 / 反斜杠 / 空段 / NUL：恶意 entry 被拒且不落盘', () async {
    final Directory root = _temp();
    final List<String> badPaths = <String>[
      '../evil.txt',
      r'..\evil.txt',
      'a/../../evil.txt',
      '/abs.txt',
      'C:/evil.txt',
      'C:evil.txt',
      r'\\server\share\evil.txt',
      'a//b.txt',
      './a.txt',
      'a/./b.txt',
      'a/../b.txt',
      'a/b/',
      '..',
      '.',
      'foo/..',
      'ads.txt:stream',
      'a\x00b.txt',
    ];
    if (Platform.isWindows) {
      badPaths.addAll(<String>[
        'a/.. /evil.txt',
        'CON',
        'objects/NUL.txt',
        'trailingdot.',
        r'a\b.txt',
      ]);
    }
    final File mal = File('${root.path}/mal.cbbx');
    for (int i = 0; i < badPaths.length; i++) {
      final String path = badPaths[i];
      mal.writeAsBytesSync(
        _manualCbbx(<(String, List<int>)>[
          (path, <int>[1, 2, 3]),
        ]),
        flush: true,
      );
      final Directory target = Directory('${root.path}/restore_$i/vault');
      final Map<String, String> before = _entities(root);
      await expectLater(
        verifyBackup(mal),
        throwsA(isA<BackupMalformedException>()),
        reason: 'verify: $path',
      );
      await expectLater(
        restoreBackup(backup: mal, vaultDir: target),
        throwsA(isA<BackupMalformedException>()),
        reason: 'restore: $path',
      );
      expect(target.existsSync(), false, reason: '不得创建目标目录：$path');
      expect(_entities(root), before, reason: '不得在目标外 / 暂存区留下任何文件或目录：$path');
    }

    // 重复路径与文件 / 目录冲突（大小写不敏感平台上的大小写差异见下）。
    int setIndex = 0;
    Future<void> expectBadSet(
      String name,
      List<(String, List<int>)> entries,
      Matcher matcher,
    ) async {
      mal.writeAsBytesSync(_manualCbbx(entries), flush: true);
      final Directory target = Directory(
        '${root.path}/badset_${setIndex++}/vault',
      );
      final Map<String, String> before = _entities(root);
      await expectLater(verifyBackup(mal), throwsA(matcher), reason: name);
      await expectLater(
        restoreBackup(backup: mal, vaultDir: target),
        throwsA(matcher),
        reason: name,
      );
      expect(target.existsSync(), false, reason: name);
      expect(_entities(root), before, reason: name);
    }

    await expectBadSet('重复路径', <(String, List<int>)>[
      ('dup.txt', <int>[1]),
      ('dup.txt', <int>[2]),
    ], _malformedError(contains('duplicate')));
    await expectBadSet('文件与目录冲突（先文件后子路径）', <(String, List<int>)>[
      ('a', <int>[1]),
      ('a/b', <int>[2]),
    ], _malformedError(contains('conflict')));
    await expectBadSet('文件与目录冲突（先子路径后文件）', <(String, List<int>)>[
      ('a/b', <int>[1]),
      ('a', <int>[2]),
    ], _malformedError(contains('conflict')));
    if (Platform.isWindows || Platform.isMacOS) {
      // 大小写不敏感文件系统上 A.txt / a.txt 会写向同一路径 → 按重复拒绝。
      await expectBadSet('大小写不同的重复路径', <(String, List<int>)>[
        ('A.txt', <int>[1]),
        ('a.txt', <int>[2]),
      ], _malformedError(contains('duplicate')));
    }
  });

  test('restore 准入与 replaceExisting：非空拒绝、空目录放行、完整替换旧库无残留', () async {
    final Directory root = _temp();
    final Directory sourceVault = Directory('${root.path}/source_vault')
      ..createSync();
    _put(
      sourceVault,
      'vault.meta',
      utf8.encode('{"schema":1,"vault_id":"new"}'),
    );
    _put(sourceVault, 'index.enc', _pattern(512, 3));
    _put(sourceVault, 'objects/ent-new.cbox', _pattern(2048, 7));
    _put(sourceVault, 'thumbs/ent-new.cbox', _pattern(300, 9));
    final Map<String, String> expected = _tree(sourceVault);
    final int expectedData = expected.values.fold(
      0,
      (int sum, String b64) => sum + base64Decode(b64).length,
    );
    final File backup = File('${root.path}/v.cbbx');
    final BackupSummary summary = await createBackup(
      vaultDir: sourceVault,
      output: backup,
    );
    expect(summary.dataBytes, expectedData);

    // 非空目录：默认与显式 replaceExisting=false 都拒绝，原内容保持不变。
    final Directory nonEmpty = Directory('${root.path}/nonempty_vault')
      ..createSync();
    _put(nonEmpty, 'keep.txt', utf8.encode('旧数据'));
    _put(nonEmpty, 'objects/keep.cbox', _pattern(50, 5));
    final Map<String, String> oldTree = _tree(nonEmpty);
    await expectLater(
      restoreBackup(backup: backup, vaultDir: nonEmpty),
      throwsA(
        isA<BackupRestoreException>().having(
          (BackupRestoreException e) => e.message,
          'message',
          contains('not empty'),
        ),
      ),
    );
    expect(_tree(nonEmpty), oldTree);
    await expectLater(
      restoreBackup(backup: backup, vaultDir: nonEmpty, replaceExisting: false),
      throwsA(isA<BackupRestoreException>()),
    );
    expect(_tree(nonEmpty), oldTree);
    expect(_leftovers(root), isEmpty);

    // 不存在的目标（父目录也不存在）→ 成功。
    final Directory missingTarget = Directory('${root.path}/not_yet/vault');
    final RestoreResult r1 = await restoreBackup(
      backup: backup,
      vaultDir: missingTarget,
    );
    expect(r1.fileCount, summary.fileCount);
    expect(r1.dataBytes, summary.dataBytes);
    expect(r1.backupBytes, summary.backupBytes);
    expect(_tree(missingTarget), expected);

    // 已经存在的空目录 → 成功。
    final Directory emptyExisting = Directory('${root.path}/empty_existing')
      ..createSync();
    final RestoreResult r2 = await restoreBackup(
      backup: backup,
      vaultDir: emptyExisting,
    );
    expect(r2.fileCount, summary.fileCount);
    expect(_tree(emptyExisting), expected);
    expect(_leftovers(root), isEmpty);

    // 目标是普通文件 → 拒绝，文件原样保留。
    final File asFile = _put(root, 'not_a_dir', <int>[1, 2, 3]);
    await expectLater(
      restoreBackup(
        backup: backup,
        vaultDir: Directory(asFile.path),
        replaceExisting: true,
      ),
      throwsA(
        isA<BackupRestoreException>().having(
          (BackupRestoreException e) => e.message,
          'message',
          contains('not a directory'),
        ),
      ),
    );
    expect(asFile.readAsBytesSync(), <int>[1, 2, 3]);
    expect(_leftovers(root), isEmpty);

    // replaceExisting=true 替换非空旧库：旧文件 / 旧对象不残留，内容完全等于备份。
    final RestoreResult r3 = await restoreBackup(
      backup: backup,
      vaultDir: nonEmpty,
      replaceExisting: true,
    );
    expect(r3.fileCount, summary.fileCount);
    expect(r3.dataBytes, summary.dataBytes);
    expect(_tree(nonEmpty), expected);
    expect(_tree(nonEmpty).containsKey('keep.txt'), false);
    expect(_tree(nonEmpty).containsKey('objects/keep.cbox'), false);
    expect(_leftovers(root), isEmpty);

    // replaceExisting=true 且目标不存在 → 正常恢复。
    final Directory replaceMissing = Directory(
      '${root.path}/replace_missing/vault',
    );
    final RestoreResult r4 = await restoreBackup(
      backup: backup,
      vaultDir: replaceMissing,
      replaceExisting: true,
    );
    expect(r4.fileCount, summary.fileCount);
    expect(_tree(replaceMissing), expected);
    expect(_leftovers(root), isEmpty);
    // 备份源库未被恢复动作改动。
    expect(_tree(sourceVault), expected);
  });

  test('解包阶段失败也不破坏旧库：超长文件名触发 IO 失败后回滚并清理暂存', () async {
    final Directory root = _temp();
    final Directory oldVault = Directory('${root.path}/vault')..createSync();
    _put(oldVault, 'vault.meta', utf8.encode('old-meta'));
    _put(oldVault, 'objects/old.cbox', _pattern(128, 5));
    final Map<String, String> before = _tree(oldVault);
    final String longName = _repeat('x', 300);

    // 判断当前文件系统是否真的拒绝 300 字符的文件名（NTFS / ext4 / APFS 通常上限 255）。
    bool rejectsLongName = true;
    try {
      final File probe = File('${root.path}/${_repeat('p', 300)}.txt');
      probe.writeAsStringSync('x');
      probe.deleteSync();
      rejectsLongName = false;
    } on FileSystemException {
      rejectsLongName = true;
    }
    expect(
      rejectsLongName,
      true,
      reason: '常规文件系统应拒绝 300 字符的单段文件名；若为特殊文件系统，请检查本用例前提',
    );

    final File bad = File('${root.path}/long_name.cbbx')
      ..writeAsBytesSync(
        _manualCbbx(<(String, List<int>)>[
          ('vault.meta', utf8.encode('new-meta')),
          ('objects/$longName.cbox', _pattern(100, 7)),
        ]),
        flush: true,
      );
    // 路径结构本身合法：verify 通过；失败发生在写入暂存目录时（说明已先完整校验）。
    final BackupSummary verified = await verifyBackup(bad);
    expect(verified.fileCount, 2);
    await expectLater(
      restoreBackup(backup: bad, vaultDir: oldVault, replaceExisting: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(_tree(oldVault), before);
    expect(_leftovers(root), isEmpty);
    // 同一份备份恢复到全新目标同样失败且不留下半成品目标。
    final Directory fresh = Directory('${root.path}/fresh_vault');
    await expectLater(
      restoreBackup(backup: bad, vaultDir: fresh),
      throwsA(isA<FileSystemException>()),
    );
    expect(fresh.existsSync(), false);
    expect(_leftovers(root), isEmpty);
  });

  test(
    'onProgress：create / restore 单调不减、total 恒定、起点 0 终点 total；小分块多段上报',
    () async {
      final Directory root = _temp();
      final Directory vault = Directory('${root.path}/vault')..createSync();
      final Map<String, List<int>> files = <String, List<int>>{
        'vault.meta': _pattern(11, 1),
        'objects/a.cbox': _pattern(1000, 2),
        'objects/b.cbox': _pattern(5000, 3),
        'objects/c.cbox': _pattern(64, 4),
        'thumbs/t.cbox': _pattern(3000, 5),
        'zero.bin': <int>[],
      };
      files.forEach((String rel, List<int> data) => _put(vault, rel, data));
      final int total = files.values.fold(
        0,
        (int sum, List<int> b) => sum + b.length,
      );
      final BackupService service = BackupService(chunkSize: 256);
      final File backup = File('${root.path}/progress.cbbx');
      final List<(int, int)> createEvents = <(int, int)>[];
      final BackupSummary summary = await service.createBackup(
        vaultDir: vault,
        output: backup,
        onProgress: (int done, int nextTotal) =>
            createEvents.add((done, nextTotal)),
      );
      expect(summary.dataBytes, total);
      _expectProgress(createEvents, total, minEvents: 10);
      final int expectedChunkEvents = files.values
          .where((List<int> b) => b.isNotEmpty)
          .fold(0, (int sum, List<int> b) => sum + (b.length + 255) ~/ 256);
      expect(createEvents.length, 1 + expectedChunkEvents);

      final List<(int, int)> restoreEvents = <(int, int)>[];
      final RestoreResult result = await service.restoreBackup(
        backup: backup,
        vaultDir: Directory('${root.path}/restored'),
        onProgress: (int done, int nextTotal) =>
            restoreEvents.add((done, nextTotal)),
      );
      expect(result.dataBytes, total);
      _expectProgress(restoreEvents, total, minEvents: 10);
      expect(restoreEvents.length, 1 + expectedChunkEvents);
      expect(restoreEvents, createEvents);

      final List<(int, int)> verifyEvents = <(int, int)>[];
      final BackupSummary verified = await service.verifyBackup(
        backup,
        onProgress: (int done, int nextTotal) =>
            verifyEvents.add((done, nextTotal)),
      );
      expect(verified.dataBytes, total);
      expect(verifyEvents.first, (0, total));
      expect(verifyEvents.last, (total, total));
      int lastDone = -1;
      for (final (int done, int nextTotal) in verifyEvents) {
        expect(nextTotal, total);
        expect(done, greaterThanOrEqualTo(lastDone));
        lastDone = done;
      }
    },
  );

  test('12 MiB 大文件：64 KiB 分块流式往返、进度多段、耗时与 RSS 冒烟合理', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    const int blockSize = 64 * 1024;
    const int blockCount = 192; // 12 MiB
    const int bigSize = blockSize * blockCount;
    final File bigFile = File('${vault.path}/objects/ent-big.cbox');
    bigFile.parent.createSync(recursive: true);
    final Uint8List block = Uint8List(blockSize);
    final RandomAccessFile writer = bigFile.openSync(mode: FileMode.write);
    try {
      for (int b = 0; b < blockCount; b++) {
        for (int i = 0; i < blockSize; i++) {
          block[i] = (i * 31 + b * 7 + (i >> 8)) & 0xff;
        }
        writer.writeFromSync(block);
      }
    } finally {
      writer.closeSync();
    }
    expect(bigFile.lengthSync(), bigSize);
    final File metaFile = _put(
      vault,
      'vault.meta',
      utf8.encode('{"schema":1}'),
    );
    final int totalData = bigSize + metaFile.lengthSync();
    final int rssBefore = ProcessInfo.currentRss;
    final BackupService service = BackupService(chunkSize: blockSize);
    final File backup = File('${root.path}/big.cbbx');
    final List<(int, int)> pc = <(int, int)>[];
    final List<(int, int)> pr = <(int, int)>[];
    final Stopwatch watch = Stopwatch()..start();
    final BackupSummary summary = await service.createBackup(
      vaultDir: vault,
      output: backup,
      onProgress: (int done, int nextTotal) => pc.add((done, nextTotal)),
    );
    final Directory restored = Directory('${root.path}/restored');
    final RestoreResult result = await service.restoreBackup(
      backup: backup,
      vaultDir: restored,
      onProgress: (int done, int nextTotal) => pr.add((done, nextTotal)),
    );
    watch.stop();
    final int rssAfter = ProcessInfo.currentRss;

    expect(summary.fileCount, 2);
    expect(summary.dataBytes, totalData);
    expect(summary.backupBytes, backup.lengthSync());
    expect(result.fileCount, 2);
    expect(result.dataBytes, totalData);
    // 12 MiB / 64 KiB = 192 块 + 12B 的 vault.meta 一块 + 开头 (0,total) = 194 次回调。
    _expectProgress(pc, totalData, minEvents: 190);
    _expectProgress(pr, totalData, minEvents: 190);
    expect(pc.length, 1 + blockCount + 1);
    expect(pr.length, 1 + blockCount + 1);
    expect(
      _sameFileBytes(bigFile, File('${restored.path}/objects/ent-big.cbox')),
      true,
    );
    expect(
      File('${restored.path}/vault.meta').readAsStringSync(),
      '{"schema":1}',
    );
    expect(_entities(restored), <String, String>{
      'objects': 'd',
      'objects/ent-big.cbox': 'f',
      'vault.meta': 'f',
    });
    expect(File('${restored.path}/objects/ent-big.cbox').lengthSync(), bigSize);
    expect(_leftovers(root), isEmpty);
    // 流式内存 / 耗时冒烟（极宽松阈值，避免慢机器抖动；不是 8GB 测试）。
    expect(watch.elapsed, lessThan(const Duration(seconds: 60)));
    expect(rssAfter - rssBefore, lessThan(128 * 1024 * 1024));
  });

  test('createBackup 覆盖已有输出文件、拒绝 vault 内输出 / 不存在的 vault', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    _put(vault, 'a.txt', ascii.encode('one'));
    final File out = File('${root.path}/same.cbbx');
    out.writeAsStringSync('不是合法备份的旧内容');
    final BackupSummary s1 = await createBackup(vaultDir: vault, output: out);
    expect(s1.fileCount, 1);
    expect(
      out.readAsBytesSync(),
      _manualCbbx(<(String, List<int>)>[('a.txt', ascii.encode('one'))]),
    );
    expect(File('${out.path}.tmp').existsSync(), false);

    _put(vault, 'b.txt', ascii.encode('two'));
    final BackupSummary s2 = await createBackup(vaultDir: vault, output: out);
    expect(s2.fileCount, 2);
    expect((await readBackupInfo(out)).fileCount, 2);
    expect(
      out.readAsBytesSync(),
      _manualCbbx(<(String, List<int>)>[
        ('a.txt', ascii.encode('one')),
        ('b.txt', ascii.encode('two')),
      ]),
    );
    expect(File('${out.path}.tmp').existsSync(), false);

    // 输出位于 vault 内 → 拒绝，不写入、不改动 vault。
    final Map<String, String> before = _tree(vault);
    await expectLater(
      createBackup(vaultDir: vault, output: File('${vault.path}/backup.cbbx')),
      throwsA(
        isA<BackupException>().having(
          (BackupException e) => e.message,
          'message',
          contains('outside the vault'),
        ),
      ),
    );
    expect(_tree(vault), before);
    expect(File('${vault.path}/backup.cbbx').existsSync(), false);

    // vault 不存在 / 是文件 → BackupException。
    await expectLater(
      createBackup(
        vaultDir: Directory('${root.path}/missing_vault'),
        output: File('${root.path}/x.cbbx'),
      ),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      createBackup(
        vaultDir: Directory(out.path),
        output: File('${root.path}/y.cbbx'),
      ),
      throwsA(isA<BackupException>()),
    );
    expect(File('${root.path}/x.cbbx').existsSync(), false);
    expect(File('${root.path}/y.cbbx').existsSync(), false);
  });

  test('unboundMeta 内嵌：vault.meta entry 被解绑 meta 字节替换，其余 entry 与容器格式不变', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    _put(vault, 'vault.meta', utf8.encode('{"schema":2,"hardware_slot":{"v":1}}'));
    _put(vault, 'index.enc', _pattern(64, 1));
    _put(vault, 'objects/aa/bb.cbox', _pattern(300, 2));
    // 「硬件解绑」变体 meta：无 hardware_slot、v1 兼容密码槽（只由主密码保护）。
    final Uint8List unbound = Uint8List.fromList(
      utf8.encode(
        '{"schema":1,"vault_id":"v-0123456789abcdef",'
        '"password_slot":{"nonce":"00","ct":"11"}}',
      ),
    );
    final File out = File('${root.path}/unbound.cbbx');

    final BackupSummary s = await createBackup(
      vaultDir: vault,
      output: out,
      unboundMeta: unbound,
    );
    // 账目按覆盖后字节计算（unbound.length 替换原 vault.meta 长度）。
    final int totalData = unbound.length + 64 + 300;
    expect(s.fileCount, 3);
    expect(s.dataBytes, totalData);
    expect(s.backupBytes, out.lengthSync());
    final BackupSummary verified = await verifyBackup(out);
    expect(verified.fileCount, 3);
    expect(verified.dataBytes, totalData);

    // 字节对照：vault.meta entry 是覆盖字节，其余 entry 原样（CBBX 格式不变）。
    expect(
      out.readAsBytesSync(),
      _manualCbbx(<(String, List<int>)>[
        ('index.enc', _pattern(64, 1)),
        ('objects/aa/bb.cbox', _pattern(300, 2)),
        ('vault.meta', unbound),
      ]),
    );

    // 恢复按字节还原：vault.meta 是解绑 meta（恢复端不感知差异），其余原样。
    final Directory restored = Directory('${root.path}/restored');
    final RestoreResult r = await restoreBackup(backup: out, vaultDir: restored);
    expect(r.fileCount, 3);
    expect(r.dataBytes, totalData);
    expect(File('${restored.path}/vault.meta').readAsBytesSync(), unbound);
    expect(
      _sameFileBytes(
        File('${vault.path}/index.enc'),
        File('${restored.path}/index.enc'),
      ),
      true,
    );
    expect(
      _sameFileBytes(
        File('${vault.path}/objects/aa/bb.cbox'),
        File('${restored.path}/objects/aa/bb.cbox'),
      ),
      true,
    );
    // 备份过程绝不动磁盘上的原 vault.meta（只换内嵌副本）。
    expect(
      File('${vault.path}/vault.meta').readAsStringSync(),
      contains('hardware_slot'),
    );
    expect(_leftovers(root), isEmpty);
  });

  test('unboundMeta：空数组拒绝不写备份；无 vault.meta 时补条目；省略时旧行为（原字节备份）', () async {
    final Directory root = _temp();
    final Directory vault = Directory('${root.path}/vault')..createSync();
    _put(vault, 'a.txt', ascii.encode('one'));
    final File out = File('${root.path}/u.cbbx');

    // 空覆盖字节 → 拒绝，半成品不落地。
    await expectLater(
      createBackup(vaultDir: vault, output: out, unboundMeta: Uint8List(0)),
      throwsA(isA<BackupException>()),
    );
    expect(out.existsSync(), false);
    expect(File('${out.path}.tmp').existsSync(), false);

    // vault 里没有 vault.meta：按字典序补一个 entry。
    final Uint8List unbound = Uint8List.fromList(utf8.encode('{"schema":1}'));
    final BackupSummary s = await createBackup(
      vaultDir: vault,
      output: out,
      unboundMeta: unbound,
    );
    expect(s.fileCount, 2);
    expect(
      out.readAsBytesSync(),
      _manualCbbx(<(String, List<int>)>[
        ('a.txt', ascii.encode('one')),
        ('vault.meta', unbound),
      ]),
    );

    // 省略 unboundMeta → 旧行为：vault.meta 按磁盘原字节备份。
    _put(vault, 'vault.meta', utf8.encode('{"schema":2}'));
    final File out2 = File('${root.path}/plain.cbbx');
    final BackupSummary s2 = await createBackup(vaultDir: vault, output: out2);
    expect(s2.fileCount, 2);
    expect(
      out2.readAsBytesSync(),
      _manualCbbx(<(String, List<int>)>[
        ('a.txt', ascii.encode('one')),
        ('vault.meta', utf8.encode('{"schema":2}')),
      ]),
    );
  });
}
