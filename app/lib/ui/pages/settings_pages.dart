import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../data/app_settings.dart';
import '../../data/library_controller.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../data/version.g.dart';
import '../ds/ds_card.dart';
import '../ds/ds_list_tile.dart';
import '../ds/ds_misc.dart';
import '../theme/app_transition.dart';
import '../theme/ds_tokens.dart';
import '../widgets/capsule_editor_sheet.dart';
import '../widgets/change_password_sheet.dart';
import '../widgets/preview_veil.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/security_settings_section.dart';
import 'backup_page.dart';
import 'dedup_page.dart';
import 'encryption_guide_page.dart';
import 'recycle_page.dart';
import 'storage_analysis_page.dart';

/// 设置二级页通用值文本。
class SettingsValueText extends StatelessWidget {
  const SettingsValueText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(fontSize: 13.5, color: DsColors.textSecondary),
    );
  }
}

String themeModeLabel(String mode) => switch (mode) {
  'light' => '浅色',
  'dark' => '深色',
  _ => '跟随系统',
};

/// 主题模式选择弹层：浅色 / 深色 / 跟随系统。走统一设置选项弹层样式。
Future<void> showThemeModeSheet(BuildContext context, WidgetRef ref) async {
  final AppSettings st = ref.read(settingsProvider);
  await showSettingOptionsSheet(
    context: context,
    title: '主题模式',
    description: '选择界面外观；跟随系统会随系统深色模式自动切换',
    current: st.themeMode,
    options: const <SettingOption>[
      SettingOption('light', '浅色', subtitle: '默认白色背景'),
      SettingOption('dark', '深色', subtitle: '默认黑色背景'),
      SettingOption('system', '跟随系统', subtitle: '随系统深色模式自动切换'),
    ],
    onSelected: (String v) => ref
        .read(settingsProvider.notifier)
        .set((AppSettings s) => s.themeMode = v),
  );
}

/// 二级页壳：AppBar + 可滚动内容。
class _SubPageScaffold extends StatelessWidget {
  const _SubPageScaffold({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.md,
            DsSpace.lg,
            DsSpace.xxxl,
          ),
          children: children,
        ),
      ),
    );
  }
}

/// 外观设置：主题模式、深色时间表、网格/缩略图、触感与动效。
class AppearanceSettingsPage extends ConsumerWidget {
  const AppearanceSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings st = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    return _SubPageScaffold(
      title: '外观',
      children: <Widget>[
        DsSection(
          title: '主题',
          children: <Widget>[
            DsListTile(
              icon: Icons.palette_outlined,
              title: '主题模式',
              trailing: SettingsValueText(themeModeLabel(st.themeMode)),
              showChevron: false,
              onTap: () => showThemeModeSheet(context, ref),
            ),
            DsSwitchTile(
              icon: Icons.dark_mode_outlined,
              title: '深色时间表',
              subtitle: st.darkScheduleEnabled ? '到点自动切换深色，支持跨午夜' : '关闭（按主题模式）',
              value: st.darkScheduleEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.darkScheduleEnabled = v),
            ),
            if (st.darkScheduleEnabled) ...<Widget>[
              DsListTile(
                icon: Icons.schedule_outlined,
                title: '深色开始时间',
                trailing: SettingsValueText('${st.darkFromHour}:00'),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: '深色开始时间',
                  description: '到点自动进入深色模式（支持跨午夜）',
                  current: '${st.darkFromHour}',
                  options: <SettingOption>[
                    for (int h = 0; h < 24; h++)
                      SettingOption('$h', '${h.toString().padLeft(2, '0')}:00'),
                  ],
                  onSelected: (String v) => notifier.set(
                    (AppSettings s) => s.darkFromHour = int.parse(v),
                  ),
                ),
              ),
              DsListTile(
                icon: Icons.schedule_outlined,
                title: '深色结束时间',
                trailing: SettingsValueText('${st.darkToHour}:00'),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: '深色结束时间',
                  description: '到点自动切回浅色 / 跟随系统',
                  current: '${st.darkToHour}',
                  options: <SettingOption>[
                    for (int h = 0; h < 24; h++)
                      SettingOption('$h', '${h.toString().padLeft(2, '0')}:00'),
                  ],
                  onSelected: (String v) => notifier.set(
                    (AppSettings s) => s.darkToHour = int.parse(v),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: '界面',
          children: <Widget>[
            DsListTile(
              icon: Icons.auto_awesome_outlined,
              title: '液态玻璃',
              trailing: SettingsValueText(
                st.glassStyle == 'full' ? '完整' : '轻量',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '液态玻璃',
                description: '完整档高光/折射更丰富但更耗 GPU；轻量档保留玻璃胶囊与弹簧，更流畅',
                current: st.glassStyle,
                options: const <SettingOption>[
                  SettingOption('lite', '轻量', subtitle: '推荐 · 流畅优先'),
                  SettingOption('full', '完整', subtitle: '高光/内容折射更丰富，高刷设备更佳'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) =>
                      s.glassStyle = AppSettings.normalizeGlassStyle(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.grid_view_rounded,
              title: '网格列数',
              trailing: SettingsValueText('${st.gridColumns} 列'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '网格列数',
                description: '也可在网格上双指捏合快速调整',
                current: '${st.gridColumns}',
                options: const <SettingOption>[
                  SettingOption('2', '2 列'),
                  SettingOption('3', '3 列', subtitle: '默认'),
                  SettingOption('4', '4 列'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridColumns = int.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.rounded_corner_rounded,
              title: '网格圆角',
              trailing: SettingsValueText(
                '${st.gridCorner.toStringAsFixed(0)} dp',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '网格圆角',
                description: '图片/视频缩略图卡片的圆角大小',
                current: st.gridCorner.toString(),
                options: const <SettingOption>[
                  SettingOption('8.0', '8 dp', subtitle: '更方正'),
                  SettingOption('12.0', '12 dp'),
                  SettingOption('16.0', '16 dp', subtitle: '默认（推荐）'),
                  SettingOption('20.0', '20 dp'),
                  SettingOption('24.0', '24 dp', subtitle: '更圆润'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridCorner = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.grid_on_rounded,
              title: '网格间距',
              trailing: SettingsValueText(
                '${st.gridSpacing.toStringAsFixed(0)} dp',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '网格间距',
                description: '相邻缩略图之间的留白',
                current: st.gridSpacing.toString(),
                options: const <SettingOption>[
                  SettingOption('2.0', '2 dp', subtitle: '更紧凑'),
                  SettingOption('4.0', '4 dp'),
                  SettingOption('5.0', '5 dp', subtitle: '默认'),
                  SettingOption('8.0', '8 dp'),
                  SettingOption('10.0', '10 dp', subtitle: '更疏朗'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridSpacing = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.hd_outlined,
              title: '缩略图质量',
              subtitle: '对之后导入的图片/视频缩略图生效',
              trailing: SettingsValueText('${st.thumbQualityPx} px'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '缩略图质量',
                description: '对之后导入的图片/视频缩略图生效',
                current: '${st.thumbQualityPx}',
                options: const <SettingOption>[
                  SettingOption('256', '256 px', subtitle: '更省内存'),
                  SettingOption('512', '512 px', subtitle: '平衡（推荐）'),
                  SettingOption('1024', '1024 px', subtitle: '更清晰，占内存更多'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.thumbQualityPx = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.view_agenda_outlined,
              title: '时间轴分组',
              subtitle: '按年 → 日分组展示',
              value: st.timelineGrouped,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.timelineGrouped = v),
            ),
            DsSwitchTile(
              icon: Icons.vibration_rounded,
              title: '触感反馈',
              subtitle: '选择、多选等操作的触觉反馈',
              value: st.hapticEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.hapticEnabled = v),
            ),
            if (st.hapticEnabled)
              DsListTile(
                icon: Icons.tune_rounded,
                title: '触感强度',
                trailing: SettingsValueText(switch (st.hapticStrength) {
                  'light' => '轻',
                  'heavy' => '强',
                  _ => '中',
                }),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: '触感强度',
                  current: st.hapticStrength,
                  options: const <SettingOption>[
                    SettingOption('light', '轻'),
                    SettingOption('medium', '中'),
                    SettingOption('heavy', '强'),
                  ],
                  onSelected: (String v) =>
                      notifier.set((AppSettings s) => s.hapticStrength = v),
                ),
              ),
            DsSwitchTile(
              icon: Icons.motion_photos_off_outlined,
              title: '减少动效',
              subtitle: '取消位移/缩放/弹簧；Tab 切页与页面进入/返回仅保留淡化（约 100–300ms）',
              value: st.reduceMotion,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.reduceMotion = v),
            ),
            DsListTile(
              key: const ValueKey('appearance.appTransition'),
              icon: Icons.animation_rounded,
              title: '页面切换动效',
              subtitle: '底部 Tab 切换与页面进入/返回的过渡风格；减少动效开启时统一退化为淡化',
              trailing: SettingsValueText(
                switch (appTransitionModeFrom(st.appTransition)) {
                  AppTransitionMode.fade => '淡入淡出',
                  AppTransitionMode.slide => '滑动',
                  AppTransitionMode.zoom => '缩放淡入',
                },
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '页面切换动效',
                description: '底部 Tab 切换与页面进入/返回的过渡风格',
                current: appTransitionModeToJson(
                  appTransitionModeFrom(st.appTransition),
                ),
                options: const <SettingOption>[
                  SettingOption(
                    'fade',
                    '淡入淡出',
                    subtitle: '旧页淡出、新页淡入叠加（推荐）',
                  ),
                  SettingOption('slide', '滑动', subtitle: '新页从右滑入、旧页左移'),
                  SettingOption('zoom', '缩放淡入', subtitle: '新页轻微缩放 + 淡入'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.appTransition = appTransitionModeToJson(
                    appTransitionModeFrom(v),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        // 相册分类胶囊管理入口（docs/18 §5.1）：与长按胶囊打开的是同一面板。
        DsSection(
          title: '相册分类',
          children: <Widget>[
            DsListTile(
              key: const ValueKey('appearance.capsules'),
              icon: Icons.sell_outlined,
              title: '分类胶囊管理',
              subtitle: '显示/隐藏预设 · 排序 · 新建自定义筛选胶囊',
              onTap: () => showCapsuleEditorSheet(context),
            ),
          ],
        ),
      ],
    );
  }
}

/// 安全设置：基础安全项 + 进阶安全项。
class SecuritySettingsPage extends ConsumerWidget {
  const SecuritySettingsPage({super.key, this.decoy = false});
  final bool decoy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings st = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    return _SubPageScaffold(
      title: '安全',
      children: <Widget>[
        DsSection(
          title: '安全',
          children: <Widget>[
            DsListTile(
              icon: Icons.timer_outlined,
              title: '自动锁定',
              trailing: SettingsValueText('${st.autoLockSeconds} 秒'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '自动锁定',
                description: '切到后台后经过该时间自动锁定；导入/导出、画中画或后台播放进行中会延后锁定',
                current: '${st.autoLockSeconds}',
                options: const <SettingOption>[
                  SettingOption('15', '15 秒'),
                  SettingOption('30', '30 秒'),
                  SettingOption('60', '1 分钟'),
                  SettingOption('120', '2 分钟'),
                  SettingOption('300', '5 分钟'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.autoLockSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.screenshot_monitor_outlined,
              title: '截屏保护',
              subtitle: '禁止截屏与最近任务预览；解锁/密码页面始终受保护',
              value: st.screenshotProtection,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.screenshotProtection = v),
            ),
            DsListTile(
              key: const ValueKey('security.previewVeil'),
              icon: Icons.blur_on_rounded,
              title: '预览遮挡',
              subtitle: '遮挡缩略图内容防肩窥；截图防泄由截屏保护（FLAG_SECURE）负责',
              trailing: SettingsValueText(switch (previewVeilModeFrom(
                st.previewVeilMode,
                st.blurPreviews,
              )) {
                PreviewVeilMode.mosaic => '马赛克',
                PreviewVeilMode.mosaicSoft => '软边马赛克',
                PreviewVeilMode.block => '色块化',
                PreviewVeilMode.smear => '涂抹',
                PreviewVeilMode.oil => '油画',
                PreviewVeilMode.halftone => '半色调',
                PreviewVeilMode.blur => '高斯模糊',
                PreviewVeilMode.off => '关闭',
              }),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '预览遮挡',
                description: '遮挡缩略图内容防肩窥；截图防泄由截屏保护（FLAG_SECURE）负责',
                current: previewVeilModeToJson(
                  previewVeilModeFrom(st.previewVeilMode, st.blurPreviews),
                ),
                options: const <SettingOption>[
                  SettingOption('off', '关闭', subtitle: '缩略图原样显示'),
                  SettingOption(
                    'mosaic',
                    '马赛克（推荐）',
                    subtitle: '硬边像素块遮挡，几乎零 GPU 开销',
                  ),
                  SettingOption(
                    'mosaicSoft',
                    '软边马赛克',
                    subtitle: '柔和像素块遮挡，零 GPU 开销',
                  ),
                  SettingOption(
                    'block',
                    '色块化',
                    subtitle: '纯色块拼贴，遮挡更强、解码更省',
                  ),
                  SettingOption(
                    'smear',
                    '涂抹',
                    subtitle: '流动涂抹遮挡，一次性处理无持续开销',
                  ),
                  SettingOption(
                    'oil',
                    '油画',
                    subtitle: '油画色块遮挡，一次性处理无持续开销',
                  ),
                  SettingOption(
                    'halftone',
                    '半色调',
                    subtitle: '彩色网点遮挡，一次性处理无持续开销',
                  ),
                  SettingOption('blur', '高斯模糊', subtitle: '更柔和的小纹理模糊，开销略高'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.previewVeilMode = previewVeilModeToJson(
                    previewVeilModeFrom(v, s.blurPreviews),
                  ),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.image_not_supported_outlined,
              title: '导出时剥离 EXIF',
              subtitle: '≤64MB 且可解码的 JPEG 重编码去除 EXIF/定位；其他格式原样导出',
              value: st.stripExifOnExport,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.stripExifOnExport = v),
            ),
            if (!decoy)
              DsListTile(
                icon: Icons.password_rounded,
                title: '修改主密码',
                subtitle: '验证原密码后设置新密码',
                onTap: () => showDsSheet<void>(
                  context: context,
                  builder: (BuildContext ctx) => const ChangePasswordSheet(),
                ),
              ),
            DsListTile(
              icon: Icons.lock_outline_rounded,
              title: '立即锁定',
              subtitle: '关闭会话并清除内存密钥',
              onTap: () {
                // 安全/设置是压栈的二级页：先退出业务路由，再换回锁屏，
                // 否则根 home 已切成锁屏但旧二级页仍盖在 Navigator 顶部。
                // 先清掉提示条：popUntil 期间仍带 Hero 的 SnackBar 会与
                // 正在退场的路由重复，触发 Hero tag 冲突。
                final ScaffoldMessengerState? messenger =
                    ScaffoldMessenger.maybeOf(context);
                messenger?.clearSnackBars();
                // clearSnackBars 仍走退场动画，Hero 还在树上；立即移除当前条。
                messenger?.removeCurrentSnackBar();
                Navigator.of(context)
                    .popUntil((Route<dynamic> route) => route.isFirst);
                ref.read(vaultControllerProvider.notifier).lock();
                ref.read(stageProvider.notifier).go(AppStage.lock);
              },
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        SecurityExtraSection(decoy: decoy),
      ],
    );
  }
}

/// 播放与查看器设置。
class PlaybackSettingsPage extends ConsumerWidget {
  const PlaybackSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings st = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    return _SubPageScaffold(
      title: '播放与查看器',
      children: <Widget>[
        DsSection(
          title: '播放',
          children: <Widget>[
            DsListTile(
              icon: Icons.speed_rounded,
              title: '默认倍速',
              trailing: SettingsValueText(
                '${st.defaultPlaybackSpeed.toStringAsFixed(st.defaultPlaybackSpeed == 1.0 ? 1 : 2)}x',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '默认倍速',
                description: '新打开视频时的初始播放速度',
                current: st.defaultPlaybackSpeed.toString(),
                options: const <SettingOption>[
                  SettingOption('0.5', '0.5x', subtitle: '慢放'),
                  SettingOption('0.75', '0.75x'),
                  SettingOption('1.0', '1.0x'),
                  SettingOption('1.25', '1.25x'),
                  SettingOption('1.5', '1.5x'),
                  SettingOption('2.0', '2.0x'),
                  SettingOption('3.0', '3.0x'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.defaultPlaybackSpeed = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.fast_forward_rounded,
              title: '长按倍速',
              trailing: SettingsValueText(
                st.longPressSpeed <= 0 ? '3.0x（默认）' : '${st.longPressSpeed}x',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '长按倍速',
                description: '播放中长按画面时的临时播放速度，松手恢复',
                current: st.longPressSpeed.toString(),
                options: const <SettingOption>[
                  SettingOption('0.0', '默认（3.0x）'),
                  SettingOption('2.0', '2.0x'),
                  SettingOption('3.0', '3.0x'),
                  SettingOption('5.0', '5.0x'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.longPressSpeed = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.skip_next_outlined,
              title: '片头跳过',
              trailing: SettingsValueText(
                st.introSkipSeconds <= 0 ? '关闭' : '${st.introSkipSeconds} 秒',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '片头跳过',
                description: '打开视频且没有合法续播点时，自动从该秒数开始播放',
                current: '${st.introSkipSeconds}',
                options: const <SettingOption>[
                  SettingOption('0', '关闭'),
                  SettingOption('3', '3 秒'),
                  SettingOption('5', '5 秒'),
                  SettingOption('10', '10 秒'),
                  SettingOption('15', '15 秒'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.introSkipSeconds = int.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.skip_previous_outlined,
              title: '片尾跳过',
              trailing: SettingsValueText(
                st.endSkipSeconds <= 0 ? '关闭' : '${st.endSkipSeconds} 秒',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '片尾跳过',
                description: '临近结尾时自动跳到下一集（需开启自动连播；单集循环优先）',
                current: '${st.endSkipSeconds}',
                options: const <SettingOption>[
                  SettingOption('0', '关闭'),
                  SettingOption('3', '3 秒'),
                  SettingOption('5', '5 秒'),
                  SettingOption('10', '10 秒'),
                  SettingOption('15', '15 秒'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.endSkipSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.skip_next_outlined,
              title: '自动连播',
              value: st.autoPlayNext,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.autoPlayNext = v),
            ),
            DsSwitchTile(
              icon: Icons.history_rounded,
              title: '记忆播放位置',
              value: st.rememberPosition,
              onChanged: (bool v) {
                notifier.set((AppSettings s) => s.rememberPosition = v);
                // 关闭时同时清掉已有续播点，避免再次开启后恢复到旧位置。
                if (!v) {
                  unawaited(
                    ref.read(libraryProvider.notifier).clearPlaybackPositions(),
                  );
                }
              },
            ),
            DsListTile(
              icon: Icons.fast_rewind_rounded,
              title: '快进 / 快退步长',
              subtitle: '双击画面或使用控制条快进/快退时的步长，画中画按钮同步生效',
              trailing: SettingsValueText('${st.seekStepSeconds} 秒'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '快进 / 快退步长',
                current: '${st.seekStepSeconds}',
                options: const <SettingOption>[
                  SettingOption('5', '5 秒'),
                  SettingOption('10', '10 秒', subtitle: '默认'),
                  SettingOption('15', '15 秒'),
                  SettingOption('30', '30 秒'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.seekStepSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.headphones_outlined,
              title: '后台播放',
              subtitle: '画中画始终继续；开启后切到后台也继续（与其他 App 混音、互不抢焦点）',
              value: st.backgroundPlay,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.backgroundPlay = v),
            ),
            DsSwitchTile(
              icon: Icons.picture_in_picture_alt_rounded,
              title: '画中画小窗',
              subtitle: '播放中按 Home 自动进入小窗（PIP）',
              value: st.autoPipEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.autoPipEnabled = v),
            ),
            DsSwitchTile(
              icon: Icons.volume_off_rounded,
              title: '静音启动',
              subtitle: '每次打开新视频先静音，进入播放器后可手动开启声音',
              value: st.videoMuteStart,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.videoMuteStart = v),
            ),
            DsSwitchTile(
              icon: Icons.brightness_6_outlined,
              title: '记住播放亮度',
              subtitle: '打开视频时恢复上次播放器窗口亮度；关闭后不跨次恢复',
              value: st.rememberBrightness,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.rememberBrightness = v),
            ),
            DsListTile(
              icon: Icons.graphic_eq_rounded,
              title: '响度增强',
              subtitle: '经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持',
              trailing: SettingsValueText(
                st.loudnessBoostDb <= 0
                    ? '关闭'
                    : '${st.loudnessBoostDb.toStringAsFixed(0)} dB',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '响度增强',
                description:
                    '经系统 LoudnessEnhancer 提升媒体输出增益；部分机型/播放器可能不支持，需以实际听感为准',
                current: st.loudnessBoostDb.toString(),
                options: const <SettingOption>[
                  SettingOption('0.0', '关闭'),
                  SettingOption('3.0', '3 dB'),
                  SettingOption('6.0', '6 dB'),
                  SettingOption('9.0', '9 dB'),
                  SettingOption('12.0', '12 dB'),
                  SettingOption('15.0', '15 dB'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.loudnessBoostDb = double.parse(v),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: '查看器',
          children: <Widget>[
            DsListTile(
              icon: Icons.contrast_rounded,
              title: '查看器留白浓度',
              trailing: SettingsValueText(
                '${(st.viewerDimAlpha * 100).round()}%',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '查看器留白浓度',
                description: '图片外背景的遮罩浓度；数值越低越能透出下层界面',
                current: st.viewerDimAlpha.toString(),
                options: const <SettingOption>[
                  SettingOption('1.0', '100%', subtitle: '不透视下层界面'),
                  SettingOption('0.75', '75%'),
                  SettingOption('0.5', '50%'),
                  SettingOption('0.25', '25%', subtitle: '透视更多背景'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.viewerDimAlpha = double.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.touch_app_outlined,
              title: '查看器手势提示',
              subtitle: '打开查看器时短暂显示手势说明',
              value: st.showGestureHints,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.showGestureHints = v),
            ),
            DsSwitchTile(
              icon: Icons.view_carousel_outlined,
              title: '底部胶片条',
              subtitle: '图片查看器底部显示可滑动的缩略图条',
              value: st.filmStripEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.filmStripEnabled = v),
            ),
            DsListTile(
              icon: Icons.zoom_in_rounded,
              title: '双击缩放倍率',
              trailing: SettingsValueText('${st.doubleTapZoom}x'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '双击缩放倍率',
                description: '在图片查看器双击画面时放大到的倍率',
                current: st.doubleTapZoom.toString(),
                options: const <SettingOption>[
                  SettingOption('2.0', '2.0x'),
                  SettingOption('2.5', '2.5x', subtitle: '默认'),
                  SettingOption('3.0', '3.0x'),
                  SettingOption('4.0', '4.0x'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.doubleTapZoom = double.parse(v),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 数据与备份设置。
class DataSettingsPage extends ConsumerWidget {
  const DataSettingsPage({super.key, this.decoy = false});
  final bool decoy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppSettings st = ref.watch(settingsProvider);
    final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
    return _SubPageScaffold(
      title: decoy ? '数据' : '数据与备份',
      children: <Widget>[
        DsSection(
          title: decoy ? '数据' : '数据与备份',
          children: <Widget>[
            DsSwitchTile(
              icon: Icons.drive_file_move_outline,
              title: '导入后询问删除原文件',
              subtitle: '成功导入后提供「保留 / 删除」选择；删除时显示进度，失败或隔离文件保留',
              value: st.importMoveEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.importMoveEnabled = v),
            ),
            DsListTile(
              icon: Icons.rule_rounded,
              title: '大文件筛选阈值',
              subtitle: '「大文件」筛选胶囊使用的体积阈值',
              trailing: SettingsValueText('${st.ruleLargeMb} MB'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '大文件筛选阈值',
                current: '${st.ruleLargeMb}',
                options: const <SettingOption>[
                  SettingOption('5', '5 MB'),
                  SettingOption('10', '10 MB', subtitle: '默认'),
                  SettingOption('25', '25 MB'),
                  SettingOption('50', '50 MB'),
                  SettingOption('100', '100 MB'),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.ruleLargeMb = int.parse(v),
                ),
              ),
            ),
            if (!decoy)
              DsListTile(
                icon: Icons.backup_outlined,
                title: '整库备份（CBBX）',
                subtitle: '创建整库备份 / 从备份恢复',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BackupPage()),
                ),
              ),
            DsListTile(
              icon: Icons.pie_chart_outline_rounded,
              title: '存储分析',
              subtitle: '分类占用、回收站与密文占盘',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const StorageAnalysisPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.auto_delete_outlined,
              title: '回收站保留期',
              subtitle: '到期项目会在下次解锁或修改保留期时自动彻底删除',
              trailing: SettingsValueText('${st.recycleRetentionDays} 天'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: '回收站保留期',
                description: '到期项目将自动彻底删除且无法恢复；缩短保留期会立即清理已超期的项目',
                current: '${st.recycleRetentionDays}',
                options: const <SettingOption>[
                  SettingOption('7', '7 天', subtitle: '更快释放空间'),
                  SettingOption('30', '30 天', subtitle: '默认'),
                  SettingOption('60', '60 天'),
                  SettingOption('90', '90 天'),
                ],
                onSelected: (String v) {
                  final int days = int.parse(v);
                  unawaited(
                    notifier.set(
                      (AppSettings s) => s.recycleRetentionDays = days,
                    ),
                  );
                  unawaited(
                    ref.read(libraryProvider.notifier).purgeExpiredRecycle(),
                  );
                },
              ),
            ),
            DsListTile(
              icon: Icons.delete_outline_rounded,
              title: '回收站',
              subtitle: '到期自动清理 · 保留 ${st.recycleRetentionDays} 天',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const RecyclePage()),
              ),
            ),
            DsListTile(
              icon: Icons.cleaning_services_outlined,
              title: '查重清理',
              subtitle: '完全重复 / 相似图片',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const DedupPage()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 关于：应用信息与版本号。
class AboutSettingsPage extends StatelessWidget {
  const AboutSettingsPage({super.key});

  /// 与 pubspec.yaml 同步（tools/gen-version.py 生成 version.g.dart，勿手改）。
  static const String appVersion = kAppVersionName;

  @override
  Widget build(BuildContext context) {
    return _SubPageScaffold(
      title: '关于',
      children: <Widget>[
        DsSection(
          title: '关于',
          children: <Widget>[
            const DsListTile(
              icon: Icons.info_outline_rounded,
              title: '版本',
              trailing: SettingsValueText('$appVersion ($kAppVersionCode)'),
              showChevron: false,
            ),
            const DsListTile(
              icon: Icons.shield_outlined,
              title: '密盾 CipherShield',
              subtitle: 'AES-256-GCM · Argon2id · 仅本机回环',
              showChevron: false,
            ),
            DsListTile(
              icon: Icons.description_outlined,
              title: '开源许可',
              subtitle: 'SecLists 等第三方组件许可（MIT）',
              onTap: () => showLicensePage(
                context: context,
                applicationName: '密盾 CipherShield',
                applicationVersion: '$appVersion ($kAppVersionCode)',
                applicationLegalese: '本地加密保险箱',
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        DsCard(
          padding: const EdgeInsets.all(DsSpace.lg),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const EncryptionGuidePage(),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF4FA3FF), DsColors.primary],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.enhanced_encryption_rounded,
                      color: Colors.white,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: DsSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          '加密方式 · 交互式图解',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '5 步看懂：主密码 → Argon2id → VMK → 每对象 DEK → 密文/销毁',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DsColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: DsColors.textTertiary,
                    size: 22,
                  ),
                ],
              ),
              const SizedBox(height: DsSpace.md),
              // 迷你流程图（图文结合）：只作概览，点开可看每一步的完整示意与参数。
              Row(
                children: <Widget>[
                  _MiniNode(icon: Icons.password_rounded, label: '主密码'),
                  _MiniArrow(),
                  _MiniNode(
                    icon: Icons.hourglass_bottom_rounded,
                    label: 'Argon2id',
                  ),
                  _MiniArrow(),
                  _MiniNode(icon: Icons.vpn_key_outlined, label: 'VMK'),
                  _MiniArrow(),
                  _MiniNode(icon: Icons.lock_outline_rounded, label: '密文'),
                ],
              ),
              const SizedBox(height: DsSpace.sm),
              Text(
                '点按进入交互页：可切换 5 个步骤，查看每一步的密钥链、算法与安全边界。',
                style: TextStyle(fontSize: 11, color: DsColors.textTertiary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MiniNode extends StatelessWidget {
  const _MiniNode({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: DsColors.primarySoft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: DsColors.primary),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w600,
              color: DsColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniArrow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16, left: 1, right: 1),
      child: Icon(
        Icons.arrow_forward_rounded,
        size: 13,
        color: DsColors.primary.withValues(alpha: 0.65),
      ),
    );
  }
}
