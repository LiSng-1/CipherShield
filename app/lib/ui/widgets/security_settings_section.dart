import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../security/fail_policy.dart';
import '../../security/security_log.dart';
import '../../security/tamper_runtime.dart';
import '../../security/tamper_state_store.dart';
import '../../security/unlock_throttle.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_list_tile.dart';
import '../pages/disguise_page.dart';
import '../pages/env_check_page.dart';
import '../pages/security_log_page.dart';
import '../theme/ds_tokens.dart';
import 'delete_password_sheet.dart';
import 'duress_password_sheet.dart';
import 'settings_sheet.dart';

/// 设置页「安全（进阶）」分区：把 A2/A4/防窥/胁迫/伪装壳/入侵记录等设置接入真实行为。
/// [decoy] 为 true 时只保留通用安全偏好，隐藏会接触真实凭据/真实安全策略的项。
class SecurityExtraSection extends ConsumerWidget {
  const SecurityExtraSection({super.key, this.decoy = false});
  final bool decoy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings st = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    final bool duressEnabled = ref
        .watch(vaultControllerProvider)
        .hasDuressPassword;
    final bool deleteEnabled = ref
        .watch(vaultControllerProvider)
        .hasDeletePassword;

    Text value(String text) => Text(
      text,
      style: TextStyle(fontSize: 13.5, color: DsColors.textSecondary),
    );

    return DsSection(
      title: '安全（进阶）',
      children: [
        DsSwitchTile(
          icon: Icons.lock_clock_outlined,
          title: '切后台立即锁定',
          subtitle: '关闭则按自动锁定秒数在后台计时',
          value: st.instantLockOnBackground,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.instantLockOnBackground = v),
        ),
        if (!decoy)
          DsListTile(
            key: const ValueKey('security.unlockFailDelay'),
            icon: Icons.timer_off_outlined,
            title: '解锁失败延迟',
            subtitle: '按连续失败次数累加，封顶 60 秒；可自定义毫秒值',
            trailing: value(unlockDelayLabel(st.unlockFailDelayMs)),
            onTap: () => showSettingsBottomSheet<void>(
              context: context,
              builder: (BuildContext _) => const UnlockDelaySheet(),
            ),
          ),
        if (!decoy) ...<Widget>[
          DsListTile(
            key: const ValueKey('security.failPolicy'),
            icon: Icons.policy_outlined,
            title: '连续失败处置',
            subtitle: '三档：锁定（推荐·数据不销毁）/ 锁定并销毁（旧“自毁”·不可恢复）/ 仅延迟累加（不锁不毁）',
            trailing: value(failPolicyLabel(failPolicyFrom(st.failPolicy))),
            onTap: () => showSettingOptionsSheet(
              context: context,
              title: '连续失败处置',
              description:
                  '连续输错达到阈值后的处置方式（三选一）：\n'
                  '· 锁定（推荐）——锁定账户、数据不销毁；主密码不再接受，'
                  '用恢复密钥可立即重置解锁。防止他人拿手机故意输错密码销毁你的数据（DoS）。\n'
                  '· 锁定并销毁——锁定之外同时 crypto-shred 整库（不可恢复）；'
                  '即旧版“连续失败自毁”行为，仅在“数据绝不能落入他人之手”高于一切时选择。\n'
                  '· 仅延迟累加——不锁不毁，只按失败次数加大解锁等待，纯减慢猜解。\n'
                  '推荐「锁定」：防恶意销毁（DoS）优先，防爆破由硬件绑定 + 指数延迟兜底。',
              current: failPolicyToJson(failPolicyFrom(st.failPolicy)),
              options: const <SettingOption>[
                SettingOption('lock', '锁定', subtitle: '推荐 · 达到阈值后锁定账户，数据不受损失'),
                SettingOption(
                  'lockAndDestroy',
                  '锁定并销毁',
                  subtitle: '旧版“连续失败自毁” · crypto-shred 整库，不可恢复',
                ),
                SettingOption(
                  'delayOnly',
                  '仅延迟累加',
                  subtitle: '不锁不毁 · 只按失败次数加大等待',
                ),
              ],
              onSelected: (String v) => notifier.set(
                (AppSettings s) =>
                    s.failPolicy = AppSettings.normalizeFailPolicy(v),
              ),
            ),
          ),
          if (failPolicyFrom(st.failPolicy) != FailPolicy.delayOnly)
            DsListTile(
              key: const ValueKey('security.failThreshold'),
              icon: Icons.numbers_rounded,
              title: '处置阈值',
              trailing: value('${st.selfDestructThreshold} 次失败'),
              onTap: () {
                final int cur = st.selfDestructThreshold;
                final List<SettingOption> options = <SettingOption>[
                  if (cur != 5 && cur != 10 && cur != 20)
                    SettingOption('$cur', '$cur 次失败', subtitle: '旧版设置保留'),
                  const SettingOption('5', '5 次失败', subtitle: '默认 · 推荐'),
                  const SettingOption('10', '10 次失败'),
                  const SettingOption('20', '20 次失败', subtitle: '更宽容'),
                ];
                showSettingOptionsSheet(
                  context: context,
                  title: '处置阈值',
                  description:
                      '连续输错达到该次数后执行「连续失败处置」（锁定或锁定并销毁）；'
                      '阈值越小越安全、误触风险越高，请谨慎设置',
                  current: '$cur',
                  options: options,
                  onSelected: (String v) => notifier.set(
                    (AppSettings s) => s.selfDestructThreshold = int.parse(v),
                  ),
                );
              },
            ),
        ],
        DsSwitchTile(
          icon: Icons.sensors_outlined,
          title: '接近感应防护',
          subtitle: '贴近/遮挡时遮罩并暂停播放（解锁后生效）',
          value: st.proximityGuardEnabled,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.proximityGuardEnabled = v),
        ),
        DsSwitchTile(
          icon: Icons.keyboard_alt_outlined,
          title: '自动切换系统输入法',
          subtitle: '密码框聚焦时尝试自动切到系统输入法；部分机型受限，不会阻断输入',
          value: st.imeAutoSwitch,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.imeAutoSwitch = v),
        ),
        if (!decoy) ...<Widget>[
          DsListTile(
            key: const ValueKey('security.duress'),
            icon: Icons.theater_comedy_outlined,
            title: '胁迫密码',
            subtitle: duressEnabled
                ? '已启用 · 被胁迫时进入独立的诱饵保险箱，真实数据不会解密'
                : '未启用 · 可设置应急密码，被胁迫时进入独立的诱饵保险箱',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: duressEnabled
                        ? DsColors.successSoft
                        : DsColors.outline.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(DsRadius.pill),
                  ),
                  child: Text(
                    duressEnabled ? '已启用' : '未启用',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: duressEnabled
                          ? DsColors.success
                          : DsColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: DsColors.textTertiary,
                  size: 22,
                ),
              ],
            ),
            onTap: () => showSettingsBottomSheet<void>(
              context: context,
              builder: (BuildContext _) => const DuressPasswordSheet(),
            ),
          ),
          DsListTile(
            key: const ValueKey('security.deletePassword'),
            icon: Icons.delete_forever_outlined,
            title: '删除密码',
            subtitle: deleteEnabled
                ? '已启用 · 输入即全量销毁主账号；界面伪装为空壳诱饵，无销毁提示'
                : '未启用 · 被胁迫时输入即全量销毁真实数据、备份与日志（不可恢复）',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: deleteEnabled
                        ? DsColors.danger.withValues(alpha: 0.12)
                        : DsColors.outline.withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(DsRadius.pill),
                  ),
                  child: Text(
                    deleteEnabled ? '已启用' : '未启用',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: deleteEnabled
                          ? DsColors.danger
                          : DsColors.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  color: DsColors.textTertiary,
                  size: 22,
                ),
              ],
            ),
            onTap: () => showSettingsBottomSheet<void>(
              context: context,
              builder: (BuildContext _) => const DeletePasswordSheet(),
            ),
          ),
          DsListTile(
            icon: Icons.history_toggle_off_rounded,
            title: '入侵与安全记录',
            subtitle: '查看自毁、环境异常、完整性等本地事件',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SecurityLogPage()),
            ),
          ),
          DsListTile(
            icon: Icons.radar_outlined,
            title: '环境检测',
            subtitle: '手动深度检测 root 工具/管理器/系统属性/主动探测（只读展示）',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EnvCheckPage()),
            ),
          ),
          // Step 3（D6）：无效/不可用状态没有自动恢复路径，必须由用户显式重置。
          // 诱饵壳（decoy=true）隐藏；二次确认；只重写 tamper 状态，不删数据/不改密码。
          DsListTile(
            key: const ValueKey('security.resetTamperState'),
            icon: Icons.verified_user_outlined,
            title: '重置防篡改保护状态',
            subtitle: '校验失败或密钥丢失后重建；清除环境计数与自毁标记，不删除数据',
            onTap: () => unawaited(_confirmResetTamperState(context)),
          ),
          DsListTile(
            icon: Icons.masks_outlined,
            title: '伪装壳',
            subtitle: '10 套内置图标与名称',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const DisguisePage()),
            ),
          ),
        ],
      ],
    );
  }
}

/// Step 3（D6）：重置防篡改保护状态（二次确认）。
///
/// 仅写入一份全新可信 clean 状态（`strikes=0`、`destroyed=false`、`sig=null`）：
/// - 不清保险箱数据、不改密码、不动胁迫/删除密码；
/// - 不轮换现有 Keystore 别名（别名丢失时由本次签名重建）；
/// - 成功后清除顶部防篡改告警并写 `tamper_state_reset` 安全日志；失败仅提示稍后重试，状态不变。
Future<void> _confirmResetTamperState(BuildContext context) async {
  final bool? sure = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: const Text('重置防篡改保护状态？'),
      content: const Text(
        '将重新写入一份可信的干净状态：清除环境异常计数与自毁标记。\n\n'
        '不会删除保险箱数据，也不会修改你的密码。仅在确认当前设备可信、且你了解此前出现过防篡改告警时继续；'
        '重置后，环境类“连续两次冷启动”计数将从头开始。',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确认重置'),
        ),
      ],
    ),
  );
  if (sure != true || !context.mounted) return;

  final bool ok = await resetTamperState();
  if (!context.mounted) return;
  if (ok) {
    // 清顶部红条（app.dart 的 ValueListenableBuilder 会即时刷新）并留痕。
    startupTamperWarning.value = null;
    await SecurityLog.append('tamper_state_reset');
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已重置防篡改保护状态')));
  } else {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('重置失败：系统密钥服务或存储暂不可用，请稍后重试')));
  }
}

/// 解锁失败基础延迟的展示文案（设置列表与弹层共用）。
String unlockDelayLabel(int ms) {
  if (ms <= 0) return '关闭';
  if (ms < 1000) return '$ms ms';
  if (ms % 1000 == 0) return '${ms ~/ 1000} 秒';
  return '${(ms / 1000).toStringAsFixed(ms % 100 == 0 ? 1 : 2)} 秒';
}

/// 解锁失败延迟自定义弹层：常用预设可一键选择；也支持输入 0–60000 的任意整数毫秒。
/// 外形与所有设置选项弹层相同（统一不透明 surface + 顶部把手 + 标题）。
class UnlockDelaySheet extends ConsumerStatefulWidget {
  const UnlockDelaySheet({super.key});

  @override
  ConsumerState<UnlockDelaySheet> createState() => _UnlockDelaySheetState();
}

class _UnlockDelaySheetState extends ConsumerState<UnlockDelaySheet> {
  static const List<SettingOption> _presets = <SettingOption>[
    SettingOption('0', '关闭', subtitle: '不额外等待（Argon2id 计算仍需要时间）'),
    SettingOption('250', '250 ms'),
    SettingOption('500', '500 ms'),
    SettingOption('1000', '1 秒'),
    SettingOption('2000', '2 秒'),
    SettingOption('5000', '5 秒'),
  ];

  late final TextEditingController _ctrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(
      text: '${ref.read(settingsProvider).unlockFailDelayMs}',
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save(int ms) async {
    await ref
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.unlockFailDelayMs = ms);
    if (mounted) Navigator.of(context).pop();
  }

  void _saveCustom() {
    final int? parsed = parseCustomUnlockFailDelayMs(_ctrl.text);
    if (parsed == null) {
      setState(() => _error = '请输入 0–$kMaxUnlockFailDelayMs 的整数（毫秒）');
      return;
    }
    setState(() => _error = null);
    _save(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings st = ref.watch(settingsProvider);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const SettingSheetHeader(
              title: '解锁失败延迟',
              description:
                  '每次密码错误后的等待时间 = 基础延迟 × 连续失败次数，最高 60 秒。'
                  '这是体验层限速，真正的离线猜解成本由 Argon2id 提供。',
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
              child: Column(
                children: <Widget>[
                  for (final SettingOption option in _presets)
                    SettingOptionTile(
                      label: option.label,
                      subtitle: option.subtitle,
                      selected: option.value == '${st.unlockFailDelayMs}',
                      onTap: () => _save(int.parse(option.value)),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.md,
                DsSpace.lg,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Divider(height: DsSpace.xl),
                  const Text(
                    '自定义基础延迟（毫秒）',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: DsSpace.xs),
                  Text(
                    '输入 0–$kMaxUnlockFailDelayMs 的整数；0 表示关闭。',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: DsSpace.sm),
                  TextField(
                    key: const ValueKey('setting.unlockDelay.input'),
                    controller: _ctrl,
                    keyboardType: TextInputType.number,
                    maxLength: 5,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    onSubmitted: (_) => _saveCustom(),
                    decoration: InputDecoration(
                      hintText: '例如 750',
                      suffixText: 'ms',
                      errorText: _error,
                      counterText: '',
                      filled: true,
                      fillColor: DsColors.surfaceAlt,
                    ),
                  ),
                  const SizedBox(height: DsSpace.sm),
                  DsButton(
                    key: const ValueKey('setting.unlockDelay.save'),
                    label: '保存自定义延迟',
                    icon: Icons.check_rounded,
                    onPressed: _saveCustom,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
