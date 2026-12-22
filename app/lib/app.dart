import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'bridge/security_bridge.dart';
import 'bridge/saf_bridge.dart';
import 'bridge/system_bridge.dart';
import 'bridge/cbx_core.dart';
import 'bridge/pip_bridge.dart';
import 'data/app_settings.dart';
import 'data/import_service.dart';
import 'data/library_controller.dart';
import 'data/models.dart';
import 'data/share_import.dart';
import 'data/settings_provider.dart';
import 'data/vault_controller.dart';
import 'l10n/l10n.dart';
import 'security/app_lock.dart';
import 'security/privacy_signal.dart';
import 'security/tamper_runtime.dart';
import 'security/third_party_notices.dart';
import 'security/window_security.dart';
import 'ui/pages/home_shell.dart';
import 'ui/pages/lock_page.dart';
import 'ui/pages/recovery_page.dart';
import 'ui/pages/setup_page.dart';
import 'ui/theme/app_transition.dart';
import 'ui/theme/ds_tokens.dart';
import 'ui/theme/theme.dart';
import 'ui/theme/prism.dart';
import 'ui/theme/theme_schedule.dart';
import 'ui/widgets/tamper_warning_banner.dart';

/// 导航覆盖状态（恢复页入口等）；主流程由 [vaultControllerProvider] 的真实状态决定。
enum AppStage { lock, setup, recovery, shell }

class StageNotifier extends Notifier<AppStage> {
  @override
  AppStage build() => AppStage.lock;

  void go(AppStage next) => state = next;
}

final NotifierProvider<StageNotifier, AppStage> stageProvider =
    NotifierProvider<StageNotifier, AppStage>(StageNotifier.new);

/// 界面语言解析（docs/20 i18n）：
/// - `localeCode` 非空（'zh'/'en'）→ 用户显式选择，返回对应 [Locale]；
/// - `localeCode == ''` → 跟随系统，返回 null（MaterialApp 用系统 locale 解析）；
/// - 例外：测试宿主（`FLUTTER_TEST` 环境变量）跟随系统时固定模板语言 zh，
///   保证测试文案不随宿主系统区域设置漂移（显式选择的语言不受此影响）。
Locale? _appLocale(String localeCode) {
  if (localeCode.isNotEmpty) return Locale(localeCode);
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return const Locale('zh');
  }
  return null;
}

class CipherShieldApp extends ConsumerStatefulWidget {
  const CipherShieldApp({super.key});

  @override
  ConsumerState<CipherShieldApp> createState() => _CipherShieldAppState();
}

class _CipherShieldAppState extends ConsumerState<CipherShieldApp>
    with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  Timer? _lockTimer;
  Timer? _clockTimer;
  bool _covered = false;
  bool _secureApplied = false;
  bool _sensitiveWindowApplied = false;
  bool _proximityActive = false;
  bool _proximityNear = false;
  StreamSubscription<bool>? _proximitySub;
  StreamSubscription<void>? _systemSub;
  final List<SharedItem> _pendingShares = <SharedItem>[];
  bool _drainingShares = false;
  Timer? _shareRetryTimer;

  @override
  void initState() {
    super.initState();
    // 第三方许可（SecLists MIT）：注册到 Flutter LicenseRegistry，设置→关于→开源许可可查看。
    registerThirdPartyNotices();
    WidgetsBinding.instance.addObserver(this);
    _systemSub = SystemBridge.instance.pendingEvents.listen(
      (_) => unawaited(_pollSystemEvents()),
    );
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_pollSystemEvents()),
    );
    // 深色时间表在跨过整点/分钟边界时无需用户操作也能生效。
    _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _clockTimer?.cancel();
    _proximitySub?.cancel();
    _systemSub?.cancel();
    _shareRetryTimer?.cancel();
    if (_proximityActive) {
      unawaited(SecurityBridge.instance.stopProximity());
    }
    privacySignal.value = false;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// A4 自动锁：切后台（hidden/paused）开始计时；回前台取消；到时锁会话并关闭所有压栈页面。
  /// 导入/导出等 in-flight 流程通过 [AppLockGuard] 豁免，闸门释放后由定时器再次评估。
  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (!mounted) return;
    final bool shouldCover = lifecycle != AppLifecycleState.resumed;
    if (shouldCover != _covered) {
      setState(() => _covered = shouldCover);
    }
    if (lifecycle == AppLifecycleState.resumed) {
      _lockTimer?.cancel();
      _lockTimer = null;
      unawaited(_pollSystemEvents());
      return;
    }
    if (lifecycle != AppLifecycleState.paused &&
        lifecycle != AppLifecycleState.hidden) {
      return;
    }
    final VaultState vault = ref.read(vaultControllerProvider);
    if (vault.phase != VaultPhase.unlocked && vault.phase != VaultPhase.decoy) {
      return;
    }
    final AppSettings settings = ref.read(settingsProvider);
    final int delay = autoLockDelaySeconds(
      autoLockSeconds: settings.autoLockSeconds,
      instantLockOnBackground: settings.instantLockOnBackground,
    );
    _lockTimer?.cancel();
    if (delay == 0) {
      _lockNow();
      return;
    }
    _lockTimer = Timer(Duration(seconds: delay), _onAutoLockTimer);
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  void _onAutoLockTimer() {
    if (!mounted) return;
    final VaultState vault = ref.read(vaultControllerProvider);
    if (vault.phase != VaultPhase.unlocked && vault.phase != VaultPhase.decoy) {
      return;
    }
    // 导入/导出进行中：不打断，2 秒后重新评估（闸门释放后自然锁定）。
    if (AppLockGuard.inFlight) {
      _lockTimer = Timer(const Duration(seconds: 2), _onAutoLockTimer);
      return;
    }
    // 媒体保活：PIP 小窗中 / 后台播放正在出声时不打断，每 2 秒重评（退出小窗/暂停后自然恢复）。
    if (mediaKeepAlive.value) {
      _lockTimer = Timer(const Duration(seconds: 2), _onAutoLockTimer);
      return;
    }
    _lockNow();
  }

  void _lockNow() {
    _lockTimer?.cancel();
    _lockTimer = null;
    final VaultState vault = ref.read(vaultControllerProvider);
    if (vault.phase != VaultPhase.unlocked && vault.phase != VaultPhase.decoy) {
      return;
    }
    // 先关闭压栈的业务页面（相簿 / 查重 / 回收站等），再锁会话，避免锁后仍停留在明文页面。
    _navigatorKey.currentState?.popUntil(
      (Route<dynamic> route) => route.isFirst,
    );
    ref.read(vaultControllerProvider.notifier).lock();
    ref.read(stageProvider.notifier).go(AppStage.lock);
  }

  /// 拉取系统事件：磁贴锁定请求 + 分享文件；分享在解锁后导入当前保险箱。
  Future<void> _pollSystemEvents() async {
    final SystemPending pending = await SystemBridge.instance.takePending();
    if (!mounted || pending.isEmpty) return;
    if (pending.lockRequested) _lockNow();
    if (pending.sharedUris.isNotEmpty) {
      _pendingShares.addAll(pending.sharedUris);
      _maybeDrainShares();
    }
  }

  void _maybeDrainShares() {
    if (_drainingShares || _pendingShares.isEmpty) return;
    final VaultState vault = ref.read(vaultControllerProvider);
    if (vault.phase != VaultPhase.unlocked && vault.phase != VaultPhase.decoy) {
      return;
    }
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final int? handle = lib.currentHandle;
    final String? dir = lib.vaultDir;
    // LibraryController 刚解锁时还在异步解析应用目录/解密索引。这里必须延后重试，
    // 不能用 whenComplete 立即递归自调用（微任务风暴会饿死事件循环，表现为卡死且永不导入）。
    if (handle == null || dir == null) {
      _scheduleShareRetry();
      return;
    }
    _drainingShares = true;
    AppLockGuard.begin();
    unawaited(
      _drainShares(handle: handle, dir: dir).whenComplete(() {
        _drainingShares = false;
        AppLockGuard.end();
        if (mounted &&
                _pendingShares.isNotEmpty &&
                ref.read(vaultControllerProvider).phase ==
                    VaultPhase.unlocked ||
            ref.read(vaultControllerProvider).phase == VaultPhase.decoy) {
          _scheduleShareRetry(const Duration(milliseconds: 32));
        }
      }),
    );
  }

  void _scheduleShareRetry([
    Duration delay = const Duration(milliseconds: 160),
  ]) {
    if (_shareRetryTimer?.isActive ?? false) return;
    _shareRetryTimer = Timer(delay, () {
      _shareRetryTimer = null;
      if (mounted) _maybeDrainShares();
    });
  }

  void _showShareSnack(String message, {Duration? duration}) {
    final BuildContext? ctx = _navigatorKey.currentContext;
    if (ctx == null) return;
    final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(ctx);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: duration ?? const Duration(seconds: 5),
        ),
      );
  }

  Future<void> _drainShares({required int handle, required String dir}) async {
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final SafBridge saf = SafBridge.instance;
    final List<Entry> imported = <Entry>[];
    final List<String> failedNames = <String>[];
    int index = 0;
    final int initialCount = _pendingShares.length;
    if (initialCount > 0) {
      _showShareSnack(
        '正在导入分享文件（$initialCount 个）…',
        duration: const Duration(minutes: 30),
      );
    }
    while (_pendingShares.isNotEmpty) {
      if (ref.read(libraryProvider.notifier).currentHandle != handle) break;
      final SharedItem item = _pendingShares.removeAt(0);
      index++;
      final ImportService svc = ImportService.fromSettings(
        core: CbxCore.instance(),
        vaultDir: dir,
        handle: handle,
        settings: ref.read(settingsProvider),
      );
      int? stream;
      try {
        stream = await saf.openRead(item.uri);
        final int h = stream;
        Stream<Uint8List> chunks() async* {
          while (true) {
            final Uint8List c = await saf.readChunk(h, 256 * 1024);
            if (c.isEmpty) break;
            yield c;
          }
        }

        final String name = sharedImportFileName(
          name: item.name,
          mime: item.mime,
          uri: item.uri,
          index: index,
        );
        imported.add(await svc.importStreamed(name, chunks()));
      } catch (_) {
        failedNames.add(item.name.isNotEmpty ? item.name : '分享文件 $index');
      } finally {
        if (stream != null) {
          try {
            // 防御：原生侧异常时 closeRead 的 Future 可能永不完成，不能让收尾卡住导入提交。
            await saf.closeRead(stream).timeout(const Duration(seconds: 3));
          } catch (_) {}
        }
      }
    }
    if (imported.isNotEmpty) {
      final ImportService svc = ImportService.fromSettings(
        core: CbxCore.instance(),
        vaultDir: dir,
        handle: handle,
        settings: ref.read(settingsProvider),
      );
      if (ref.read(libraryProvider.notifier).currentHandle == handle) {
        await svc.attachVideoThumbnails(imported);
        if (ref.read(libraryProvider.notifier).currentHandle == handle) {
          await lib.addImported(imported);
        } else {
          for (final Entry e in imported) {
            try {
              svc.discardImported(e);
            } catch (_) {}
            failedNames.add(e.fileName);
          }
          imported.clear();
        }
      } else {
        // 导入中途被手动锁定/切库：对象已加密但尚未写索引，清理避免孤儿密文残留。
        for (final Entry e in imported) {
          try {
            svc.discardImported(e);
          } catch (_) {}
          failedNames.add(e.fileName);
        }
        imported.clear();
      }
    }
    if (mounted) {
      final int remaining = _pendingShares.length;
      final String text = remaining > 0 && imported.isEmpty
          ? '分享导入已暂停，解锁后可继续'
          : failedNames.isEmpty
          ? '分享导入完成：${imported.length} 个文件已加密入库'
          : '分享导入：成功 ${imported.length}，失败 ${failedNames.length}'
                '（${failedNames.take(2).join('、')}${failedNames.length > 2 ? ' 等' : ''}）';
      _showShareSnack(text);
    }
  }

  void _onProximity(bool near) {
    if (!mounted || _proximityNear == near) return;
    setState(() => _proximityNear = near);
    privacySignal.value = near;
  }

  /// 将设置同步到系统窗口/传感器：FLAG_SECURE、敏感窗口防遮挡、接近感应（仅解锁态启用）。
  void _syncPlatformSecurity(
    AppSettings settings,
    VaultState vault,
    AppStage stage,
  ) {
    final bool sensitive = isSensitiveWindow(
      inShellStage: stage == AppStage.shell,
      unlockedOrDecoy:
          vault.phase == VaultPhase.unlocked || vault.phase == VaultPhase.decoy,
    );
    final bool secure = shouldApplySecureWindow(
      screenshotProtection: settings.screenshotProtection,
      sensitiveWindow: sensitive,
    );
    if (_secureApplied != secure) {
      _secureApplied = secure;
      unawaited(SecurityBridge.instance.setSecure(secure));
    }
    // 只在敏感↔业务壳转换时下发；不在滚动/每帧路径调用原生通道。
    if (_sensitiveWindowApplied != sensitive) {
      _sensitiveWindowApplied = sensitive;
      unawaited(SecurityBridge.instance.setSensitiveWindow(sensitive));
    }
    final bool shouldProximity =
        settings.proximityGuardEnabled &&
        (vault.phase == VaultPhase.unlocked || vault.phase == VaultPhase.decoy);
    if (shouldProximity != _proximityActive) {
      _proximityActive = shouldProximity;
      if (shouldProximity) {
        _proximitySub ??= SecurityBridge.instance.proximity.listen(
          _onProximity,
        );
        unawaited(SecurityBridge.instance.startProximity());
      } else {
        unawaited(SecurityBridge.instance.stopProximity());
        if (_proximityNear) {
          _proximityNear = false;
          privacySignal.value = false;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStage stage = ref.watch(stageProvider);
    final AppSettings settings = ref.watch(settingsProvider);
    final VaultState vault = ref.watch(vaultControllerProvider);
    _syncPlatformSecurity(settings, vault, stage);
    if (_pendingShares.isNotEmpty &&
        (vault.phase == VaultPhase.unlocked ||
            vault.phase == VaultPhase.decoy) &&
        !_drainingShares) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeDrainShares());
    }

    String pageKey() {
      if (vault.phase == VaultPhase.unknown) return 'splash';
      if (stage == AppStage.recovery) return 'recovery';
      if (stage == AppStage.setup || vault.phase == VaultPhase.noVault) {
        return 'setup';
      }
      if (vault.phase == VaultPhase.locked) return 'lock';
      return 'shell';
    }

    // 非 const 构造：主题（浅/深）切换后重新构造页面 widget，使子树重建读取新色板。
    Widget buildPage() {
      switch (pageKey()) {
        case 'splash':
          return _SplashPage();
        case 'recovery':
          return RecoveryPage();
        case 'setup':
          return SetupPage();
        case 'lock':
          return LockPage();
        default:
          return HomeShell();
      }
    }

    final String themeMode = effectiveThemeMode(
      mode: settings.themeMode,
      darkScheduleEnabled: settings.darkScheduleEnabled,
      darkFromHour: settings.darkFromHour,
      darkToHour: settings.darkToHour,
      now: DateTime.now(),
    );
    // 解析实际亮度（含跟随系统），在构建子树前应用对应色板。
    final Brightness platformBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final Brightness effectiveBrightness = switch (themeMode) {
      'dark' => Brightness.dark,
      'system' => platformBrightness,
      _ => Brightness.light,
    };
    DsColors.apply(effectiveBrightness);
    return LiquidGlassWidgets.wrap(
      theme: liquidGlassTheme,
      adaptiveQuality: true,
      brightnessResolver: Theme.maybeBrightnessOf,
      child: AppTransitionScope(
        mode: appTransitionModeFrom(settings.appTransition),
        child: MaterialApp(
        navigatorKey: _navigatorKey,
        title: '密盾',
        debugShowCheckedModeBanner: false,
        // 国际化（docs/20）：注册 gen-l10n delegate 与支持语言；delegate 列表
        // 见 [appLocalizationsDelegates]（Material 内置文案固定英文的说明）；
        // locale 见 [_appLocale]（''=跟随系统 → null）。
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: _appLocale(settings.localeCode),
        theme: buildLightTheme(),
        darkTheme: buildDarkTheme(),
        themeMode: cbxThemeMode(themeMode),
        // ScaffoldMessenger 放在 Navigator 之上，压栈的相簿/查重/回收站页面也能使用 SnackBar。
        builder: (BuildContext context, Widget? child) {
          return MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: settings.reduceMotion),
            child: ScaffoldMessenger(
              // 顶层覆盖层位于路由 Material 之外，补一层透明 Material 提供默认文字样式，
              // 避免 Text 落回 Flutter 兜底样式（黄色双下划线）。
              child: Material(
                type: MaterialType.transparency,
                // 色板切换时刷新本 MaterialApp 内所有路由（含压栈页面/弹层）以及
                // 顶层红条/遮罩的静态 DsColors 读取；只原地 rebuild，不重建 Navigator，
                // 导航栈与页面状态保留（详见 PaletteRebuildScope）。
                child: PaletteRebuildScope(
                  child: Stack(
                    children: [
                      child ?? const SizedBox.shrink(),
                      // 安全红条监听 startupTamperWarning：重置防篡改状态成功后置 null，
                      // 红条应立即消失（无需等待父级重建）；原布局/样式/条件保持不变。
                      ValueListenableBuilder<String?>(
                        valueListenable: startupTamperWarning,
                        builder:
                            (BuildContext _, String? tamperWarning, Widget? _) {
                              if (tamperWarning == null) {
                                return const SizedBox.shrink();
                              }
                              return Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: SafeArea(
                                  // 弹窗提醒支持关闭（本次隐藏；下次冷启动检测到仍会
                                  // 再次提醒）。锁屏页环境提示保持常驻不可关闭。
                                  child: TamperWarningBanner(
                                    message: tamperWarning,
                                    onDismiss: () =>
                                        startupTamperWarning.value = null,
                                  ),
                                ),
                              );
                            },
                      ),
                      // A-10.2 后台遮罩：切后台/多任务预览时盖住整个业务界面（含压栈页面）。
                      // PIP 小窗中不覆盖：小窗本身在展示视频画面，锁定时钟由 mediaKeepAlive 延后。
                      if (_covered || _proximityNear)
                        Positioned.fill(
                          child: ValueListenableBuilder<bool>(
                            valueListenable: PipBridge.instance.inPip,
                            builder: (BuildContext _, bool inPip, Widget? _) =>
                                inPip
                                ? const SizedBox.shrink()
                                : const _PrivacyCover(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
        // home 一定位于 Localizations 之下：每帧同步全局本地化缓存 gL10n，
        // 供无 context 的数据层用 `gL10n?.key ?? '中文原文'`（docs/20）。
        home: Builder(
          builder: (BuildContext context) {
            gL10n =
                Localizations.of<AppLocalizations>(
                  context,
                  AppLocalizations,
                ) ??
                gL10n;
            return ValueListenableBuilder<int>(
              valueListenable: DsColors.revision,
              builder: (BuildContext _, int _, Widget? _) => AnimatedSwitcher(
                duration: settings.reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                child: KeyedSubtree(
                  key: ValueKey(pageKey()),
                  child: buildPage(),
                ),
              ),
            );
          },
        ),
        ),
      ),
    );
  }
}

/// 色板刷新范围：监听 [DsColors.revision]，在色板（浅/深）切换后让 MaterialApp 内
/// 所有路由——主页、压栈二级页、Dialog、BottomSheet 等 Overlay 内容——以及同级的
/// 红条/遮罩重新 build，刷新它们静态读取的 `DsColors.xxx`。
///
/// 背景：页面普遍直接读静态色板而不依赖 `Theme.of`，仅 MaterialApp 的 Theme 变化
/// 不会让这些页面重建；也不能给 Navigator 换 key（会丢导航栈与页面状态）。这里在
/// 色板 revision 变化后，对 MaterialApp.builder 子树里**每个 Element** 调用
/// `markNeedsBuild`（与 framework 的 `Element.reassemble` 同一手法），下一帧全部原地 rebuild：
/// Element/State 复用，导航栈、滚动位置、输入内容均保留，只是重新执行 build 取新色。
/// revision 只在 [DsColors.apply] 的帧后回调里自增；再用微任务兜底，确保不在 build
/// 期间标记脏（若未来有人在 build 里直接改 revision 也不会触发断言）。
class PaletteRebuildScope extends StatefulWidget {
  const PaletteRebuildScope({super.key, required this.child});

  final Widget child;

  @override
  State<PaletteRebuildScope> createState() => _PaletteRebuildScopeState();
}

class _PaletteRebuildScopeState extends State<PaletteRebuildScope> {
  int _lastRevision = DsColors.revision.value;
  bool _refreshScheduled = false;

  @override
  void initState() {
    super.initState();
    _lastRevision = DsColors.revision.value;
    DsColors.revision.addListener(_onPaletteChanged);
  }

  @override
  void dispose() {
    DsColors.revision.removeListener(_onPaletteChanged);
    super.dispose();
  }

  void _onPaletteChanged() {
    if (!mounted) return;
    final int revision = DsColors.revision.value;
    if (revision == _lastRevision) return;
    _lastRevision = revision;
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    scheduleMicrotask(_refreshSubtree);
  }

  void _refreshSubtree() {
    _refreshScheduled = false;
    if (!mounted) return;
    void mark(Element element) {
      if (!element.mounted) return;
      // 只标脏、不立即构建：下一帧框架按深度统一 rebuild，全部 Element/State 原地复用。
      element.markNeedsBuild();
      element.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _PrivacyCover extends StatelessWidget {
  const _PrivacyCover();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFF0B1020),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_rounded, size: 56, color: DsColors.primary),
            SizedBox(height: DsSpace.md),
            Text(
              '密盾',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplashPage extends StatelessWidget {
  const _SplashPage();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_rounded, size: 56, color: DsColors.primary),
            SizedBox(height: DsSpace.lg),
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: DsColors.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
