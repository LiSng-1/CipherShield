import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/security/account_deletion.dart';
import 'package:cipher_shield/security/secure_erase.dart';
import 'package:flutter_test/flutter_test.dart';

void _u16(BytesBuilder b, int v) {
  b.addByte((v >> 8) & 0xff);
  b.addByte(v & 0xff);
}

void _u32(BytesBuilder b, int v) {
  for (int s = 24; s >= 0; s -= 8) {
    b.addByte((v >> s) & 0xff);
  }
}

void _u64(BytesBuilder b, int v) {
  for (int s = 56; s >= 0; s -= 8) {
    b.addByte((v >> s) & 0xff);
  }
}

Uint8List _cbbx(List<(String, List<int>)> entries) {
  final BytesBuilder b = BytesBuilder();
  b.add(ascii.encode('CBBX'));
  _u16(b, 1);
  _u32(b, entries.length);
  _u64(b, entries.fold<int>(0, (s, e) => s + e.$2.length));
  for (final (String path, List<int> data) in entries) {
    final List<int> pb = utf8.encode(path);
    _u16(b, pb.length);
    _u64(b, data.length);
    b.add(pb);
    b.add(data);
  }
  return b.toBytes();
}

void main() {
  test('SecureErase.overwriteOnly：最后一遍为零，byte 数准确', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_erase_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File f = File('${dir.path}/a.cbox');
    f.writeAsBytesSync(List<int>.filled(40000, 0x5a));
    final SecureEraseResult r = await SecureErase.overwriteOnly(
      f,
      passes: 2,
      chunkBytes: 4096,
    );
    expect(r.ok, isTrue);
    expect(r.bytes, 40000 * 2);
    final Uint8List after = f.readAsBytesSync();
    expect(after.length, 40000);
    expect(after.every((b) => b == 0), isTrue);
  });

  test('SecureErase.overwriteRange：仅目标区被随机覆写，前后完好', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_range_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File f = File('${dir.path}/a.bin');
    f.writeAsBytesSync(List<int>.generate(200, (i) => i));
    expect(await SecureErase.overwriteRange(f, 50, 60), isTrue);
    final Uint8List after = f.readAsBytesSync();
    expect(after.sublist(0, 50), List<int>.generate(50, (i) => i));
    expect(after.sublist(110), List<int>.generate(90, (i) => 110 + i));
    expect(after.sublist(50, 110).toSet().length, greaterThan(1));
  });

  test('SecureErase.eraseFile：三遍覆写 → truncate → 删除，回调次数正确', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_erase_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final File f = File('${dir.path}/b.cbox');
    f.writeAsBytesSync(List<int>.filled(1000, 7));
    final List<int> passes = <int>[];
    final SecureEraseResult r = await SecureErase.eraseFile(
      f,
      onPass: (p, _) => passes.add(p),
    );
    expect(r.ok, isTrue);
    expect(passes, <int>[1, 2, 3]);
    expect(await f.exists(), isFalse);
  });

  test('AccountDeletion：先毁真实库/诱饵库/备份内嵌 key 材料，再全量覆写并清日志', () async {
    final Directory support = Directory.systemTemp.createTempSync(
      'cbx_delete_support_',
    );
    addTearDown(() {
      if (support.existsSync()) support.deleteSync(recursive: true);
    });
    Directory('${support.path}/vault').createSync();
    Directory('${support.path}/vault_decoy').createSync();
    Directory('${support.path}/backups').createSync();
    Directory('${support.path}/security').createSync();
    File('${support.path}/vault/vault.meta')
        .writeAsStringSync('{"vault_id":"v-secret-main"}');
    File('${support.path}/vault/index.enc')
        .writeAsBytesSync(List<int>.filled(128, 0x33));
    File('${support.path}/vault/objects/a.cbox').createSync(recursive: true);
    File('${support.path}/vault_decoy/vault.meta')
        .writeAsStringSync('{"vault_id":"v-secret-decoy"}');
    final String backupPath = '${support.path}/backups/20261220.cbbx';
    final Uint8List backup = _cbbx(<(String, List<int>)>[
      ('objects/a.cbox', List<int>.filled(300, 0x44)),
      ('vault.meta', utf8.encode('{"vault_id":"v-secret-backup"}')),
      ('index.enc', List<int>.filled(64, 0x55)),
    ]);
    File(backupPath).writeAsBytesSync(backup);
    File('${support.path}/settings.json')
        .writeAsStringSync('{"themeMode":"light"}');
    File('${support.path}/security/incidents.jsonl').writeAsStringSync('{}\n');

    await AccountDeletion.beginKeyShred(support);
    // 第一阶段后：真实/诱饵 meta/index 已删除；备份还在，但内嵌 vault.meta 已被随机覆写。
    expect(File('${support.path}/vault/vault.meta').existsSync(), isFalse);
    expect(File('${support.path}/vault/index.enc').existsSync(), isFalse);
    expect(
      File('${support.path}/vault_decoy/vault.meta').existsSync(),
      isFalse,
    );
    expect(File(backupPath).existsSync(), isTrue);
    final String backupText = latin1.decode(File(backupPath).readAsBytesSync());
    expect(backupText.contains('v-secret-backup'), isFalse);
    expect(await AccountDeletion.isPending(support), isTrue);

    // 第二阶段：除日志外全部覆写删除，目录清空，日志清除。
    final SecureEraseResult w = await AccountDeletion.wipeEverything(
      support,
      passes: 2,
    );
    expect(w.failures, isEmpty);
    expect(Directory('${support.path}/vault').existsSync(), isFalse);
    expect(Directory('${support.path}/backups').existsSync(), isFalse);
    expect(File('${support.path}/settings.json').existsSync(), isFalse);
    expect(
      File('${support.path}/security/incidents.jsonl').existsSync(),
      isFalse,
    );
    expect(File(backupPath).existsSync(), isFalse);
    expect(await AccountDeletion.isPending(support), isFalse);
  });
}
