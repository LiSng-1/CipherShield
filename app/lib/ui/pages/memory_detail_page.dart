import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/mem_usage.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';
import '../widgets/mem_bar.dart';

/// 运行内存详情页（参考 gpsli 的运存详情：总计大数字 + 构成条 + 明细 + 运行时缓存）。
///
/// 数据口径完全来自 `MemUsage.measure()`：RSS / PSS / 私有 / 共享 / 峰值 / 图片缓存
/// 均为真实读取；拿不到的系统字段自动隐藏或注明不可读，不估算填充。
/// 页面每 3 秒自动刷新，也可下拉重测；离开页面即取消定时器。
class MemoryDetailPage extends ConsumerStatefulWidget {
  const MemoryDetailPage({super.key, this.initial});

  final MemUsage? initial;

  @override
  ConsumerState<MemoryDetailPage> createState() => _MemoryDetailPageState();
}

class _MemoryDetailPageState extends ConsumerState<MemoryDetailPage> {
  late MemUsage _mem = widget.initial ?? MemUsage.empty;
  late bool _ready = widget.initial != null;
  bool _reading = false;
  bool _releasing = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => unawaited(_refresh()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_reading || _releasing) return;
    _reading = true;
    try {
      final MemUsage m = await MemUsage.measure(
        thumbCacheBytes: ref.read(libraryProvider.notifier).thumbCacheBytes,
      );
      if (!mounted) return;
      setState(() {
        _mem = m;
        _ready = true;
      });
    } finally {
      _reading = false;
    }
  }

  /// 只清理 Flutter 图片解码缓存；不宣称“已释放 X MB”（RSS 是系统口径，清完不一定立刻回落）。
  Future<void> _releaseImageCache() async {
    if (_releasing) return;
    final int count = _mem.imageCacheCount;
    setState(() => _releasing = true);
    try {
      final ImageCache cache = PaintingBinding.instance.imageCache;
      cache.clear();
      cache.clearLiveImages();
      await Future<void>.delayed(const Duration(milliseconds: 280));
      await _refresh();
      if (!mounted) return;
      setState(() => _releasing = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              count > 0
                  ? l10n(context).memory_cache_cleared(count)
                  : l10n(context).memory_cache_none,
            ),
          ),
        );
    } catch (_) {
      if (mounted) setState(() => _releasing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool split = _mem.hasBreakdown;
    final ({String value, String unit}) big = splitMemBytes(_mem.rssBytes);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          l10n(context).memory_card_title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: l10n(context).memory_detail_refresh_tooltip,
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            DsSpace.lg,
            DsSpace.md,
            DsSpace.lg,
            DsSpace.xxxl,
          ),
          children: <Widget>[
            DsCard(
              padding: const EdgeInsets.all(DsSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    l10n(context).memory_rss_total_label,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: DsColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      Text(
                        _ready ? big.value : '--',
                        style: const TextStyle(
                          fontSize: 42,
                          height: 1.0,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(
                          _ready ? big.unit : '',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: DsColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  MemUsageBar(
                    first: split ? (_mem.privateBytes ?? 0) : _mem.rssBytes,
                    second: split ? (_mem.sharedBytes ?? 0) : 0,
                    height: 10,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: <Widget>[
                      if (split) ...<Widget>[
                        _dot(DsColors.primary),
                        Text(
                          l10n(context).memory_legend_private(
                            formatMemBytes(_mem.privateBytes ?? 0),
                          ),
                          style: _legendStyle,
                        ),
                        const SizedBox(width: DsSpace.md),
                        _dot(DsColors.primary.withValues(alpha: 0.32)),
                        Text(
                          l10n(context).memory_legend_shared(
                            formatMemBytes(_mem.sharedBytes ?? 0),
                          ),
                          style: _legendStyle,
                        ),
                      ] else ...<Widget>[
                        _dot(DsColors.primary),
                        Text(
                          l10n(context).memory_legend_app(
                            formatMemBytes(_mem.rssBytes),
                          ),
                          style: _legendStyle,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    split
                        ? l10n(context).memory_legend_hint_split
                        : l10n(context).memory_legend_hint_plain,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: DsColors.textSecondary,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: DsSpace.xl),
            DsSection(
              title: l10n(context).memory_section_composition,
              caption: split
                  ? l10n(context).memory_caption_measured
                  : l10n(context).memory_caption_unreadable,
              children: <Widget>[
                if (split) ...<Widget>[
                  _MemRow(
                    label: l10n(context).memory_row_private,
                    bytes: _mem.privateBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: l10n(context).memory_note_private,
                  ),
                  _MemRow(
                    label: l10n(context).memory_row_shared,
                    bytes: _mem.sharedBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: l10n(context).memory_note_shared,
                  ),
                  _MemRow(
                    label: l10n(context).memory_row_pss,
                    bytes: _mem.pssBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: l10n(context).memory_note_pss,
                  ),
                ] else
                  _MemRow(
                    label: l10n(context).memory_row_rss,
                    bytes: _mem.rssBytes,
                    rss: _mem.rssBytes,
                    note: l10n(context).memory_note_rss,
                  ),
              ],
            ),
            const SizedBox(height: DsSpace.xl),
            DsSection(
              title: l10n(context).memory_section_process,
              children: <Widget>[
                _MemRow(
                  label: l10n(context).memory_row_current,
                  bytes: _mem.rssBytes,
                  rss: _mem.rssBytes,
                  note: l10n(context).memory_note_current,
                ),
                _MemRow(
                  label: l10n(context).memory_row_peak,
                  bytes: _mem.peakBytes,
                  rss: _mem.rssBytes,
                  note: l10n(context).memory_note_peak,
                ),
                _MemRow(
                  label: l10n(context).memory_row_headroom,
                  bytes: _mem.peakHeadroomBytes,
                  rss: _mem.rssBytes,
                  note: l10n(context).memory_note_headroom,
                ),
              ],
            ),
            const SizedBox(height: DsSpace.xl),
            DsSection(
              title: l10n(context).memory_section_cache,
              children: <Widget>[
                _MemRow(
                  label: l10n(context).memory_row_image_cache,
                  bytes: _mem.imageCacheBytes,
                  rss: _mem.rssBytes,
                  note: _mem.imageCacheCount == 0
                      ? l10n(context).memory_note_cache_empty
                      : l10n(context).memory_note_cache_count(
                          _mem.imageCacheCount,
                        ),
                ),
                _MemRow(
                  label: l10n(context).memory_row_thumb_cache,
                  bytes: _mem.thumbCacheBytes,
                  rss: _mem.rssBytes,
                  note: l10n(context).memory_note_thumb_cache,
                ),
              ],
            ),
            const SizedBox(height: DsSpace.lg),
            DsButton(
              label: _releasing
                  ? l10n(context).memory_cache_releasing
                  : l10n(context).memory_release_cache_btn,
              icon: Icons.cleaning_services_outlined,
              tone: DsButtonTone.tonal,
              onPressed: _releasing ? null : _releaseImageCache,
            ),
            const SizedBox(height: DsSpace.md),
            Text(
              l10n(context).memory_detail_footnote,
              style: TextStyle(
                fontSize: 11.5,
                color: DsColors.textTertiary,
                height: 1.6,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static final TextStyle _legendStyle = TextStyle(
    fontSize: 11.5,
    color: DsColors.textSecondary,
  );

  Widget _dot(Color color) => Container(
    width: 7,
    height: 7,
    margin: const EdgeInsets.only(right: 5),
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _MemRow extends StatelessWidget {
  const _MemRow({
    required this.label,
    required this.bytes,
    required this.rss,
    this.note = '',
  });

  final String label;
  final int bytes;
  final int rss;
  final String note;

  @override
  Widget build(BuildContext context) {
    final String pct = rss <= 0
        ? '--'
        : '${(bytes * 100 / rss).toStringAsFixed(1)}%';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                pct,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: DsColors.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                formatMemBytes(bytes),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (note.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Text(
              note,
              style: TextStyle(
                fontSize: 11.5,
                color: DsColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
