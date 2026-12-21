import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/biometric_bridge.dart';
import '../../bridge/cbx_core.dart';
import '../../bridge/saf_bridge.dart';
import '../../data/backup_export.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/partial_export.dart';
import '../../security/app_lock.dart';
import '../../security/ime_guard.dart';
import '../../security/password_policy.dart';
import '../ds/ds_button.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';
import 'secret_field.dart';

String _fmtBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1024 * 1024 * 1024) {
    return '${(n / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

void _toast(BuildContext context, String text) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// 保存位置选择器：返回目标 URI；返回 null 表示用户取消（不产生任何文件）。
typedef PartialExportTargetPicker = Future<String?> Function({
  required String fileName,
  required String mime,
});

Future<String?> _safPartialExportTargetPicker({
  required String fileName,
  required String mime,
}) => SafBridge.instance.createExportDocument(fileName: fileName, mime: mime);

/// 部分自选加密导出入口（多选批量条「加密导出」）：
/// 生物识别二次确认 → 设置**独立导出密码** → 系统保存位置选择 →
/// 流式转加密打包 CBBX。
///
/// 自动锁闸门（[AppLockGuard]）只覆盖进度弹层内真正的转加密/打包/写入目标
/// I/O（见 `_PartialExportProgressSheetState._run`）：等待生物识别确认、导出
/// 密码弹层、系统保存选择器、以及完成/失败结果展示期间都不持有闸门。
///
/// [pickTarget] 仅测试注入保存位置选择（模拟 Android SAF 选择/取消）；生产
/// 不传，仅 Android 调用系统选择器，桌面/测试直接落本地导出目录。
Future<void> showPartialExportSheet(
  BuildContext context,
  WidgetRef ref,
  List<Entry> entries, {
  PartialExportTargetPicker? pickTarget,
}) async {
  if (entries.isEmpty) return;
  final LibraryController lib = ref.read(libraryProvider.notifier);
  final int? handle = lib.currentHandle;
  final String? dir = lib.vaultDir;
  if (handle == null || dir == null) {
    _toast(context, '保险箱未解锁');
    return;
  }
  // 生物识别等待、导出密码弹层等待用户输入期间都不持有自动锁闸门。
  if (!await BiometricBridge.instance.confirmSensitive(
    '确认加密导出 ${entries.length} 个文件？',
  )) {
    if (context.mounted) _toast(context, '已取消导出');
    return;
  }
  if (!context.mounted) return;
  final String? password = await showDsSheet<String>(
    context: context,
    builder: (BuildContext ctx) => _ExportPasswordSheet(count: entries.length),
  );
  if (password == null || password.isEmpty) {
    if (context.mounted) _toast(context, '已取消导出');
    return;
  }
  if (!context.mounted) return;
  // 先选保存位置（用户取消则不产生任何文件），再进入进度弹层。
  // 系统保存选择器可能长时间等待用户操作：此阶段不持有自动锁闸门。
  final String fileName =
      'ciphershield_export_${DateTime.now().millisecondsSinceEpoch}.cbbx';
  String? target;
  if (pickTarget != null || Platform.isAndroid) {
    target = await (pickTarget ?? _safPartialExportTargetPicker)(
      fileName: fileName,
      mime: kBackupExportMime,
    );
    if (target == null) {
      if (context.mounted) _toast(context, '已取消导出');
      return;
    }
  }
  if (!context.mounted) return;
  await showDsSheet<void>(
    context: context,
    builder: (BuildContext _) => _PartialExportProgressSheet(
      entries: entries,
      albums: ref.read(libraryProvider).albums,
      sourceHandle: handle,
      vaultDir: dir,
      exportPassword: password,
      fileName: fileName,
      safTarget: target,
    ),
  );
}

/// 导出密码弹层：独立密码（不等于主密码），与主保险箱密钥隔离。
class _ExportPasswordSheet extends StatefulWidget {
  const _ExportPasswordSheet({required this.count});
  final int count;

  @override
  State<_ExportPasswordSheet> createState() => _ExportPasswordSheetState();
}

class _ExportPasswordSheetState extends State<_ExportPasswordSheet> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _pw2 = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    _pw2.dispose();
    super.dispose();
  }

  void _submit() {
    final String password = _pw.text;
    final String? policyError = validateNewMasterPassword(password);
    if (policyError != null) {
      setState(() => _error = policyError);
      return;
    }
    if (password != _pw2.text) {
      setState(() => _error = '两次输入的导出密码不一致');
      return;
    }
    Navigator.of(context).pop(password);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(DsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            '设置导出密码',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: DsSpace.sm),
          Text(
            '将导出 ${widget.count} 个文件的加密包（.cbbx）。导出密码独立于主密码：'
            '解密工具 / 恢复时凭此密码打开，**遗忘后无法找回**，请妥善保管。',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: DsColors.textSecondary,
            ),
          ),
          const SizedBox(height: DsSpace.lg),
          ImeGuard(
            child: SecretField(controller: _pw, hint: '导出密码（至少 12 位）'),
          ),
          const SizedBox(height: DsSpace.md),
          ImeGuard(
            child: SecretField(
              controller: _pw2,
              hint: '再次输入导出密码',
              onSubmitted: (_) => _submit(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: DsSpace.sm),
            Text(
              _error!,
              style: TextStyle(fontSize: 12, color: DsColors.danger),
            ),
          ],
          const SizedBox(height: DsSpace.xl),
          DsButton(label: '开始导出', onPressed: _submit),
          const SizedBox(height: DsSpace.sm),
          DsButton(
            label: '取消',
            tone: DsButtonTone.tonal,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

enum _Phase { transcode, copy, done, failed }

/// 进度弹层：转加密打包 → 保存到目标 → 结果。
class _PartialExportProgressSheet extends StatefulWidget {
  const _PartialExportProgressSheet({
    required this.entries,
    required this.albums,
    required this.sourceHandle,
    required this.vaultDir,
    required this.exportPassword,
    required this.fileName,
    required this.safTarget,
  });

  final List<Entry> entries;
  final List<Album> albums;
  final int sourceHandle;
  final String vaultDir;
  final String exportPassword;
  final String fileName;
  final String? safTarget;

  @override
  State<_PartialExportProgressSheet> createState() =>
      _PartialExportProgressSheetState();
}

class _PartialExportProgressSheetState
    extends State<_PartialExportProgressSheet> {
  _Phase _phase = _Phase.transcode;
  double _value = 0;
  String _status = '准备导出…';
  String? _error;
  String? _dest;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    final File tmp = File(
      '${Directory.systemTemp.path}/cbx_partial_${DateTime.now().millisecondsSinceEpoch}.cbbx',
    );
    // 自动锁闸门只包住真正的转加密/打包/写入目标 I/O 临界区：进度弹层展示、
    // 完成/失败结果展示（含等待用户点「完成」）都不占用闸门。protectAsync 的
    // finally 保证成功、异常（含取消导出）路径都只释放一次、不泄漏。
    try {
      await AppLockGuard.protectAsync(() async {
        await exportPartialEncrypted(
          core: CbxCore.instance(),
          sourceHandle: widget.sourceHandle,
          vaultDir: widget.vaultDir,
          selected: widget.entries,
          albums: widget.albums,
          exportPassword: widget.exportPassword,
          output: tmp,
          onProgress: (PartialExportProgress p) {
            if (!mounted) return;
            setState(() {
              _value = p.totalBytes == 0
                  ? 0
                  : (p.writtenBytes / p.totalBytes).clamp(0.0, 1.0);
              _status = switch (p.phase) {
                PartialExportPhase.preparing => '准备导出…',
                PartialExportPhase.transcoding =>
                  '正在加密打包 ${p.doneEntries + 1} / ${p.totalEntries}'
                      '${p.currentName == null ? '' : '：${p.currentName}'}',
                PartialExportPhase.packing => '正在写入加密包…',
              };
            });
          },
        );
        if (!mounted) return;
        setState(() {
          _phase = _Phase.copy;
          _status = '正在保存到目标位置…';
          _value = 0;
        });
        if (widget.safTarget != null) {
          // CBBX 需 seek 回填账目，先生成本地包再流式复制到 SAF 目标。
          final int written = await copyBackupToSink(
            backup: tmp,
            sink: safBackupSink(widget.safTarget!),
            onProgress: (int done, int total) {
              if (!mounted) return;
              setState(() {
                _value = total == 0 ? 0 : (done / total).clamp(0.0, 1.0);
              });
            },
          );
          _dest = describeBackupExportTarget(widget.safTarget!);
          await tmp.delete();
          if (!mounted) return;
          setState(() {
            _phase = _Phase.done;
            _status = '导出完成：${_dest!}（${_fmtBytes(written)}）';
          });
        } else {
          // 桌面 / 测试：直接落到导出目录。
          final Directory outDir = Directory(
            '${Directory.systemTemp.path}/cipher_shield_exports',
          );
          await outDir.create(recursive: true);
          final File dest = File('${outDir.path}/${widget.fileName}');
          await tmp.rename(dest.path);
          if (!mounted) return;
          setState(() {
            _phase = _Phase.done;
            _dest = dest.path;
            _status = '导出完成：${dest.path}（${_fmtBytes(dest.lengthSync())}）';
          });
        }
      });
    } catch (error) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _error = error is PartialExportException
            ? error.message
            : '导出失败：$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool running = _phase == _Phase.transcode || _phase == _Phase.copy;
    return PopScope(
      canPop: !running,
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              switch (_phase) {
                _Phase.transcode => '正在加密导出',
                _Phase.copy => '正在保存',
                _Phase.done => '导出完成',
                _Phase.failed => '导出失败',
              },
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: DsSpace.lg),
            if (running) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: _value, minHeight: 10),
              ),
              const SizedBox(height: DsSpace.md),
            ] else
              Icon(
                _phase == _Phase.done
                    ? Icons.check_circle_rounded
                    : Icons.error_outline_rounded,
                size: 48,
                color: _phase == _Phase.done
                    ? DsColors.success
                    : DsColors.danger,
              ),
            const SizedBox(height: DsSpace.md),
            Text(
              _error ?? _status,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: DsColors.textSecondary,
              ),
            ),
            if (_phase == _Phase.done) ...[
              const SizedBox(height: DsSpace.sm),
              Text(
                '加密包由导出密码保护；请牢记密码——遗忘后无法打开。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
              ),
            ],
            if (!running) ...[
              const SizedBox(height: DsSpace.xl),
              DsButton(
                label: '完成',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
