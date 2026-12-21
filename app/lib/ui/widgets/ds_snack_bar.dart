import 'package:material_ui/material_ui.dart';

/// 应用统一 SnackBar 工厂。
///
/// Flutter 3.50 起，带 action 的 SnackBar 默认 `persist = true`，会一直停留。
/// 这里显式关闭常驻、给出有限展示时长并提供关闭按钮，撤销类提示也遵守同一规则。
SnackBar buildDsSnackBar({
  required String message,
  SnackBarAction? action,
  Duration? duration,
}) {
  return SnackBar(
    content: Text(message),
    action: action,
    duration:
        duration ??
        (action != null
            ? const Duration(seconds: 6)
            : const Duration(seconds: 4)),
    persist: false,
    showCloseIcon: true,
    closeIconColor: Colors.white,
  );
}
