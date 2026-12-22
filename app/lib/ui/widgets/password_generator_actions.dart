import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../theme/ds_tokens.dart';

/// 生成器操作区（SetupPage / ChangePasswordSheet 共用）：
/// “生成强密码/重新生成” + “复制密码”（仅已有生成值时）+ 状态/警告提示。
///
/// - 不展示、不持有口令明文；复制内容由页面状态与当前字段一致性决定；
/// - 提示与按钮文案均为固定文案，不含秘密；状态区用 liveRegion 播报；
/// - 用 [Wrap] 自适应窄屏/大字体，不固定 Row 高度。
class PasswordGeneratorActions extends StatelessWidget {
  const PasswordGeneratorActions({
    super.key,
    required this.prefix,
    required this.hasGenerated,
    required this.notice,
    required this.onGenerate,
    required this.onCopy,
    this.enabled = true,
  });

  /// `'setup'` | `'change'`，用于稳定的 ValueKey。
  final String prefix;

  /// 是否已有可复制的生成值（页面保证与当前密码字段一致）。
  final bool hasGenerated;

  /// 生成/复制状态或警告；可为 null。不含秘密。
  final String? notice;

  final VoidCallback onGenerate;
  final VoidCallback onCopy;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final String? currentNotice = notice;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: DsSpace.xs,
        runSpacing: DsSpace.xs,
        children: <Widget>[
          TextButton.icon(
            key: ValueKey<String>('$prefix.generate'),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
            ),
            onPressed: enabled ? onGenerate : null,
            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
            label: Text(
              hasGenerated
                  ? l10n(context).password_regenerate
                  : l10n(context).password_generate,
            ),
          ),
          if (hasGenerated)
            TextButton.icon(
              key: ValueKey<String>('$prefix.copyGenerated'),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 48),
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
              ),
              onPressed: enabled ? onCopy : null,
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(l10n(context).password_copy),
            ),
          if (currentNotice != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
              child: Text(
                currentNotice,
                key: ValueKey<String>('$prefix.generator.notice'),
                softWrap: true,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.45,
                  color: DsColors.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
