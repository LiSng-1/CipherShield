import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/permission_bridge.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';

/// 主动权限中心：集中列出 App 会用到的系统能力，用户清楚知道“给什么权限、为什么给”，
/// 并且只有点击按钮才发起系统授权。不会在进入页面时自动弹权限弹窗。
class PermissionCenterPage extends ConsumerStatefulWidget {
  const PermissionCenterPage({super.key});

  @override
  ConsumerState<PermissionCenterPage> createState() =>
      _PermissionCenterPageState();
}

class _PermissionCenterPageState extends ConsumerState<PermissionCenterPage>
    with WidgetsBindingObserver {
  PermissionStatusSnapshot _status = const PermissionStatusSnapshot();
  bool _loaded = false;
  bool _busy = false;
  bool _notificationsNeedsSettings = false;
  bool _legacyStorageNeedsSettings = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final PermissionStatusSnapshot next = await PermissionBridge.instance
        .status();
    if (!mounted) return;
    setState(() {
      _status = next;
      _loaded = true;
      if (next.notificationsGranted) {
        _notificationsNeedsSettings = false;
      }
      if (!next.legacyStorageApplicable || next.legacyStorageGranted) {
        _legacyStorageNeedsSettings = false;
      }
    });
  }

  Future<void> _requestNotifications() async {
    if (_busy) return;
    final PermissionBridge bridge = PermissionBridge.instance;
    final bool canRuntime = _status.notificationsRuntime;
    if (!canRuntime || _notificationsNeedsSettings) {
      await bridge.openNotificationSettings();
      return;
    }
    setState(() => _busy = true);
    final bool ok = await bridge.requestNotifications();
    if (!mounted) return;
    setState(() {
      _busy = false;
      // 系统已拒绝过一次通常不会再弹；改为引导用户去系统通知设置手动开启。
      _notificationsNeedsSettings = !ok;
    });
    await _refresh();
  }

  Future<void> _requestLegacyStorage() async {
    if (_busy) return;
    final PermissionBridge bridge = PermissionBridge.instance;
    if (_legacyStorageNeedsSettings) {
      await bridge.openAppDetails();
      return;
    }
    setState(() => _busy = true);
    final bool ok = await bridge.requestLegacyStorage();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _legacyStorageNeedsSettings = !ok;
    });
    await _refresh();
  }

  Future<void> _openSystemNotificationSettings() async {
    await PermissionBridge.instance.openNotificationSettings();
  }

  Future<void> _openAppDetails() async {
    await PermissionBridge.instance.openAppDetails();
  }

  Future<void> _openAppPermissionSettings() async {
    final bool ok = await PermissionBridge.instance.openAppPermissionSettings();
    if (!ok && mounted) {
      // 极端 ROM 连标准应用信息页都打不开时，退到通知设置仍保留一个系统出口。
      await PermissionBridge.instance.openNotificationSettings();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool notifOk = _status.notificationsGranted;
    final bool mediaOk = _status.mediaVolumeControlGranted;
    final AppLocalizations loc = l10n(context);
    final String notifAction = notifOk
        ? ''
        : (!_status.notificationsRuntime || _notificationsNeedsSettings)
        ? loc.permission_action_open_notification_settings
        : loc.permission_action_go_enable;
    final bool legacyOk =
        !_status.legacyStorageApplicable || _status.legacyStorageGranted;
    final String legacyAction = legacyOk
        ? ''
        : _legacyStorageNeedsSettings
        ? loc.permission_action_open_app_settings
        : loc.permission_action_go_enable;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          loc.permission_page_title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: loc.permission_refresh_tooltip,
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.md,
          DsSpace.lg,
          DsSpace.xxxl,
        ),
        children: [
          Text(
            loc.permission_intro,
            style: TextStyle(
              fontSize: 12.5,
              color: DsColors.textSecondary,
              height: 1.55,
            ),
          ),
          if (!_loaded) ...<Widget>[
            const SizedBox(height: DsSpace.md),
            const LinearProgressIndicator(minHeight: 2),
          ],
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: loc.permission_section_system,
            caption: loc.permission_section_system_caption,
            children: <Widget>[
              _PermissionTile(
                key: const ValueKey('permission.system.all'),
                icon: Icons.admin_panel_settings_outlined,
                title: loc.permission_system_all_title,
                subtitle: loc.permission_system_all_subtitle,
                statusLabel: loc.permission_status_system_managed,
                statusOk: false,
                actionLabel: loc.permission_action_open,
                actionBusy: _busy,
                onAction: _openAppPermissionSettings,
              ),
              _PermissionTile(
                key: const ValueKey('permission.system.appDetails'),
                icon: Icons.settings_outlined,
                title: loc.permission_system_app_details_title,
                subtitle: loc.permission_system_app_details_subtitle,
                statusLabel: loc.permission_status_system,
                statusOk: false,
                actionLabel: loc.permission_action_open,
                actionBusy: _busy,
                onAction: _openAppDetails,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: loc.permission_section_requestable,
            children: <Widget>[
              _PermissionTile(
                key: const ValueKey('permission.notifications'),
                icon: Icons.notifications_active_outlined,
                title: loc.permission_notifications_title,
                subtitle: _status.notificationsRuntime
                    ? loc.permission_notifications_subtitle_runtime
                    : loc.permission_notifications_subtitle_none,
                statusLabel: notifOk
                    ? loc.permission_status_granted
                    : loc.permission_status_denied,
                statusOk: notifOk,
                actionLabel: notifAction,
                actionBusy: _busy,
                onAction: _requestNotifications,
              ),
              if (_status.legacyStorageApplicable)
                _PermissionTile(
                  key: const ValueKey('permission.legacyStorage'),
                  icon: Icons.sd_storage_outlined,
                  title: loc.permission_legacy_storage_title,
                  subtitle: loc.permission_legacy_storage_subtitle,
                  statusLabel: legacyOk
                      ? loc.permission_status_granted
                      : loc.permission_status_denied,
                  statusOk: legacyOk,
                  actionLabel: legacyAction,
                  actionBusy: _busy,
                  onAction: _requestLegacyStorage,
                ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: loc.permission_section_on_demand,
            children: <Widget>[
              _InfoTile(
                icon: Icons.photo_library_outlined,
                title: loc.permission_info_album_title,
                subtitle: loc.permission_info_album_subtitle,
              ),
              _InfoTile(
                icon: Icons.folder_open_rounded,
                title: loc.permission_info_files_title,
                subtitle: loc.permission_info_files_subtitle,
              ),
              _InfoTile(
                icon: Icons.delete_sweep_outlined,
                title: loc.permission_info_delete_title,
                subtitle: loc.permission_info_delete_subtitle,
              ),
              _InfoTile(
                icon: Icons.fingerprint_rounded,
                title: loc.permission_info_biometric_title,
                subtitle: loc.permission_info_biometric_subtitle,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: loc.permission_section_miui,
            caption: loc.permission_section_miui_caption,
            children: <Widget>[
              _SystemPermissionRow(
                key: const ValueKey('permission.system.clipboard'),
                icon: Icons.content_paste_rounded,
                title: loc.permission_clipboard_title,
                subtitle: loc.permission_clipboard_subtitle,
                statusLabel: loc.permission_status_system_managed,
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.deviceMotion'),
                icon: Icons.screen_rotation_alt_outlined,
                title: loc.permission_motion_title,
                subtitle: loc.permission_motion_subtitle,
                statusLabel: loc.permission_status_system_managed,
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.appList'),
                icon: Icons.apps_rounded,
                title: loc.permission_app_list_title,
                subtitle: loc.permission_app_list_subtitle,
                statusLabel: loc.permission_status_system_managed,
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.mediaVolume'),
                icon: Icons.volume_up_outlined,
                title: loc.permission_media_volume_title,
                subtitle: loc.permission_media_volume_subtitle,
                statusLabel: mediaOk
                    ? loc.permission_status_granted
                    : loc.permission_status_denied,
                statusOk: mediaOk,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.shortcut'),
                icon: Icons.add_to_home_screen_rounded,
                title: loc.permission_shortcut_title,
                subtitle: loc.permission_shortcut_subtitle,
                statusLabel: loc.permission_status_not_requested,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.lockScreen'),
                icon: Icons.lock_clock_outlined,
                title: loc.permission_lock_screen_title,
                subtitle: loc.permission_lock_screen_subtitle,
                statusLabel: loc.permission_status_system_managed,
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.backgroundPopup'),
                icon: Icons.picture_in_picture_alt_outlined,
                title: loc.permission_background_popup_title,
                subtitle: loc.permission_background_popup_subtitle,
                statusLabel: loc.permission_status_not_requested,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.wallpaper'),
                icon: Icons.wallpaper_outlined,
                title: loc.permission_wallpaper_title,
                subtitle: loc.permission_wallpaper_subtitle,
                statusLabel: loc.permission_status_not_requested,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.chainLaunch'),
                icon: Icons.link_outlined,
                title: loc.permission_chain_launch_title,
                subtitle: loc.permission_chain_launch_subtitle,
                statusLabel: loc.permission_status_not_requested,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.smsNfc'),
                icon: Icons.sms_outlined,
                title: loc.permission_sms_nfc_title,
                subtitle: loc.permission_sms_nfc_subtitle,
                statusLabel: loc.permission_status_not_requested,
                onTap: _openAppPermissionSettings,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: loc.permission_section_restrained,
            children: <Widget>[
              _InfoTile(
                icon: Icons.shield_outlined,
                title: loc.permission_restrained_title,
                subtitle: loc.permission_restrained_subtitle,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          Center(
            child: TextButton(
              onPressed: _openSystemNotificationSettings,
              child: Text(loc.permission_action_open_system_notification_settings),
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          Text(
            _status.sdkInt > 0
                ? loc.permission_footer_sdk(_status.sdkInt)
                : loc.permission_footer_unsupported,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
          ),
        ],
      ),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    required this.statusOk,
    required this.actionLabel,
    required this.actionBusy,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String statusLabel;
  final bool statusOk;
  final String actionLabel;
  final bool actionBusy;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: statusOk ? DsColors.successSoft : DsColors.primarySoft,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: statusOk ? DsColors.success : DsColors.primary,
                ),
              ),
              const SizedBox(width: DsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: statusOk
                                ? DsColors.successSoft
                                : DsColors.outline.withValues(alpha: 0.4),
                            borderRadius: BorderRadius.circular(DsRadius.pill),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: statusOk
                                  ? DsColors.success
                                  : DsColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (actionLabel.isNotEmpty) ...<Widget>[
            const SizedBox(height: DsSpace.sm),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                key: ValueKey<String>('permission.action.$title'),
                onPressed: actionBusy ? null : onAction,
                icon: actionBusy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                      : const Icon(Icons.lock_open_rounded, size: 17),
                label: Text(
                  actionBusy
                      ? l10n(context).permission_action_requesting
                      : actionLabel,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 小米「其他权限」对应项：紧凑行，点按直接打开系统权限页（或 MIUI 权限编辑器）。
class _SystemPermissionRow extends StatelessWidget {
  const _SystemPermissionRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.statusLabel,
    this.statusOk = false,
    this.systemManaged = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String statusLabel;
  final bool statusOk;
  final bool systemManaged;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color badgeColor = statusOk
        ? DsColors.success
        : systemManaged
        ? DsColors.primary
        : DsColors.textSecondary;
    final Color badgeBg = statusOk
        ? DsColors.successSoft
        : systemManaged
        ? DsColors.primarySoft
        : DsColors.outline.withValues(alpha: 0.35);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpace.lg,
          vertical: 12,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              icon,
              size: 20,
              color: statusOk ? DsColors.success : DsColors.primary,
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(DsRadius.pill),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: badgeColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: DsColors.textTertiary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.4,
                    ),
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

class _InfoTile extends StatelessWidget {
  const _InfoTile({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: DsColors.primary),
          const SizedBox(width: DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: DsColors.textSecondary,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
