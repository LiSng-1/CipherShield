import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app.dart';
import '../../bridge/security_posture_bridge.dart';
import '../../data/vault_controller.dart';
import '../../l10n/l10n.dart';
import '../../security/ime_guard.dart';
import '../../security/unlock_throttle.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import '../widgets/backdrop.dart';
import '../widgets/root_risk_notice.dart';
import '../widgets/secret_field.dart';

/// 锁屏：手机原生输入法输入主密码，调用 Rust 内核真实解锁；无生物识别免密入口。
/// 密码经 [SecretField] 输入面加固（掩码/禁联想/禁个性化学习），[ImeGuard] 拦截第三方输入法。
class LockPage extends ConsumerStatefulWidget {
  const LockPage({super.key});

  @override
  ConsumerState<LockPage> createState() => _LockPageState();
}

class _LockPageState extends ConsumerState<LockPage>
    with WidgetsBindingObserver {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  String? _error;
  DateTime? _retryAt;
  Timer? _ticker;
  Timer? _retryEnd;
  DevicePosture? _posture;
  bool _postureLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshPosture());
    final int delay = _failDelayMs();
    if (delay > 0) {
      _scheduleRetry(delay);
    }
    // 保留原 autofocus 体验：SecretField 未暴露 autofocus，用 FocusNode 显式请求。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  /// 解锁失败递增延迟（v2，联动处置次数）：前 1–3 次等长、其后递增，
  /// 处置次数少则陡升、多则稀疏；封顶随处置次数联动（见 [unlockRetryDelayMs]）。
  int _failDelayMs() {
    final VaultController ctl = ref.read(
      vaultControllerProvider.notifier,
    );
    return unlockRetryDelayMs(
      // 用受保护绑定与当前设置的更严格者（而不是直接读未签名的 settings.json），
      // 篡改 unlockFailDelayMs / threshold 不能缩短失败重试延迟。
      baseDelayMs: ctl.effectiveUnlockFailDelayMs,
      failCount: ctl.failCount,
      threshold: ctl.effectiveFailThreshold,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _retryEnd?.cancel();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到锁屏页/回到前台时刷新一次 root 提示（只读检测，不影响解锁流程）。
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshPosture());
    }
  }

  Future<void> _refreshPosture() async {
    if (_postureLoading) return;
    _postureLoading = true;
    try {
      final DevicePosture p = await SecurityPostureBridge.instance.device();
      if (mounted) setState(() => _posture = p);
    } catch (_) {
      if (mounted) setState(() => _posture = DevicePosture.empty);
    } finally {
      _postureLoading = false;
    }
  }

  int get _retrySeconds {
    final DateTime? at = _retryAt;
    if (at == null) return 0;
    final int ms = at.difference(DateTime.now()).inMilliseconds;
    if (ms <= 0) return 0;
    return (ms / 1000).ceil();
  }

  /// 精确到毫秒结束禁用，另用低频刷新只更新“还需 N 秒”的文案；
  /// 这样自定义的 250/750ms 等亚秒延迟不会被每秒 ticker 向上取整成 1 秒。
  void _scheduleRetry(int delayMs) {
    _ticker?.cancel();
    _retryEnd?.cancel();
    _retryAt = DateTime.now().add(Duration(milliseconds: delayMs));
    _retryEnd = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      _ticker?.cancel();
      _ticker = null;
      _retryEnd = null;
      setState(() => _retryAt = null);
    });
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      if (_retrySeconds == 0) {
        _ticker?.cancel();
        _ticker = null;
        return;
      }
      setState(() {});
    });
  }

  Future<void> _unlock() async {
    if (ref.read(vaultControllerProvider).busy) return;
    final bool failLocked = ref
        .read(vaultControllerProvider.notifier)
        .isFailLocked;
    // 失败锁定态下仍允许提交：delete/duress 是逃生密码，必须能触发销毁/诱饵；
    // 普通主密码由 controller 预检未命中后直接返回 locked（不计数/不解锁）。
    // 倒计时只限制未锁定时的密码重试，不能挡住锁定态的逃生入口。
    if (!failLocked && _retrySeconds > 0) return;
    final String password = _ctrl.text;
    if (password.isEmpty) return;
    final bool ok = await ref
        .read(vaultControllerProvider.notifier)
        .unlock(password);
    if (!mounted) return;
    if (!ok) {
      _ctrl.clear();
      final VaultState failed = ref.read(vaultControllerProvider);
      // 仅真正的密码错误才启用重试倒计时；硬件/元数据/其他失败不计入、不延迟。
      if (failed.lastFailure == VaultFailureKind.badPassword) {
        final int delay = _failDelayMs();
        if (delay > 0) {
          _scheduleRetry(delay);
        }
      } else {
        _ticker?.cancel();
        _ticker = null;
        _retryEnd?.cancel();
        _retryEnd = null;
        _retryAt = null;
      }
      // 错误文案直接使用控制器的完整引导（硬件缺失/不匹配/不可用等），不显示底层异常。
      setState(
        () => _error = failed.lastError ?? l10n(context).lock_password_error,
      );
      return;
    }
    // 密码已验证，离开页面前不再把明文留在输入控制器里。
    _ctrl.clear();
    ref.read(stageProvider.notifier).go(AppStage.shell);
  }

  @override
  Widget build(BuildContext context) {
    final VaultState vault = ref.watch(vaultControllerProvider);
    final bool busy = vault.busy;
    // 连续失败处置（锁定档）已锁定：展示锁定态，主密码不可用，突出恢复入口。
    final bool locked = ref.read(vaultControllerProvider.notifier).isFailLocked;
    final int wait = _retrySeconds;
    final String? shownError = locked
        ? VaultController.kErrLocked
        : (wait > 0 ? l10n(context).lock_retry_countdown(wait) : _error);
    return Scaffold(
      backgroundColor: DsColors.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 与主壳同一套背景语言：浅色为柔和的 gpsli 渐变，深色纯黑。
          const AppBackdrop(),
          SafeArea(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints box) {
                final double heroGap = (box.maxHeight * 0.09).clamp(24.0, 72.0);
                final double bottomGap = (box.maxHeight * 0.07).clamp(
                  20.0,
                  56.0,
                );
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    DsSpace.xxl,
                    DsSpace.lg,
                    DsSpace.xxl,
                    DsSpace.xl,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 顶部品牌标识 + 本机说明
                      Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF4FA3FF), DsColors.primary],
                              ),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: const Icon(
                              Icons.shield_rounded,
                              color: Colors.white,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: DsSpace.sm),
                          Text(
                            '密盾',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: DsColors.text,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: DsColors.primarySoft,
                              borderRadius: BorderRadius.circular(
                                DsRadius.pill,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.phone_android_rounded,
                                  size: 13,
                                  color: DsColors.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  l10n(context).lock_local_only_badge,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: DsColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: heroGap),
                      // 主视觉：盾牌 + 欢迎语（居中、留白充足）
                      Center(
                        child: Container(
                          width: 84,
                          height: 84,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [Color(0xFF5AABFF), DsColors.primary],
                            ),
                            borderRadius: BorderRadius.circular(28),
                            boxShadow: [
                              BoxShadow(
                                color: DsColors.primary.withValues(alpha: 0.28),
                                blurRadius: 30,
                                offset: const Offset(0, 14),
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.shield_rounded,
                            color: Colors.white,
                            size: 42,
                          ),
                        ),
                      ),
                      const SizedBox(height: DsSpace.xl),
                      Text(
                        locked
                            ? l10n(context).lock_locked_title
                            : l10n(context).lock_welcome_title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          color: DsColors.text,
                        ),
                      ),
                      const SizedBox(height: DsSpace.sm),
                      Text(
                        locked
                            ? l10n(context).lock_locked_subtitle
                            : l10n(context).lock_subtitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: DsColors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: DsSpace.md),
                      RootRiskNotice(posture: _posture),
                      const SizedBox(height: DsSpace.xxl),
                      // 登录卡片：纯白表面 + 细描边 + 大圆角（参考 FlClash 的大卡片）
                      Container(
                        padding: const EdgeInsets.fromLTRB(
                          DsSpace.lg,
                          DsSpace.lg,
                          DsSpace.lg,
                          DsSpace.md,
                        ),
                        decoration: BoxDecoration(
                          color: DsColors.surface,
                          borderRadius: BorderRadius.circular(DsRadius.xl),
                          border: Border.all(
                            color: DsColors.outline.withValues(
                              alpha: DsColors.isDark ? 0.9 : 0.7,
                            ),
                          ),
                          boxShadow: DsColors.isDark
                              ? null
                              : const [
                                  BoxShadow(
                                    color: Color(0x0F15305A),
                                    blurRadius: 30,
                                    offset: Offset(0, 12),
                                  ),
                                ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.lock_outline_rounded,
                                  size: 18,
                                  color: DsColors.primary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  l10n(context).lock_password_card_title,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: DsColors.text,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: DsSpace.md),
                            ImeGuard(
                              child: SecretField(
                                key: const ValueKey('secret.lock'),
                                controller: _ctrl,
                                // 失败锁定态输入仍保持可用（delete/duress 逃生路径）。
                                hint: l10n(context).lock_password_hint,
                                // 选择/复制菜单由 SecretField 默认按 obscure 关闭。
                                focusNode: _focus,
                                textInputAction: TextInputAction.done,
                                onChanged: (_) {
                                  if (_error != null) {
                                    setState(() => _error = null);
                                  }
                                },
                                onSubmitted: (_) => _unlock(),
                              ),
                            ),
                            const SizedBox(height: DsSpace.sm),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 20),
                              child: shownError == null
                                  ? null
                                  : Center(
                                      child: Text(
                                        shownError,
                                        key: const ValueKey('lock.error'),
                                        textAlign: TextAlign.center,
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
                        ),
                      ),
                      const SizedBox(height: DsSpace.lg),
                      DsButton(
                        label: l10n(context).lock_unlock_button,
                        icon: Icons.lock_open_rounded,
                        loading: busy,
                        // 锁定态也允许提交（delete/duress 逃生）；普通密码由 controller
                        // 返回 locked 错误。倒计时仅在未锁定时限制重试。
                        onPressed: busy || (!locked && wait > 0) ? null : _unlock,
                      ),
                      const SizedBox(height: DsSpace.xs),
                      if (locked) ...<Widget>[
                        // 锁定态：恢复密钥是唯一入口，升级为主按钮并加引导文案。
                        DsButton(
                          key: const ValueKey('lock.recover'),
                          label: l10n(context).lock_recover_reset_button,
                          icon: Icons.key_rounded,
                          loading: busy,
                          onPressed: () => ref
                              .read(stageProvider.notifier)
                              .go(AppStage.recovery),
                        ),
                        const SizedBox(height: DsSpace.xs),
                        Center(
                          child: Text(
                            l10n(context).lock_recover_reset_hint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.4,
                              color: DsColors.textTertiary,
                            ),
                          ),
                        ),
                      ] else
                        Center(
                          child: TextButton.icon(
                            onPressed: busy
                                ? null
                                : () => ref
                                      .read(stageProvider.notifier)
                                      .go(AppStage.recovery),
                            icon: const Icon(Icons.key_rounded, size: 17),
                            label: Text(l10n(context).lock_recover_button),
                            style: TextButton.styleFrom(
                              foregroundColor: DsColors.primary,
                              padding: const EdgeInsets.symmetric(
                                horizontal: DsSpace.md,
                                vertical: 10,
                              ),
                              textStyle: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      SizedBox(height: bottomGap),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.verified_user_outlined,
                            size: 14,
                            color: DsColors.textTertiary,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              l10n(context).lock_footer_trust,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11.5,
                                letterSpacing: 0.1,
                                color: DsColors.textTertiary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
