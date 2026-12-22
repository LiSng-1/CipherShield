import '../bridge/security_posture_bridge.dart';
import '../data/app_settings.dart';
import '../data/file_security_audit.dart';
import '../data/vault_controller.dart';
import '../l10n/l10n.dart';

enum SecurityItemStatus { good, warn, bad, info }

class SecurityScoreItem {
  const SecurityScoreItem({
    required this.id,
    required this.title,
    required this.detail,
    required this.earned,
    required this.max,
    required this.status,
    this.suggestion,
  });

  final String id;
  final String title;
  final String detail;
  final int earned;
  final int max;
  final SecurityItemStatus status;
  final String? suggestion;
}

class SecurityScoreSection {
  const SecurityScoreSection({
    required this.id,
    required this.title,
    required this.items,
  });

  final String id;
  final String title;
  final List<SecurityScoreItem> items;

  int get earned => items.fold<int>(0, (s, i) => s + i.earned);
  int get max => items.fold<int>(0, (s, i) => s + i.max);
}

class SecurityScoreResult {
  const SecurityScoreResult({
    required this.total,
    required this.grade,
    required this.gradeLabel,
    required this.sections,
    required this.devicePosture,
    required this.fileAudit,
  });

  final int total;
  final String grade; // excellent / good / attention / risk
  final String gradeLabel;
  final List<SecurityScoreSection> sections;
  final DevicePosture devicePosture;
  final FileSecurityAudit fileAudit;

  List<SecurityScoreItem> get allItems => <SecurityScoreItem>[
    for (final SecurityScoreSection s in sections) ...s.items,
  ];

  List<SecurityScoreItem> get suggestions => allItems
      .where((i) => i.status != SecurityItemStatus.good && i.suggestion != null)
      .toList();
}

/// 安全评分（满分 100，三部分；启发式，不等价于安全认证）：
///
/// - **设备安全 40**：安全锁屏 12；存储加密 8；USB 调试关闭 6；开发者选项关闭 4
///   （开启仅扣 2 分）；未发现 root 迹象 10（su 路径 / test-keys 为 best-effort）。
/// - **应用防护 30**：截屏保护 6；接近感应防护 4；自动锁定（≤15s 6，≤30s 5，
///   ≤60s 3，更久 1）；切后台立即锁定 4；模糊预览 4；自动切系统输入法 2；
///   导出剥离 EXIF 2；已设置胁迫密码 2。
/// - **文件安全 30**：元数据/索引存在 4（各 2）；对象与缩略图齐全且均为 .cbox 密文 12
///   （按缺失项 ×2、非密文文件 ×4 扣分）；无明文扩展名残留 8；无 .tmp/.part 残留 2；
///   备份时效 4（≤7 天 4，≤30 天 3，≤90 天 2，更早 1，从未 0）。
///
/// 等级：≥90 安全 · ≥75 良好 · ≥60 需关注 · <60 风险。
/// 设备姿态/保险箱目录不可读时对应项记 0 并明确标明“不可读取”，绝不当作安全给分。
SecurityScoreResult computeSecurityScore({
  required AppSettings settings,
  required VaultState vault,
  required DevicePosture posture,
  required FileSecurityAudit file,
}) {
  final AppLocalizations? l = gL10n;
  final List<SecurityScoreItem> device = <SecurityScoreItem>[
    _boolItem(
      id: 'device.lock',
      title: l?.security_score_item_lock_title ?? '安全锁屏',
      ok: posture.available && posture.deviceSecure,
      max: 12,
      okDetail:
          l?.security_score_item_lock_ok ??
          '已设置 PIN / 图案 / 密码 / 生物识别锁屏',
      badDetail: posture.available
          ? (l?.security_score_item_lock_bad ??
                '未设置安全锁屏，设备丢失后可直接访问')
          : (l?.security_score_unreadable ?? '系统接口不可读取'),
      suggestion:
          l?.security_score_item_lock_suggestion ??
          '设置安全锁屏（PIN / 图案 / 密码 / 生物识别）',
      unavailable: !posture.available,
    ),
    _boolItem(
      id: 'device.encryption',
      title: l?.security_score_item_encryption_title ?? '存储加密',
      ok: posture.available && posture.storageEncrypted,
      max: 8,
      okDetail:
          l?.security_score_item_encryption_ok ??
          '系统报告存储已加密（FBE/FDE）',
      badDetail: posture.available
          ? (l?.security_score_item_encryption_bad ?? '系统未报告存储已加密')
          : (l?.security_score_unreadable ?? '系统接口不可读取'),
      suggestion:
          l?.security_score_item_encryption_suggestion ??
          '确认系统存储加密已启用',
      unavailable: !posture.available,
    ),
    _boolItem(
      id: 'device.adb',
      title: l?.security_score_item_adb_title ?? 'USB 调试',
      ok: posture.available && !posture.adbEnabled,
      max: 6,
      okDetail: l?.security_score_item_adb_ok ?? 'ADB 调试已关闭',
      badDetail: posture.available
          ? (l?.security_score_item_adb_bad ??
                'ADB 调试已开启，连接电脑可获得高权限')
          : (l?.security_score_unreadable ?? '系统接口不可读取'),
      suggestion:
          l?.security_score_item_adb_suggestion ??
          '不使用调试时关闭开发者选项中的 USB 调试',
      unavailable: !posture.available,
    ),
    _boolItem(
      id: 'device.devOptions',
      title: l?.security_score_item_dev_options_title ?? '开发者选项',
      ok: posture.available && !posture.developerOptionsEnabled,
      max: 4,
      okDetail:
          l?.security_score_item_dev_options_ok ?? '开发者选项已关闭',
      badDetail: posture.available
          ? (posture.developerOptionsEnabled
                ? (l?.security_score_item_dev_options_bad ??
                      '开发者选项已开启（保留 2 分）')
                : (l?.security_score_unreadable ?? '系统接口不可读取'))
          : (l?.security_score_unreadable ?? '系统接口不可读取'),
      suggestion:
          l?.security_score_item_dev_options_suggestion ??
          '日常使用建议关闭开发者选项',
      unavailable: !posture.available,
      partialOnBad: posture.available && posture.developerOptionsEnabled
          ? 2
          : 0,
    ),
    _boolItem(
      id: 'device.root',
      title: l?.security_score_item_root_title ?? 'Root 迹象检测',
      ok: posture.available && !posture.rootSuspected,
      max: 10,
      okDetail:
          l?.security_score_item_root_ok ??
          '未发现 su 路径或 test-keys 迹象（best-effort）',
      badDetail: posture.available
          ? (l?.security_score_item_root_bad ??
                '检测到 root 迹象（su 文件或 test-keys）；密盾不阻断使用，但风险上升')
          : (l?.security_score_unreadable ?? '系统接口不可读取'),
      suggestion:
          l?.security_score_item_root_suggestion ??
          'Root 设备请确认来源可信，并注意 Keystore 可能被绕过的风险',
      unavailable: !posture.available,
    ),
  ];

  int autoLockScore;
  String autoLockDetail;
  if (settings.autoLockSeconds <= 15) {
    autoLockScore = 6;
    autoLockDetail =
        l?.security_score_item_auto_lock_detail(settings.autoLockSeconds) ??
        '${settings.autoLockSeconds} 秒自动锁定';
  } else if (settings.autoLockSeconds <= 30) {
    autoLockScore = 5;
    autoLockDetail =
        l?.security_score_item_auto_lock_detail(settings.autoLockSeconds) ??
        '${settings.autoLockSeconds} 秒自动锁定';
  } else if (settings.autoLockSeconds <= 60) {
    autoLockScore = 3;
    autoLockDetail =
        l?.security_score_item_auto_lock_detail(settings.autoLockSeconds) ??
        '${settings.autoLockSeconds} 秒自动锁定';
  } else {
    autoLockScore = 1;
    autoLockDetail =
        l?.security_score_item_auto_lock_detail_long(
          settings.autoLockSeconds,
        ) ??
        '${settings.autoLockSeconds} 秒自动锁定（偏长）';
  }

  final List<SecurityScoreItem> app = <SecurityScoreItem>[
    _boolItem(
      id: 'app.screenshot',
      title: l?.security_score_item_screenshot_title ?? '截屏保护',
      ok: settings.screenshotProtection,
      max: 6,
      okDetail:
          l?.security_score_item_screenshot_ok ??
          '已开启 FLAG_SECURE / 敏感界面遮罩',
      badDetail:
          l?.security_score_item_screenshot_bad ??
          '已关闭：最近任务/截屏可能暴露内容',
      suggestion: l?.security_score_item_screenshot_suggestion ?? '开启「截屏保护」',
    ),
    _boolItem(
      id: 'app.proximity',
      title: l?.security_proximity_title ?? '接近感应防护',
      ok: settings.proximityGuardEnabled,
      max: 4,
      okDetail:
          l?.security_score_item_proximity_ok ??
          '已开启：检测到遮挡时隐藏内容',
      badDetail:
          l?.security_score_item_proximity_bad ??
          '已关闭：旁人靠近时不会自动隐藏',
      suggestion:
          l?.security_score_item_proximity_suggestion ??
          '开启「接近感应防护」',
    ),
    SecurityScoreItem(
      id: 'app.autoLock',
      title: l?.security_score_item_auto_lock_title ?? '自动锁定时间',
      detail: autoLockDetail,
      earned: autoLockScore,
      max: 6,
      status: autoLockScore >= 5
          ? SecurityItemStatus.good
          : autoLockScore >= 3
          ? SecurityItemStatus.warn
          : SecurityItemStatus.bad,
      suggestion: autoLockScore >= 5
          ? null
          : (l?.security_score_item_auto_lock_suggestion ??
                '把自动锁定调到 30 秒以内（推荐 15 秒）'),
    ),
    _boolItem(
      id: 'app.instantLock',
      title: l?.security_instant_lock_title ?? '切后台立即锁定',
      ok: settings.instantLockOnBackground,
      max: 4,
      okDetail:
          l?.security_score_item_instant_lock_ok ??
          '已开启：离开 App 立即要求解锁',
      badDetail:
          l?.security_score_item_instant_lock_bad ??
          '未开启：按自动锁定时间等待',
      suggestion:
          l?.security_score_item_instant_lock_suggestion ??
          '开启「切后台立即锁定」',
    ),
    _boolItem(
      id: 'app.blur',
      title: l?.security_score_item_blur_title ?? '模糊预览',
      ok: settings.blurPreviews,
      max: 4,
      okDetail:
          l?.security_score_item_blur_ok ??
          '已开启：缩略图/查看器/通知遮罩模糊',
      badDetail:
          l?.security_score_item_blur_bad ??
          '未开启：缩略图直接可辨认',
      suggestion: l?.security_score_item_blur_suggestion ?? '开启「模糊预览」',
    ),
    _boolItem(
      id: 'app.ime',
      title: l?.security_ime_switch_title ?? '自动切换系统输入法',
      ok: settings.imeAutoSwitch,
      max: 2,
      okDetail:
          l?.security_score_item_ime_ok ??
          '已开启：密码输入时优先系统输入法（best-effort）',
      badDetail:
          l?.security_score_item_ime_bad ??
          '已关闭：第三方输入法可能记录密码',
      suggestion:
          l?.security_score_item_ime_suggestion ??
          '开启「自动切换系统输入法」',
    ),
    _boolItem(
      id: 'app.exif',
      title: l?.security_score_item_exif_title ?? '导出剥离 EXIF',
      ok: settings.stripExifOnExport,
      max: 2,
      okDetail:
          l?.security_score_item_exif_ok ??
          '已开启：可解码 JPEG 导出时去除 EXIF/定位',
      badDetail:
          l?.security_score_item_exif_bad ??
          '已关闭：导出图片可能保留拍摄位置',
      suggestion:
          l?.security_score_item_exif_suggestion ??
          '开启「导出时剥离 EXIF」',
    ),
    _boolItem(
      id: 'app.duress',
      title: l?.security_duress_title ?? '胁迫密码',
      ok: vault.hasDuressPassword,
      max: 2,
      okDetail:
          l?.security_score_item_duress_ok ??
          '已设置：可用胁迫密码进入独立诱饵库',
      badDetail:
          l?.security_score_item_duress_bad ??
          '未设置：被胁迫时没有诱饵入口',
      suggestion:
          l?.security_score_item_duress_suggestion ??
          '如场景需要，设置胁迫密码（会创建独立诱饵库）',
    ),
  ];

  final int missing = file.missingTotal;
  final int nonCipher = file.nonCipherTotal;
  int structureScore = 12;
  if (!file.available) {
    structureScore = 0;
  } else {
    structureScore = (12 - missing * 2 - nonCipher * 4).clamp(0, 12).toInt();
  }
  final int metaIndexScore = !file.available
      ? 0
      : (file.metaPresent ? 2 : 0) + (file.indexPresent ? 2 : 0);
  int plaintextScore = 8;
  if (!file.available) {
    plaintextScore = 0;
  } else {
    plaintextScore = (8 - file.plaintextFiles * 4 - nonCipher * 2)
        .clamp(0, 8)
        .toInt();
  }
  final int tempScore = file.available && file.tempFiles == 0 ? 2 : 0;
  int backupScore = 0;
  String backupDetail;
  if (file.backupAgeDays < 0) {
    backupScore = 0;
    backupDetail =
        l?.security_score_backup_none ?? '尚未创建整库备份';
  } else if (file.backupAgeDays <= 7) {
    backupScore = 4;
    backupDetail =
        l?.security_score_backup_detail(file.backupAgeDays) ??
        '最近备份于 ${file.backupAgeDays} 天前';
  } else if (file.backupAgeDays <= 30) {
    backupScore = 3;
    backupDetail =
        l?.security_score_backup_detail(file.backupAgeDays) ??
        '最近备份于 ${file.backupAgeDays} 天前';
  } else if (file.backupAgeDays <= 90) {
    backupScore = 2;
    backupDetail =
        l?.security_score_backup_detail(file.backupAgeDays) ??
        '最近备份于 ${file.backupAgeDays} 天前';
  } else {
    backupScore = 1;
    backupDetail =
        l?.security_score_backup_detail_long(file.backupAgeDays) ??
        '最近备份于 ${file.backupAgeDays} 天前（较久）';
  }
  final List<SecurityScoreItem> fileItems = <SecurityScoreItem>[
    SecurityScoreItem(
      id: 'file.structure',
      title: l?.security_score_item_structure_title ?? '密文对象与缩略图完整',
      detail: !file.available
          ? (l?.security_score_vault_dir_unreadable ?? '无法读取保险箱目录')
          : missing == 0 && nonCipher == 0
          ? (l?.security_score_structure_detail_ok(
                    file.objectFiles,
                    file.thumbFiles,
                  ) ??
                '对象 ${file.objectFiles} 个 / 缩略图 ${file.thumbFiles} 个，缺失 0、非密文 0')
          : (l?.security_score_structure_detail_bad(
                    missing,
                    nonCipher,
                    file.orphanTotal,
                  ) ??
                (file.orphanTotal > 0
                    ? '缺失 $missing 项，非密文文件 $nonCipher 个，孤儿密文 ${file.orphanTotal} 个'
                    : '缺失 $missing 项，非密文文件 $nonCipher 个')),
      earned: structureScore,
      max: 12,
      status: !file.available
          ? SecurityItemStatus.info
          : structureScore >= 12
          ? SecurityItemStatus.good
          : structureScore > 0
          ? SecurityItemStatus.warn
          : SecurityItemStatus.bad,
      suggestion: !file.available
          ? null
          : structureScore < 12
          ? (l?.security_score_structure_suggestion ??
                '重新导入缺失条目或运行完整性检查；确认 objects/thumbs 下只有 .cbox 密文')
          : null,
    ),
    SecurityScoreItem(
      id: 'file.metaIndex',
      title: l?.security_score_item_meta_index_title ?? '元数据与索引',
      detail: !file.available
          ? (l?.security_score_vault_dir_unreadable ?? '无法读取保险箱目录')
          : (l?.security_score_meta_index_detail(
                    file.indexPresent
                        ? l.security_status_loaded
                        : l.security_status_not_loaded,
                    file.metaPresent
                        ? l.security_status_present
                        : l.security_status_missing,
                  ) ??
                'vault.meta ${file.metaPresent ? '存在' : '缺失'} · index.enc ${file.indexPresent ? '存在且已解密加载' : '缺失/未加载'}'),
      earned: metaIndexScore,
      max: 4,
      status: !file.available
          ? SecurityItemStatus.info
          : metaIndexScore == 4
          ? SecurityItemStatus.good
          : metaIndexScore > 0
          ? SecurityItemStatus.warn
          : SecurityItemStatus.bad,
      suggestion: !file.available || metaIndexScore == 4
          ? null
          : (l?.security_score_meta_index_suggestion ??
                '检查保险箱元数据与索引；必要时从备份恢复'),
    ),
    SecurityScoreItem(
      id: 'file.plaintext',
      title: l?.security_score_item_plaintext_title ?? '无明文残留',
      detail: !file.available
          ? (l?.security_score_vault_dir_unreadable ?? '无法读取保险箱目录')
          : file.plaintextFiles == 0 && file.nonCipherTotal == 0
          ? (l?.security_score_plaintext_detail_ok ??
                '对象/缩略图均为 .cbox；未发现图片/视频/文档明文扩展名')
          : (l?.security_score_plaintext_detail_bad(
                    file.nonCipherTotal,
                    file.plaintextFiles,
                  ) ??
                '发现明文扩展名 ${file.plaintextFiles} 个、非密文文件 ${file.nonCipherTotal} 个'),
      earned: plaintextScore,
      max: 8,
      status: !file.available
          ? SecurityItemStatus.info
          : plaintextScore == 8
          ? SecurityItemStatus.good
          : plaintextScore > 0
          ? SecurityItemStatus.warn
          : SecurityItemStatus.bad,
      suggestion: !file.available || plaintextScore == 8
          ? null
          : (l?.security_score_plaintext_suggestion ??
                '清理保险箱目录中的明文/非 .cbox 文件；不要手动把解密内容放回 vault'),
    ),
    SecurityScoreItem(
      id: 'file.temp',
      title: l?.security_score_item_temp_title ?? '无临时文件残留',
      detail: !file.available
          ? (l?.security_score_vault_dir_unreadable ?? '无法读取保险箱目录')
          : file.tempFiles == 0
          ? (l?.security_score_temp_detail_ok ?? '未发现 .tmp / .part 残留')
          : (l?.security_score_temp_detail_bad(file.tempFiles) ??
                '发现 ${file.tempFiles} 个 .tmp / .part 残留'),
      earned: tempScore,
      max: 2,
      status: !file.available
          ? SecurityItemStatus.info
          : tempScore == 2
          ? SecurityItemStatus.good
          : SecurityItemStatus.warn,
      suggestion: !file.available || tempScore == 2
          ? null
          : (l?.security_score_temp_suggestion ??
                '确认没有正在进行的导入/导出后，清理临时残留'),
    ),
    SecurityScoreItem(
      id: 'file.backup',
      title: l?.security_score_item_backup_title ?? '备份时效',
      detail: backupDetail,
      earned: backupScore,
      max: 4,
      status: backupScore >= 3
          ? SecurityItemStatus.good
          : backupScore >= 2
          ? SecurityItemStatus.warn
          : SecurityItemStatus.bad,
      suggestion: backupScore >= 3
          ? null
          : (l?.security_score_backup_suggestion ??
                '在「数据与备份」中创建一份新的整库备份'),
    ),
  ];

  final List<SecurityScoreSection> sections = <SecurityScoreSection>[
    SecurityScoreSection(
      id: 'device',
      title: l?.security_score_section_device ?? '设备安全',
      items: device,
    ),
    SecurityScoreSection(
      id: 'app',
      title: l?.security_score_section_app ?? '应用防护',
      items: app,
    ),
    SecurityScoreSection(
      id: 'file',
      title: l?.security_score_section_file ?? '文件安全',
      items: fileItems,
    ),
  ];
  final int total = sections.fold<int>(0, (s, x) => s + x.earned).clamp(0, 100);
  final String grade;
  final String label;
  if (total >= 90) {
    grade = 'excellent';
    label = l?.security_score_grade_excellent ?? '安全';
  } else if (total >= 75) {
    grade = 'good';
    label = l?.security_score_grade_good ?? '良好';
  } else if (total >= 60) {
    grade = 'attention';
    label = l?.security_score_grade_attention ?? '需关注';
  } else {
    grade = 'risk';
    label = l?.security_score_grade_risk ?? '风险';
  }
  return SecurityScoreResult(
    total: total,
    grade: grade,
    gradeLabel: label,
    sections: sections,
    devicePosture: posture,
    fileAudit: file,
  );
}

SecurityScoreItem _boolItem({
  required String id,
  required String title,
  required bool ok,
  required int max,
  required String okDetail,
  required String badDetail,
  required String suggestion,
  bool unavailable = false,
  int partialOnBad = 0,
}) {
  if (unavailable) {
    return SecurityScoreItem(
      id: id,
      title: title,
      detail: badDetail,
      earned: 0,
      max: max,
      status: SecurityItemStatus.info,
      suggestion: null,
    );
  }
  if (ok) {
    return SecurityScoreItem(
      id: id,
      title: title,
      detail: okDetail,
      earned: max,
      max: max,
      status: SecurityItemStatus.good,
    );
  }
  return SecurityScoreItem(
    id: id,
    title: title,
    detail: badDetail,
    earned: partialOnBad,
    max: max,
    status: partialOnBad > 0 ? SecurityItemStatus.warn : SecurityItemStatus.bad,
    suggestion: suggestion,
  );
}
