import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/security_posture_bridge.dart';
import '../../data/file_security_audit.dart';
import '../../data/library_controller.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../security/security_assessment.dart';
import '../../security/security_score.dart';
import '../ds/ds_card.dart';
import '../theme/ds_tokens.dart';
import '../widgets/security_score_style.dart';

/// 安全状态详情页：总分/等级 + 三部分评分依据 + 当前文件安全状态 + 可改进建议。
///
/// 评分是启发式（见 `security_score.dart` 的规则注释），目的不是给出“绝对安全”背书，
/// 而是把设备姿态、App 防护设置、当前保险箱文件状态摊开给用户看，并给出可操作建议。
class SecurityScorePage extends ConsumerStatefulWidget {
  const SecurityScorePage({super.key, this.initial});

  final SecurityScoreResult? initial;

  @override
  ConsumerState<SecurityScorePage> createState() => _SecurityScorePageState();
}

class _SecurityScorePageState extends ConsumerState<SecurityScorePage>
    with WidgetsBindingObserver {
  SecurityScoreResult? _result;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _result = widget.initial;
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_busy) return;
    _busy = true;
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

  @override
  Widget build(BuildContext context) {
    final SecurityScoreResult? r = _result;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '安全状态',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: '重新检测',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: r == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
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
                  _heroCard(r),
                  const SizedBox(height: DsSpace.lg),
                  _suggestionsCard(r),
                  const SizedBox(height: DsSpace.xl),
                  _fileSecurityCard(r),
                  const SizedBox(height: DsSpace.xl),
                  for (final SecurityScoreSection s in r.sections) ...<Widget>[
                    DsSection(
                      title: '${s.title}  ${s.earned}/${s.max}',
                      caption: _sectionCaption(s.id),
                      children: <Widget>[
                        for (final SecurityScoreItem item in s.items)
                          _ScoreItemRow(item: item),
                      ],
                    ),
                    const SizedBox(height: DsSpace.xl),
                  ],
                  Text(
                    '评分是启发式（满分 100 = 设备安全 40 + 应用防护 30 + 文件安全 30），用于提示可改进项，不等价于安全认证；'
                    'Root 检测为 best-effort；设备姿态/目录不可读时对应项记 0 分并标明不可读，不会当作安全给分。'
                    '文件审计只读文件名与存在性，不解密内容、不修改任何文件。',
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

  Widget _heroCard(SecurityScoreResult r) {
    final Color accent = securityScoreColor(r.grade);
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              SizedBox(
                width: 112,
                height: 112,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    SizedBox(
                      width: 112,
                      height: 112,
                      child: CircularProgressIndicator(
                        value: r.total / 100,
                        strokeWidth: 9,
                        backgroundColor: DsColors.surfaceAlt,
                        valueColor: AlwaysStoppedAnimation<Color>(accent),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${r.total}',
                          style: TextStyle(
                            fontSize: 34,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                            color: accent,
                          ),
                        ),
                        Text(
                          '/ 100',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DsColors.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: DsSpace.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Text(
                          '设备安全评分',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(DsRadius.pill),
                          ),
                          child: Text(
                            r.gradeLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final SecurityScoreSection s in r.sections)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '${s.title}  ${s.earned}/${s.max}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: DsColors.textSecondary,
                          ),
                        ),
                      ),
                    const SizedBox(height: 2),
                    Text(
                      _deviceLine(r.devicePosture),
                      style: TextStyle(
                        fontSize: 11,
                        color: DsColors.textTertiary,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Icon(
                Icons.info_outline_rounded,
                size: 15,
                color: DsColors.textTertiary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '评分是安全提示，不是安全认证；请结合实际场景判断。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _suggestionsCard(SecurityScoreResult r) {
    final List<SecurityScoreItem> suggestions = r.suggestions;
    return DsCard(
      padding: const EdgeInsets.all(DsSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                suggestions.isEmpty
                    ? Icons.check_circle_outline_rounded
                    : Icons.lightbulb_outline_rounded,
                size: 19,
                color: suggestions.isEmpty
                    ? DsColors.success
                    : const Color(0xFFD97706),
              ),
              const SizedBox(width: 8),
              Text(
                suggestions.isEmpty
                    ? '当前没有明显扣分项'
                    : '改进建议（${suggestions.length}）',
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (suggestions.isEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              '继续保持：设备锁屏/加密/调试开关与密盾的安全设置均处于推荐状态。',
              style: TextStyle(
                fontSize: 12.5,
                color: DsColors.textSecondary,
                height: 1.5,
              ),
            ),
          ] else
            for (final SecurityScoreItem item in suggestions) ...<Widget>[
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 5,
                    height: 5,
                    margin: const EdgeInsets.only(top: 6, right: 8),
                    decoration: const BoxDecoration(
                      color: Color(0xFFD97706),
                      shape: BoxShape.circle,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          item.title,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.suggestion!,
                          style: TextStyle(
                            fontSize: 12,
                            color: DsColors.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
        ],
      ),
    );
  }

  Widget _fileSecurityCard(SecurityScoreResult r) {
    final FileSecurityAudit f = r.fileAudit;
    final SecurityScoreSection section = r.sections[2];
    final double ratio = section.max <= 0 ? 0 : section.earned / section.max;
    final String fileLabel = !f.available
        ? '不可读取'
        : ratio >= 0.9
        ? '安全'
        : ratio >= 0.6
        ? '需关注'
        : '有风险';
    final Color fileColor = !f.available
        ? DsColors.textSecondary
        : ratio >= 0.9
        ? DsColors.success
        : ratio >= 0.6
        ? const Color(0xFFD97706)
        : DsColors.danger;
    return DsSection(
      title: '当前文件安全状态',
      caption: '${section.earned}/${section.max} · $fileLabel',
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(DsSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: fileColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      f.noPlaintextLeak && f.missingTotal == 0
                          ? Icons.enhanced_encryption_rounded
                          : Icons.gpp_maybe_outlined,
                      size: 20,
                      color: fileColor,
                    ),
                  ),
                  const SizedBox(width: DsSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          f.available
                              ? (f.noPlaintextLeak && f.missingTotal == 0
                                    ? '密文文件完整，未发现明文残留'
                                    : '发现 ${f.missingTotal + f.plaintextFiles + f.nonCipherTotal} 处异常，请查看下方明细')
                              : '当前无法读取保险箱目录',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          f.available
                              ? '扫描 ${f.objectFiles} 个对象密文、${f.thumbFiles} 个缩略图密文；只读文件名/存在性'
                              : '解锁保险箱并进入设置后重试',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: DsColors.textSecondary,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (f.available) ...<Widget>[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    _stat('活动条目', '${f.activeEntries}'),
                    _stat('回收站', '${f.recycledEntries}'),
                    _stat('对象密文', '${f.objectFiles}'),
                    _stat('缩略图密文', '${f.thumbFiles}'),
                    _stat('缺失', '${f.missingTotal}', bad: f.missingTotal > 0),
                    _stat(
                      '明文残留',
                      '${f.plaintextFiles + f.nonCipherTotal}',
                      bad: f.plaintextFiles + f.nonCipherTotal > 0,
                    ),
                    _stat('孤儿密文', '${f.orphanTotal}', bad: f.orphanTotal > 0),
                    _stat('临时残留', '${f.tempFiles}', bad: f.tempFiles > 0),
                    _stat('最近备份', _backupLabel(f.backupAgeDays)),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '${f.metaPresent ? 'vault.meta 存在' : 'vault.meta 缺失'} · '
                  '${f.indexPresent ? 'index.enc 已解密加载' : 'index.enc 缺失/未加载'}。'
                  '对象与缩略图只应为 .cbox 密文；明文扩展名、非 .cbox 文件、缺失/孤儿密文均为风险提示。',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textSecondary,
                    height: 1.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _stat(String label, String value, {bool bad = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bad
            ? DsColors.danger.withValues(alpha: 0.08)
            : DsColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        '$label $value',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: bad ? DsColors.danger : DsColors.textSecondary,
        ),
      ),
    );
  }

  String _backupLabel(int days) {
    if (days < 0) return '从未';
    return days == 0 ? '今天' : '$days 天前';
  }

  String _deviceLine(DevicePosture posture) {
    if (posture.sdkInt <= 0) return '设备姿态不可读取';
    final String mfr = posture.manufacturer;
    final String patch = posture.securityPatch;
    return '${mfr.isEmpty ? '' : '$mfr '}${posture.model} · Android API ${posture.sdkInt}'
        '${patch.isEmpty ? '' : ' · 补丁 $patch'}';
  }

  String _sectionCaption(String id) => switch (id) {
    'device' => '只读设备姿态，不修改系统设置',
    'app' => '来自密盾当前安全/外观设置',
    'file' => '只读扫描当前保险箱目录',
    _ => '',
  };
}

class _ScoreItemRow extends StatelessWidget {
  const _ScoreItemRow({required this.item});

  final SecurityScoreItem item;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color color) = switch (item.status) {
      SecurityItemStatus.good => (Icons.check_circle_rounded, DsColors.success),
      SecurityItemStatus.warn => (
        Icons.error_outline_rounded,
        const Color(0xFFD97706),
      ),
      SecurityItemStatus.bad => (Icons.cancel_outlined, DsColors.danger),
      SecurityItemStatus.info => (
        Icons.info_outline_rounded,
        DsColors.textSecondary,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.lg, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 19, color: color),
          const SizedBox(width: DsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        item.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '${item.earned}/${item.max}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  item.detail,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textSecondary,
                    height: 1.45,
                  ),
                ),
                if (item.suggestion != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    '建议：${item.suggestion}',
                    style: TextStyle(fontSize: 11.5, color: color, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
