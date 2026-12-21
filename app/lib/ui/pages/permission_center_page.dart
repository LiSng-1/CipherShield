import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/permission_bridge.dart';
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
    final String notifAction = notifOk
        ? ''
        : (!_status.notificationsRuntime || _notificationsNeedsSettings)
        ? '打开通知设置'
        : '去开启';
    final bool legacyOk =
        !_status.legacyStorageApplicable || _status.legacyStorageGranted;
    final String legacyAction = legacyOk
        ? ''
        : _legacyStorageNeedsSettings
        ? '打开应用设置'
        : '去开启';

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '权限管理',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '刷新权限状态',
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
            '这里集中列出密盾会用到的系统能力，以及小米「其他权限」对应的系统入口。'
            '只有你点击「去开启」时才会弹出系统授权；系统特殊权限由系统权限页管理。'
            '拒绝权限不会影响保险箱解锁与本地加解密。',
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
            title: '系统权限管理',
            caption: '小米「其他权限」从这里打开',
            children: <Widget>[
              _PermissionTile(
                key: const ValueKey('permission.system.all'),
                icon: Icons.admin_panel_settings_outlined,
                title: '应用权限管理（系统）',
                subtitle: '打开小米「其他权限」/系统应用权限页：剪贴板、设备动作与方向、应用列表、媒体音量控制、桌面快捷方式、锁屏显示、后台弹出界面、动态壁纸服务、链式启动管理等。',
                statusLabel: '系统管理',
                statusOk: false,
                actionLabel: '打开',
                actionBusy: _busy,
                onAction: _openAppPermissionSettings,
              ),
              _PermissionTile(
                key: const ValueKey('permission.system.appDetails'),
                icon: Icons.settings_outlined,
                title: '应用信息 / 电池与后台',
                subtitle: '自启动、省电策略、后台运行限制等由系统「应用信息」页管理。',
                statusLabel: '系统',
                statusOk: false,
                actionLabel: '打开',
                actionBusy: _busy,
                onAction: _openAppDetails,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: '可主动申请的权限',
            children: <Widget>[
              _PermissionTile(
                key: const ValueKey('permission.notifications'),
                icon: Icons.notifications_active_outlined,
                title: '通知权限',
                subtitle: _status.notificationsRuntime
                    ? '用于视频播放时显示通知栏 / 锁屏媒体控制与进度。不开启仍可正常在本机播放。'
                    : '当前系统没有运行时通知权限；如通知被关闭，可到系统设置中重新允许。',
                statusLabel: notifOk ? '已允许' : '未允许',
                statusOk: notifOk,
                actionLabel: notifAction,
                actionBusy: _busy,
                onAction: _requestNotifications,
              ),
              if (_status.legacyStorageApplicable)
                _PermissionTile(
                  key: const ValueKey('permission.legacyStorage'),
                  icon: Icons.sd_storage_outlined,
                  title: '旧版存储读写权限',
                  subtitle: 'Android 10 及以下用于删除导入的原文件与兼容旧目录访问。Android 11+ 已改用系统选择器授权，无需此权限。',
                  statusLabel: legacyOk ? '已允许' : '未允许',
                  statusOk: legacyOk,
                  actionLabel: legacyAction,
                  actionBusy: _busy,
                  onAction: _requestLegacyStorage,
                ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: '按次授权（无需常驻权限）',
            children: const <Widget>[
              _InfoTile(
                icon: Icons.photo_library_outlined,
                title: '相册 / 视频导入',
                subtitle: '通过系统照片选择器只读取你本次勾选的项目，不会获得整个媒体库的访问权。',
              ),
              _InfoTile(
                icon: Icons.folder_open_rounded,
                title: '文件 / 文件夹导入',
                subtitle: '由系统文件选择器按次授予读取权限；删除原文件还需要来源支持写权限或系统删除确认。',
              ),
              _InfoTile(
                icon: Icons.delete_sweep_outlined,
                title: '删除原文件',
                subtitle: 'Android 11+ 选择删除时会由系统弹出删除确认；取消/只读来源会保留原文件并明确提示。',
              ),
              _InfoTile(
                icon: Icons.fingerprint_rounded,
                title: '生物识别确认',
                subtitle: '仅用于导出、永久删除等已解锁操作的二次确认，不会用作免密解锁入口。',
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: '小米「其他权限」逐项说明',
            caption: '点按任一项打开系统权限页',
            children: <Widget>[
              _SystemPermissionRow(
                key: const ValueKey('permission.system.clipboard'),
                icon: Icons.content_paste_rounded,
                title: '剪贴板（读取 / 写入）',
                subtitle: '复制密码、文本等使用系统剪贴板；具体开关在系统权限页',
                statusLabel: '系统管理',
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.deviceMotion'),
                icon: Icons.screen_rotation_alt_outlined,
                title: '获取设备动作与方向',
                subtitle: '接近感应防护会读取距离传感器；具体开关在系统权限页',
                statusLabel: '系统管理',
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.appList'),
                icon: Icons.apps_rounded,
                title: '获取应用列表',
                subtitle: '伪装壳形象为内置原创图标清单；系统页可查看/管理',
                statusLabel: '系统管理',
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.mediaVolume'),
                icon: Icons.volume_up_outlined,
                title: '媒体音量控制',
                subtitle: '视频手势调节媒体音量（MODIFY_AUDIO_SETTINGS，安装时授予）',
                statusLabel: mediaOk ? '已允许' : '未允许',
                statusOk: mediaOk,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.shortcut'),
                icon: Icons.add_to_home_screen_rounded,
                title: '桌面快捷方式',
                subtitle: '本 App 不创建桌面快捷方式；可在系统权限页查看',
                statusLabel: '不申请',
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.lockScreen'),
                icon: Icons.lock_clock_outlined,
                title: '锁屏显示',
                subtitle: '媒体播放通知/锁屏媒体控制由系统权限中心管理',
                statusLabel: '系统管理',
                systemManaged: true,
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.backgroundPopup'),
                icon: Icons.picture_in_picture_alt_outlined,
                title: '后台弹出界面',
                subtitle: '本 App 不申请后台弹出界面；PiP 小窗使用系统画中画能力',
                statusLabel: '不申请',
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.wallpaper'),
                icon: Icons.wallpaper_outlined,
                title: '动态壁纸服务',
                subtitle: '本 App 不提供动态壁纸服务',
                statusLabel: '不申请',
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.chainLaunch'),
                icon: Icons.link_outlined,
                title: '链式启动管理',
                subtitle: '本 App 不申请关联启动/链式启动；可在系统权限页查看',
                statusLabel: '不申请',
                onTap: _openAppPermissionSettings,
              ),
              _SystemPermissionRow(
                key: const ValueKey('permission.system.smsNfc'),
                icon: Icons.sms_outlined,
                title: '短信 / 彩信 / 附近设备',
                subtitle: '本 App 不申请短信、彩信或附近设备权限',
                statusLabel: '不申请',
                onTap: _openAppPermissionSettings,
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          DsSection(
            title: '不申请的敏感权限',
            children: const <Widget>[
              _InfoTile(
                icon: Icons.shield_outlined,
                title: '保持克制',
                subtitle: '不申请悬浮窗、后台弹窗、无障碍、设备管理、通讯录、定位、相机或麦克风权限。',
              ),
            ],
          ),
          const SizedBox(height: DsSpace.xl),
          Center(
            child: TextButton(
              onPressed: _openSystemNotificationSettings,
              child: const Text('打开系统通知设置'),
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          Text(
            _status.sdkInt > 0
                ? '当前 Android API ${_status.sdkInt}。权限状态会随系统设置变化，返回此页时自动刷新。'
                : '当前环境不支持查询系统权限状态（桌面/测试会自动降级）。',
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
                label: Text(actionBusy ? '请求中…' : actionLabel),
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
