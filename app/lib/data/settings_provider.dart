import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'app_settings.dart';
import '../security/security_log.dart';

/// 设置状态：内存立即可用，落盘到应用支持目录 settings.json（非敏感项）；
/// 单元测试环境无 path_provider 插件时静默降级为内存态。
class SettingsNotifier extends Notifier<AppSettings> {
  File? _file;

  @override
  AppSettings build() {
    _load();
    return AppSettings();
  }

  bool get _usePlugin => Platform.isAndroid || Platform.isIOS;

  Future<void> _load() async {
    if (!_usePlugin) return;
    try {
      final Directory dir = await getApplicationSupportDirectory();
      final File f = File('${dir.path}/settings.json');
      _file = f;
      if (await f.exists()) {
        final dynamic decoded = jsonDecode(await f.readAsString());
        if (decoded is Map<String, dynamic>) {
          final AppSettings loaded = AppSettings.fromJson(decoded);
          final int prev = loaded.lastSeenVersionCode;
          if (prev > kAppVersionCode) {
            unawaited(
              SecurityLog.append(
                'downgrade_detected',
                detail: '$prev->$kAppVersionCode',
              ),
            );
          }
          if (prev != kAppVersionCode) {
            loaded.lastSeenVersionCode = kAppVersionCode;
            await _persist(loaded);
          }
          state = loaded;
        }
      }
    } catch (_) {
      // 测试/插件缺失：保持默认值
    }
  }

  Future<void> set(void Function(AppSettings s) mutate) async {
    final AppSettings next = AppSettings.fromJson(state.toJson());
    mutate(next);
    state = next;
    await _persist(next);
  }

  Future<void> _persist(AppSettings s) async {
    if (!_usePlugin) return;
    try {
      File? f = _file;
      if (f == null) {
        final Directory dir = await getApplicationSupportDirectory();
        f = File('${dir.path}/settings.json');
        _file = f;
      }
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(s.toJson()), flush: true);
    } catch (_) {
      // 落盘失败不影响当前会话
    }
  }
}

final NotifierProvider<SettingsNotifier, AppSettings> settingsProvider =
    NotifierProvider<SettingsNotifier, AppSettings>(SettingsNotifier.new);
