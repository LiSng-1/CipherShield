import 'package:material_ui/material_ui.dart';

import '../../security/password_policy.dart';
import '../theme/ds_tokens.dart';

/// 秘密输入组件：调用手机原生（系统自带）输入法输入密码类秘密。
///
/// 不自绘键盘，直接走系统输入法通道，并做输入面加固：
/// 掩码显示、禁输入建议/自动更正/个性化学习、禁自动填充采集。
/// 第三方输入法风险由 `security/ime_guard.dart` 的 [ImeGuard] 在页面侧检测拦截。
class SecretField extends StatelessWidget {
  const SecretField({
    super.key,
    required this.controller,
    this.hint,
    this.onChanged,
    this.onSubmitted,
    this.obscure = true,
    this.maxLines = 1,
    this.monospace = false,
    this.textInputAction,
    this.enabled = true,
    this.focusNode,
  });

  final TextEditingController controller;
  final String? hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// 密码类输入置 true（掩码 ● 显示）；恢复密钥等需目视核对的秘密置 false。
  final bool obscure;

  /// 多行输入（如恢复密钥 4 行）；[obscure] 为 true 时强制单行（Flutter 限制）。
  final int maxLines;

  /// 等宽字体（恢复密钥/十六进制类）。
  final bool monospace;

  final TextInputAction? textInputAction;
  final bool enabled;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      enabled: enabled,
      focusNode: focusNode,
      textInputAction: textInputAction,
      // 秘密输入加固（docs/02 §7.9 输入面部分）：
      // 掩码 + 禁输入建议/自动更正/个性化学习，防输入法学习与云候选泄露。
      obscureText: obscure,
      enableSuggestions: false,
      autocorrect: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      // null 会让 Flutter 发送 AutofillConfiguration.disabled（不是空 hints 的启用态），
      // 不加入系统自动填充采集；也可避免误触密码管理器保存/候选。
      autofillHints: null,
      // 掩码秘密框禁用长按选择、选择手柄、复制/剪切/粘贴菜单；键盘仍可正常输入。
      enableInteractiveSelection: !obscure,
      contextMenuBuilder: obscure
          ? (BuildContext context, EditableTextState state) =>
                const SizedBox.shrink()
          : null,
      maxLines: obscure ? 1 : maxLines,
      // 用标准文本输入类型（与 169475f 旧版一致）：MIUI 的「安全键盘」在普通密码框
      // 聚焦时由系统自动切入；visiblePassword 变体在小米上不一定触发自动安全键盘。
      keyboardType: obscure ? TextInputType.text : TextInputType.multiline,
      style: TextStyle(
        fontFamily: monospace ? 'monospace' : null,
        fontSize: monospace ? 15 : 14.5,
        height: monospace ? 1.6 : null,
        letterSpacing: obscure ? 3 : (monospace ? 0.6 : null),
        color: DsColors.text,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(
          fontSize: 13,
          color: DsColors.textTertiary,
          letterSpacing: 0,
        ),
        filled: true,
        fillColor: DsColors.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: DsSpace.lg,
          vertical: DsSpace.lg,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DsRadius.md),
          borderSide: BorderSide(color: DsColors.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DsRadius.md),
          borderSide: BorderSide(color: DsColors.outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(DsRadius.md),
          borderSide: const BorderSide(color: DsColors.primary, width: 1.4),
        ),
      ),
    );
  }
}

/// 兼容入口：强度分数（0..1）。已迁移到策略层 [masterPasswordStrength]，
/// 与 [assessMasterPassword] 同一口径（策略拒绝时为 0）。
///
/// 新 UI 请使用 `PasswordStrengthMeter` / [MasterPasswordAssessment]，不要按分数自行判档。
double passwordStrength(String p) => masterPasswordStrength(p);

/// 旧强度徽标（仅按分数判档，无法区分“弱”与“不符合要求”）。
///
/// 仅为兼容保留；生产代码不再使用，新 UI 请使用 `PasswordStrengthMeter`。
@Deprecated('使用 PasswordStrengthMeter / MasterPasswordAssessment 按 band 展示强度')
({String label, Color color}) passwordStrengthBadge(double st) => st < 0.35
    ? (label: '弱', color: DsColors.danger)
    : st < 0.65
    ? (label: '一般', color: DsColors.warning)
    : (label: '强', color: DsColors.success);
