/// 连续解锁失败处置策略（三档，纯逻辑，无 IO / Flutter 依赖）。
///
/// 背景：旧「连续失败自毁」阈值达成即 crypto-shred 整库，存在恶意 DoS 路径——
/// 任何人拿手机故意输错 N 次密码即可销毁全部数据。新策略把处置做成三选一：
///
/// - [FailPolicy.lock]（**新默认 / 推荐**）：达到阈值 → 锁定账户（写入签名保护的
///   `fail_locked` 标记），主密码不再接受（防继续猜），**数据不销毁**；
///   用恢复密钥重置主密码即可立即解除锁定（复用 recoverAndResetPassword 链路）。
///   防 DoS 优先；防爆破由硬件绑定 v2 + 指数退避延迟兜底。
/// - [FailPolicy.lockAndDestroy]：旧「连续失败自毁」行为（锁定之外同时
///   crypto-shred 整库，不可恢复）；仅保留给“数据绝不能落入他人之手”的极端用户。
/// - [FailPolicy.delayOnly]：不锁不毁，仅按失败次数累加解锁延迟，纯减慢猜解。
///
/// 升级迁移：旧配置没有 `failPolicy` 字段时一律迁移为 [FailPolicy.lock]
/// （安全取舍已拍板：防 DoS 优先，旧自毁用户也改为锁定）；旧 `selfDestructEnabled`
/// 字段保留读写仅为降级兼容，不再驱动行为。
///
/// 展示文案经 `gL10n` 取本地化（docs/20 §5 数据层模式，无 context；未同步时
/// 回退中文原文，与 arb 模板值逐字一致）。
library;

import '../l10n/l10n.dart';

/// 连续失败处置策略三档。
enum FailPolicy {
  /// 锁定（新默认）：达阈值锁定账户，数据不销毁；恢复密钥可立即重置。
  lock,

  /// 锁定并销毁：达阈值锁定 + crypto-shred 整库（旧「连续失败自毁」行为）。
  lockAndDestroy,

  /// 仅延迟累加：不锁不毁，只加大解锁等待。
  delayOnly,
}

/// 解析存储串：'lock' / 'lockAndDestroy' / 'delayOnly'（大小写不敏感，
/// 兼容下划线/连字符写法）；null 或非法值回退 [FailPolicy.lock]（安全默认）。
FailPolicy failPolicyFrom(String? raw) {
  final String s = (raw ?? '').trim().toLowerCase().replaceAll(
    RegExp(r'[_\-\s]'),
    '',
  );
  return switch (s) {
    'lockanddestroy' ||
    'selfdestruct' ||
    'destroy' => FailPolicy.lockAndDestroy,
    'delayonly' || 'delay' || 'throttle' => FailPolicy.delayOnly,
    _ => FailPolicy.lock,
  };
}

/// 存储串：与 [failPolicyFrom] 的合法值一一对应。
String failPolicyToJson(FailPolicy p) => switch (p) {
  FailPolicy.lock => 'lock',
  FailPolicy.lockAndDestroy => 'lockAndDestroy',
  FailPolicy.delayOnly => 'delayOnly',
};

/// 设置列表展示名。
String failPolicyLabel(FailPolicy p) => switch (p) {
  FailPolicy.lock => gL10n?.security_fail_policy_lock_label ?? '锁定',
  FailPolicy.lockAndDestroy =>
    gL10n?.security_fail_policy_lock_destroy_label ?? '锁定并销毁',
  FailPolicy.delayOnly =>
    gL10n?.security_fail_policy_delay_label ?? '仅延迟累加',
};

/// 设置列表副文案（当前档差异 + 推荐理由）。
String failPolicySummary(FailPolicy p) => switch (p) {
  FailPolicy.lock =>
    gL10n?.security_fail_policy_lock_summary ??
    '推荐 · 达到阈值后锁定账户、数据不销毁；恢复密钥可立即重置解锁',
  FailPolicy.lockAndDestroy =>
    gL10n?.security_fail_policy_lock_destroy_summary ??
    '达到阈值后锁定并 crypto-shred 整库（不可恢复）· 旧版“连续失败自毁”行为',
  FailPolicy.delayOnly =>
    gL10n?.security_fail_policy_delay_summary ??
    '不锁不毁，仅按失败次数累加解锁延迟，纯减慢猜解',
};

/// 处置阈值合法范围（失败次数）；0 保留“关闭处置”语义（不触发锁定/销毁）。
/// 越界读取时钳制，避免异常配置造成不可用。
const int kMinFailPolicyThreshold = 0;
const int kMaxFailPolicyThreshold = 100;

int clampFailPolicyThreshold(int value) =>
    value.clamp(kMinFailPolicyThreshold, kMaxFailPolicyThreshold);
