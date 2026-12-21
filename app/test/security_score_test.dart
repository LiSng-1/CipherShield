import 'dart:io';

import 'package:cipher_shield/bridge/security_posture_bridge.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/file_security_audit.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:cipher_shield/security/security_score.dart';
import 'package:flutter_test/flutter_test.dart';

Entry _entry(String id, {String? thumbRef}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: '$id.jpg',
  plainSize: 100,
  plainSha256: 'sha-$id',
  takenAt: 1,
  importedAt: 1,
  objSalt: '',
  thumbRef: thumbRef,
);

AppSettings _hardenedSettings() => AppSettings()
  ..screenshotProtection = true
  ..proximityGuardEnabled = true
  ..autoLockSeconds = 15
  ..instantLockOnBackground = true
  ..blurPreviews = true
  ..imeAutoSwitch = true
  ..stripExifOnExport = true;

VaultState _vaultWithDuress() => const VaultState(
  phase: VaultPhase.unlocked,
  metaJson: '{"duress":{"verifier":"x"}}',
);

DevicePosture _cleanDevice() => const DevicePosture(
  sdkInt: 37,
  manufacturer: 'Xiaomi',
  model: '24129PN74C',
  securityPatch: '2026-12-01',
  deviceSecure: true,
  storageEncrypted: true,
  encryptionStatus: 5,
  adbEnabled: false,
  developerOptionsEnabled: false,
  rootSuspected: false,
  available: true,
);

FileSecurityAudit _cleanFile() => const FileSecurityAudit(
  available: true,
  activeEntries: 2,
  recycledEntries: 0,
  thumbRefCount: 2,
  objectFiles: 2,
  missingObjects: 0,
  orphanObjects: 0,
  nonCipherObjects: 0,
  thumbFiles: 2,
  missingThumbs: 0,
  orphanThumbs: 0,
  nonCipherThumbs: 0,
  plaintextFiles: 0,
  tempFiles: 0,
  metaPresent: true,
  indexPresent: true,
  backupAgeDays: 2,
);

void main() {
  group('SecurityScore 评分', () {
    test('全部推荐项 → 100 分「安全」', () {
      final SecurityScoreResult r = computeSecurityScore(
        settings: _hardenedSettings(),
        vault: _vaultWithDuress(),
        posture: _cleanDevice(),
        file: _cleanFile(),
      );
      expect(r.total, 100);
      expect(r.grade, 'excellent');
      expect(r.gradeLabel, '安全');
      expect(r.sections.map((s) => s.earned), <int>[40, 30, 30]);
      expect(r.suggestions, isEmpty);
    });

    test('设备/App/文件扣分项确实进入总分与建议', () {
      final DevicePosture risky = const DevicePosture(
        sdkInt: 37,
        deviceSecure: false,
        storageEncrypted: true,
        adbEnabled: true,
        developerOptionsEnabled: true,
        rootSuspected: true,
        available: true,
      );
      final FileSecurityAudit badFile = const FileSecurityAudit(
        available: true,
        activeEntries: 2,
        objectFiles: 2,
        missingObjects: 1,
        nonCipherObjects: 1,
        plaintextFiles: 1,
        tempFiles: 1,
        metaPresent: true,
        indexPresent: true,
        backupAgeDays: -1,
      );
      final SecurityScoreResult r = computeSecurityScore(
        settings: AppSettings(), // 默认：自动锁定 30s、关闭立即锁定/模糊等
        vault: const VaultState(phase: VaultPhase.unlocked, metaJson: '{}'),
        posture: risky,
        file: badFile,
      );
      expect(r.sections[0].earned, 8 + 2); // 仅加密 + 开发者选项保留 2 分
      expect(r.sections[1].earned, lessThan(30));
      expect(r.sections[2].earned, lessThan(30));
      expect(r.total, lessThan(75));
      expect(r.suggestions, isNotEmpty);
      expect(
        r.suggestions.map((i) => i.id),
        containsAll(<String>[
          'device.lock',
          'device.root',
          'app.instantLock',
          'file.structure',
        ]),
      );
    });

    test('设备姿态/目录不可读时不给安全分，并标记 info', () {
      final SecurityScoreResult r = computeSecurityScore(
        settings: _hardenedSettings(),
        vault: _vaultWithDuress(),
        posture: DevicePosture.empty,
        file: FileSecurityAudit.unavailable,
      );
      expect(r.sections[0].earned, 0);
      expect(r.sections[2].earned, 0);
      final List<SecurityScoreItem> deviceItems = r.sections[0].items;
      expect(
        deviceItems.every((i) => i.status == SecurityItemStatus.info),
        isTrue,
      );
      expect(r.fileAudit.available, isFalse);
      expect(r.total, lessThan(60));
    });
  });

  test('FileSecurityAudit 扫描：缺失/孤儿/非密文/明文/临时/备份时效', () async {
    final Directory dir = Directory.systemTemp.createTempSync('cbx_sec_audit_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    Directory('${dir.path}/objects').createSync();
    Directory('${dir.path}/thumbs').createSync();
    File('${dir.path}/vault.meta').writeAsStringSync('{}');
    File('${dir.path}/index.enc').writeAsBytesSync(<int>[1, 2, 3]);
    File('${dir.path}/objects/a.cbox').writeAsBytesSync(<int>[1]);
    File('${dir.path}/objects/orphan.cbox').writeAsBytesSync(<int>[1]);
    File('${dir.path}/objects/leak.jpg').writeAsBytesSync(<int>[1]);
    File('${dir.path}/thumbs/a.cbox').writeAsBytesSync(<int>[1]);
    File('${dir.path}/leftover.tmp').writeAsBytesSync(<int>[1]);
    final int now = DateTime.now().millisecondsSinceEpoch;
    final FileSecurityAudit a = await FileSecurityAudit.audit(
      vaultDir: dir.path,
      entries: <Entry>[
        _entry('a', thumbRef: 'a'),
        _entry('b', thumbRef: 'b'),
      ],
      libraryLoaded: true,
      lastBackupAtSeconds: (now ~/ 1000) - 3 * 86400,
      nowMs: now,
    );
    expect(a.available, isTrue);
    expect(a.activeEntries, 2);
    expect(a.objectFiles, 3);
    expect(a.missingObjects, 1);
    expect(a.orphanObjects, 1);
    expect(a.nonCipherObjects, 1);
    expect(a.thumbFiles, 1);
    expect(a.missingThumbs, 1);
    expect(a.orphanThumbs, 0);
    expect(a.plaintextFiles, 1);
    expect(a.tempFiles, 1);
    expect(a.metaPresent, isTrue);
    expect(a.indexPresent, isTrue);
    expect(a.backupAgeDays, 3);
    expect(a.noPlaintextLeak, isFalse);
    expect(a.structureClean, isFalse);
  });
}
