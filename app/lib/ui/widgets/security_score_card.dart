import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../security/security_assessment.dart';
import '../../security/security_score.dart';
import '../ds/ds_card.dart';
import '../pages/security_score_page.dart';
import '../theme/ds_tokens.dart';
import 'security_score_style.dart';

/// 设置首页的「安全状态」评分卡：总分 + 等级 + 三部分构成 + 可改进项数量；
/// 点按进入详情页查看评分依据、设备姿态与当前文件安全状态。
///
/// 评估在首次显示、切回设置 Tab、App 回到前台、详情返回和手动刷新时运行；
/// 设备姿态只读、文件扫描只看文件名/存在性，不解密、不修改任何文件或设置。
class SecurityScoreCard extends ConsumerStatefulWidget {
  const SecurityScoreCard({super.key});

  @override
  ConsumerState<SecurityScoreCard> createState() => _SecurityScoreCardState();
}

class _SecurityScoreCardState extends ConsumerState<SecurityScoreCard>
    with WidgetsBindingObserver {
  SecurityScoreResult? _result;
  bool _busy = false;
  bool _visible = true;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool visible = TickerMode.valuesOf(context).enabled;
    if (visible && (!_visible || !_started)) unawaited(_refresh());
    _visible = visible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _visible) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
    _started = true;
    try {
      final SecurityScoreResult r = await assessSecurity(
        settings: ref.read(settingsProvider),
        vault: ref.read(vaultControllerProvider),
        library: ref.read(libraryProvider),
        vaultDir: ref.read(libraryProvider.notifier).vaultDir,
        nowMs: DateTime.now().millisecondsSinceEpoch,
      );
      if (mounted) setState(() => _result = r);
    } finally {
      _busy = false;
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SecurityScorePage(initial: _result),
      ),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final SecurityScoreResult? r = _result;
    final Color accent = r == null
        ? DsColors.primary
        : securityScoreColor(r.grade);
    return DsCard(
      padding: const EdgeInsets.fromLTRB(DsSpace.lg, 14, DsSpace.md, 14),
      onTap: _open,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: accent,
                ),
              ),
              const SizedBox(width: DsSpace.sm),
              const Expanded(
                child: Text(
                  '安全状态',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                tooltip: '重新检测安全状态',
                visualDensity: VisualDensity.compact,
                onPressed: _refresh,
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 19,
                  color: DsColors.textTertiary,
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: DsColors.textTertiary,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Text(
                r == null ? '--' : '${r.total}',
                style: TextStyle(
                  fontSize: 36,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.8,
                  color: accent,
                ),
              ),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  '/ 100',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: DsColors.textTertiary,
                  ),
                ),
              ),
              const SizedBox(width: DsSpace.sm),
              if (r != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(DsRadius.pill),
                  ),
                  child: Text(
                    r.gradeLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ),
              const Spacer(),
              if (r != null && r.suggestions.isNotEmpty)
                Text(
                  '${r.suggestions.length} 项可改进',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textSecondary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: (r?.total ?? 0) / 100,
              minHeight: 6,
              backgroundColor: DsColors.surfaceAlt,
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            r == null
                ? '正在检测设备与保险箱文件状态…'
                : '设备 ${r.sections[0].earned}/${r.sections[0].max} · '
                      '应用 ${r.sections[1].earned}/${r.sections[1].max} · '
                      '文件 ${r.sections[2].earned}/${r.sections[2].max}',
            style: TextStyle(fontSize: 11.5, color: DsColors.textSecondary),
          ),
          if (r != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              r.fileAudit.available
                  ? '文件安全：${r.fileAudit.noPlaintextLeak ? '未发现明文残留' : '发现明文/非密文残留'} · '
                        '对象 ${r.fileAudit.objectFiles} · 缺失 ${r.fileAudit.missingTotal}'
                  : '文件安全：当前无法读取保险箱目录',
              style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
            ),
          ],
        ],
      ),
    );
  }
}
