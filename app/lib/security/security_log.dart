/// 本地安全事件记录（入侵记录 / 自毁等）：
/// 只保存事件类型、时间与不含用户内容的技术细节，写入应用支持目录的
/// `security/incidents.jsonl`（不进导出/备份，不写 logcat）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class SecurityIncident {
  const SecurityIncident({
    required this.timeMs,
    required this.type,
    this.detail = '',
  });

  final int timeMs;
  final String type;
  final String detail;

  Map<String, dynamic> toJson() => <String, dynamic>{
    't': timeMs,
    'type': type,
    'detail': detail,
  };

  static SecurityIncident? fromJson(Object? json) {
    if (json is! Map) return null;
    final Object? t = json['t'];
    final Object? type = json['type'];
    if (t is! num || type is! String) return null;
    return SecurityIncident(
      timeMs: t.toInt(),
      type: type,
      detail: json['detail'] is String ? json['detail'] as String : '',
    );
  }
}

class SecurityLog {
  SecurityLog._();

  /// 追加一条安全事件；任何 IO 失败都静默（日志不能影响主流程）。
  static Future<void> append(
    String type, {
    String detail = '',
    Directory? supportDir,
  }) async {
    try {
      final Directory dir =
          supportDir ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}/security',
          );
      await dir.create(recursive: true);
      final File f = File('${dir.path}/incidents.jsonl');
      final String line = jsonEncode(
        SecurityIncident(
          timeMs: DateTime.now().millisecondsSinceEpoch,
          type: type,
          detail: detail,
        ).toJson(),
      );
      await f.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // 忽略：不因日志失败影响解锁/启动。
    }
  }

  /// 读取最近 [limit] 条事件（新的在后）。
  static Future<List<SecurityIncident>> readRecent({
    int limit = 100,
    Directory? supportDir,
  }) async {
    try {
      final Directory dir =
          supportDir ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}/security',
          );
      final File f = File('${dir.path}/incidents.jsonl');
      if (!await f.exists()) return <SecurityIncident>[];
      final List<SecurityIncident> out = <SecurityIncident>[];
      for (final String line in await f.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final SecurityIncident? e = SecurityIncident.fromJson(
            jsonDecode(line),
          );
          if (e != null) out.add(e);
        } catch (_) {
          // 损坏行跳过
        }
      }
      if (out.length > limit) return out.sublist(out.length - limit);
      return out;
    } catch (_) {
      return <SecurityIncident>[];
    }
  }

  /// 全部事件条数（日志管理展示用；文件不存在/读失败按 0）。
  static Future<int> count({Directory? supportDir}) async {
    try {
      final Directory dir =
          supportDir ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}/security',
          );
      final File f = File('${dir.path}/incidents.jsonl');
      if (!await f.exists()) return 0;
      int n = 0;
      for (final String line in await f.readAsLines()) {
        if (line.trim().isNotEmpty) n++;
      }
      return n;
    } catch (_) {
      return 0;
    }
  }

  /// 清除全部日志（日志管理）：删除 `incidents.jsonl`（幂等）；
  /// 返回实际删除的条数（供 UI 反馈）。清除动作本身也会留一条审计事件。
  static Future<int> clear({Directory? supportDir}) async {
    int removed = 0;
    try {
      final Directory dir =
          supportDir ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}/security',
          );
      final File f = File('${dir.path}/incidents.jsonl');
      if (await f.exists()) {
        removed = await count(supportDir: supportDir);
        await f.delete();
      }
    } catch (_) {
      // 清除失败静默返回已统计值。
    }
    // 清除动作留痕（自身除外：先删后记，审计线不因清空而断）。
    await append(
      'op_log_cleared',
      detail: '清除 $removed 条历史日志',
      supportDir: supportDir,
    );
    return removed;
  }
}
