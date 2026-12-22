import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/vault_controller.dart';
import '../../security/ime_guard.dart';
import '../../security/password_policy.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import 'secret_field.dart';
import 'settings_sheet.dart';

/// 胁迫密码输入校验（纯函数，可单测）：null 表示通过。
String? validateDuressPassword({
  required String password,
  required String confirm,
}) {
  if (password.isEmpty) {
    return gL10n?.password_duress_required ?? '请输入胁迫密码';
  }
  if (password.runes.length < kMinDuressPasswordLength) {
    return gL10n?.data_duress_min_length(kMinDuressPasswordLength) ??
        '胁迫密码至少 $kMinDuressPasswordLength 位';
  }
  if (password != confirm) {
    return gL10n?.password_duress_mismatch ?? '两次输入的胁迫密码不一致';
  }
  return null;
}

/// 胁迫密码管理弹层（真实保险箱专用）。
///
/// 设计要点：
/// - 真实主密码是唯一解密根；胁迫密码命中时由 Rust 在打开任何槽之前直接返回
///   `CbxDuress`，只挂载空的内存诱饵库，不解密真实索引/对象，也不产生会话句柄。
/// - 这里只在真实 unlocked 状态可达（诱饵态使用独立精简设置页，不渲染此入口）；
///   Rust 另行拒绝“胁迫密码 == 主密码”和“新主密码 == 现有胁迫密码”，防止槽歧义。
/// - 支持设置/更新与关闭；关闭只是移除 verifier，不影响主密码、恢复密钥与数据。
class DuressPasswordSheet extends ConsumerStatefulWidget {
  const DuressPasswordSheet({super.key});

  @override
  ConsumerState<DuressPasswordSheet> createState() =>
      _DuressPasswordSheetState();
}

class _DuressPasswordSheetState extends ConsumerState<DuressPasswordSheet> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _pw2 = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool wasEnabled}) async {
    final String? err = validateDuressPassword(
      password: _pw.text,
      confirm: _pw2.text,
    );
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _error = null);
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .setDuressPassword(_pw.text);
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasEnabled
                ? l10n(context).password_duress_updated
                : l10n(context).password_duress_enabled,
          ),
        ),
      );
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error =
            ref.read(vaultControllerProvider).lastError ??
            l10n(context).data_set_failed,
      );
    }
  }

  Future<void> _clear() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(l10n(context).password_duress_clear_title),
        content: Text(
          l10n(context).password_duress_clear_content,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n(context).common_cancel),
          ),
          TextButton(
            key: const ValueKey('duress.clear.confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: DsColors.danger),
            child: Text(l10n(context).password_confirm_close),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .clearDuressPassword();
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n(context).password_duress_cleared)),
      );
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error =
            ref.read(vaultControllerProvider).lastError ??
            l10n(context).data_close_failed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final VaultState vault = ref.watch(vaultControllerProvider);
    final bool enabled = vault.hasDuressPassword;
    final bool busy = vault.busy;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingSheetHeader(
              title: l10n(context).security_duress_title,
              description: l10n(context).password_duress_desc,
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: enabled
                      ? DsColors.successSoft
                      : DsColors.outline.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(DsRadius.pill),
                ),
                child: Text(
                  enabled
                      ? l10n(context).security_status_enabled
                      : l10n(context).security_status_disabled,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: enabled ? DsColors.success : DsColors.textSecondary,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.lg,
                DsSpace.sm,
                DsSpace.lg,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    enabled
                        ? l10n(
                            context,
                          ).password_duress_update_hint(kMinDuressPasswordLength)
                        : l10n(
                            context,
                          ).password_duress_create_hint(kMinDuressPasswordLength),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: DsSpace.lg),
                  ImeGuard(
                    child: Column(
                      children: <Widget>[
                        SecretField(
                          key: const ValueKey('secret.duress.pw'),
                          controller: _pw,
                          hint: enabled
                              ? l10n(
                                  context,
                                ).password_duress_new_hint(
                                  kMinDuressPasswordLength,
                                )
                              : l10n(
                                  context,
                                ).password_duress_hint(kMinDuressPasswordLength),
                          onChanged: (_) => setState(() => _error = null),
                        ),
                        const SizedBox(height: DsSpace.md),
                        SecretField(
                          key: const ValueKey('secret.duress.confirm'),
                          controller: _pw2,
                          hint: l10n(context).password_duress_confirm_hint,
                          textInputAction: TextInputAction.done,
                          onChanged: (_) => setState(() => _error = null),
                          onSubmitted: (_) =>
                              busy ? null : _submit(wasEnabled: enabled),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: DsSpace.sm),
                  SizedBox(
                    height: 22,
                    child: _error == null
                        ? null
                        : Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 13,
                              color: DsColors.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
                  const SizedBox(height: DsSpace.md),
                  DsButton(
                    key: const ValueKey('duress.submit'),
                    label: enabled
                        ? l10n(context).password_duress_update_btn
                        : l10n(context).password_duress_enable_btn,
                    icon: Icons.privacy_tip_outlined,
                    loading: busy,
                    onPressed: busy ? null : () => _submit(wasEnabled: enabled),
                  ),
                  if (enabled) ...<Widget>[
                    const SizedBox(height: DsSpace.sm),
                    TextButton.icon(
                      key: const ValueKey('duress.clear'),
                      onPressed: busy ? null : _clear,
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: Text(l10n(context).password_duress_clear_btn),
                      style: TextButton.styleFrom(
                        foregroundColor: DsColors.danger,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
