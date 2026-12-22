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

String? validateDeletePassword({
  required String password,
  required String confirm,
}) {
  if (password.isEmpty) {
    return gL10n?.password_delete_required ?? '请输入删除密码';
  }
  if (password.runes.length < kMinDuressPasswordLength) {
    return gL10n?.data_delete_min_length(kMinDuressPasswordLength) ??
        '删除密码至少 $kMinDuressPasswordLength 位';
  }
  if (password != confirm) {
    return gL10n?.password_delete_mismatch ?? '两次输入的删除密码不一致';
  }
  return null;
}

/// 删除密码管理弹层（真实保险箱专用）。
///
/// 设置时只把 Argon2id verifier 写入 vault.meta；**真正销毁发生在锁屏输入该密码时**：
/// 先写恢复日志 → 毁密钥材料（真实库/诱饵库/备份内嵌 meta+index）→ 立刻切空壳 decoy
/// → 后台三遍覆写并删除真实库/诱饵库/备份/日志/设置。全程不展示销毁提示/进度。
class DeletePasswordSheet extends ConsumerStatefulWidget {
  const DeletePasswordSheet({super.key});

  @override
  ConsumerState<DeletePasswordSheet> createState() =>
      _DeletePasswordSheetState();
}

class _DeletePasswordSheetState extends ConsumerState<DeletePasswordSheet> {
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
    final String? err = validateDeletePassword(
      password: _pw.text,
      confirm: _pw2.text,
    );
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(
          wasEnabled
              ? l10n(context).password_delete_update_confirm_title
              : l10n(context).password_delete_enable_confirm_title,
        ),
        content: Text(
          l10n(context).password_delete_confirm_content,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(context).common_cancel),
          ),
          TextButton(
            key: const ValueKey('delete.save.confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: DsColors.danger),
            child: Text(l10n(context).password_delete_confirm_save),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .setDeletePassword(_pw.text);
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasEnabled
                ? l10n(context).password_delete_updated
                : l10n(context).password_delete_enabled,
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
        title: Text(l10n(context).password_delete_clear_title),
        content: Text(
          l10n(context).password_delete_clear_content,
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n(context).common_cancel),
          ),
          TextButton(
            key: const ValueKey('delete.clear.confirm'),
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
        .clearDeletePassword();
    if (!mounted) return;
    if (ok) {
      _pw.clear();
      _pw2.clear();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n(context).password_delete_cleared)),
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
    final bool enabled = vault.hasDeletePassword;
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
              title: l10n(context).security_delete_password_title,
              description: l10n(context).password_delete_desc,
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: enabled
                      ? DsColors.danger.withValues(alpha: 0.12)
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
                    color: enabled ? DsColors.danger : DsColors.textSecondary,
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
                  Container(
                    padding: const EdgeInsets.all(DsSpace.md),
                    decoration: BoxDecoration(
                      color: DsColors.danger.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(DsRadius.md),
                      border: Border.all(
                        color: DsColors.danger.withValues(alpha: 0.25),
                      ),
                    ),
                    child: Text(
                      l10n(context).password_delete_risk_warning,
                      style: TextStyle(
                        fontSize: 12,
                        color: DsColors.danger,
                        height: 1.55,
                      ),
                    ),
                  ),
                  const SizedBox(height: DsSpace.lg),
                  Text(
                    enabled
                        ? l10n(
                            context,
                          ).password_delete_update_hint(kMinDuressPasswordLength)
                        : l10n(
                            context,
                          ).password_delete_create_hint(kMinDuressPasswordLength),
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
                          key: const ValueKey('secret.delete.pw'),
                          controller: _pw,
                          hint: enabled
                              ? l10n(
                                  context,
                                ).password_delete_new_hint(
                                  kMinDuressPasswordLength,
                                )
                              : l10n(
                                  context,
                                ).password_delete_hint(kMinDuressPasswordLength),
                          onChanged: (_) => setState(() => _error = null),
                        ),
                        const SizedBox(height: DsSpace.md),
                        SecretField(
                          key: const ValueKey('secret.delete.confirm'),
                          controller: _pw2,
                          hint: l10n(context).password_delete_confirm_hint,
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
                    key: const ValueKey('delete.submit'),
                    label: enabled
                        ? l10n(context).password_delete_update_btn
                        : l10n(context).password_delete_enable_btn,
                    icon: Icons.delete_forever_outlined,
                    loading: busy,
                    onPressed: busy ? null : () => _submit(wasEnabled: enabled),
                  ),
                  if (enabled) ...<Widget>[
                    const SizedBox(height: DsSpace.sm),
                    TextButton.icon(
                      key: const ValueKey('delete.clear'),
                      onPressed: busy ? null : _clear,
                      icon: const Icon(Icons.link_off_rounded, size: 18),
                      label: Text(l10n(context).password_delete_clear_btn),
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
