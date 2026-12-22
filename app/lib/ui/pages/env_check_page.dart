import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/env_check_bridge.dart';
import '../../l10n/l10n.dart';
import '../../security/security_log.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';

/// 环境检测页（设置 → 安全 → 环境检测）：
/// 手动深度检测常规 root 工具/管理器/系统属性/主动探测，逐项展示命中明细。
/// 只读展示、不参与任何安全处置；「未命中」不等于「未 root」。
class EnvCheckPage extends ConsumerStatefulWidget {
  const EnvCheckPage({super.key});

  @override
  ConsumerState<EnvCheckPage> createState() => _EnvCheckPageState();
}

class _EnvCheckPageState extends ConsumerState<EnvCheckPage> {
  EnvCheckReport? _report;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() => _running = true);
    final EnvCheckReport report = await EnvCheckBridge.instance
        .checkEnvironment();
    if (!mounted) return;
    setState(() {
      _report = report;
      _running = false;
    });
    if (report.available) {
      await SecurityLog.append(
        'op_env_check',
        detail: report.rootSuspected
            ? '手动环境检测：发现 ${report.hitCount} 项风险特征'
            : '手动环境检测：未发现风险特征',
      );
    }
  }

  String _groupTitle(String group) {
    final AppLocalizations loc = l10n(context);
    return switch (group) {
      'root' => loc.security_env_group_root,
      'manager' => loc.security_env_group_manager,
      'system' => loc.security_env_group_system,
      'probe' => loc.security_env_group_probe,
      _ => loc.security_env_group_other,
    };
  }

  IconData _groupIcon(String group) => switch (group) {
    'root' => Icons.folder_special_outlined,
    'manager' => Icons.apps_outlined,
    'system' => Icons.settings_suggest_outlined,
    'probe' => Icons.travel_explore_outlined,
    _ => Icons.help_outline,
  };

  @override
  Widget build(BuildContext context) {
    final EnvCheckReport? report = _report;
    final List<String> groups = <String>[
      'root',
      'manager',
      'system',
      'probe',
      'other',
    ];
    return Scaffold(
      appBar: AppBar(title: Text(l10n(context).security_env_check_title)),
      body: ListView(
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          _SummaryCard(report: report, running: _running),
          const SizedBox(height: DsSpace.md),
          DsButton(
            label: _running
                ? l10n(context).security_env_check_running
                : (report == null
                      ? l10n(context).security_env_check_start
                      : l10n(context).security_env_check_retry),
            icon: Icons.radar_outlined,
            loading: _running,
            onPressed: _running ? null : _run,
          ),
          const SizedBox(height: DsSpace.lg),
          if (report != null && report.available)
            for (final String g in groups)
              ..._groupTiles(g, report.items.where(
                (EnvCheckItem e) =>
                    g == 'other' ? !_knownGroups.contains(e.group) : e.group == g,
              )),
          const SizedBox(height: DsSpace.lg),
          Text(
            l10n(context).security_env_check_disclaimer,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.5,
              color: DsColors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }

  static const Set<String> _knownGroups = <String>{
    'root',
    'manager',
    'system',
    'probe',
  };

  Iterable<Widget> _groupTiles(
    String group,
    Iterable<EnvCheckItem> items,
  ) sync* {
    final List<EnvCheckItem> list = items.toList();
    if (list.isEmpty) return;
    yield Padding(
      padding: const EdgeInsets.only(top: DsSpace.md, bottom: DsSpace.xs),
      child: Row(
        children: [
          Icon(_groupIcon(group), size: 16, color: DsColors.textSecondary),
          const SizedBox(width: 6),
          Text(
            _groupTitle(group),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: DsColors.textSecondary,
            ),
          ),
          const Spacer(),
          Text(
            l10n(context).security_env_hit_count(
              list.where((EnvCheckItem e) => e.hit).length,
              list.length,
            ),
            style: TextStyle(fontSize: 11, color: DsColors.textTertiary),
          ),
        ],
      ),
    );
    for (final EnvCheckItem e in list) {
      yield Card(
        margin: const EdgeInsets.symmetric(vertical: 3),
        color: e.hit ? DsColors.dangerSoft : DsColors.surfaceAlt,
        child: ListTile(
          dense: true,
          leading: Icon(
            e.hit ? Icons.error_outline_rounded : Icons.check_circle_outline,
            size: 20,
            color: e.hit ? DsColors.danger : DsColors.textTertiary,
          ),
          title: Text(
            e.label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: e.hit ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
          subtitle: e.detail.isEmpty
              ? null
              : Text(e.detail, style: const TextStyle(fontSize: 11)),
          trailing: Text(
            e.hit
                ? l10n(context).security_env_hit
                : l10n(context).security_env_miss,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: e.hit ? DsColors.danger : DsColors.textTertiary,
            ),
          ),
        ),
      );
    }
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.report, required this.running});
  final EnvCheckReport? report;
  final bool running;

  @override
  Widget build(BuildContext context) {
    final EnvCheckReport? r = report;
    final bool suspicious = r != null && r.available && r.rootSuspected;
    final bool unknown = r == null || !r.available;
    final AppLocalizations loc = l10n(context);
    return Card(
      color: suspicious
          ? DsColors.dangerSoft
          : unknown
          ? DsColors.surfaceAlt
          : DsColors.surfaceAlt,
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  running
                      ? Icons.radar_outlined
                      : suspicious
                      ? Icons.gpp_maybe_outlined
                      : unknown
                      ? Icons.help_outline
                      : Icons.verified_user_outlined,
                  color: suspicious
                      ? DsColors.danger
                      : unknown
                      ? DsColors.textSecondary
                      : DsColors.success,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    running
                        ? loc.security_env_checking
                        : suspicious
                        ? loc.security_env_summary_suspicious(r.hitCount)
                        : unknown
                        ? loc.security_env_summary_unknown
                        : loc.security_env_summary_clean,
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: DsSpace.sm),
            Text(
              suspicious
                  ? loc.security_env_summary_suspicious_detail
                  : unknown
                  ? loc.security_env_summary_error_detail(
                        r != null && r.error.isNotEmpty
                            ? r.error
                            : loc.security_env_channel_unavailable,
                      )
                  : loc.security_env_summary_clean_detail,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: DsColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
