import '../bridge/security_posture_bridge.dart';
import '../data/app_settings.dart';
import '../data/file_security_audit.dart';
import '../data/library_controller.dart';
import '../data/vault_controller.dart';
import 'security_score.dart';

/// 把设置中的 `lastBackupAt` 归一化为“秒”：
/// - 旧版本可能写入秒（约 1.7e9），`backup_page` 当前写入毫秒（约 1.7e12）；
/// - `> 0` 且 `>= 10^12` 视为毫秒并向下取整到秒，其余（含 0/负数 = 从未备份）视为秒；
/// - 未来时间不在这里钳制，由 [FileSecurityAudit.audit] 统一按 0 天处理。
int normalizeBackupAtSeconds(int raw) {
  if (raw > 0 && raw >= 1000000000000) return raw ~/ 1000;
  return raw;
}

/// 聚合一次安全评估：设备姿态（原生只读）+ 当前保险箱文件审计 + 设置/保险箱状态评分。
/// 不修改文件/设置；设备通道不可用或目录不可读时由评分模型明确记为不可读/0 分。
Future<SecurityScoreResult> assessSecurity({
  required AppSettings settings,
  required VaultState vault,
  required LibraryState library,
  required String? vaultDir,
  required int nowMs,
}) async {
  final DevicePosture posture = await SecurityPostureBridge.instance.device();
  final FileSecurityAudit audit = await FileSecurityAudit.audit(
    vaultDir: vaultDir,
    entries: library.entries,
    libraryLoaded: library.loaded,
    lastBackupAtSeconds: normalizeBackupAtSeconds(settings.lastBackupAt),
    nowMs: nowMs,
  );
  return computeSecurityScore(
    settings: settings,
    vault: vault,
    posture: posture,
    file: audit,
  );
}
