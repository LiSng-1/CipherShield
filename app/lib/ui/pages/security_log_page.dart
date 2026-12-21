import 'package:material_ui/material_ui.dart';

import '../../security/security_log.dart';
import '../theme/ds_tokens.dart';

/// 入侵 / 安全事件 + 操作日志页（10.4）：展示 security/incidents.jsonl 的最近
/// 记录，并提供日志管理（清除日志，清除动作自身留痕）。
class SecurityLogPage extends StatefulWidget {
  const SecurityLogPage({super.key});

  @override
  State<SecurityLogPage> createState() => _SecurityLogPageState();
}

class _SecurityLogPageState extends State<SecurityLogPage> {
  late Future<List<SecurityIncident>> _future;

  @override
  void initState() {
    super.initState();
    _future = SecurityLog.readRecent(limit: 200);
  }

  String _fmt(int ms) {
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  String _label(String type) => switch (type) {
    'tamper_destroy' => '触发自毁（crypto-shred）',
    'tamper_warn' => '环境异常警告',
    'tamper_state_invalid' => '防篡改状态校验失败',
    'tamper_state_unavailable' => '防篡改状态暂不可用',
    'tamper_state_persist_failed' => '防篡改状态写入失败',
    'tamper_state_reset' => '重置防篡改状态',
    'integrity_divergence' => 'APK 完整性不符',
    'unlock_failed' => '解锁失败',
    'unlock_fail_locked' => '连续失败处置：账户已锁定',
    'fail_lock_released' => '恢复密钥重置：解除失败锁定',
    'op_unlock_success' => '解锁成功',
    'op_locked' => '应用已锁定',
    'op_import' => '导入文件',
    'op_delete_original' => '删除导入原文件',
    'op_export_plain' => '导出明文文件',
    'op_export_encrypted' => '加密导出（选中项）',
    'op_backup_create' => '创建整库备份',
    'op_backup_export' => '导出备份到系统位置',
    'op_backup_restore' => '从备份恢复',
    'op_purge_entry' => '永久删除条目',
    'op_purge_recycle' => '清空回收站',
    'op_change_password' => '修改主密码',
    'op_log_cleared' => '清除历史日志',
    'op_env_check' => '手动环境检测',
    _ => type,
  };

  void _reload() {
    setState(() => _future = SecurityLog.readRecent(limit: 200));
  }

  Future<void> _confirmClear() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('清除全部日志？'),
        content: const Text(
          '将删除本机的全部安全与操作日志记录（不可恢复）。\n'
          '清除动作本身会留下一条审计记录。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('清除', style: TextStyle(color: DsColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final int removed = await SecurityLog.clear();
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已清除 $removed 条日志')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('安全与操作日志'),
        actions: [
          IconButton(
            tooltip: '清除日志',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: _confirmClear,
          ),
        ],
      ),
      body: FutureBuilder<List<SecurityIncident>>(
        future: _future,
        builder: (BuildContext context, AsyncSnapshot<List<SecurityIncident>> snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final List<SecurityIncident> list = snap.data!.reversed.toList();
          if (list.isEmpty) {
            return Center(
              child: Text(
                '暂无日志记录',
                style: TextStyle(color: DsColors.textSecondary),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(DsSpace.lg),
            itemCount: list.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (BuildContext context, int i) {
              final SecurityIncident e = list[i];
              return ListTile(
                leading: Icon(
                  e.type.contains('destroy')
                      ? Icons.gpp_bad_outlined
                      : Icons.security_outlined,
                  color: e.type.contains('destroy')
                      ? DsColors.danger
                      : DsColors.primary,
                ),
                title: Text(_label(e.type)),
                subtitle: Text(
                  '${_fmt(e.timeMs)}${e.detail.isEmpty ? '' : '\n${e.detail}'}',
                ),
                isThreeLine: e.detail.isNotEmpty,
              );
            },
          );
        },
      ),
    );
  }
}
