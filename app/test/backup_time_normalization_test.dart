import 'dart:io';

import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/file_security_audit.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/security_assessment.dart';
import 'package:cipher_shield/security/security_score.dart';
import 'package:flutter_test/flutter_test.dart';

/// 备份时间单位回归：`backup_page` 把 `lastBackupAt` 写成毫秒，
/// 审计按秒计算；未归一化会让备份年龄恒为 0 天、评分恒满分。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('normalizeBackupAtSeconds：旧秒值原样，新毫秒值除以 1000，0/负数保持未备份语义', () {
    expect(normalizeBackupAtSeconds(1700000000), 1700000000);
    expect(normalizeBackupAtSeconds(1700000000123), 1700000000);
    expect(normalizeBackupAtSeconds(1000000000000), 1000000000);
    expect(normalizeBackupAtSeconds(999999999999), 999999999999);
    expect(normalizeBackupAtSeconds(0), 0);
    expect(normalizeBackupAtSeconds(-5), -5);
  });

  test('FileSecurityAudit：秒/毫秒 lastBackupAt 得到相同备份天数；未来时间钳制为 0 天', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_backup_time_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    Directory('${dir.path}/objects').createSync();
    Directory('${dir.path}/thumbs').createSync();
    File('${dir.path}/vault.meta').writeAsStringSync('{}');
    File('${dir.path}/index.enc').writeAsBytesSync(<int>[1, 2]);

    // 固定 UTC 时刻避免本地时区/DST 影响。
    final int now = DateTime.utc(2026, 12, 21, 12).millisecondsSinceEpoch;
    final int nowSec = now ~/ 1000;
    Future<FileSecurityAudit> auditWith(int backupAt) =>
        FileSecurityAudit.audit(
          vaultDir: dir.path,
          entries: const <Entry>[],
          libraryLoaded: true,
          lastBackupAtSeconds: backupAt,
          nowMs: now,
        );

    expect((await auditWith(nowSec - 10 * 86400)).backupAgeDays, 10);
    expect(
      (await auditWith((nowSec - 10 * 86400) * 1000 + 999)).backupAgeDays,
      10,
      reason: '毫秒值先归一化为秒再计算天数（不能约等于 0 天）',
    );
    expect((await auditWith(nowSec - 40 * 86400)).backupAgeDays, 40);
    expect(
      (await auditWith((nowSec - 40 * 86400) * 1000)).backupAgeDays,
      40,
    );
    // 未来时间（时钟回拨/手动改时间）钳制为 0 天，不出现负天数。
    expect((await auditWith(nowSec + 5 * 86400)).backupAgeDays, 0);
    expect((await auditWith((nowSec + 5 * 86400) * 1000)).backupAgeDays, 0);
    // 从未备份保持 -1。
    expect((await auditWith(0)).backupAgeDays, -1);
  });

  test('assessSecurity：settings.lastBackupAt 毫秒值归一化后评分不再满分', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_assess_ts_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    File('${dir.path}/vault.meta').writeAsStringSync('{}');
    File('${dir.path}/index.enc').writeAsBytesSync(<int>[1, 2]);
    final int now = DateTime.now().millisecondsSinceEpoch;

    Future<SecurityScoreResult> assess(int lastBackupAt) {
      final AppSettings settings = AppSettings()..lastBackupAt = lastBackupAt;
      return assessSecurity(
        settings: settings,
        vault: const VaultState(phase: VaultPhase.unlocked, metaJson: '{}'),
        library: const LibraryState(loaded: true),
        vaultDir: dir.path,
        nowMs: now,
      );
    }

    // 10 天前备份：毫秒（backup_page 当前语义）与秒（旧数据）都应得到 10 天。
    final SecurityScoreResult ms = await assess(now - 10 * 86400000);
    expect(ms.fileAudit.available, isTrue);
    expect(ms.fileAudit.backupAgeDays, 10);
    final SecurityScoreResult sec = await assess((now - 10 * 86400000) ~/ 1000);
    expect(sec.fileAudit.backupAgeDays, 10);

    final SecurityScoreItem backupItemMs = ms.allItems.firstWhere(
      (SecurityScoreItem i) => i.id == 'file.backup',
    );
    expect(backupItemMs.earned, lessThan(backupItemMs.max),
        reason: '10 天前备份不应拿满备份时效分');

    // 未来时间钳制为 0 天。
    expect((await assess(now + 5 * 86400000)).fileAudit.backupAgeDays, 0);
    expect((await assess(now + 5 * 86400 * 1000)).fileAudit.backupAgeDays, 0);
  });
}
