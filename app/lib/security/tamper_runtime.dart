/// 启动期安全自检编排（M4 + Step 3）：
/// 1. APK 完整性清单校验（release 严格模式才产生确凿类命中；debug 只记录、绝不销毁）；
/// 2. 原生环境被动检测（root/Frida/Xposed/模拟器/debugger，环境类 → **仅告警，绝不销毁**）；
/// 3. 汇总交 [TamperStrike.evaluate] 分级 → 销毁（仅确凿类）/ 警告 / 干净 / 降级告警。
///
/// Step 3（docs/plans/03-篡改状态防伪-设计评审.md）：
/// - store 由 [openTamperStore] 提供：Android 生产 = 签名文件 store（Keystore HMAC），
///   桌面/测试宿主 = 内存 store；注入的 `store` 优先。
/// - 状态 invalid/unavailable：不销毁、不进诱饵、不落盘覆盖、不阻断解锁；
///   顶部红条 + 安全日志告警，直到用户显式“重置防篡改保护状态”。
/// - 仅确凿类（APK 完整性/证书不符等）可产生销毁；可信状态销毁成功（真实 vault 已不存在）
///   后写回 clean 以消费 `destroyed` 闩锁（D1）；
///   写回失败则 `invalidate()` 降级，仍失败则保留旧闩锁待下次重试。销毁动作本身不依赖落盘成功。
///
/// 必须在 `runApp` 之前 `await`，保证销毁发生在 VaultController 读取 vault.meta 之前。
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import 'integrity_check.dart';
import 'security_log.dart';
import 'tamper_response.dart';
import 'tamper_state_store.dart';
import 'tamper_strike.dart';

const MethodChannel _securityChannel = MethodChannel('cbx/security');

/// 最近一次启动的警告文案（供 UI 显示；干净/销毁时为 null）。
final ValueNotifier<String?> startupTamperWarning = ValueNotifier<String?>(
  null,
);

/// 原生环境被动检测 → 环境类 TamperHit。任何通道异常/桌面环境返回空列表（不误伤）。
Future<List<TamperHit>> collectEnvironmentHits({
  MethodChannel? channel,
  bool debugMode = false,
}) async {
  try {
    final Object? raw = await (channel ?? _securityChannel)
        .invokeMethod<Object?>('environment');
    if (raw is! Map) return <TamperHit>[];
    final List<TamperHit> hits = <TamperHit>[];
    const List<String> keys = <String>[
      'root',
      'frida',
      'xposed',
      'emulator',
      'debugger',
    ];
    for (final String key in keys) {
      if (raw[key] == true) {
        hits.add(TamperHit(TamperClass.environmental, 'env:$key'));
      }
    }
    return hits;
  } on MissingPluginException {
    return <TamperHit>[];
  } on PlatformException {
    return <TamperHit>[];
  } catch (_) {
    return <TamperHit>[];
  }
}

Directory? _logDir(Directory? supportDir) =>
    supportDir == null ? null : Directory('${supportDir.path}/security');

/// 决策 → 顶部红条文案（纯函数，便于 host 单测；`destroy` 恒为 null、由调用方处理）。
///
/// - invalid/unavailable：降级告警，明确“环境提示计数已暂停、密码解锁不受影响、请重置”。
/// - firstRun/valid + warn：环境特征仅提醒（结果仅供参考，不保证 100% 准确），
///   绝不表示将清除数据；落盘失败时说明提示状态未写入。
/// - firstRun/valid + none + persistFailed：干净启动清零落盘失败提示。
String? startupTamperWarningFor(TamperDecision d) {
  if (d.action == TamperAction.destroy) return null;
  switch (d.stateKind) {
    case TamperStateKind.invalid:
      return gL10n?.data_tamper_state_invalid ??
          '防篡改状态校验失败（可能被修改、损坏或密钥丢失）：环境提示计数已暂停，密码解锁不受影响；请在设置中重置防篡改保护';
    case TamperStateKind.unavailable:
      return gL10n?.data_tamper_state_unavailable ??
          '防篡改状态暂时无法校验（系统密钥服务不可用）：环境提示计数已暂停，密码解锁不受影响；请稍后重启或重置防篡改保护';
    case TamperStateKind.firstRun:
    case TamperStateKind.valid:
      if (d.action == TamperAction.warn) {
        return d.persistFailed
            ? (gL10n?.data_tamper_env_warn_persist_failed(
                    d.signature ?? 'unknown') ??
                '环境提示（${d.signature ?? 'unknown'}）：检测到可疑环境特征（如 root/调试/模拟器），结果仅供参考，不保证 100% 准确；本次未能写入提示状态，不影响密码解锁与数据')
            : (d.strikes >= 2
                ? (gL10n?.data_tamper_env_warn_repeat(
                        d.signature ?? 'unknown') ??
                    '环境提示（${d.signature ?? 'unknown'}）：多次冷启动（2 次及以上）检测到同类环境特征；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据')
                : (gL10n?.data_tamper_env_warn(d.signature ?? 'unknown') ??
                    '环境提示（${d.signature ?? 'unknown'}）：检测到可疑环境特征（如 root/调试/模拟器）；结果仅供参考，不保证 100% 准确，不影响密码解锁与数据'));
      }
      if (d.persistFailed) {
        return gL10n?.data_tamper_clear_persist_failed ??
            '环境提示状态更新失败：本次未能清除提示计数；不影响密码解锁或保险库数据；如重启后仍出现，请在设置中重置防篡改保护';
      }
      return null;
  }
}

/// 记录本次启动决策的安全事件（不含用户内容）：
/// 1) `tamper_state_invalid` / `tamper_state_unavailable`（detail = 原因码）；
/// 2) `tamper_warn`（detail = 签名，仅 action==warn）；
/// 3) `tamper_state_persist_failed`（detail = `<action>:<signature>`，仅 persistFailed）。
/// 销毁的 `tamper_destroy` 由 [TamperResponse.destroy] 写。日志失败不影响主流程。
Future<void> _logStartupDecision(
  TamperDecision decision,
  Directory? supportDir,
) async {
  final Directory? logDir = _logDir(supportDir);
  switch (decision.stateKind) {
    case TamperStateKind.invalid:
      await SecurityLog.append(
        'tamper_state_invalid',
        detail: decision.stateReason ?? 'unknown',
        supportDir: logDir,
      );
      break;
    case TamperStateKind.unavailable:
      await SecurityLog.append(
        'tamper_state_unavailable',
        detail: decision.stateReason ?? 'unknown',
        supportDir: logDir,
      );
      break;
    case TamperStateKind.firstRun:
    case TamperStateKind.valid:
      break;
  }
  if (decision.action == TamperAction.warn) {
    await SecurityLog.append(
      'tamper_warn',
      detail: decision.signature ?? '',
      supportDir: logDir,
    );
  }
  if (decision.persistFailed) {
    await SecurityLog.append(
      'tamper_state_persist_failed',
      detail: '${decision.action.name}:${decision.signature ?? ''}',
      supportDir: logDir,
    );
  }
}

/// D1：销毁决策执行后消费 `destroyed` 闩锁。
///
/// - 仅 `action==destroy` 且 `stateTrusted` 且真实库确认已毁（[destroyConfirmed]）时，
///   向可信 store 写回 clean（`destroyed=false, strikes=0, sig=null`）。
/// - 写回失败 → 尽力 `invalidate()`（删状态文件，不删别名）降级，避免旧 `destroyed` 闩锁
///   在 Keystore/磁盘恢复后误删用户新建的库；同时记 `tamper_state_persist_failed`（`latch-clear`）。
///   若 invalidate 也失败，旧闩锁保留 → 下次冷启动重试销毁（安全侧重试）。
/// - invalid/unavailable 的载入状态不写（不洗白）；销毁失败（`destroyConfirmed=false`）不写，
///   保留闩锁待下次重试。
Future<void> consumeDestroyedLatch({
  required TamperStore store,
  required TamperDecision decision,
  required bool destroyConfirmed,
  Directory? supportDir,
}) async {
  if (decision.action != TamperAction.destroy) return;
  if (!destroyConfirmed || !decision.stateTrusted) return;
  bool cleared;
  try {
    cleared = await store.save(TamperState());
  } catch (_) {
    cleared = false;
  }
  if (cleared) return;
  try {
    await store.invalidate();
  } catch (_) {}
  await SecurityLog.append(
    'tamper_state_persist_failed',
    detail: 'latch-clear',
    supportDir: _logDir(supportDir),
  );
}

/// 启动安全自检（main 在 runApp 前 await）。
/// [debugMode] 为真时只记录报告，不读/不写状态、不评估环境、不销毁（硬约束）。
Future<TamperDecision?> runStartupSecurityChecks({
  required bool debugMode,
  TamperStore? store,
  IntegrityInvoke? invoke,
  MethodChannel? channel,
  Directory? supportDir,
}) async {
  try {
    final IntegrityReport report = await verifyApkIntegrity(invoke: invoke);
    final List<TamperHit> hits = <TamperHit>[];
    if (!debugMode) hits.addAll(integrityHits(report));
    if (report.hasDivergence) {
      debugPrint(
        '[integrity] 不符：${report.mismatches.length} 处哈希不符、'
        '${report.missing.length} 处缺失',
      );
      await SecurityLog.append(
        'integrity_divergence',
        detail:
            'mismatch=${report.mismatches.length},missing=${report.missing.length}',
        supportDir: _logDir(supportDir),
      );
    }
    if (debugMode) return null;

    hits.addAll(await collectEnvironmentHits(channel: channel));
    final TamperStore effectiveStore =
        store ?? await openTamperStore(supportDir: supportDir);
    final TamperDecision decision = await TamperStrike(effectiveStore)
        .evaluate(hits);

    await _logStartupDecision(decision, supportDir);
    if (decision.action == TamperAction.destroy) {
      // 销毁动作不依赖状态落盘成功；确凿证据独立于状态。
      final bool destroyed = await TamperResponse.destroy(
        decision,
        supportDir: supportDir,
      );
      startupTamperWarning.value = null;
      // D1：仅可信状态 + 真实库确认已毁 → 消费 destroyed 闩锁（写回 clean）。
      await consumeDestroyedLatch(
        store: effectiveStore,
        decision: decision,
        destroyConfirmed: destroyed,
        supportDir: supportDir,
      );
    } else {
      startupTamperWarning.value = startupTamperWarningFor(decision);
    }
    return decision;
  } catch (e) {
    // 启动安全流程不能阻塞/崩溃应用；失败按无命中处理（不误销毁）。
    debugPrint('[security] startup check skipped: $e');
    return null;
  }
}
