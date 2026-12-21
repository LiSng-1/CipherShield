import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/library_controller.dart';
import '../../data/mem_usage.dart';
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
              count > 0 ? '已清理 $count 张图片解码缓存（内存可能延后回落）' : '当前没有可清理的图片缓存',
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
        title: const Text(
          '运行内存',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '重新测量',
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
                    '总计 · 常驻内存（RSS）',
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
                          '私有 ${formatMemBytes(_mem.privateBytes ?? 0)}',
                          style: _legendStyle,
                        ),
                        const SizedBox(width: DsSpace.md),
                        _dot(DsColors.primary.withValues(alpha: 0.32)),
                        Text(
                          '共享 ${formatMemBytes(_mem.sharedBytes ?? 0)}',
                          style: _legendStyle,
                        ),
                      ] else ...<Widget>[
                        _dot(DsColors.primary),
                        Text(
                          '应用 ${formatMemBytes(_mem.rssBytes)}',
                          style: _legendStyle,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    split
                        ? '条长为常驻内存总量，按私有 / 共享拆分。私有页只属于本进程；共享页与 Flutter 引擎、系统库共用，清不掉也不该清。'
                        : '本机型当前不允许读取 /proc/self/smaps_rollup 明细，因此只显示 RSS 总量，不做拆分估算。',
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
              title: '内存构成',
              caption: split ? 'smaps_rollup 实测' : '明细不可读',
              children: <Widget>[
                if (split) ...<Widget>[
                  _MemRow(
                    label: '私有内存',
                    bytes: _mem.privateBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: '仅本进程可用的页（Private_Clean + Private_Dirty）',
                  ),
                  _MemRow(
                    label: '共享内存',
                    bytes: _mem.sharedBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: '与系统及 Flutter 引擎共享的页（Shared_Clean + Shared_Dirty）',
                  ),
                  _MemRow(
                    label: '按比例实际占用（PSS）',
                    bytes: _mem.pssBytes ?? 0,
                    rss: _mem.rssBytes,
                    note: '共享页按共享进程数均摊，更接近系统眼里的“应用占用”',
                  ),
                ] else
                  _MemRow(
                    label: '常驻内存（RSS）',
                    bytes: _mem.rssBytes,
                    rss: _mem.rssBytes,
                    note: '当前系统不允许读取 /proc 明细',
                  ),
              ],
            ),
            const SizedBox(height: DsSpace.xl),
            DsSection(
              title: '进程概况',
              children: <Widget>[
                _MemRow(
                  label: '当前占用',
                  bytes: _mem.rssBytes,
                  rss: _mem.rssBytes,
                  note: 'ProcessInfo.currentRss（RSS）',
                ),
                _MemRow(
                  label: '峰值占用',
                  bytes: _mem.peakBytes,
                  rss: _mem.rssBytes,
                  note: '进程启动至今最高（MaxRSS / VmHWM）',
                ),
                _MemRow(
                  label: '峰值余量',
                  bytes: _mem.peakHeadroomBytes,
                  rss: _mem.rssBytes,
                  note: '峰值与当前 RSS 的差值',
                ),
              ],
            ),
            const SizedBox(height: DsSpace.xl),
            DsSection(
              title: '运行时缓存',
              children: <Widget>[
                _MemRow(
                  label: '图片解码缓存',
                  bytes: _mem.imageCacheBytes,
                  rss: _mem.rssBytes,
                  note: _mem.imageCacheCount == 0
                      ? '暂无（Flutter ImageCache 当前 0 张）'
                      : '${_mem.imageCacheCount} 张 · 可用下方按钮清理',
                ),
                _MemRow(
                  label: '缩略图内存 LRU',
                  bytes: _mem.thumbCacheBytes,
                  rss: _mem.rssBytes,
                  note: '密盾加密缩略图内存缓存（上限 32 MB）；离开图库后可重新加载',
                ),
              ],
            ),
            const SizedBox(height: DsSpace.lg),
            DsButton(
              label: _releasing ? '清理中…' : '释放图片缓存',
              icon: Icons.cleaning_services_outlined,
              tone: DsButtonTone.tonal,
              onPressed: _releasing ? null : _releaseImageCache,
            ),
            const SizedBox(height: DsSpace.md),
            Text(
              'RSS 包含 Flutter 引擎、图形库等公共映射，通常比系统设置里显示的“应用占用”偏大；'
              'PSS 把共享页按比例均摊，更接近实际占用。内存明细每 3 秒自动刷新，也可下拉重测。'
              '清理图片缓存只影响解码后的位图，不会删除缩略图密文或图库数据。',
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
