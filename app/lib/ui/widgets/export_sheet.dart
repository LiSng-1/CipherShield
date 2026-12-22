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
import '../../l10n/l10n.dart';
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

/// 保存目标选择/打开器：返回后续要写入的 sink；返回 null 表示用户取消。
typedef ExportSinkPicker = Future<ExportSink?> Function(
  String fileName,
  String mime,
);

/// 默认保存目标：Android 走系统保存位置选择器（SAF ACTION_CREATE_DOCUMENT）
/// 并返回流式 SAF sink；桌面/测试直接落到导出目录。
///
/// 选择器可能长时间等待用户操作，此步骤**不得**持有 [AppLockGuard]。
Future<ExportSink?> _defaultExportSinkPicker(
  String fileName,
  String mime,
) async {
  if (Platform.isAndroid) {
    final String? uri = await SafBridge.instance.createExportDocument(
      fileName: fileName,
      mime: mime,
    );
    return uri == null ? null : SafExportSink(uri);
  }
  final Directory outDir = await resolveExportDir();
  return FileExportSink(_uniqueExportFile(outDir, fileName));
}

/// 统一加密导出入口（图片查看器 / 视频播放器 / 文件查看器共用）：
/// 生物识别二次确认 → Android 系统保存位置选择（ACTION_CREATE_DOCUMENT）→
/// 流式解密写入并显示进度。
///
/// 自动锁闸门（[AppLockGuard]）只覆盖进度弹层内真正的流式解密写文件 I/O：
/// 等待生物识别确认、系统保存选择器、以及导出进度/结果展示（含用户停留在
/// 「导出完成」弹层）期间都不持有闸门，自动锁定不会被无限期延后。
///
/// [pickSink] 仅测试注入保存目标（可暂停以采样闸门深度）；生产不传，走默认
/// 的 SAF 选择器 / 桌面导出目录。
Future<void> exportEntryWithUi(
  BuildContext context,
  WidgetRef ref,
  Entry entry, {
  ExportSinkPicker? pickSink,
}) async {
  final LibraryController lib = ref.read(libraryProvider.notifier);
  final int? handle = lib.currentHandle;
  final String? dir = lib.vaultDir;
  if (handle == null || dir == null) {
    _toast(context, l10n(context).home_snack_locked);
    return;
  }
  final bool strip = ref.read(settingsProvider).stripExifOnExport;
  // 生物识别会话内二次确认（设备支持时）；取消/失败不导出。等待用户确认期间
  // 不持有自动锁闸门。
  if (!await BiometricBridge.instance.confirmSensitive(
    l10n(context).backup_biometric_confirm(entry.fileName),
  )) {
    if (context.mounted) _toast(context, l10n(context).backup_export_cancelled);
    return;
  }
  if (!context.mounted) return;
  final String fileName = exportFileNameFor(entry, stripExif: strip);
  // 选择/打开保存目标（系统选择器可能长时间等待用户操作）：不持有闸门。
  final ExportSink? sink = await (pickSink ?? _defaultExportSinkPicker)(
    fileName,
    exportMimeFor(fileName),
  );
  if (sink == null) {
    if (context.mounted) _toast(context, l10n(context).backup_export_cancelled);
    return;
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
        // 闸门只包住真正的流式解密写文件 I/O（含 EXIF 重编码、sink 关闭与失败
        // abort 清理）；protectAsync 的 finally 保证异常/失败后配对释放。
        // 进度/结果弹层的展示与等待用户点「完成」都在临界区之外。
        run: (void Function(ExportProgress) onProgress) =>
            AppLockGuard.protectAsync(
              () => exportEntry(
                entry: entry,
                core: CbxCore.instance(),
                handle: handle,
                cboxPath: '$dir/objects/${entry.id}.cbox',
                sink: sink,
                stripExif: strip,
                onProgress: onProgress,
              ),
            ),
      ),
    );
  } catch (_) {
    await sink.abort();
    rethrow;
  }
}

/// 导出进度弹层：处理中显示进度条与阶段文案；完成/失败展示结果。
///
/// 弹层自身不持有 [AppLockGuard]：调用方只应在 [run] 内包住真正的写文件 I/O
/// （见 exportEntryWithUi），不要把弹层展示、结果等待关闭等用户交互包进临界区。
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
        setState(() {
          _error = e is ExportException
              ? e.message
              : l10n(context).data_export_partial_failed(e);
        });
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
      Text(
        l10n(context).backup_progress_title_exporting,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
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
                ? l10n(context).backup_status_preparing
                : l10n(context).backup_progress_bytes(
                    _fmtBytes(p.writtenBytes),
                    _fmtBytes(p.totalBytes),
                  )),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: DsSpace.sm),
      Text(
        l10n(context).backup_progress_hint,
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
        Text(
          l10n(context).backup_title_failed,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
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
        DsButton(
          label: l10n(context).common_close,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ];
    }
    return <Widget>[
      Icon(Icons.check_circle_rounded, size: 48, color: DsColors.success),
      const SizedBox(height: DsSpace.md),
      Text(
        l10n(context).backup_title_done,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: DsSpace.sm),
      Text(
        l10n(context).backup_result_summary(
          out.exifStripped ? 'true' : 'false',
          widget.fileName,
          _fmtBytes(out.bytesWritten),
        ),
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
        l10n(context).backup_result_plain_warning,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
      ),
      const SizedBox(height: DsSpace.xl),
      DsButton(
        label: l10n(context).common_done,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ];
  }
}
