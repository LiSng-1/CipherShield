import 'dart:io';

import 'package:cipher_shield/security/security_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sec_log_test_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('append → readRecent 顺序与内容、count 统计', () async {
    await SecurityLog.append('op_import', detail: '成功 2', supportDir: dir);
    await SecurityLog.append('unlock_failed', detail: '', supportDir: dir);
    final List<SecurityIncident> all = await SecurityLog.readRecent(
      supportDir: dir,
    );
    expect(all.length, 2);
    expect(all.first.type, 'op_import');
    expect(all.first.detail, '成功 2');
    expect(all.last.type, 'unlock_failed');
    expect(await SecurityLog.count(supportDir: dir), 2);
  });

  test('readRecent 超出 limit 时保留最新的', () async {
    for (int i = 0; i < 5; i++) {
      await SecurityLog.append('op_import', detail: '$i', supportDir: dir);
    }
    final List<SecurityIncident> recent = await SecurityLog.readRecent(
      limit: 2,
      supportDir: dir,
    );
    expect(recent.length, 2);
    expect(recent.last.detail, '4');
  });

  test('clear 清空历史并留一条清除审计记录', () async {
    await SecurityLog.append('op_import', detail: 'x', supportDir: dir);
    await SecurityLog.append('unlock_failed', detail: '', supportDir: dir);
    final int removed = await SecurityLog.clear(supportDir: dir);
    expect(removed, 2);
    final List<SecurityIncident> after = await SecurityLog.readRecent(
      supportDir: dir,
    );
    expect(after.length, 1);
    expect(after.single.type, 'op_log_cleared');
    expect(after.single.detail, contains('2'));
  });

  test('clear 空日志幂等（仍留审计记录）', () async {
    final int removed = await SecurityLog.clear(supportDir: dir);
    expect(removed, 0);
    expect(await SecurityLog.count(supportDir: dir), 1);
    // 再次 clear：删掉 1 条审计后仍留 1 条新审计。
    expect(await SecurityLog.clear(supportDir: dir), 1);
    expect(await SecurityLog.count(supportDir: dir), 1);
  });

  test('损坏行跳过不影响其余记录', () async {
    await SecurityLog.append('op_import', detail: 'ok', supportDir: dir);
    final File f = File('${dir.path}/incidents.jsonl');
    await f.writeAsString('not-json\n', mode: FileMode.append);
    await SecurityLog.append('unlock_failed', detail: '', supportDir: dir);
    final List<SecurityIncident> all = await SecurityLog.readRecent(
      supportDir: dir,
    );
    expect(all.map((SecurityIncident e) => e.type), <String>[
      'op_import',
      'unlock_failed',
    ]);
  });
}
