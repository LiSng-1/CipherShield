import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../data/app_settings.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../l10n/l10n.dart';
import '../../security/hardware_key_store.dart';
import '../../security/ime_guard.dart';
import '../../security/password_generator.dart';
import '../../security/password_policy.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';
import '../widgets/password_generator_actions.dart';
import '../widgets/password_strength_meter.dart';
import '../widgets/secret_field.dart';

/// 创建向导（3 步：主密码 + 强度 → 恢复密钥展示与确认 → KDF 档位）。
/// 主密码经 [SecretField] 用手机原生（系统）输入法输入，[ImeGuard] 拦截第三方输入法；
/// 创建走 Rust 内核 create_vault 实链（恢复密钥由 Rust CSPRNG 生成）。
class SetupPage extends ConsumerStatefulWidget {
  const SetupPage({super.key, this.passwordGenerator});

  /// 可选注入生成器（测试用固定样本）；生产不传，默认使用 [PasswordGenerator]。
  final PasswordGenerator? passwordGenerator;

  @override
  ConsumerState<SetupPage> createState() => _SetupPageState();
}

class _SetupPageState extends ConsumerState<SetupPage> {
  int _step = 0;
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _pw2 = TextEditingController();
  bool _savedRecovery = false;
  int _tier = 0; // 0 = 标准 256MiB, 1 = 低配 32MiB

  bool _creating = false;
  late final String _recoveryKey;
  late final PasswordGenerator _generator;
  String? _generatedPw;
  String? _generatorNotice;

  @override
  void initState() {
    super.initState();
    _generator = widget.passwordGenerator ?? PasswordGenerator();
    // 恢复密钥由 Rust 内核的 CSPRNG 生成（256-bit，8×8 hex）
    _recoveryKey = ref
        .read(vaultControllerProvider.notifier)
        .generateRecoveryKey();
  }

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  /// “下一步”只由完整硬策略 + 两次一致决定；强度（弱/一般）不阻止。
  bool get _pwOk {
    final String p = _pw.text;
    if (p != _pw2.text) return false;
    return validateNewMasterPassword(p) == null;
  }

  /// 用户手改任一密码字段：清空生成态与提示（不再允许复制旧生成值）。
  void _onPwChanged() {
    setState(() {
      _generatedPw = null;
      _generatorNotice = null;
    });
  }

  void _generate() {
    try {
      final String p = _generator.generate();
      setState(() {
        _pw.text = p;
        _pw2.text = p;
        _generatedPw = p;
        _generatorNotice = l10n(context).setup_generator_filled_notice(
          kGeneratedPasswordLength,
        );
      });
    } catch (_) {
      // 不降级返回不合规样本；保留上一次成功生成值（如有），仅提示重试。
      setState(
        () => _generatorNotice = l10n(context).setup_generator_failed_notice,
      );
    }
  }

  /// 唯一明文出口：只复制仍与当前字段一致的生成值；不复制用户手输密码。
  Future<void> _copyGenerated() async {
    final String? p = _generatedPw;
    if (p == null || _pw.text != p) return;
    try {
      await Clipboard.setData(ClipboardData(text: p));
      if (!mounted) return;
      setState(() {
        _generatorNotice = l10n(context).setup_copy_done_notice;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _generatorNotice = l10n(context).setup_copy_failed_notice;
      });
    }
  }

  Future<void> _next() async {
    if (_step == 0 && !_pwOk) return; // 防御：绕过禁用按钮也不进入下一步
    if (_step < 2) {
      setState(() => _step++);
      return;
    }
    setState(() => _creating = true);
    try {
      await ref
          .read(vaultControllerProvider.notifier)
          .createVault(
            password: _pw.text,
            tier: _tier == 0 ? KdfTier.standard : KdfTier.low,
            recoveryKey: _recoveryKey,
          );
      if (!mounted) return;
      _pw.clear();
      _pw2.clear();
      _generatedPw = null;
      _generatorNotice = null;
      ref.read(stageProvider.notifier).go(AppStage.shell);
    } catch (e) {
      if (!mounted) return;
      // 展示控制器给出的友好文案（硬件/策略/写盘失败），不直接拼接底层异常。
      final String message =
          ref.read(vaultControllerProvider).lastError ??
              l10n(context).setup_create_failed_fallback;
      ScaffoldMessenger.of(context)
          .showSnackBar(
            SnackBar(content: Text(l10n(context).setup_create_failed(message))),
          );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _back() {
    if (_step == 0) {
      ref.read(stageProvider.notifier).go(AppStage.lock);
    } else {
      setState(() => _step--);
    }
  }

  /// 首屏语言切换（docs/20 i18n）：点选即持久化 localeCode，MaterialApp
  /// locale 随 settingsProvider 变化重建，文案即时切换（''=跟随系统）。
  void _setLocale(String code) {
    ref.read(settingsProvider.notifier).set(
      (AppSettings s) => s.localeCode = AppSettings.normalizeLocaleCode(code),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool canNext = switch (_step) {
      0 => _pwOk,
      1 => _savedRecovery,
      _ => true,
    };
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
                    onPressed: _back,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const Spacer(),
                  Text(
                    l10n(context).setup_step_indicator(_step + 1),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  DsSpace.xxl,
                  DsSpace.sm,
                  DsSpace.xxl,
                  DsSpace.xl,
                ),
                child: AnimatedSwitcher(
                  duration: DsMotion.normal,
                  child: switch (_step) {
                    0 => _buildPasswordStep(),
                    1 => _buildRecoveryStep(),
                    _ => _buildTierStep(),
                  },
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
              child: DsButton(
                label: _step == 2
                    ? l10n(context).setup_finish_button
                    : l10n(context).setup_next_button,
                loading: _creating,
                onPressed: canNext && !_creating ? _next : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPasswordStep() {
    final String p = _pw.text;
    final MasterPasswordAssessment assessment = assessMasterPassword(p);
    final String? policyError = p.isEmpty || assessment.accepted
        ? null
        : assessment.policy.message;
    final bool mismatch =
        p.isNotEmpty && _pw2.text.isNotEmpty && p != _pw2.text;
    final bool hasGenerated = _generatedPw != null && p == _generatedPw;
    // 首屏语言切换高亮（docs/20）：显式选择用 localeCode，否则按当前生效
    // locale（跟随系统时即系统语言）高亮。
    final String savedLocale = ref.watch(settingsProvider).localeCode;
    final String effectiveLocale = savedLocale.isNotEmpty
        ? savedLocale
        : Localizations.localeOf(context).languageCode;
    return Column(
      key: const ValueKey('pw'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 首次使用语言选择：设置密码页顶部即可切换，点选即持久化（docs/20）。
        // 用 Wrap 而非 Row：窄屏 + 系统大字体（320×568 @2.0）下自动换行不溢出。
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.sm),
          child: Wrap(
            spacing: DsSpace.xs,
            runSpacing: DsSpace.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l10n(context).setup_language_label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: DsColors.textSecondary,
                ),
              ),
              DsFilterChip(
                label: l10n(context).settings_language_zh,
                selected: effectiveLocale == 'zh',
                onTap: () => _setLocale('zh'),
              ),
              DsFilterChip(
                label: l10n(context).settings_language_en,
                selected: effectiveLocale == 'en',
                onTap: () => _setLocale('en'),
              ),
            ],
          ),
        ),
        Text(
          l10n(context).setup_title,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).setup_password_intro,
          style: TextStyle(
            fontSize: 13,
            color: DsColors.textSecondary,
            height: 1.5,
          ),
        ),
        const SizedBox(height: DsSpace.xxl),
        ImeGuard(
          child: SecretField(
            key: const ValueKey('secret.setup.pw'),
            controller: _pw,
            hint: l10n(context).setup_password_hint(kMinMasterPasswordLength),
            onChanged: (_) => _onPwChanged(),
          ),
        ),
        const SizedBox(height: DsSpace.xs),
        PasswordGeneratorActions(
          prefix: 'setup',
          hasGenerated: hasGenerated,
          notice: _generatorNotice,
          onGenerate: _generate,
          onCopy: _copyGenerated,
          enabled: !_creating,
        ),
        if (policyError != null)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(top: DsSpace.sm),
              child: Text(
                policyError,
                key: const ValueKey('setup.policy.error'),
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
        PasswordStrengthMeter(
          key: const ValueKey('setup.strength'),
          assessment: assessment,
          isEmpty: p.isEmpty,
        ),
        const SizedBox(height: DsSpace.xl),
        ImeGuard(
          child: SecretField(
            key: const ValueKey('secret.setup.pw2'),
            controller: _pw2,
            hint: l10n(context).setup_confirm_password_hint,
            textInputAction: TextInputAction.done,
            onChanged: (_) => _onPwChanged(),
          ),
        ),
        if (mismatch)
          Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.only(top: DsSpace.sm),
              child: Text(
                l10n(context).setup_mismatch_error,
                key: const ValueKey('setup.match.error'),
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
      ],
    );
  }

  Widget _buildRecoveryStep() {
    return Column(
      key: const ValueKey('rk'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n(context).setup_recovery_title,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).setup_recovery_intro,
          style: TextStyle(
            fontSize: 13,
            color: DsColors.textSecondary,
            height: 1.5,
          ),
        ),
        const SizedBox(height: DsSpace.xxl),
        DsCard(
          color: DsColors.surfaceAlt,
          child: SelectableText(
            _recoveryKey,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.7,
              letterSpacing: 0.6,
            ),
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        DsCard(
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpace.md,
            vertical: DsSpace.xs,
          ),
          onTap: () => setState(() => _savedRecovery = !_savedRecovery),
          child: Row(
            children: [
              Checkbox(
                value: _savedRecovery,
                onChanged: (v) => setState(() => _savedRecovery = v ?? false),
                activeColor: DsColors.primary,
              ),
              Expanded(
                child: Text(
                  l10n(context).setup_recovery_saved_confirm,
                  style: const TextStyle(fontSize: 14.5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTierStep() {
    Widget tierCard({
      required int value,
      required String title,
      required String desc,
      String? tag,
    }) {
      final bool sel = _tier == value;
      return DsCard(
        onTap: () => setState(() => _tier = value),
        border: true,
        color: sel
            ? DsColors.primarySoft.withValues(alpha: 0.55)
            : DsColors.surface,
        child: Row(
          children: [
            Icon(
              sel
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: sel ? DsColors.primary : DsColors.textTertiary,
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (tag != null) ...[
                        const SizedBox(width: DsSpace.sm),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: DsColors.successSoft,
                            borderRadius: BorderRadius.circular(DsRadius.pill),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 11,
                              color: DsColors.success,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final bool hardwareSupported = ref
        .watch(hardwareKeyStoreProvider)
        .isSupported;
    return Column(
      key: const ValueKey('tier'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n(context).setup_kdf_title,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).setup_kdf_intro,
          style: TextStyle(
            fontSize: 13,
            color: DsColors.textSecondary,
            height: 1.5,
          ),
        ),
        const SizedBox(height: DsSpace.xxl),
        tierCard(
          value: 0,
          title: l10n(context).setup_kdf_standard_title,
          desc: l10n(context).setup_kdf_standard_desc,
          tag: l10n(context).setup_kdf_standard_tag,
        ),
        const SizedBox(height: DsSpace.md),
        tierCard(
          value: 1,
          title: l10n(context).setup_kdf_low_title,
          desc: l10n(context).setup_kdf_low_desc,
        ),
        // Step 4：仅硬件绑定可用（Android 生产 / 注入 fake 的测试）时展示；
        // 桌面/既有测试默认 Unsupported → 不出现，既有 finder 不变。
        if (hardwareSupported) ...[
          const SizedBox(height: DsSpace.lg),
          DsCard(
            key: const ValueKey('setup.hardwareBinding'),
            color: DsColors.surfaceAlt,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.fingerprint_rounded,
                  size: 20,
                  color: DsColors.primary,
                ),
                const SizedBox(width: DsSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n(context).setup_hardware_binding_title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        l10n(context).setup_hardware_binding_desc,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: DsColors.textSecondary,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
