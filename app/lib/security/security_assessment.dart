import '../bridge/security_posture_bridge.dart';
import '../data/app_settings.dart';
import '../data/file_security_audit.dart';
import '../data/library_controller.dart';
import '../data/vault_controller.dart';
import 'security_score.dart';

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
    lastBackupAtSeconds: settings.lastBackupAt,
    nowMs: nowMs,
  );
  return computeSecurityScore(
    settings: settings,
    vault: vault,
    posture: posture,
    file: audit,
  );
}
