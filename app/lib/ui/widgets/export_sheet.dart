import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/biometric_bridge.dart';
import '../../bridge/cbx_core.dart';
import '../../bridge/saf_bridge.dart';
import '../../data/export_service.dart';
import '../../data/library_controller.dart';
import '../../data/media_actions.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../security/app_lock.dart';
import '../ds/ds_button.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';

String _fmtBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  return '${(n / 1024 / 1024).toStringAsFixed(2)} MB';
}

void _toast(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

File _uniqueExportFile(Directory dir, String name) {
  File target = File('${dir.path}/$name');
  int n = 1;
  while (target.existsSync()) {
    final int dot = name.lastIndexOf('.');
    final String stem = dot > 0 ? name.substring(0, dot) : name;
    final String ext = dot > 0 ? name.substring(dot) : '';
    target = File('${dir.path}/$stem ($n)$ext');
    n++;
  }
  return target;
}

/// 统一加密导出入口（图片查看器 / 视频播放器 / 文件查看器共用）：
/// 生物识别二次确认 → Android 系统保存位置选择（ACTION_CREATE_DOCUMENT）→
/// 流式解密写入并显示进度（AppLockGuard 全程防止自动锁打断导出）。
Future<void> exportEntryWithUi(
  BuildContext context,
  WidgetRef ref,
  Entry entry,
) async {
  final LibraryController lib = ref.read(libraryProvider.notifier);
  final int? handle = lib.currentHandle;
  final String? dir = lib.vaultDir;
  if (handle == null || dir == null) {
    _toast(context, '保险箱未解锁');
    return;
  }
  final bool strip = ref.read(settingsProvider).stripExifOnExport;
  await AppLockGuard.protectAsync(() async {
    // 生物识别会话内二次确认（设备支持时）；取消/失败不导出。
    if (!await BiometricBridge.instance.confirmSensitive(
      '确认导出「${entry.fileName}」？',
    )) {
      if (context.mounted) _toast(context, '已取消导出');
      return;
    }
    if (!context.mounted) return;
    final String fileName = exportFileNameFor(entry, stripExif: strip);
    final ExportSink sink;
    if (Platform.isAndroid) {
      final String? uri = await SafBridge.instance.createExportDocument(
        fileName: fileName,
        mime: exportMimeFor(fileName),
      );
      if (uri == null) {
        if (context.mounted) _toast(context, '已取消导出');
        return;
      }
      sink = SafExportSink(uri);
    } else {
      final Directory outDir = await resolveExportDir();
      sink = FileExportSink(_uniqueExportFile(outDir, fileName));
    }
    if (!context.mounted) {
      await sink.abort();
      return;
    }
    try {
      await showDsSheet<void>(
        context: context,
        builder: (_) => ExportProgressSheet(
          fileName: fileName,
          run: (void Function(ExportProgress) onProgress) => exportEntry(
            entry: entry,
            core: CbxCore.instance(),
            handle: handle,
            cboxPath: '$dir/objects/${entry.id}.cbox',
            sink: sink,
            stripExif: strip,
            onProgress: onProgress,
          ),
        ),
      );
    } catch (_) {
      await sink.abort();
      rethrow;
    }
  });
}

/// 导出进度弹层：处理中显示进度条与阶段文案；完成/失败展示结果。
class ExportProgressSheet extends StatefulWidget {
  const ExportProgressSheet({
    super.key,
    required this.fileName,
    required this.run,
  });
  final String fileName;
  final Future<ExportOutcome> Function(void Function(ExportProgress) onProgress)
  run;

  @override
  State<ExportProgressSheet> createState() => _ExportProgressSheetState();
}

class _ExportProgressSheetState extends State<ExportProgressSheet> {
  ExportProgress? _progress;
  ExportOutcome? _outcome;
  String? _error;

  bool get _busy => _outcome == null && _error == null;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_start);
  }

  Future<void> _start() async {
    try {
      final ExportOutcome out = await widget.run((ExportProgress progress) {
        if (mounted) setState(() => _progress = progress);
      });
      if (mounted) setState(() => _outcome = out);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ExportException ? e.message : '导出失败：$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.xxl,
          DsSpace.xl,
          DsSpace.xxl,
          DsSpace.xl,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: _busy ? _buildBusy() : _buildDone(),
        ),
      ),
    );
  }

  List<Widget> _buildBusy() {
    final ExportProgress? p = _progress;
    final double? value = p?.fraction;
    return <Widget>[
      const Icon(
        Icons.file_download_outlined,
        size: 44,
        color: DsColors.primary,
      ),
      const SizedBox(height: DsSpace.md),
      const Text(
        '正在导出',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: DsSpace.xs),
      Text(
        widget.fileName,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: DsColors.textSecondary),
      ),
      const SizedBox(height: DsSpace.lg),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(value: value, minHeight: 10),
      ),
      const SizedBox(height: DsSpace.md),
      Text(
        p?.stage ??
            (p == null
                ? '准备导出…'
                : '已导出 ${_fmtBytes(p.writtenBytes)} / ${_fmtBytes(p.totalBytes)}'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: DsSpace.sm),
      Text(
        '正在流式解密到目标位置，请勿锁屏或退出。',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
      ),
    ];
  }

  List<Widget> _buildDone() {
    final ExportOutcome? out = _outcome;
    if (out == null) {
      return <Widget>[
        Icon(Icons.error_outline_rounded, size: 44, color: DsColors.danger),
        const SizedBox(height: DsSpace.md),
        const Text(
          '导出失败',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            height: 1.5,
            color: DsColors.textSecondary,
          ),
        ),
        const SizedBox(height: DsSpace.xl),
        DsButton(label: '关闭', onPressed: () => Navigator.of(context).pop()),
      ];
    }
    return <Widget>[
      Icon(Icons.check_circle_rounded, size: 48, color: DsColors.success),
      const SizedBox(height: DsSpace.md),
      const Text(
        '导出完成',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: DsSpace.sm),
      Text(
        '${widget.fileName}\n共 ${_fmtBytes(out.bytesWritten)}'
        '${out.exifStripped ? ' · 已剥离 EXIF' : ''}',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: DsColors.textSecondary,
        ),
      ),
      if (out.warning != null) ...[
        const SizedBox(height: DsSpace.sm),
        Text(
          out.warning!,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, height: 1.45, color: DsColors.warning),
        ),
      ],
      const SizedBox(height: DsSpace.sm),
      Text(
        '导出的文件是解密后的明文，请妥善保管。',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
      ),
      const SizedBox(height: DsSpace.xl),
      DsButton(label: '完成', onPressed: () => Navigator.of(context).pop()),
    ];
  }
}
