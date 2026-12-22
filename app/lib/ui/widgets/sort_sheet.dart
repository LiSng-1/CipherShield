import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';

/// C5 排序面板（字段 日期/名称/大小/类型 × 方向 升/降），只读写
/// settingsProvider 的 `sortField`/`sortDir`，与图片/视频 Tab 顶部「排序」
/// 打开的面板逐字同款（同一套 l10n 文案、同一个设置项）。
///
/// M8 文件 Tab 复用本实现；`home_shell.dart` 里 `_MediaTabState._showSortSheet`
/// 按红线原样保留未动，后续 i18n/重构可让两边合并为同一函数。
Future<void> showSortSheet(BuildContext context) {
  return showDsSheet<void>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final AppSettings st = ref.watch(settingsProvider);
        final SettingsNotifier notifier = ref.read(settingsProvider.notifier);
        void apply(String field, String dir) {
          notifier.set((s) {
            s.sortField = field;
            s.sortDir = dir;
          });
          Navigator.of(ctx).pop();
        }

        final List<List<String>> fields = <List<String>>[
          <String>['date', l10n(ctx).home_sort_field_date],
          <String>['name', l10n(ctx).home_sort_field_name],
          <String>['size', l10n(ctx).home_sort_field_size],
          <String>['type', l10n(ctx).home_sort_field_type],
        ];
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.md,
            DsSpace.lg,
            DsSpace.xl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                child: Text(
                  l10n(ctx).home_sort_title,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: DsSpace.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(ctx).home_sort_field_label,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: DsSpace.sm),
                    Wrap(
                      spacing: DsSpace.sm,
                      runSpacing: DsSpace.sm,
                      children: [
                        for (final List<String> f in fields)
                          DsFilterChip(
                            label: f[1],
                            selected: st.sortField == f[0],
                            onTap: () => apply(f[0], st.sortDir),
                          ),
                      ],
                    ),
                    const SizedBox(height: DsSpace.lg),
                    Text(
                      l10n(ctx).home_sort_direction_label,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: DsSpace.sm),
                    Wrap(
                      spacing: DsSpace.sm,
                      runSpacing: DsSpace.sm,
                      children: [
                        DsFilterChip(
                          label: l10n(ctx).home_sort_desc,
                          selected: st.sortDir == 'desc',
                          onTap: () => apply(st.sortField, 'desc'),
                        ),
                        DsFilterChip(
                          label: l10n(ctx).home_sort_asc,
                          selected: st.sortDir == 'asc',
                          onTap: () => apply(st.sortField, 'asc'),
                        ),
                      ],
                    ),
                    const SizedBox(height: DsSpace.md),
                    Text(
                      l10n(ctx).home_sort_viewer_hint,
                      style: TextStyle(
                        fontSize: 12,
                        color: DsColors.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}
