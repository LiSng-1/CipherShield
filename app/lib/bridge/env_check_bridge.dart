import 'package:flutter/services.dart';

/// 一条环境检测项（group 分组 + 是否命中 + 明细）。
class EnvCheckItem {
  const EnvCheckItem({
    required this.group,
    required this.id,
    required this.label,
    required this.hit,
    this.detail = '',
  });

  final String group;

  /// `root` 痕迹 / `manager` root 管理器 / `system` 系统属性 / `probe` 主动探测。
  final String id;
  final String label;
  final bool hit;
  final String detail;

  factory EnvCheckItem.fromMap(Map<dynamic, dynamic> m) => EnvCheckItem(
    group: m['group']?.toString() ?? '',
    id: m['id']?.toString() ?? '',
    label: m['label']?.toString() ?? '',
    hit: m['hit'] == true,
    detail: m['detail']?.toString() ?? '',
  );
}

/// 一次环境检测报告。
class EnvCheckReport {
  const EnvCheckReport({
    required this.available,
    required this.rootSuspected,
    required this.items,
    this.error = '',
  });

  /// 检测是否成功执行（通道缺失/原生异常为 false → UI 显示「无法确认」）。
  final bool available;
  final bool rootSuspected;
  final List<EnvCheckItem> items;
  final String error;

  static const EnvCheckReport empty = EnvCheckReport(
    available: false,
    rootSuspected: false,
    items: <EnvCheckItem>[],
  );

  /// 命中项数量（root 风险特征条数）。
  int get hitCount => items.where((EnvCheckItem e) => e.hit).length;

  factory EnvCheckReport.fromChannel(Object? raw) {
    if (raw is! Map) return empty;
    final List<EnvCheckItem> items = <EnvCheckItem>[
      for (final Object? item
          in (raw['items'] as List<Object?>? ?? const <Object?>[]))
        if (item is Map) EnvCheckItem.fromMap(item),
    ];
    return EnvCheckReport(
      available: raw['available'] == true,
      rootSuspected: raw['rootSuspected'] == true,
      items: items,
      error: raw['error']?.toString() ?? '',
    );
  }
}

/// 环境检测桥（MethodChannel `cbx/env_check`）：设置页「环境检测」手动深度检测。
///
/// 只读、无副作用；结果仅用于向用户展示，不参与任何安全处置。
/// 非 Android / 通道缺失 / 原生异常一律返回 [EnvCheckReport.empty]（不抛）。
class EnvCheckBridge {
  static const MethodChannel _ch = MethodChannel('cbx/env_check');
  static final EnvCheckBridge instance = EnvCheckBridge._();
  EnvCheckBridge._();

  Future<EnvCheckReport> checkEnvironment() async {
    try {
      final Object? raw = await _ch.invokeMethod<Object?>('checkEnvironment');
      return EnvCheckReport.fromChannel(raw);
    } on MissingPluginException {
      return EnvCheckReport.empty;
    } on PlatformException catch (e) {
      return EnvCheckReport(
        available: false,
        rootSuspected: false,
        items: const <EnvCheckItem>[],
        error: e.message ?? e.code,
      );
    }
  }
}
