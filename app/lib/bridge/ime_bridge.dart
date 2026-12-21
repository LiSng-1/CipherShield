import 'package:flutter/services.dart';

/// 当前输入法信息。[isSystem] 为 null 表示无法判定（包不可解析 / 通道缺失）。
class ImeInfo {
  const ImeInfo({required this.id, this.label, required this.isSystem});

  /// 输入法 ComponentName 展平串（如 `com.android.input/.LatinIME`）。
  final String id;
  final String? label;

  /// true=系统自带（FLAG_SYSTEM）；false=第三方；null=无法判定（放行）。
  final bool? isSystem;

  factory ImeInfo.fromMap(Map<Object?, Object?> m) => ImeInfo(
    id: (m['id'] ?? '') as String,
    label: m['label'] as String?,
    isSystem: m['isSystem'] as bool?,
  );
}

/// 输入法检测/切换桥（`cbx/ime` 通道，MainActivity.kt 实现）。
/// 非 Android 平台 / 通道缺失 / 任何异常一律返回"未知"（调用方放行，防误伤）。
class ImeBridge {
  ImeBridge._();

  static final ImeBridge instance = ImeBridge._();
  static const MethodChannel _ch = MethodChannel('cbx/ime');

  /// 当前输入法信息；null=未知（桌面 / 测试 / 通道缺失）。
  Future<ImeInfo?> currentIme() async {
    try {
      final Map<Object?, Object?>? r = await _ch
          .invokeMethod<Map<Object?, Object?>>('currentIme');
      return r == null ? null : ImeInfo.fromMap(r);
    } catch (_) {
      return null;
    }
  }

  /// 尽力自动切换到系统自带输入法（setInputMethod，多数机型需 IME token 会失败）。
  Future<bool> switchToSystemIme() async {
    try {
      return await _ch.invokeMethod<bool>('switchToSystemIme') == true;
    } catch (_) {
      return false;
    }
  }

  /// 弹出系统输入法选择器（公开 API showInputMethodPicker）。
  Future<bool> showImePicker() async {
    try {
      return await _ch.invokeMethod<bool>('showImePicker') == true;
    } catch (_) {
      return false;
    }
  }

  /// 跳系统「输入法」设置页。
  Future<bool> openImeSettings() async {
    try {
      return await _ch.invokeMethod<bool>('openImeSettings') == true;
    } catch (_) {
      return false;
    }
  }
}
