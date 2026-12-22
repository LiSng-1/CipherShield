import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/mem_usage.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_card.dart';
import '../pages/memory_detail_page.dart';
import '../theme/ds_tokens.dart';
import 'mem_bar.dart';

/// 设置首页的「运行内存」卡片（参考 gpsli 的运存卡）：
/// 大数字当前 RSS + 私有/共享两段构成条 + 图例；点按进入详情页。
///
/// 与 gpsli 不同：设置首页不常驻 3s 轮询；只在首次显示、从别的 Tab 切回来、
/// 详情页返回和手动刷新时测量，避免在整个 App 生命周期里持续唤醒 /proc。
class MemoryUsageCard extends ConsumerStatefulWidget {
  const MemoryUsageCard({super.key});

  @override
  ConsumerState<MemoryUsageCard> createState() => _MemoryUsageCardState();
}

class _MemoryUsageCardState extends ConsumerState<MemoryUsageCard>
    with WidgetsBindingObserver {
  MemUsage? _mem;
  bool _reading = false;
  bool _visible = true;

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
    if (visible && !_visible) unawaited(_refresh());
    _visible = visible;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _visible) {
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    if (_reading) return;
    _reading = true;
    try {
      final MemUsage m = await MemUsage.measure(
        thumbCacheBytes: ref.read(libraryProvider.notifier).thumbCacheBytes,
      );
      if (mounted) setState(() => _mem = m);
    } finally {
      _reading = false;
    }
  }

  Future<void> _open() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => MemoryDetailPage(initial: _mem)),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final MemUsage? m = _mem;
    final ({String value, String unit}) big = splitMemBytes(m?.rssBytes ?? 0);
    final bool split = m?.hasBreakdown == true;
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
                  color: DsColors.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.memory_rounded,
                  size: 18,
                  color: DsColors.primary,
                ),
              ),
              const SizedBox(width: DsSpace.sm),
              Expanded(
                child: Text(
                  l10n(context).memory_card_title,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n(context).memory_refresh_tooltip,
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
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                m == null ? '--' : big.value,
                style: const TextStyle(
                  fontSize: 32,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                m == null ? '' : big.unit,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: DsColors.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n(context).memory_usage_caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textTertiary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          MemUsageBar(
            first: split ? (m?.privateBytes ?? 0) : (m?.rssBytes ?? 0),
            second: split ? (m?.sharedBytes ?? 0) : 0,
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              if (split) ...<Widget>[
                _LegendDot(color: DsColors.primary),
                Text(
                  l10n(context).memory_legend_private(
                    formatMemBytes(m?.privateBytes ?? 0),
                  ),
                  style: _legendStyle,
                ),
                const SizedBox(width: DsSpace.md),
                _LegendDot(color: DsColors.primary.withValues(alpha: 0.32)),
                Text(
                  l10n(context).memory_legend_shared(
                    formatMemBytes(m?.sharedBytes ?? 0),
                  ),
                  style: _legendStyle,
                ),
              ] else ...<Widget>[
                _LegendDot(color: DsColors.primary),
                Text(
                  l10n(context).memory_legend_app(
                    formatMemBytes(m?.rssBytes ?? 0),
                  ),
                  style: _legendStyle,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  static final TextStyle _legendStyle = TextStyle(
    fontSize: 11.5,
    color: DsColors.textSecondary,
  );
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      margin: const EdgeInsets.only(right: 5),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}
