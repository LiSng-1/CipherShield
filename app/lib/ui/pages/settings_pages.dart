import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../data/app_settings.dart';
import '../../data/library_controller.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../data/version.g.dart';
import '../../l10n/l10n.dart';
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

/// 主题模式选择弹层：浅色 / 深色 / 跟随系统。走统一设置选项弹层样式。
Future<void> showThemeModeSheet(BuildContext context, WidgetRef ref) async {
  final AppSettings st = ref.read(settingsProvider);
  await showSettingOptionsSheet(
    context: context,
    title: l10n(context).settings_theme_mode_title,
    description: l10n(context).settings_theme_mode_description,
    current: st.themeMode,
    options: <SettingOption>[
      SettingOption(
        'light',
        l10n(context).settings_theme_light,
        subtitle: l10n(context).settings_theme_light_subtitle,
      ),
      SettingOption(
        'dark',
        l10n(context).settings_theme_dark,
        subtitle: l10n(context).settings_theme_dark_subtitle,
      ),
      SettingOption(
        'system',
        l10n(context).settings_theme_follow_system,
        subtitle: l10n(context).settings_theme_follow_system_subtitle,
      ),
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
      title: l10n(context).settings_appearance_title,
      children: <Widget>[
        // 语言（docs/20 i18n）：跟随系统 / 简体中文 / English 三选一，
        // 持久化 localeCode；MaterialApp locale 随 settingsProvider 变化即时重建。
        DsSection(
          title: l10n(context).settings_language_section_title,
          children: <Widget>[
            DsListTile(
              key: const ValueKey('appearance.language'),
              icon: Icons.translate_outlined,
              title: l10n(context).settings_language_title,
              trailing: SettingsValueText(
                switch (st.localeCode) {
                  'zh' => l10n(context).settings_language_zh,
                  'en' => l10n(context).settings_language_en,
                  _ => l10n(context).settings_language_follow_system,
                },
              ),
              showChevron: false,
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_language_title,
                description: l10n(context).settings_language_description,
                current: st.localeCode.isEmpty ? 'system' : st.localeCode,
                options: <SettingOption>[
                  SettingOption(
                    'system',
                    l10n(context).settings_language_follow_system,
                  ),
                  SettingOption('zh', l10n(context).settings_language_zh),
                  SettingOption('en', l10n(context).settings_language_en),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.localeCode = AppSettings.normalizeLocaleCode(
                    v == 'system' ? '' : v,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.xl),
        DsSection(
          title: l10n(context).settings_theme_section_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.palette_outlined,
              title: l10n(context).settings_theme_mode_title,
              trailing: SettingsValueText(
                switch (st.themeMode) {
                  'light' => l10n(context).settings_theme_light,
                  'dark' => l10n(context).settings_theme_dark,
                  _ => l10n(context).settings_theme_follow_system,
                },
              ),
              showChevron: false,
              onTap: () => showThemeModeSheet(context, ref),
            ),
            DsSwitchTile(
              icon: Icons.dark_mode_outlined,
              title: l10n(context).settings_dark_schedule_title,
              subtitle: st.darkScheduleEnabled
                  ? l10n(context).settings_dark_schedule_on_subtitle
                  : l10n(context).settings_dark_schedule_off_subtitle,
              value: st.darkScheduleEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.darkScheduleEnabled = v),
            ),
            if (st.darkScheduleEnabled) ...<Widget>[
              DsListTile(
                icon: Icons.schedule_outlined,
                title: l10n(context).settings_dark_schedule_from_title,
                trailing: SettingsValueText('${st.darkFromHour}:00'),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: l10n(context).settings_dark_schedule_from_title,
                  description:
                      l10n(context).settings_dark_schedule_from_description,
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
                title: l10n(context).settings_dark_schedule_to_title,
                trailing: SettingsValueText('${st.darkToHour}:00'),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: l10n(context).settings_dark_schedule_to_title,
                  description: l10n(context).settings_dark_schedule_to_description,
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
          title: l10n(context).settings_interface_section_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.auto_awesome_outlined,
              title: l10n(context).settings_glass_title,
              trailing: SettingsValueText(
                st.glassStyle == 'full'
                    ? l10n(context).settings_glass_full
                    : l10n(context).settings_glass_lite,
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_glass_title,
                description: l10n(context).settings_glass_description,
                current: st.glassStyle,
                options: <SettingOption>[
                  SettingOption(
                    'lite',
                    l10n(context).settings_glass_lite,
                    subtitle: l10n(context).settings_glass_lite_subtitle,
                  ),
                  SettingOption(
                    'full',
                    l10n(context).settings_glass_full,
                    subtitle: l10n(context).settings_glass_full_subtitle,
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) =>
                      s.glassStyle = AppSettings.normalizeGlassStyle(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.grid_view_rounded,
              title: l10n(context).settings_grid_columns_title,
              trailing: SettingsValueText(
                l10n(context).settings_grid_columns_value(st.gridColumns),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_grid_columns_title,
                description: l10n(context).settings_grid_columns_description,
                current: '${st.gridColumns}',
                options: <SettingOption>[
                  SettingOption('2', l10n(context).settings_grid_columns_value(2)),
                  SettingOption(
                    '3',
                    l10n(context).settings_grid_columns_value(3),
                    subtitle: l10n(context).settings_default,
                  ),
                  SettingOption('4', l10n(context).settings_grid_columns_value(4)),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridColumns = int.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.rounded_corner_rounded,
              title: l10n(context).settings_grid_corner_title,
              trailing: SettingsValueText(
                '${st.gridCorner.toStringAsFixed(0)} dp',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_grid_corner_title,
                description: l10n(context).settings_grid_corner_description,
                current: st.gridCorner.toString(),
                options: <SettingOption>[
                  SettingOption(
                    '8.0',
                    '8 dp',
                    subtitle: l10n(context).settings_grid_corner_option_square_subtitle,
                  ),
                  SettingOption('12.0', '12 dp'),
                  SettingOption(
                    '16.0',
                    '16 dp',
                    subtitle:
                        l10n(context).settings_grid_corner_option_default_subtitle,
                  ),
                  SettingOption('20.0', '20 dp'),
                  SettingOption(
                    '24.0',
                    '24 dp',
                    subtitle: l10n(context).settings_grid_corner_option_round_subtitle,
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridCorner = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.grid_on_rounded,
              title: l10n(context).settings_grid_spacing_title,
              trailing: SettingsValueText(
                '${st.gridSpacing.toStringAsFixed(0)} dp',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_grid_spacing_title,
                description: l10n(context).settings_grid_spacing_description,
                current: st.gridSpacing.toString(),
                options: <SettingOption>[
                  SettingOption(
                    '2.0',
                    '2 dp',
                    subtitle: l10n(context).settings_grid_spacing_option_compact_subtitle,
                  ),
                  SettingOption('4.0', '4 dp'),
                  SettingOption(
                    '5.0',
                    '5 dp',
                    subtitle: l10n(context).settings_default,
                  ),
                  SettingOption('8.0', '8 dp'),
                  SettingOption(
                    '10.0',
                    '10 dp',
                    subtitle: l10n(context).settings_grid_spacing_option_spacious_subtitle,
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.gridSpacing = double.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.hd_outlined,
              title: l10n(context).settings_thumb_quality_title,
              subtitle: l10n(context).settings_thumb_quality_description,
              trailing: SettingsValueText('${st.thumbQualityPx} px'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_thumb_quality_title,
                description: l10n(context).settings_thumb_quality_description,
                current: '${st.thumbQualityPx}',
                options: <SettingOption>[
                  SettingOption(
                    '256',
                    '256 px',
                    subtitle: l10n(context).settings_thumb_quality_option_memory_subtitle,
                  ),
                  SettingOption(
                    '512',
                    '512 px',
                    subtitle:
                        l10n(context).settings_thumb_quality_option_balanced_subtitle,
                  ),
                  SettingOption(
                    '1024',
                    '1024 px',
                    subtitle: l10n(context).settings_thumb_quality_option_sharp_subtitle,
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.thumbQualityPx = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.view_agenda_outlined,
              title: l10n(context).settings_timeline_grouped_title,
              subtitle: l10n(context).settings_timeline_grouped_subtitle,
              value: st.timelineGrouped,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.timelineGrouped = v),
            ),
            DsSwitchTile(
              icon: Icons.vibration_rounded,
              title: l10n(context).settings_haptic_title,
              subtitle: l10n(context).settings_haptic_subtitle,
              value: st.hapticEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.hapticEnabled = v),
            ),
            if (st.hapticEnabled)
              DsListTile(
                icon: Icons.tune_rounded,
                title: l10n(context).settings_haptic_strength_title,
                trailing: SettingsValueText(switch (st.hapticStrength) {
                  'light' => l10n(context).settings_haptic_light,
                  'heavy' => l10n(context).settings_haptic_heavy,
                  _ => l10n(context).settings_haptic_medium,
                }),
                onTap: () => showSettingOptionsSheet(
                  context: context,
                  title: l10n(context).settings_haptic_strength_title,
                  current: st.hapticStrength,
                  options: <SettingOption>[
                    SettingOption('light', l10n(context).settings_haptic_light),
                    SettingOption('medium', l10n(context).settings_haptic_medium),
                    SettingOption('heavy', l10n(context).settings_haptic_heavy),
                  ],
                  onSelected: (String v) =>
                      notifier.set((AppSettings s) => s.hapticStrength = v),
                ),
              ),
            DsSwitchTile(
              icon: Icons.motion_photos_off_outlined,
              title: l10n(context).settings_reduce_motion_title,
              subtitle: l10n(context).settings_reduce_motion_subtitle,
              value: st.reduceMotion,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.reduceMotion = v),
            ),
            DsListTile(
              key: const ValueKey('appearance.appTransition'),
              icon: Icons.animation_rounded,
              title: l10n(context).settings_page_transition_title,
              subtitle: l10n(context).settings_page_transition_subtitle,
              trailing: SettingsValueText(
                switch (appTransitionModeFrom(st.appTransition)) {
                  AppTransitionMode.fade =>
                    l10n(context).settings_page_transition_fade,
                  AppTransitionMode.slide =>
                    l10n(context).settings_page_transition_slide,
                  AppTransitionMode.zoom =>
                    l10n(context).settings_page_transition_zoom,
                },
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_page_transition_title,
                description: l10n(context).settings_page_transition_description,
                current: appTransitionModeToJson(
                  appTransitionModeFrom(st.appTransition),
                ),
                options: <SettingOption>[
                  SettingOption(
                    'fade',
                    l10n(context).settings_page_transition_fade,
                    subtitle: l10n(context).settings_page_transition_fade_subtitle,
                  ),
                  SettingOption(
                    'slide',
                    l10n(context).settings_page_transition_slide,
                    subtitle: l10n(context).settings_page_transition_slide_subtitle,
                  ),
                  SettingOption(
                    'zoom',
                    l10n(context).settings_page_transition_zoom,
                    subtitle: l10n(context).settings_page_transition_zoom_subtitle,
                  ),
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
          title: l10n(context).settings_album_section_title,
          children: <Widget>[
            DsListTile(
              key: const ValueKey('appearance.capsules'),
              icon: Icons.sell_outlined,
              title: l10n(context).settings_capsule_manager_title,
              subtitle: l10n(context).settings_capsule_manager_subtitle,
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
      title: l10n(context).settings_security_title,
      children: <Widget>[
        DsSection(
          title: l10n(context).settings_security_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.timer_outlined,
              title: l10n(context).settings_auto_lock_title,
              trailing: SettingsValueText(
                l10n(context).settings_seconds_value(st.autoLockSeconds),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_auto_lock_title,
                description: l10n(context).settings_auto_lock_description,
                current: '${st.autoLockSeconds}',
                options: <SettingOption>[
                  SettingOption(
                    '15',
                    l10n(context).settings_seconds_value(15),
                  ),
                  SettingOption(
                    '30',
                    l10n(context).settings_seconds_value(30),
                  ),
                  SettingOption(
                    '60',
                    l10n(context).settings_minutes_value(1),
                  ),
                  SettingOption(
                    '120',
                    l10n(context).settings_minutes_value(2),
                  ),
                  SettingOption(
                    '300',
                    l10n(context).settings_minutes_value(5),
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.autoLockSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.screenshot_monitor_outlined,
              title: l10n(context).settings_screenshot_protection_title,
              subtitle: l10n(context).settings_screenshot_protection_subtitle,
              value: st.screenshotProtection,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.screenshotProtection = v),
            ),
            DsListTile(
              key: const ValueKey('security.previewVeil'),
              icon: Icons.blur_on_rounded,
              title: l10n(context).settings_preview_veil_title,
              subtitle: l10n(context).settings_preview_veil_description,
              trailing: SettingsValueText(switch (previewVeilModeFrom(
                st.previewVeilMode,
                st.blurPreviews,
              )) {
                PreviewVeilMode.mosaic =>
                  l10n(context).settings_preview_veil_mosaic,
                PreviewVeilMode.mosaicSoft =>
                  l10n(context).settings_preview_veil_mosaic_soft,
                PreviewVeilMode.block =>
                  l10n(context).settings_preview_veil_block,
                PreviewVeilMode.smear =>
                  l10n(context).settings_preview_veil_smear,
                PreviewVeilMode.oil => l10n(context).settings_preview_veil_oil,
                PreviewVeilMode.halftone =>
                  l10n(context).settings_preview_veil_halftone,
                PreviewVeilMode.blur =>
                  l10n(context).settings_preview_veil_blur,
                PreviewVeilMode.off => l10n(context).settings_off,
              }),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_preview_veil_title,
                description: l10n(context).settings_preview_veil_description,
                current: previewVeilModeToJson(
                  previewVeilModeFrom(st.previewVeilMode, st.blurPreviews),
                ),
                options: <SettingOption>[
                  SettingOption(
                    'off',
                    l10n(context).settings_off,
                    subtitle: l10n(context).settings_preview_veil_off_subtitle,
                  ),
                  SettingOption(
                    'mosaic',
                    l10n(context).settings_preview_veil_mosaic_option,
                    subtitle: l10n(context).settings_preview_veil_mosaic_subtitle,
                  ),
                  SettingOption(
                    'mosaicSoft',
                    l10n(context).settings_preview_veil_mosaic_soft,
                    subtitle:
                        l10n(context).settings_preview_veil_mosaic_soft_subtitle,
                  ),
                  SettingOption(
                    'block',
                    l10n(context).settings_preview_veil_block,
                    subtitle: l10n(context).settings_preview_veil_block_subtitle,
                  ),
                  SettingOption(
                    'smear',
                    l10n(context).settings_preview_veil_smear,
                    subtitle: l10n(context).settings_preview_veil_smear_subtitle,
                  ),
                  SettingOption(
                    'oil',
                    l10n(context).settings_preview_veil_oil,
                    subtitle: l10n(context).settings_preview_veil_oil_subtitle,
                  ),
                  SettingOption(
                    'halftone',
                    l10n(context).settings_preview_veil_halftone,
                    subtitle: l10n(context).settings_preview_veil_halftone_subtitle,
                  ),
                  SettingOption(
                    'blur',
                    l10n(context).settings_preview_veil_blur,
                    subtitle: l10n(context).settings_preview_veil_blur_subtitle,
                  ),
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
              title: l10n(context).settings_strip_exif_title,
              subtitle: l10n(context).settings_strip_exif_subtitle,
              value: st.stripExifOnExport,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.stripExifOnExport = v),
            ),
            if (!decoy)
              DsListTile(
                icon: Icons.password_rounded,
                title: l10n(context).settings_change_password_title,
                subtitle: l10n(context).settings_change_password_subtitle,
                onTap: () => showDsSheet<void>(
                  context: context,
                  builder: (BuildContext ctx) => const ChangePasswordSheet(),
                ),
              ),
            DsListTile(
              icon: Icons.lock_outline_rounded,
              title: l10n(context).settings_lock_now_title,
              subtitle: l10n(context).settings_lock_now_subtitle,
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
      title: l10n(context).settings_playback_page_title,
      children: <Widget>[
        DsSection(
          title: l10n(context).settings_playback_section_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.speed_rounded,
              title: l10n(context).settings_default_speed_title,
              trailing: SettingsValueText(
                '${st.defaultPlaybackSpeed.toStringAsFixed(st.defaultPlaybackSpeed == 1.0 ? 1 : 2)}x',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_default_speed_title,
                description: l10n(context).settings_default_speed_description,
                current: st.defaultPlaybackSpeed.toString(),
                options: <SettingOption>[
                  SettingOption(
                    '0.5',
                    '0.5x',
                    subtitle: l10n(context).video_speed_slow,
                  ),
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
              title: l10n(context).settings_long_press_speed_title,
              trailing: SettingsValueText(
                st.longPressSpeed <= 0
                    ? l10n(context).settings_long_press_speed_default_value
                    : '${st.longPressSpeed}x',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_long_press_speed_title,
                description: l10n(context).settings_long_press_speed_description,
                current: st.longPressSpeed.toString(),
                options: <SettingOption>[
                  SettingOption(
                    '0.0',
                    l10n(context).settings_long_press_speed_default_label,
                  ),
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
              title: l10n(context).settings_intro_skip_title,
              trailing: SettingsValueText(
                st.introSkipSeconds <= 0
                    ? l10n(context).settings_off
                    : l10n(context).settings_seconds_value(st.introSkipSeconds),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_intro_skip_title,
                description: l10n(context).settings_intro_skip_description,
                current: '${st.introSkipSeconds}',
                options: <SettingOption>[
                  SettingOption('0', l10n(context).settings_off),
                  SettingOption('3', l10n(context).settings_seconds_value(3)),
                  SettingOption('5', l10n(context).settings_seconds_value(5)),
                  SettingOption('10', l10n(context).settings_seconds_value(10)),
                  SettingOption('15', l10n(context).settings_seconds_value(15)),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.introSkipSeconds = int.parse(v),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.skip_previous_outlined,
              title: l10n(context).settings_end_skip_title,
              trailing: SettingsValueText(
                st.endSkipSeconds <= 0
                    ? l10n(context).settings_off
                    : l10n(context).settings_seconds_value(st.endSkipSeconds),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_end_skip_title,
                description: l10n(context).settings_end_skip_description,
                current: '${st.endSkipSeconds}',
                options: <SettingOption>[
                  SettingOption('0', l10n(context).settings_off),
                  SettingOption('3', l10n(context).settings_seconds_value(3)),
                  SettingOption('5', l10n(context).settings_seconds_value(5)),
                  SettingOption('10', l10n(context).settings_seconds_value(10)),
                  SettingOption('15', l10n(context).settings_seconds_value(15)),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.endSkipSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.skip_next_outlined,
              title: l10n(context).settings_auto_play_next_title,
              value: st.autoPlayNext,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.autoPlayNext = v),
            ),
            DsSwitchTile(
              icon: Icons.history_rounded,
              title: l10n(context).settings_remember_position_title,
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
              title: l10n(context).settings_seek_step_title,
              subtitle: l10n(context).settings_seek_step_subtitle,
              trailing: SettingsValueText(
                l10n(context).settings_seconds_value(st.seekStepSeconds),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_seek_step_title,
                current: '${st.seekStepSeconds}',
                options: <SettingOption>[
                  SettingOption('5', l10n(context).settings_seconds_value(5)),
                  SettingOption(
                    '10',
                    l10n(context).settings_seconds_value(10),
                    subtitle: l10n(context).settings_default,
                  ),
                  SettingOption('15', l10n(context).settings_seconds_value(15)),
                  SettingOption('30', l10n(context).settings_seconds_value(30)),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.seekStepSeconds = int.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.headphones_outlined,
              title: l10n(context).settings_background_play_title,
              subtitle: l10n(context).settings_background_play_subtitle,
              value: st.backgroundPlay,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.backgroundPlay = v),
            ),
            DsSwitchTile(
              icon: Icons.picture_in_picture_alt_rounded,
              title: l10n(context).settings_pip_title,
              subtitle: l10n(context).settings_pip_subtitle,
              value: st.autoPipEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.autoPipEnabled = v),
            ),
            DsSwitchTile(
              icon: Icons.volume_off_rounded,
              title: l10n(context).settings_mute_start_title,
              subtitle: l10n(context).settings_mute_start_subtitle,
              value: st.videoMuteStart,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.videoMuteStart = v),
            ),
            DsSwitchTile(
              icon: Icons.brightness_6_outlined,
              title: l10n(context).settings_remember_brightness_title,
              subtitle: l10n(context).settings_remember_brightness_subtitle,
              value: st.rememberBrightness,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.rememberBrightness = v),
            ),
            DsListTile(
              icon: Icons.graphic_eq_rounded,
              title: l10n(context).settings_loudness_boost_title,
              subtitle: l10n(context).settings_loudness_boost_subtitle,
              trailing: SettingsValueText(
                st.loudnessBoostDb <= 0
                    ? l10n(context).settings_off
                    : '${st.loudnessBoostDb.toStringAsFixed(0)} dB',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_loudness_boost_title,
                description: l10n(context).settings_loudness_boost_description,
                current: st.loudnessBoostDb.toString(),
                options: <SettingOption>[
                  SettingOption('0.0', l10n(context).settings_off),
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
          title: l10n(context).settings_viewer_section_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.contrast_rounded,
              title: l10n(context).settings_viewer_dim_title,
              trailing: SettingsValueText(
                '${(st.viewerDimAlpha * 100).round()}%',
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_viewer_dim_title,
                description: l10n(context).settings_viewer_dim_description,
                current: st.viewerDimAlpha.toString(),
                options: <SettingOption>[
                  SettingOption(
                    '1.0',
                    '100%',
                    subtitle: l10n(context).settings_viewer_dim_option_full_subtitle,
                  ),
                  SettingOption('0.75', '75%'),
                  SettingOption('0.5', '50%'),
                  SettingOption(
                    '0.25',
                    '25%',
                    subtitle: l10n(context).settings_viewer_dim_option_more_subtitle,
                  ),
                ],
                onSelected: (String v) => notifier.set(
                  (AppSettings s) => s.viewerDimAlpha = double.parse(v),
                ),
              ),
            ),
            DsSwitchTile(
              icon: Icons.touch_app_outlined,
              title: l10n(context).settings_gesture_hints_title,
              subtitle: l10n(context).settings_gesture_hints_subtitle,
              value: st.showGestureHints,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.showGestureHints = v),
            ),
            DsSwitchTile(
              icon: Icons.view_carousel_outlined,
              title: l10n(context).settings_film_strip_title,
              subtitle: l10n(context).settings_film_strip_subtitle,
              value: st.filmStripEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.filmStripEnabled = v),
            ),
            DsListTile(
              icon: Icons.zoom_in_rounded,
              title: l10n(context).settings_double_tap_zoom_title,
              trailing: SettingsValueText('${st.doubleTapZoom}x'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_double_tap_zoom_title,
                description: l10n(context).settings_double_tap_zoom_description,
                current: st.doubleTapZoom.toString(),
                options: <SettingOption>[
                  SettingOption('2.0', '2.0x'),
                  SettingOption(
                    '2.5',
                    '2.5x',
                    subtitle: l10n(context).settings_default,
                  ),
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
      title: decoy
          ? l10n(context).settings_data_title_decoy
          : l10n(context).settings_data_title,
      children: <Widget>[
        DsSection(
          title: decoy
              ? l10n(context).settings_data_title_decoy
              : l10n(context).settings_data_title,
          children: <Widget>[
            DsSwitchTile(
              icon: Icons.drive_file_move_outline,
              title: l10n(context).settings_import_ask_delete_title,
              subtitle: l10n(context).settings_import_ask_delete_subtitle,
              value: st.importMoveEnabled,
              onChanged: (bool v) =>
                  notifier.set((AppSettings s) => s.importMoveEnabled = v),
            ),
            DsListTile(
              icon: Icons.rule_rounded,
              title: l10n(context).settings_large_file_threshold_title,
              subtitle: l10n(context).settings_large_file_threshold_subtitle,
              trailing: SettingsValueText('${st.ruleLargeMb} MB'),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_large_file_threshold_title,
                current: '${st.ruleLargeMb}',
                options: <SettingOption>[
                  SettingOption('5', '5 MB'),
                  SettingOption(
                    '10',
                    '10 MB',
                    subtitle: l10n(context).settings_default,
                  ),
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
                title: l10n(context).settings_full_backup_title,
                subtitle: l10n(context).settings_full_backup_subtitle,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BackupPage()),
                ),
              ),
            DsListTile(
              icon: Icons.pie_chart_outline_rounded,
              title: l10n(context).storage_title,
              subtitle: l10n(context).settings_storage_analysis_subtitle,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const StorageAnalysisPage(),
                ),
              ),
            ),
            DsListTile(
              icon: Icons.auto_delete_outlined,
              title: l10n(context).settings_recycle_retention_title,
              subtitle: l10n(context).settings_recycle_retention_subtitle,
              trailing: SettingsValueText(
                l10n(context).settings_days_value(st.recycleRetentionDays),
              ),
              onTap: () => showSettingOptionsSheet(
                context: context,
                title: l10n(context).settings_recycle_retention_title,
                description: l10n(context).settings_recycle_retention_description,
                current: '${st.recycleRetentionDays}',
                options: <SettingOption>[
                  SettingOption(
                    '7',
                    l10n(context).settings_days_value(7),
                    subtitle:
                        l10n(context).settings_recycle_retention_option_faster_subtitle,
                  ),
                  SettingOption(
                    '30',
                    l10n(context).settings_days_value(30),
                    subtitle: l10n(context).settings_default,
                  ),
                  SettingOption('60', l10n(context).settings_days_value(60)),
                  SettingOption('90', l10n(context).settings_days_value(90)),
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
              title: l10n(context).trash_title,
              subtitle: l10n(context).settings_recycle_subtitle(
                st.recycleRetentionDays,
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const RecyclePage()),
              ),
            ),
            DsListTile(
              icon: Icons.cleaning_services_outlined,
              title: l10n(context).dedup_title,
              subtitle: l10n(context).settings_dedup_clean_subtitle,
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
      title: l10n(context).settings_about_title,
      children: <Widget>[
        DsSection(
          title: l10n(context).settings_about_title,
          children: <Widget>[
            DsListTile(
              icon: Icons.info_outline_rounded,
              title: l10n(context).settings_about_version_title,
              trailing: SettingsValueText('$appVersion ($kAppVersionCode)'),
              showChevron: false,
            ),
            DsListTile(
              icon: Icons.shield_outlined,
              title: l10n(context).settings_about_app_name,
              subtitle: l10n(context).home_vault_desc,
              showChevron: false,
            ),
            DsListTile(
              icon: Icons.description_outlined,
              title: l10n(context).settings_about_license_title,
              subtitle: l10n(context).settings_about_license_subtitle,
              onTap: () => showLicensePage(
                context: context,
                applicationName: l10n(context).settings_about_app_name,
                applicationVersion: '$appVersion ($kAppVersionCode)',
                applicationLegalese: l10n(context).settings_about_legalese,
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
                        Text(
                          l10n(context).settings_about_guide_title,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n(context).settings_about_guide_summary,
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
                  _MiniNode(
                    icon: Icons.password_rounded,
                    label: l10n(context).settings_about_step_master_password,
                  ),
                  _MiniArrow(),
                  _MiniNode(
                    icon: Icons.hourglass_bottom_rounded,
                    label: 'Argon2id',
                  ),
                  _MiniArrow(),
                  _MiniNode(icon: Icons.vpn_key_outlined, label: 'VMK'),
                  _MiniArrow(),
                  _MiniNode(
                    icon: Icons.lock_outline_rounded,
                    label: l10n(context).settings_about_step_ciphertext,
                  ),
                ],
              ),
              const SizedBox(height: DsSpace.sm),
              Text(
                l10n(context).settings_about_guide_hint,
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
