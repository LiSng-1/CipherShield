import 'package:material_ui/material_ui.dart';

import '../../data/import_progress.dart';
import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 全屏模态导入进度：遮住底部导航和导入按钮，避免批量导入期间重复触发。
/// 同时展示已完成文件数、当前文件名和当前文件字节进度。
class ImportProgressOverlay extends StatelessWidget {
  const ImportProgressOverlay({super.key, required this.progress});

  final ImportProgress progress;

  String _fmtBytes(int n) {
    if (n < 1024) return '$n B';
    if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
    if (n < 1024 * 1024 * 1024) {
      return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final double? fraction = progress.fraction;
    final double? byteFraction = progress.currentFileFraction;
    final String name = progress.currentName ?? '';
    return Material(
      key: const ValueKey<String>('import.progress'),
      color: Colors.black.withValues(alpha: 0.46),
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: DsSpace.xl),
              padding: const EdgeInsets.fromLTRB(
                DsSpace.xl,
                DsSpace.xxl,
                DsSpace.xl,
                DsSpace.xl,
              ),
              decoration: BoxDecoration(
                color: DsColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: DsColors.outline),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 28,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: Semantics(
                liveRegion: true,
                label: name.isNotEmpty
                    ? '${l10n(context).home_import_progress_a11y_status(progress.completed, progress.title, progress.total)}'
                          '${l10n(context).home_import_progress_a11y_current(name)}'
                    : l10n(context).home_import_progress_a11y_status(
                        progress.completed,
                        progress.title,
                        progress.total,
                      ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SizedBox(
                      width: 68,
                      height: 68,
                      child: Stack(
                        alignment: Alignment.center,
                        children: <Widget>[
                          CircularProgressIndicator(
                            value: fraction,
                            strokeWidth: 6,
                            backgroundColor: DsColors.primarySoft,
                            color: DsColors.primary,
                          ),
                          Icon(
                            progress.phase == ImportPhase.thumbnails
                                ? Icons.photo_size_select_large_rounded
                                : Icons.lock_outline_rounded,
                            color: DsColors.primary,
                            size: 28,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: DsSpace.lg),
                    Text(
                      progress.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: DsSpace.sm),
                    Text(
                      progress.total > 0
                          ? l10n(context).home_import_progress_count(
                              progress.completed,
                              progress.total,
                            )
                          : l10n(context).home_import_reading_list,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: DsColors.primary,
                      ),
                    ),
                    if (name.isNotEmpty) ...<Widget>[
                      const SizedBox(height: DsSpace.md),
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (progress.phase == ImportPhase.reading &&
                        progress.currentBytesTotal > 0) ...<Widget>[
                      const SizedBox(height: DsSpace.xs),
                      Text(
                        byteFraction != null
                            ? l10n(context).import_bytes_progress_pct(
                                _fmtBytes(progress.currentBytesDone),
                                '${(byteFraction * 100).floor()}',
                                _fmtBytes(progress.currentBytesTotal),
                              )
                            : l10n(context).import_bytes_progress(
                                _fmtBytes(progress.currentBytesDone),
                                _fmtBytes(progress.currentBytesTotal),
                              ),
                        style: TextStyle(
                          fontSize: 12,
                          color: DsColors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: DsSpace.lg),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        value: fraction,
                        minHeight: 8,
                        backgroundColor: DsColors.primarySoft,
                      ),
                    ),
                    const SizedBox(height: DsSpace.md),
                    Text(
                      l10n(context).home_import_keep_foreground,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
