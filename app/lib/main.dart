import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'security/tamper_runtime.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 启动期安全自检：APK 完整性（确凿类）+ 环境被动检测（环境类），必须在读取
  // vault.meta 之前完成释放；debug 只记录不销毁。异常在内部吞掉，不阻塞启动。
  await runStartupSecurityChecks(debugMode: kDebugMode);
  runApp(const ProviderScope(child: CipherShieldApp()));
}
