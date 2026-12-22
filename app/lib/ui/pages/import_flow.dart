import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:async' show unawaited;

import '../../bridge/cbx_core.dart';
import '../../bridge/permission_bridge.dart';
import '../../bridge/saf_bridge.dart';
import '../../data/import_service.dart';
import '../../data/import_progress.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/saf_import.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
import '../../security/app_lock.dart';
import '../../security/security_log.dart';
import '../ds/ds_button.dart';
import '../ds/ds_misc.dart';
import '../theme/ds_tokens.dart';

/// 共享导入管线（B1/B8）：把选择器产物（SAF 目录树 / 照片选择器 / 文件多选）
/// 流式加密入库，回填视频缩略图后写入索引；可选删源（importMoveEnabled，B8 语义：
/// 仅删已入库的源，失败/隔离文件保留；照片选择器 URI 只读时删除失败静默保留）。
/// manifest 校验与隔离逻辑由 [importSafTree] 保持不变。
/// [onImporting] 通知调用方进入/退出导入状态（调用方负责 setState 与 mounted 检查）；
/// [onResult] 展示导入结果；[onError] 展示失败提示。
/// [targetFolderId]（M8）：文件页处于某文件夹时的导入默认目标——仅 file 条目
/// 落入该文件夹，图片/视频不受影响；为空（`''`）时全部落根目录。
Future<void> importPickedEntries({
  required WidgetRef ref,
  required BuildContext context,
  required String source,
  required List<SafEntry> entries,
  required void Function(bool importing) onImporting,
  required Future<void> Function(ImportOutcome out) onResult,
  required void Function(Object error) onError,
  String targetFolderId = '',
}) async {
  final LibraryController lib = ref.read(libraryProvider.notifier);
  final ImportProgressNotifier progress = ref.read(
    importProgressProvider.notifier,
  );
  final int? handle = lib.currentHandle;
  final String? vaultDir = lib.vaultDir;
  if (handle == null || vaultDir == null) return;
  // 自动锁闸门只覆盖真正的读取/解密/写盘临界区；展示结果弹层、询问是否删除原文件
  // 等等待用户交互/系统确认的环节不占用闸门，否则切后台自动锁会被无限期推迟。
  bool lockHeld = false;
  void releaseLock() {
    if (!lockHeld) return;
    lockHeld = false;
    AppLockGuard.end();
  }

  onImporting(true);
  progress.update(
    ImportProgress(phase: ImportPhase.preparing, total: entries.length),
  );
  try {
    AppLockGuard.begin();
    lockHeld = true;
    final ImportService svc = ImportService.fromSettings(
      core: CbxCore.instance(),
      vaultDir: vaultDir,
      handle: handle,
      settings: ref.read(settingsProvider),
    );
    // 每累计若干张或约 0.8 秒提交一次索引：百张批量导入时用户能逐步看到条目，
    // 即使中途被系统回收也不会丢掉此前已加密入库的全部成果。
    final List<Entry> pendingCommit = <Entry>[];
    DateTime lastCommit = DateTime.now();
    bool anyCommitted = false;
    Future<void> commitPending() async {
      if (pendingCommit.isEmpty) return;
      final List<Entry> batch = List<Entry>.of(pendingCommit);
      pendingCommit.clear();
      try {
        // M8 导入默认目标：file 条目在落盘前打上目标文件夹（随本次提交一并写入）。
        await lib.setFolderOfImports(batch, targetFolderId);
        await lib.addImported(batch);
        anyCommitted = true;
        lastCommit = DateTime.now();
      } catch (_) {
        pendingCommit.insertAll(0, batch);
        rethrow;
      }
    }

    // SAF 流式导入——分块读→分块加密，内存 O(块)；进度按文件 + 字节实时上报。
    final ImportOutcome out = await importSafTree(
      service: svc,
      entries: entries,
      readFile: SafBridge.instance.readFile,
      chunks: SafChunkSource(SafBridge.instance),
      onProgressDetail: progress.update,
      onEntry: (Entry entry) async {
        pendingCommit.add(entry);
        if (pendingCommit.length >= 6 ||
            DateTime.now().difference(lastCommit) >=
                const Duration(milliseconds: 800)) {
          await commitPending();
        }
      },
    );
    // C11（Q4）：视频真帧缩略图（loopback 抽帧 → 加密缩略图），在写索引前回填。
    if (out.imported.isNotEmpty) {
      final int videoCount = out.imported
          .where((Entry e) => e.kind == EntryKind.video && e.thumbRef == null)
          .length;
      if (videoCount > 0) {
        progress.update(
          ImportProgress(phase: ImportPhase.thumbnails, total: videoCount),
        );
        await svc.attachVideoThumbnails(
          out.imported,
          onProgress: (int done, int total) {
            progress.update(
              ImportProgress(
                phase: ImportPhase.thumbnails,
                total: total,
                completed: done,
              ),
            );
          },
        );
      }
      progress.update(
        ImportProgress(
          phase: ImportPhase.indexing,
          total: out.imported.length,
          completed: out.imported.length,
        ),
      );
      await commitPending();
      // 已提前入库的视频条目会就地回填 thumbRef；这里把回填结果再次落盘。
      if (anyCommitted) await lib.persistCurrent();
    }
    // 读取/加密/索引全部完成：在展示结果弹层、等待删除确认前释放自动锁闸门。
    releaseLock();
    progress.clear();
    await onResult(out);
    unawaited(
      SecurityLog.append(
        'op_import',
        detail:
            '成功 ${out.imported.length} · 隔离 ${out.quarantined.length} · '
            '失败 ${out.errors.length}',
      ),
    );
    // 入库成功后再询问是否删除原文件；逐项显示删除进度。
    // importMoveEnabled 作为「导入后询问删除原文件」的总开关（默认开）。
    if (out.imported.isNotEmpty &&
        ref.read(settingsProvider).importMoveEnabled &&
        context.mounted) {
      final Set<String> importedPaths = out.imported
          .map((Entry e) => e.relPath)
          .whereType<String>()
          .toSet();
      final List<OriginalFile> originals = <OriginalFile>[
        for (final SafEntry se in entries)
          if (importedPaths.contains(se.path))
            OriginalFile(
              name: se.path,
              uri: se.uri,
              delete: () => SafBridge.instance.deleteDocument(se.uri),
            ),
      ];
      await showOriginalDeleteSheet(context: context, files: originals);
    }
  } catch (e) {
    onError(e);
  } finally {
    progress.clear();
    onImporting(false);
    // 异常/提前结束路径兜底释放；正常路径已释放时为无操作（不重复 end）。
    releaseLock();
  }
}

/// 导入结果弹层（SAF / 照片选择器 / 文件多选共用）：成功/隔离/失败汇总。
Future<void> showImportResultSheet(
  BuildContext context,
  String source,
  ImportOutcome out,
) {
  final String msg = l10n(context).home_import_result_summary(
    out.errors.length,
    out.imported.length,
    out.quarantined.length,
  );
  return showDsSheet<void>(
    context: context,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.all(DsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n(context).home_import_result_title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: DsSpace.md),
          Text(
            l10n(context).home_import_result_source(source),
            style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
          ),
          const SizedBox(height: DsSpace.sm),
          Text(
            msg,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          if (out.quarantined.isNotEmpty) ...[
            const SizedBox(height: DsSpace.sm),
            Text(
              l10n(context).home_import_result_quarantined(
                out.quarantined.join('、'),
              ),
              style: TextStyle(fontSize: 12.5, color: DsColors.danger),
            ),
          ],
          if (out.errors.isNotEmpty) ...[
            const SizedBox(height: DsSpace.xs),
            Text(
              l10n(context).home_import_result_failed(
                out.errors.take(4).join('；'),
              ),
              style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
            ),
          ],
          const SizedBox(height: DsSpace.lg),
          DsButton(
            label: l10n(ctx).home_import_result_ok,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ],
      ),
    ),
  );
}

/// 待清理的原文件：显示名 + 幂等删除动作（返回 true 表示已成功删除）。
class OriginalFile {
  const OriginalFile({required this.name, this.uri, required this.delete});
  final String name;

  /// Android content URI；相册/照片选择器来自 MediaStore，可用系统删除确认批量删除。
  final String? uri;
  final Future<bool> Function() delete;
}

/// 导入完成后询问是否删除原文件；选择删除后在同一弹层里逐项显示进度与结果。
Future<void> showOriginalDeleteSheet({
  required BuildContext context,
  required List<OriginalFile> files,
}) async {
  if (files.isEmpty) return;
  await showDsSheet<void>(
    context: context,
    builder: (BuildContext _) => OriginalDeleteSheet(files: files),
  );
}

/// 原文件清理弹层（询问 → 删除进度 → 结果汇总）。
class OriginalDeleteSheet extends StatefulWidget {
  const OriginalDeleteSheet({super.key, required this.files});
  final List<OriginalFile> files;

  @override
  State<OriginalDeleteSheet> createState() => _OriginalDeleteSheetState();
}

enum _CleanupStage { ask, deleting, done }

class _OriginalDeleteSheetState extends State<OriginalDeleteSheet> {
  _CleanupStage _stage = _CleanupStage.ask;
  int _done = 0;
  int _deleted = 0;
  String? _current;
  final List<String> _failed = <String>[];
  bool _consentCancelled = false;
  bool _consentNotStarted = false;
  bool _legacyStorageDenied = false;

  Future<void> _startDelete() async {
    if (_stage == _CleanupStage.deleting) return;
    setState(() {
      _stage = _CleanupStage.deleting;
      _done = 0;
      _deleted = 0;
      _current = null;
      _failed.clear();
      _consentCancelled = false;
      _consentNotStarted = false;
      _legacyStorageDenied = false;
    });
    // Android 10 及以下删除原文件需要旧版存储读写权限：这里是用户主动点“删除”
    // 才请求，拒绝则如实保留原文件并在结果中提示去权限管理/系统设置开启。
    try {
      final PermissionStatusSnapshot ps = await PermissionBridge.instance
          .status();
      if (ps.legacyStorageApplicable && !ps.legacyStorageGranted) {
        if (mounted) {
          setState(() {
            _current = l10n(context).home_delete_request_permission;
          });
        }
        final bool granted = await PermissionBridge.instance
            .requestLegacyStorage();
        if (!granted) _legacyStorageDenied = true;
      }
    } catch (_) {}
    // Android 11+ 系统删除确认：媒体系 URI（MediaStore 直连 / MediaProvider 文档 /
    // DownloadProvider 的 msf: 文档）先弹系统自己的删除确认框。
    // 三态：已确认删除 / 用户取消（保留，不再绕过系统强删）/ 请求未能发起（回落直接删除）。
    // 其余 SAF 文档没有系统删除确认 API，直接走写授权删除（deleteDocument），
    // 失败时在结果里如实提示手动删除。
    final Map<String, bool> consentDeleted = <String, bool>{};
    final Set<String> consentKept = <String>{};
    final List<String> mediaUris = <String>[
      for (final OriginalFile f in widget.files)
        if (f.uri != null && isMediaConsentDeleteUri(f.uri!)) f.uri!,
    ];
    if (mediaUris.isNotEmpty) {
      if (mounted) {
        setState(() {
          _current = l10n(context).home_delete_waiting_consent;
        });
      }
      final DeleteConsentResult res = await SafBridge.instance
          .deleteMediaWithConsent(mediaUris);
      if (mounted) setState(() => _current = null);
      switch (res.status) {
        case DeleteConsentStatus.approved:
          for (final String u in res.approved) {
            consentDeleted[u] = true;
          }
        case DeleteConsentStatus.cancelled:
          // 用户已在系统确认框选择保留：尊重选择，不再尝试直接删除。
          _consentCancelled = true;
          for (final String u in mediaUris) {
            if (!res.approved.contains(u)) consentKept.add(u);
          }
        case DeleteConsentStatus.unavailable:
          // 系统删除确认根本没能发起：继续走来源自身的直接删除并如实报告。
          _consentNotStarted = true;
      }
    }
    for (int i = 0; i < widget.files.length; i++) {
      if (!mounted) return;
      final OriginalFile f = widget.files[i];
      setState(() => _current = f.name);
      bool ok = false;
      final String? uri = f.uri;
      if (uri != null && consentDeleted.containsKey(uri)) {
        ok = true;
      } else if (uri != null && consentKept.contains(uri)) {
        ok = false;
      } else {
        try {
          ok = await f.delete();
        } catch (_) {
          ok = false;
        }
      }
      if (!mounted) return;
      setState(() {
        _done = i + 1;
        _current = null;
        if (ok) {
          _deleted++;
        } else {
          _failed.add(f.name);
        }
      });
      // 本机文件删除是同步调用：留出一帧让进度条真实可见（大批量时不做人为拖慢）。
      if (i + 1 < widget.files.length && widget.files.length <= 80) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
    }
    if (!mounted) return;
    unawaited(
      SecurityLog.append(
        'op_delete_original',
        detail: '删除原文件 $_deleted 个，未删除 ${_failed.length} 个',
      ),
    );
    setState(() => _stage = _CleanupStage.done);
  }

  @override
  Widget build(BuildContext context) {
    final int total = widget.files.length;
    // 删除进行中不允许返回/点遮罩关闭，避免进度中断与结果丢失。
    return PopScope(
      canPop: _stage != _CleanupStage.deleting,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.xxl,
          DsSpace.xl,
          DsSpace.xxl,
          DsSpace.xl,
        ),
        child: switch (_stage) {
          _CleanupStage.ask => _buildAsk(total),
          _CleanupStage.deleting => _buildDeleting(total),
          _CleanupStage.done => _buildDone(total),
        },
      ),
    );
  }

  Widget _buildAsk(int total) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: DsColors.primarySoft,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.drive_file_move_outline,
            color: DsColors.primary,
            size: 28,
          ),
        ),
        const SizedBox(height: DsSpace.lg),
        Text(
          l10n(context).home_delete_title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).home_delete_ask(total),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.55,
            color: DsColors.textSecondary,
          ),
        ),
        const SizedBox(height: DsSpace.xl),
        DsButton(
          label: l10n(context).home_delete_keep,
          icon: Icons.copy_all_outlined,
          tone: DsButtonTone.tonal,
          onPressed: () => Navigator.of(context).pop(),
        ),
        const SizedBox(height: DsSpace.sm),
        DsButton(
          label: l10n(context).home_delete_remove(total),
          icon: Icons.delete_outline_rounded,
          tone: DsButtonTone.danger,
          onPressed: _startDelete,
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).home_delete_consent_note,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
        ),
      ],
    );
  }

  Widget _buildDeleting(int total) {
    final double value = total == 0 ? 1 : _done / total;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n(context).home_delete_in_progress,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.lg),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: value, minHeight: 10),
        ),
        const SizedBox(height: DsSpace.md),
        Text(
          l10n(context).home_delete_progress(_done, total),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: DsSpace.xs),
        SizedBox(
          height: 20,
          child: Text(
            _current ?? '',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
          ),
        ),
      ],
    );
  }

  Widget _buildDone(int total) {
    final bool allOk = _failed.isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          allOk ? Icons.check_circle_rounded : Icons.info_rounded,
          size: 48,
          color: allOk ? DsColors.success : DsColors.warning,
        ),
        const SizedBox(height: DsSpace.md),
        Text(
          allOk
              ? l10n(context).home_delete_done_all(_deleted)
              : l10n(context).home_delete_result_title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          allOk
              ? l10n(context).home_delete_summary_ok(total)
              : l10n(context).home_delete_summary_partial(
                  _deleted,
                  _failed.length,
                ),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.5,
            color: DsColors.textSecondary,
          ),
        ),
        if (_failed.isNotEmpty) ...[
          const SizedBox(height: DsSpace.md),
          Text(
            l10n(context).home_delete_failed_list(
              _failed.length > 4
                  ? '${_failed.take(4).join('、')} ${l10n(context).home_delete_failed_more}'
                  : _failed.take(4).join('、'),
            ),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: DsColors.textSecondary),
          ),
          const SizedBox(height: DsSpace.xs),
          Text(
            _legacyStorageDenied
                ? l10n(context).home_delete_hint_legacy_denied
                : _consentCancelled && _consentNotStarted
                ? l10n(context).home_delete_hint_consent_both
                : _consentCancelled
                ? l10n(context).home_delete_hint_consent_cancelled
                : _consentNotStarted
                ? l10n(context).home_delete_hint_consent_not_started
                : l10n(context).home_delete_hint_generic,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11.5,
              height: 1.45,
              color: DsColors.textTertiary,
            ),
          ),
        ],
        const SizedBox(height: DsSpace.xl),
        DsButton(
          label: l10n(context).common_done,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
