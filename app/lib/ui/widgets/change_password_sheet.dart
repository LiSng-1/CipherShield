import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../data/vault_controller.dart';
import '../../security/ime_guard.dart';
import '../../security/password_generator.dart';
import '../../security/password_policy.dart';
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
        _generatorNotice = '已生成并填入新密码与确认框（内容已隐藏）；请先复制保存，确认修改后无法再次查看。';
      });
    } catch (_) {
      // 不降级返回不合规样本；保留上一次成功生成值（如有），仅提示重试。
      setState(() => _generatorNotice = '生成失败，请重试或手动输入强密码');
    }
  }

  /// 唯一明文出口：只复制仍与“新密码”字段一致的生成值；不复制用户手输密码。
  Future<void> _copyGenerated() async {
    final String? p = _generatedPw;
    if (p == null || _new.text != p) return;
    try {
      await Clipboard.setData(ClipboardData(text: p));
      if (!mounted) return;
      setState(() => _generatorNotice = '已复制到剪贴板；可能被其他应用或输入法读取，使用后请尽快清除剪贴板。');
    } catch (_) {
      if (!mounted) return;
      setState(() => _generatorNotice = '复制失败，请重试；复制成功前请勿继续');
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
          .showSnackBar(const SnackBar(content: Text('主密码已修改')));
      Navigator.of(context).pop();
    } else {
      setState(
        () => _error = ref.read(vaultControllerProvider).lastError ?? '修改失败',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final VaultState vault = ref.watch(vaultControllerProvider);
    final MasterPasswordAssessment assessment = assessMasterPassword(
      _new.text,
      label: '新密码',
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
              const Text(
                '修改主密码',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: DsSpace.xs),
              Text(
                '验证原密码后设置新密码；已加密数据不受影响（仅重新包裹根密钥）。',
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
                  hint: '原密码',
                  onChanged: (_) => setState(() => _error = null),
                ),
              ),
              const SizedBox(height: DsSpace.md),
              ImeGuard(
                child: SecretField(
                  key: const ValueKey('secret.change.new'),
                  controller: _new,
                  hint: '新密码（至少 $kMinMasterPasswordLength 位，避免常见口令和简单模式）',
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
                  hint: '再次输入新密码',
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
                    label: '取消',
                    tone: DsButtonTone.ghost,
                    expand: false,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  DsButton(
                    label: '确认修改',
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
