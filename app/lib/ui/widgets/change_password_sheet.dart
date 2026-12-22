import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../data/vault_controller.dart';
import '../../security/ime_guard.dart';
import '../../security/password_generator.dart';
import '../../security/password_policy.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import 'password_generator_actions.dart';
import 'password_strength_meter.dart';
import 'secret_field.dart';

/// 修改主密码弹层：旧密码 + 新密码 ×2（全部 SecretField + ImeGuard，
/// 手机原生输入法输入、第三方输入法拦截）。校验走 [validatePasswordChange]；
/// 成功 SnackBar 并关闭，失败内联显示不关闭（错误码 8 →「原密码错误」）。
///
/// Step 2：新密码走完整主密码策略 + 新旧相同拒绝；旧密码不应用新策略；
/// 强度与 SetupPage 共用 [PasswordStrengthMeter]（仅提示，不禁用确认）；
/// 生成器只填入两个新密码框（不展示明文），显式“复制密码”是唯一明文出口，
/// 不自动复制/不清空剪贴板；错误区可换行且随内容自适应，不裁剪长文案。
class ChangePasswordSheet extends ConsumerStatefulWidget {
  const ChangePasswordSheet({super.key, this.passwordGenerator});

  /// 可选注入生成器（测试用固定样本）；生产不传，默认使用 [PasswordGenerator]。
  final PasswordGenerator? passwordGenerator;

  @override
  ConsumerState<ChangePasswordSheet> createState() =>
      _ChangePasswordSheetState();
}

class _ChangePasswordSheetState extends ConsumerState<ChangePasswordSheet> {
  final TextEditingController _old = TextEditingController();
  final TextEditingController _new = TextEditingController();
  final TextEditingController _new2 = TextEditingController();
  late final PasswordGenerator _generator;
  String? _error;
  String? _generatedPw;
  String? _generatorNotice;

  @override
  void initState() {
    super.initState();
    _generator = widget.passwordGenerator ?? PasswordGenerator();
  }

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _new2.dispose();
    super.dispose();
  }

  void _generate() {
    try {
      final String p = _generator.generate();
      setState(() {
        _new.text = p;
        _new2.text = p;
        _error = null;
        _generatedPw = p;
        _generatorNotice = l10n(
          context,
        ).password_generator_filled_notice;
      });
    } catch (_) {
      // 不降级返回不合规样本；保留上一次成功生成值（如有），仅提示重试。
      setState(
        () => _generatorNotice = l10n(context).setup_generator_failed_notice,
      );
    }
  }

  /// 唯一明文出口：只复制仍与“新密码”字段一致的生成值；不复制用户手输密码。
  Future<void> _copyGenerated() async {
    final String? p = _generatedPw;
    if (p == null || _new.text != p) return;
    try {
      await Clipboard.setData(ClipboardData(text: p));
      if (!mounted) return;
      setState(
        () => _generatorNotice = l10n(context).setup_copy_done_notice,
      );
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _generatorNotice = l10n(context).setup_copy_failed_notice,
      );
    }
  }

  /// 新密码/确认框被手改：清错误、清生成态与提示（不再允许复制旧生成值）。
  void _onNewChanged() {
    setState(() {
      _error = null;
      _generatedPw = null;
      _generatorNotice = null;
    });
  }

  Future<void> _submit() async {
    final String? err = validatePasswordChange(
      oldPassword: _old.text,
      newPassword: _new.text,
      confirmPassword: _new2.text,
    );
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _error = null);
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .changePassword(_old.text, _new.text);
    if (!mounted) return;
    if (ok) {
      _old.clear();
      _new.clear();
      _new2.clear();
      _generatedPw = null;
      _generatorNotice = null;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n(context).password_changed_snack)));
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error =
            ref.read(vaultControllerProvider).lastError ??
            l10n(context).data_change_failed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final VaultState vault = ref.watch(vaultControllerProvider);
    final MasterPasswordAssessment assessment = assessMasterPassword(
      _new.text,
      label: l10n(context).security_label_new_password,
    );
    final bool hasGenerated = _generatedPw != null && _new.text == _generatedPw;
    return Material(
      type: MaterialType.transparency,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.xl,
          DsSpace.md,
          DsSpace.xl,
          DsSpace.xl,
        ),
        // 小屏 + 键盘 + 大字体 + 长错误文案：内容可滚动，避免溢出/裁剪。
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                l10n(context).settings_change_password_title,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: DsSpace.xs),
              Text(
                l10n(context).password_change_desc,
                style: TextStyle(
                  fontSize: 12.5,
                  color: DsColors.textSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: DsSpace.lg),
              ImeGuard(
                child: SecretField(
                  key: const ValueKey('secret.change.old'),
                  controller: _old,
                  hint: l10n(context).password_old_hint,
                  onChanged: (_) => setState(() => _error = null),
                ),
              ),
              const SizedBox(height: DsSpace.md),
              ImeGuard(
                child: SecretField(
                  key: const ValueKey('secret.change.new'),
                  controller: _new,
                  hint: l10n(context).password_new_hint(kMinMasterPasswordLength),
                  onChanged: (_) => _onNewChanged(),
                ),
              ),
              const SizedBox(height: DsSpace.xs),
              PasswordGeneratorActions(
                prefix: 'change',
                hasGenerated: hasGenerated,
                notice: _generatorNotice,
                onGenerate: _generate,
                onCopy: _copyGenerated,
                enabled: !vault.busy,
              ),
              const SizedBox(height: DsSpace.md),
              ImeGuard(
                child: SecretField(
                  key: const ValueKey('secret.change.confirm'),
                  controller: _new2,
                  hint: l10n(context).password_confirm_new_hint,
                  onChanged: (_) => _onNewChanged(),
                ),
              ),
              const SizedBox(height: DsSpace.md),
              PasswordStrengthMeter(
                key: const ValueKey('change.strength'),
                assessment: assessment,
                isEmpty: _new.text.isEmpty,
              ),
              AnimatedSize(
                duration: DsMotion.fast,
                alignment: Alignment.topCenter,
                child: _error == null
                    ? const SizedBox(width: double.infinity, height: 0)
                    : Padding(
                        padding: const EdgeInsets.only(top: DsSpace.sm),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            key: const ValueKey('change.error'),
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
              ),
              const SizedBox(height: DsSpace.md),
              // OverflowBar：正常字号下并排右对齐；窄屏/大字体放不下时自动纵向堆叠，不溢出。
              OverflowBar(
                alignment: MainAxisAlignment.end,
                spacing: DsSpace.md,
                overflowSpacing: DsSpace.sm,
                overflowAlignment: OverflowBarAlignment.end,
                children: <Widget>[
                  DsButton(
                    label: l10n(context).common_cancel,
                    tone: DsButtonTone.ghost,
                    expand: false,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  DsButton(
                    label: l10n(context).password_change_confirm,
                    loading: vault.busy,
                    expand: false,
                    onPressed: vault.busy ? null : _submit,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
