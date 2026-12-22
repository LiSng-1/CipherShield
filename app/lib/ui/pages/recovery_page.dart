import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../data/vault_controller.dart';
import '../../l10n/l10n.dart';
import '../../security/ime_guard.dart';
import '../../security/password_policy.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import '../widgets/password_strength_meter.dart';
import '../widgets/secret_field.dart';

/// 恢复密钥恢复页（走 Rust recovery slot 校验）。
///
/// Step 4（v2 硬件绑定）：恢复密钥验证通过后，**内联设置新主密码**并直接重置：
/// - v2 / 带 v2 标记的库：重新生成 H 与 hardware_slot、重写密码槽/盐、保留恢复槽与
///   duress/delete，旧主密码失效；
/// - 纯 v1 库：硬件可用时升级为 v2；硬件不可用时原地 v1 重置（可用性降级）；
/// - v2 且硬件不可用时：不降级、不写盘；页面提供“仅恢复访问（不重置主密码）”次级入口
///   （下次解锁仍需恢复密钥）。
///
/// 恢复密钥属秘密：经 [SecretField] 输入面加固；[ImeGuard] 拦截第三方输入法。
/// 新主密码复用 Step 2 的 [PasswordStrengthMeter] 与完整硬策略提示（仅提示/门控一致）。
class RecoveryPage extends ConsumerStatefulWidget {
  const RecoveryPage({super.key});

  @override
  ConsumerState<RecoveryPage> createState() => _RecoveryPageState();
}

class _RecoveryPageState extends ConsumerState<RecoveryPage> {
  final TextEditingController _ctrl = TextEditingController();
  final TextEditingController _newPw = TextEditingController();
  final TextEditingController _newPw2 = TextEditingController();
  bool _busy = false;
  bool _onlyBusy = false;
  bool _hardwareFailed = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    _newPw.dispose();
    _newPw2.dispose();
    super.dispose();
  }

  bool get _anyBusy => _busy || _onlyBusy;

  /// 恢复密钥：忽略横线/空白后必须恰好 64 位十六进制。
  bool get _recoveryReady =>
      _ctrl.text.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').length == 64;

  MasterPasswordAssessment get _assessment =>
      assessMasterPassword(
        _newPw.text,
        label: l10n(context).security_label_new_password,
      );

  bool get _newReady => _newPw.text.isNotEmpty && _assessment.policy.accepted;

  bool get _canReset =>
      _recoveryReady && _newReady && _newPw.text == _newPw2.text && !_anyBusy;

  void _clearSecrets() {
    _ctrl.clear();
    _newPw.clear();
    _newPw2.clear();
  }

  void _onChanged() {
    setState(() {
      _error = null;
    });
  }

  Future<void> _recover() async {
    if (!_canReset) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final RecoveryResetOutcome outcome = await ref
        .read(vaultControllerProvider.notifier)
        .recoverAndResetPassword(
          recoveryKey: _ctrl.text,
          newPassword: _newPw.text,
        );
    if (!mounted) return;
    setState(() => _busy = false);
    if (outcome == RecoveryResetOutcome.success) {
      _clearSecrets();
      ref.read(stageProvider.notifier).go(AppStage.shell);
      return;
    }
    final VaultState s = ref.read(vaultControllerProvider);
    setState(() {
      _error =
          s.lastError ??
          (outcome == RecoveryResetOutcome.invalidRecoveryKey
              ? l10n(context).recovery_error_invalid_key
              : l10n(context).recovery_error_reset_failed);
      if (outcome == RecoveryResetOutcome.hardwareUnavailable) {
        _hardwareFailed = true;
      }
    });
  }

  /// 仅恢复访问（不重置主密码）：v2 硬件不可用时的降级入口；不改写磁盘 meta。
  Future<void> _recoverOnly() async {
    if (!_recoveryReady || _anyBusy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _onlyBusy = true;
      _error = null;
    });
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .unlockWithRecovery(_ctrl.text);
    if (!mounted) return;
    setState(() => _onlyBusy = false);
    if (ok) {
      _clearSecrets();
      ref.read(stageProvider.notifier).go(AppStage.shell);
    } else {
      setState(
        () => _error =
            ref.read(vaultControllerProvider).lastError ??
                l10n(context).recovery_error_invalid_key,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final String newPw = _newPw.text;
    final MasterPasswordAssessment assessment = _assessment;
    final String? policyError = newPw.isEmpty || assessment.policy.accepted
        ? null
        : assessment.policy.message;
    final bool mismatch =
        newPw.isNotEmpty && _newPw2.text.isNotEmpty && newPw != _newPw2.text;
    final bool showOnlyRecovery = _hardwareFailed && _recoveryReady;
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.sm,
                DsSpace.sm,
                DsSpace.lg,
                0,
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () =>
                        ref.read(stageProvider.notifier).go(AppStage.lock),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  Text(
                    l10n(context).recovery_page_title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  DsSpace.xxl,
                  DsSpace.lg,
                  DsSpace.xxl,
                  DsSpace.xl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n(context).recovery_key_input_desc,
                      style: TextStyle(
                        fontSize: 13,
                        color: DsColors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: DsSpace.lg),
                    ImeGuard(
                      child: SecretField(
                        key: const ValueKey('secret.recovery'),
                        controller: _ctrl,
                        hint: 'XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX',
                        maxLines: 4,
                        monospace: true,
                        obscure: false,
                        onChanged: (_) => _onChanged(),
                      ),
                    ),
                    const SizedBox(height: DsSpace.xl),
                    Text(
                      l10n(context).recovery_new_password_title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: DsSpace.xs),
                    Text(
                      l10n(context).recovery_new_password_desc,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textSecondary,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: DsSpace.md),
                    ImeGuard(
                      child: SecretField(
                        key: const ValueKey('secret.recovery.new'),
                        controller: _newPw,
                        hint: l10n(context).recovery_new_password_hint(
                          kMinMasterPasswordLength,
                        ),
                        onChanged: (_) => _onChanged(),
                      ),
                    ),
                    if (policyError != null)
                      Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.only(top: DsSpace.sm),
                          child: Text(
                            policyError,
                            key: const ValueKey('recovery.policy.error'),
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: DsColors.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: DsSpace.xs),
                    PasswordStrengthMeter(
                      key: const ValueKey('recovery.strength'),
                      assessment: assessment,
                      isEmpty: newPw.isEmpty,
                    ),
                    const SizedBox(height: DsSpace.md),
                    ImeGuard(
                      child: SecretField(
                        key: const ValueKey('secret.recovery.new2'),
                        controller: _newPw2,
                        hint: l10n(context).recovery_confirm_password_hint,
                        textInputAction: TextInputAction.done,
                        onChanged: (_) => _onChanged(),
                      ),
                    ),
                    if (mismatch)
                      Semantics(
                        liveRegion: true,
                        child: Padding(
                          padding: const EdgeInsets.only(top: DsSpace.sm),
                          child: Text(
                            l10n(context).recovery_mismatch_error,
                            key: const ValueKey('recovery.match.error'),
                            softWrap: true,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.45,
                              color: DsColors.danger,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: DsSpace.md),
                    Text(
                      l10n(context).recovery_footer_note,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: DsColors.textTertiary,
                        height: 1.5,
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: DsSpace.md),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _error!,
                          key: const ValueKey('recovery.error'),
                          softWrap: true,
                          style: TextStyle(
                            fontSize: 13,
                            color: DsColors.danger,
                            fontWeight: FontWeight.w600,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                    if (showOnlyRecovery) ...[
                      const SizedBox(height: DsSpace.md),
                      Text(
                        l10n(context).recovery_only_hint,
                        key: const ValueKey('recovery.only.hint'),
                        softWrap: true,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DsSpace.xxl,
                0,
                DsSpace.xxl,
                DsSpace.xl,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showOnlyRecovery) ...[
                    DsButton(
                      key: const ValueKey('recovery.only'),
                      label: l10n(context).recovery_only_button,
                      tone: DsButtonTone.tonal,
                      loading: _onlyBusy,
                      onPressed: _recoveryReady && !_anyBusy
                          ? _recoverOnly
                          : null,
                    ),
                    const SizedBox(height: DsSpace.sm),
                  ],
                  DsButton(
                    key: const ValueKey('recovery.reset'),
                    label: l10n(context).recovery_reset_button,
                    loading: _busy,
                    onPressed: _canReset ? _recover : null,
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
