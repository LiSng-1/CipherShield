import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../l10n/l10n.dart';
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

    final AppLocalizations loc = l10n(context);

    return DsSection(
      title: loc.security_section_title,
      children: [
        DsSwitchTile(
          icon: Icons.lock_clock_outlined,
          title: loc.security_instant_lock_title,
          subtitle: loc.security_instant_lock_subtitle,
          value: st.instantLockOnBackground,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.instantLockOnBackground = v),
        ),
        if (!decoy)
          DsListTile(
            key: const ValueKey('security.unlockFailDelay'),
            icon: Icons.timer_off_outlined,
            title: loc.security_unlock_delay_title,
            subtitle: loc.security_unlock_delay_subtitle,
            trailing: value(unlockDelayLabel(context, st.unlockFailDelayMs)),
            onTap: () => showSettingsBottomSheet<void>(
              context: context,
              builder: (BuildContext _) => const UnlockDelaySheet(),
            ),
          ),
        if (!decoy) ...<Widget>[
          DsListTile(
            key: const ValueKey('security.failPolicy'),
            icon: Icons.policy_outlined,
            title: loc.security_fail_policy_title,
            subtitle: loc.security_fail_policy_options_summary,
            trailing: value(failPolicyLabel(failPolicyFrom(st.failPolicy))),
            onTap: () => showSettingOptionsSheet(
              context: context,
              title: loc.security_fail_policy_title,
              description: loc.security_fail_policy_description,
              current: failPolicyToJson(failPolicyFrom(st.failPolicy)),
              options: <SettingOption>[
                SettingOption(
                  'lock',
                  loc.security_fail_policy_lock_label,
                  subtitle: loc.security_fail_policy_lock_subtitle,
                ),
                SettingOption(
                  'lockAndDestroy',
                  loc.security_fail_policy_lock_destroy_label,
                  subtitle: loc.security_fail_policy_lock_destroy_subtitle,
                ),
                SettingOption(
                  'delayOnly',
                  loc.security_fail_policy_delay_label,
                  subtitle: loc.security_fail_policy_delay_subtitle,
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
              title: loc.security_fail_threshold_title,
              trailing: value(
                loc.security_fail_threshold_count(st.selfDestructThreshold),
              ),
              onTap: () {
                final int cur = st.selfDestructThreshold;
                final List<SettingOption> options = <SettingOption>[
                  if (cur != 5 && cur != 10 && cur != 20)
                    SettingOption(
                      '$cur',
                      loc.security_fail_threshold_count(cur),
                      subtitle: loc.security_fail_threshold_legacy_subtitle,
                    ),
                  SettingOption(
                    '5',
                    loc.security_fail_threshold_count(5),
                    subtitle: loc.security_fail_threshold_default_subtitle,
                  ),
                  SettingOption('10', loc.security_fail_threshold_count(10)),
                  SettingOption(
                    '20',
                    loc.security_fail_threshold_count(20),
                    subtitle: loc.security_fail_threshold_lenient_subtitle,
                  ),
                ];
                showSettingOptionsSheet(
                  context: context,
                  title: loc.security_fail_threshold_title,
                  description: loc.security_fail_threshold_description,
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
          title: loc.security_proximity_title,
          subtitle: loc.security_proximity_subtitle,
          value: st.proximityGuardEnabled,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.proximityGuardEnabled = v),
        ),
        DsSwitchTile(
          icon: Icons.keyboard_alt_outlined,
          title: loc.security_ime_switch_title,
          subtitle: loc.security_ime_switch_subtitle,
          value: st.imeAutoSwitch,
          onChanged: (bool v) =>
              notifier.set((AppSettings s) => s.imeAutoSwitch = v),
        ),
        if (!decoy) ...<Widget>[
          DsListTile(
            key: const ValueKey('security.duress'),
            icon: Icons.theater_comedy_outlined,
            title: loc.security_duress_title,
            subtitle: duressEnabled
                ? loc.security_duress_subtitle_enabled
                : loc.security_duress_subtitle_disabled,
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
                    duressEnabled
                        ? loc.security_status_enabled
                        : loc.security_status_disabled,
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
            title: loc.security_delete_password_title,
            subtitle: deleteEnabled
                ? loc.security_delete_password_subtitle_enabled
                : loc.security_delete_password_subtitle_disabled,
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
                    deleteEnabled
                        ? loc.security_status_enabled
                        : loc.security_status_disabled,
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
            title: loc.security_intrusion_log_title,
            subtitle: loc.security_intrusion_log_subtitle,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SecurityLogPage()),
            ),
          ),
          DsListTile(
            icon: Icons.radar_outlined,
            title: loc.security_env_check_title,
            subtitle: loc.security_env_check_subtitle,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const EnvCheckPage()),
            ),
          ),
          // Step 3（D6）：无效/不可用状态没有自动恢复路径，必须由用户显式重置。
          // 诱饵壳（decoy=true）隐藏；二次确认；只重写 tamper 状态，不删数据/不改密码。
          DsListTile(
            key: const ValueKey('security.resetTamperState'),
            icon: Icons.verified_user_outlined,
            title: loc.security_reset_tamper_title,
            subtitle: loc.security_reset_tamper_subtitle,
            onTap: () => unawaited(_confirmResetTamperState(context)),
          ),
          DsListTile(
            icon: Icons.masks_outlined,
            title: loc.security_disguise_shell_title,
            subtitle: loc.security_disguise_shell_subtitle,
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
      title: Text(l10n(ctx).security_reset_tamper_dialog_title),
      content: Text(l10n(ctx).security_reset_tamper_dialog_content),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(l10n(ctx).common_cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(l10n(ctx).security_reset_tamper_confirm),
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
        .showSnackBar(
          SnackBar(
            content: Text(l10n(context).security_reset_tamper_success),
          ),
        );
  } else {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(
      SnackBar(
        content: Text(l10n(context).security_reset_tamper_failed),
      ),
    );
  }
}

/// 解锁失败基础延迟的展示文案（设置列表与弹层共用）。
String unlockDelayLabel(BuildContext context, int ms) {
  final AppLocalizations loc = l10n(context);
  if (ms <= 0) return loc.security_unlock_delay_off;
  if (ms < 1000) return loc.security_unlock_delay_ms(ms);
  if (ms % 1000 == 0) return loc.security_unlock_delay_seconds(ms ~/ 1000);
  return loc.security_unlock_delay_seconds(
    (ms / 1000).toStringAsFixed(ms % 100 == 0 ? 1 : 2),
  );
}

/// 解锁失败延迟自定义弹层：常用预设可一键选择；也支持输入 0–60000 的任意整数毫秒。
/// 外形与所有设置选项弹层相同（统一不透明 surface + 顶部把手 + 标题）。
class UnlockDelaySheet extends ConsumerStatefulWidget {
  const UnlockDelaySheet({super.key});

  @override
  ConsumerState<UnlockDelaySheet> createState() => _UnlockDelaySheetState();
}

class _UnlockDelaySheetState extends ConsumerState<UnlockDelaySheet> {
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
      setState(
        () =>
            _error = l10n(
              context,
            ).security_custom_delay_error(kMaxUnlockFailDelayMs),
      );
      return;
    }
    setState(() => _error = null);
    _save(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings st = ref.watch(settingsProvider);
    final AppLocalizations loc = l10n(context);
    final List<SettingOption> presets = <SettingOption>[
      SettingOption(
        '0',
        loc.security_unlock_delay_off,
        subtitle: loc.security_unlock_delay_preset_off_subtitle,
      ),
      SettingOption('250', loc.security_unlock_delay_ms('250')),
      SettingOption('500', loc.security_unlock_delay_ms('500')),
      SettingOption('1000', loc.security_unlock_delay_seconds('1')),
      SettingOption('2000', loc.security_unlock_delay_seconds('2')),
      SettingOption('5000', loc.security_unlock_delay_seconds('5')),
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingSheetHeader(
              title: loc.security_unlock_delay_title,
              description: loc.security_unlock_delay_sheet_description,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.md),
              child: Column(
                children: <Widget>[
                  for (final SettingOption option in presets)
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
                  Text(
                    loc.security_custom_delay_title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: DsSpace.xs),
                  Text(
                    loc.security_custom_delay_hint(kMaxUnlockFailDelayMs),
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
                      hintText: loc.security_custom_delay_hint_example,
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
                    label: loc.security_custom_delay_save,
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
