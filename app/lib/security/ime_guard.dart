import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../bridge/ime_bridge.dart';
import '../data/settings_provider.dart';

/// 旧版判定函数（保留给测试/诊断）：当前输入法是否为「确认的第三方输入法」。
///
/// ⚠️ 不再用它来阻断密码输入框！Android 11+ 普通应用无法在无 IME token /
/// WRITE_SECURE_SETTINGS 时用 `InputMethodManager.setInputMethod(null, id)` 切换输入法；
/// 而部分 ROM 的系统安全键盘（如 MIUI 的 com.miui.securityinputmethod）是在**密码框
/// 获得焦点时**由系统自动切入的。若先按当前输入法（例如第三方输入法）拦截、不渲染
/// 密码框，密码框就永远拿不到焦点，系统安全键盘也永远没有机会自动接管 —— 这正是
/// 真机验证中「打开 App 就提示、无法切到系统安全输入法」问题的根因。
bool shouldBlockIme(ImeInfo? info) => info != null && info.isSystem == false;

/// 密码输入法守卫（v2，非阻断）：
/// - 始终渲染密码输入框，让系统安全键盘可以在密码框聚焦时自动接管；
/// - 仍做一次 best-effort 自动切换（`imeAutoSwitch` 且有系统输入法可用时，静默失败）；
/// - 不做拦截面板、不弹输入法选择器、不强制用户先切换输入法。
///
/// 输入面加固（掩码、禁联想、禁学习、禁自动纠正）仍由 `SecretField` 负责。
class ImeGuard extends ConsumerStatefulWidget {
  const ImeGuard({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ImeGuard> createState() => _ImeGuardState();
}

class _ImeGuardState extends ConsumerState<ImeGuard>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 放在首帧后：此时密码框已拿到焦点，MIUI 安全键盘可能已经自动切入。
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_check()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    if (!mounted) return;
    final ImeInfo? info = await ImeBridge.instance.currentIme();
    if (!mounted || info == null || !shouldBlockIme(info)) return;
    if (!ref.read(settingsProvider).imeAutoSwitch) return;
    // 只是 best-effort（系统不允许时静默失败）；绝不阻断输入框、绝不弹选择器。
    await ImeBridge.instance.switchToSystemIme();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
