import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../app.dart';
import '../../data/backup_export.dart';
import '../../data/backup_service.dart';
import '../../data/settings_provider.dart';
import '../../data/vault_controller.dart';
import '../../security/app_lock.dart';
import '../../security/ime_guard.dart';
import '../../security/secure_erase.dart';
import '../../l10n/l10n.dart';
import '../ds/ds_button.dart';
import '../theme/ds_tokens.dart';
import '../widgets/secret_field.dart';

/// 整库备份 / 恢复页（B6/B7，CBBX v1）。
/// 备份写到应用支持目录 `backups/<时间戳>.cbbx`；恢复会替换整个 vault 目录并强制回锁屏。
class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key, this.unboundMetaExporter});

  /// 测试注入点：生成「硬件解绑」备份 meta；null 时走
  /// `vaultControllerProvider.exportUnboundMeta`（需解锁态）。
  final Future<String> Function(String password)? unboundMetaExporter;

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends ConsumerState<BackupPage> {
  bool _busy = false;
  String _status = '';
  List<File> _backups = <File>[];
  Directory? _vaultDir;
  Directory? _backupDir;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final Directory sup = await getApplicationSupportDirectory();
      _vaultDir = Directory('${sup.path}/vault');
      _backupDir = Directory('${sup.path}/backups');
      await _backupDir!.create(recursive: true);
      await _refreshList();
    } catch (e) {
      if (mounted) setState(() => _status = l10n(context).backup_init_failed(e));
    }
  }

  Future<void> _refreshList() async {
    final Directory? dir = _backupDir;
    if (dir == null) return;
    final List<File> files = <File>[];
    if (await dir.exists()) {
      await for (final FileSystemEntity e in dir.list(followLinks: false)) {
        if (e is File && e.path.toLowerCase().endsWith('.cbbx')) files.add(e);
      }
    }
    files.sort((File a, File b) => b.path.compareTo(a.path));
    if (mounted) setState(() => _backups = files);
  }

  String _fmt(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  String _stamp() {
    final DateTime t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  String _lastBackupLabel(int ms) {
    if (ms <= 0) return l10n(context).backup_last_none;
    final DateTime t = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _createBackup() async {
    if (_busy) return;
    final Directory? vault = _vaultDir;
    final Directory? dir = _backupDir;
    if (vault == null || dir == null) return;
    final String? pw = await _askBackupPassword();
    if (pw == null || pw.isEmpty) return;
    setState(() {
      _busy = true;
      _status = l10n(context).backup_status_creating;
    });
    try {
      await AppLockGuard.protectAsync(() async {
        final Future<String> Function(String)? exp = widget.unboundMetaExporter;
        final String unbound = exp != null
            ? await exp(pw)
            : await ref
                  .read(vaultControllerProvider.notifier)
                  .exportUnboundMeta(pw);
        final File out = File('${dir.path}/cipher_shield_${_stamp()}.cbbx');
        final BackupSummary sum = await BackupService().createBackup(
          vaultDir: vault,
          output: out,
          unboundMeta: Uint8List.fromList(utf8.encode(unbound)),
          onProgress: (int done, int total) {
            if (!mounted) return;
            final double p = total <= 0 ? 0 : done / total;
            setState(
              () => _status = l10n(context).backup_status_backup_progress(
                _fmt(done),
                (p * 100).toStringAsFixed(0),
                _fmt(total),
              ),
            );
          },
        );
        await ref
            .read(settingsProvider.notifier)
            .set((s) => s.lastBackupAt = DateTime.now().millisecondsSinceEpoch);
        await _refreshList();
        if (!mounted) return;
        setState(
          () => _status = l10n(context).backup_status_backup_done(
            _fmt(sum.backupBytes),
            _fmt(sum.dataBytes),
            sum.fileCount,
          ),
        );
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n(context).backup_snack_created(out.path),
            ),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: l10n(context).backup_action_export,
              onPressed: () => _exportBackup(out),
            ),
          ),
        );
      });
    } catch (e) {
      if (mounted) {
        setState(() => _status = l10n(context).backup_status_failed(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 收集主密码用于生成「硬件解绑」备份 meta（备份仅由主密码保护）。
  Future<String?> _askBackupPassword() {
    return showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => const _BackupPasswordDialog(),
    );
  }

  Future<void> _restore(File file) async {
    if (_busy) return;
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(l10n(context).backup_restore_title),
        content: Text(
          l10n(context).backup_restore_content(
            file.path.split(Platform.pathSeparator).last,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(context).common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n(context).backup_restore_confirm),
          ),
        ],
      ),
    );
    if (sure != true) return;
    final Directory? vault = _vaultDir;
    if (vault == null) return;
    setState(() {
      _busy = true;
      _status = l10n(context).backup_status_restoring;
    });
    try {
      await AppLockGuard.protectAsync(() async {
        await BackupService().restoreBackup(
          backup: file,
          vaultDir: vault,
          replaceExisting: true,
          onProgress: (int done, int total) {
            if (!mounted) return;
            final double p = total <= 0 ? 0 : done / total;
            setState(
              () => _status = l10n(context).backup_status_restore_progress(
                _fmt(done),
                (p * 100).toStringAsFixed(0),
                _fmt(total),
              ),
            );
          },
        );
      });
      // 重新加载 vault.meta：旧会话关闭 → 回锁屏，用备份对应的密码解锁。
      await ref.read(vaultControllerProvider.notifier).reloadFromDisk();
      // 同设备恢复的 unbound meta 没有 meta_tag；本机别名仍在时立即补签，
      // 避免首次解锁前被误判篡改、失败计数/锁定失效。
      await ref.read(vaultControllerProvider.notifier).reconcileRestoredMeta();
      ref.read(stageProvider.notifier).go(AppStage.lock);
      if (!mounted) return;
      Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n(context).backup_snack_restored),
        ),
      );
    } on BackupTruncatedException {
      if (mounted) {
        setState(() => _status = l10n(context).backup_error_truncated);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = l10n(context).backup_status_restore_failed(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 列表项操作按钮的紧凑样式（一行放得下「导出 / 恢复」+ 删除）。
  ButtonStyle get _compactAction => TextButton.styleFrom(
    padding: const EdgeInsets.symmetric(horizontal: DsSpace.sm),
    minimumSize: const Size(0, 36),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 6)),
    );
  }

  /// 把内部备份流式复制到用户选择的系统文件夹（SAF ACTION_CREATE_DOCUMENT）。
  /// CBBX 本身是密文容器，导出不改动内容；大备份分块复制，不占大内存。
  Future<void> _exportBackup(File file) async {
    if (_busy) return;
    final String name = file.path.split(Platform.pathSeparator).last;
    // 在第一个 await 之前取文案，避免跨 async gap 使用 BuildContext。
    final String missingMsg = l10n(context).backup_export_missing(name);
    if (!await file.exists()) {
      if (mounted) {
        setState(() => _status = missingMsg);
      }
      _snack(missingMsg);
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = true;
      _status = l10n(context).backup_status_pick_location;
    });
    try {
      // 注意：自动锁闸门（AppLockGuard）已由 exportBackupFile 内部只包住真正的
      // 写文件 I/O 临界区；这里不能在外层再包一层，否则用户在系统保存位置选择器
      // 停留期间会一直持有闸门，让自动锁定被无限延后。
      final BackupExportResult? result = await exportBackupFile(
        backup: file,
        onProgress: (int done, int total) {
          if (!mounted) return;
          final double p = total <= 0 ? 0 : done / total;
          setState(
            () => _status = l10n(context).backup_status_export_progress(
              _fmt(done),
              (p * 100).toStringAsFixed(0),
              _fmt(total),
            ),
          );
        },
      );
      if (!mounted) return;
      if (result == null) {
        setState(() => _status = l10n(context).backup_export_cancelled);
        return;
      }
      final String dest = describeBackupExportTarget(result.target);
      setState(
        () => _status = l10n(context).backup_status_export_done(
          dest,
          _fmt(result.bytesWritten),
        ),
      );
      _snack(l10n(context).backup_snack_exported(dest));
    } catch (e) {
      final String msg = e is BackupExportException
          ? e.message
          : l10n(context).data_export_partial_failed(e);
      if (mounted) setState(() => _status = msg);
      _snack(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 删除一个已存在的备份文件（需二次确认；不触碰当前保险箱数据）。
  Future<void> _deleteBackup(File file) async {
    if (_busy) return;
    final String name = file.path.split(Platform.pathSeparator).last;
    final String size = _fmt(file.existsSync() ? file.lengthSync() : 0);
    final bool? sure = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(l10n(context).backup_delete_title),
        content: Text(
          l10n(context).backup_delete_content(name, size),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(context).common_cancel),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: DsColors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n(context).backup_delete_action),
          ),
        ],
      ),
    );
    if (sure != true) return;
    if (mounted) setState(() => _busy = true);
    try {
      if (await file.exists()) await SecureErase.eraseFile(file);
      await _refreshList();
      if (!mounted) return;
      setState(() => _status = l10n(context).backup_status_deleted(name));
    } catch (e) {
      if (mounted) {
        setState(() => _status = l10n(context).backup_status_delete_failed(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final int lastBackupAt = ref.watch(
      settingsProvider.select((s) => s.lastBackupAt),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n(context).backup_title)),
      body: ListView(
        padding: const EdgeInsets.all(DsSpace.lg),
        children: [
          // 清数据风险警示：内部备份不是安全网，必须导出到用户可见位置。
          Container(
            key: const ValueKey('backup.clearDataWarning'),
            width: double.infinity,
            padding: const EdgeInsets.all(DsSpace.md),
            decoration: BoxDecoration(
              color: DsColors.dangerSoft,
              border: Border.all(color: DsColors.danger),
              borderRadius: BorderRadius.circular(DsRadius.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: DsColors.danger,
                  size: 20,
                ),
                const SizedBox(width: DsSpace.sm),
                Expanded(
                  child: Text(
                    l10n(context).backup_clear_data_warning,
                    key: const ValueKey('backup.clearDataWarning.text'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: DsColors.text,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: DsSpace.md),
          Text(
            l10n(context).backup_format_description,
            style: TextStyle(
              fontSize: 12.5,
              color: DsColors.textSecondary,
              height: 1.5,
            ),
          ),
          const SizedBox(height: DsSpace.xs),
          Text(
            l10n(context).backup_hardware_hint,
            key: const ValueKey('backup.hardwareHint'),
            style: TextStyle(
              fontSize: 12.5,
              color: DsColors.textSecondary,
              height: 1.5,
            ),
          ),
          const SizedBox(height: DsSpace.xs),
          Text(
            l10n(context).backup_last_backup_at(_lastBackupLabel(lastBackupAt)),
            style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
          ),
          const SizedBox(height: DsSpace.lg),
          DsButton(
            label: l10n(context).backup_create_button,
            icon: Icons.backup_outlined,
            loading: _busy,
            onPressed: _busy ? null : _createBackup,
          ),
          const SizedBox(height: DsSpace.sm),
          DsButton(
            label: l10n(context).backup_export_latest_button,
            icon: Icons.save_alt_outlined,
            tone: DsButtonTone.tonal,
            loading: _busy,
            onPressed: _busy || _backups.isEmpty
                ? null
                : () => _exportBackup(_backups.first),
          ),
          const SizedBox(height: DsSpace.md),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.xs),
              child: Text(
                _status,
                style: TextStyle(
                  fontSize: 12.5,
                  color: DsColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ),
          const SizedBox(height: DsSpace.xl),
          Text(
            l10n(context).backup_list_title,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: DsSpace.sm),
          if (_backups.isEmpty)
            Padding(
              padding: EdgeInsets.all(DsSpace.lg),
              child: Text(
                l10n(context).backup_list_empty,
                style: TextStyle(color: DsColors.textSecondary),
              ),
            )
          else
            for (final File f in _backups)
              Builder(
                builder: (BuildContext _) => ListTile(
                  contentPadding: const EdgeInsets.only(left: 8, right: 0),
                  leading: const Icon(
                    Icons.inventory_2_outlined,
                    color: DsColors.primary,
                  ),
                  title: Text(f.path.split(Platform.pathSeparator).last),
                  subtitle: Text(_fmt(f.existsSync() ? f.lengthSync() : 0)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        style: _compactAction,
                        onPressed: _busy ? null : () => _exportBackup(f),
                        child: Text(l10n(context).backup_action_export),
                      ),
                      TextButton(
                        style: _compactAction,
                        onPressed: _busy ? null : () => _restore(f),
                        child: Text(l10n(context).trash_restore),
                      ),
                      IconButton(
                        tooltip: l10n(context).backup_delete_action,
                        onPressed: _busy ? null : () => _deleteBackup(f),
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: _busy
                              ? DsColors.textTertiary
                              : DsColors.danger,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          const SizedBox(height: DsSpace.lg),
          Text(
            l10n(context).backup_restore_tip,
            style: TextStyle(fontSize: 12.5, color: DsColors.danger),
          ),
        ],
      ),
    );
  }
}

/// 主密码确认弹窗：与全 App 其它秘密输入一致，使用
/// `ImeGuard + SecretField`（掩码、禁联想/学习/自动纠正、禁自动填充采集）。
/// 控制器与焦点由本 State 持有，随弹窗路由真正销毁时释放。
class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog();

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // 保留原 TextField.autofocus 体验：SecretField 未暴露 autofocus，
    // 用 FocusNode 在首帧后显式请求焦点（同 lock_page.dart）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(l10n(context).backup_verify_master_title),
      content: ImeGuard(
        child: SecretField(
          key: const ValueKey('backup.masterPassword'),
          controller: _controller,
          focusNode: _focus,
          hint: l10n(context).backup_verify_master_hint,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => Navigator.of(context).pop(_controller.text),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n(context).common_cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          // 原文「确认」：主 arb common_ok 值为「确定」，复用会破坏测试的逐字
          // 断言；待 lead 裁决（新增 common_confirm 或授权改测试断言）后再迁移。
          child: Text(l10n(context).common_confirm),
        ),
      ],
    );
  }
}
