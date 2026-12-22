import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';
import 'sel_selection.dart';

/// C7 多选底部操作条（紧凑版）：
/// 第一行：已选数量 + 全选 / 退出；第二行：单行横向可滚动的胶囊操作按钮。
/// 相比旧版（两行大按钮 + 提示文案 + 换行）显著降低占用高度。
class SelBatchBar extends StatelessWidget {
  const SelBatchBar({
    super.key,
    required this.capabilities,
    required this.allSelected,
    required this.onToggleSelectAll,
    required this.onFavorite,
    required this.onUnfavorite,
    required this.onAddToAlbum,
    required this.onExportEncrypted,
    required this.onRecycle,
    required this.onExit,
  });

  final SelectionCapabilities capabilities;

  /// 当前可见条目是否已全部选中（决定「全选 / 取消全选」）。
  final bool allSelected;

  final VoidCallback? onToggleSelectAll;
  final VoidCallback? onFavorite;
  final VoidCallback? onUnfavorite;
  final VoidCallback? onAddToAlbum;
  final VoidCallback? onExportEncrypted;
  final VoidCallback? onRecycle;
  final VoidCallback onExit;

  static final ButtonStyle _linkStyle = TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    minimumSize: const Size(0, 28),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.compact,
    foregroundColor: DsColors.primary,
  );

  Widget _action({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    bool danger = false,
  }) {
    final bool enabled = onPressed != null;
    final Color fg = enabled
        ? (danger ? DsColors.danger : DsColors.primary)
        : DsColors.textTertiary.withValues(alpha: 0.7);
    final Color bg = enabled
        ? (danger ? DsColors.dangerSoft : DsColors.primarySoft)
        : DsColors.surfaceAlt;
    return Material(
      color: bg.withValues(alpha: enabled ? 0.85 : 0.55),
      borderRadius: BorderRadius.circular(DsRadius.pill),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(DsRadius.pill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(DsSpace.md, 0, DsSpace.md, DsSpace.sm),
      child: DsCard(
        radius: DsRadius.lg,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  l10n(context).album_selected_count(capabilities.count),
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                TextButton(
                  style: _linkStyle,
                  onPressed: onToggleSelectAll,
                  child: Text(
                    allSelected
                        ? l10n(context).common_deselect_all
                        : l10n(context).common_select_all,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton(
                  style: _linkStyle,
                  onPressed: onExit,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.close_rounded, size: 15),
                      const SizedBox(width: 2),
                      Text(
                        l10n(context).common_exit,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 2),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  _action(
                    icon: Icons.favorite_border_rounded,
                    label: l10n(context).home_action_favorite,
                    onPressed: capabilities.canFavorite ? onFavorite : null,
                  ),
                  const SizedBox(width: 8),
                  _action(
                    icon: Icons.favorite_rounded,
                    label: l10n(context).home_action_unfavorite,
                    onPressed: capabilities.canUnfavorite ? onUnfavorite : null,
                  ),
                  const SizedBox(width: 8),
                  _action(
                    icon: Icons.photo_album_outlined,
                    label: l10n(context).batch_add_to_album,
                    onPressed: capabilities.canAddToAlbum ? onAddToAlbum : null,
                  ),
                  const SizedBox(width: 8),
                  _action(
                    icon: Icons.enhanced_encryption_outlined,
                    label: l10n(context).backup_export_encrypted,
                    onPressed: onExportEncrypted,
                  ),
                  const SizedBox(width: 8),
                  _action(
                    icon: Icons.delete_outline_rounded,
                    label: l10n(context).home_action_move_to_trash,
                    onPressed: capabilities.canRecycle ? onRecycle : null,
                    danger: true,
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
