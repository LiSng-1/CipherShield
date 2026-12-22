import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/cbx_core.dart';
import '../../data/image_editor_ops.dart';
import '../../data/import_service.dart';
import '../../data/library_controller.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
import '../../security/app_lock.dart';
import '../theme/ds_tokens.dart';
import '../widgets/ds_snack_bar.dart';

/// 打开内置图片编辑器。传入查看器已解密的明文，编辑过程中不产生额外明文文件。
/// 返回值是保存成功的新条目（原图保持不变，另存为加密副本）。
Future<Entry?> openImageEditor(
  BuildContext context, {
  required Entry entry,
  required Uint8List bytes,
}) {
  return Navigator.of(context).push<Entry>(
    MaterialPageRoute<Entry>(
      builder: (_) => ImageEditorPage(entry: entry, originalBytes: bytes),
    ),
  );
}

enum _EditorTool { adjust, filter, crop, draw, transform }

class _EditorSnapshot {
  const _EditorSnapshot({
    required this.previewBytes,
    required this.width,
    required this.height,
    required this.ops,
    required this.adjustments,
    required this.filter,
  });

  final Uint8List previewBytes;
  final int width;
  final int height;
  final List<ImageEditOp> ops;
  final ImageAdjustments adjustments;
  final ImageFilterPreset filter;
}

class ImageEditorPage extends ConsumerStatefulWidget {
  const ImageEditorPage({
    super.key,
    required this.entry,
    required this.originalBytes,
  });

  final Entry entry;
  final Uint8List originalBytes;

  @override
  ConsumerState<ImageEditorPage> createState() => _ImageEditorPageState();
}

class _ImageEditorPageState extends ConsumerState<ImageEditorPage> {
  static const int _previewMaxDimension = kEditorPreviewMaxDimension;
  static const List<int> _brushColors = <int>[
    0xFFFFFFFF,
    0xFFFF453A,
    0xFFFF9F0A,
    0xFFFFD60A,
    0xFF30D158,
    0xFF0A84FF,
    0xFF111111,
  ];
  static const List<double> _brushSizes = <double>[0.008, 0.016, 0.028];

  final List<_EditorSnapshot> _history = <_EditorSnapshot>[];
  int _historyIndex = -1;
  _EditorTool _tool = _EditorTool.adjust;
  ImageAdjustments _adjust = const ImageAdjustments();
  ImageFilterPreset _filter = ImageFilterPreset.original;

  Uint8List? _previewBytes;
  int _previewWidth = 0;
  int _previewHeight = 0;
  bool _loading = true;
  bool _rendering = false;
  int _renderToken = 0;
  String? _fatalError;

  bool _saving = false;
  String _saveStage = '';

  // 裁剪状态（相对当前预览图的归一化矩形）。
  double _cropL = 0, _cropT = 0, _cropR = 1, _cropB = 1;
  double _cropAspect = 0; // 0 = 自由；其余为像素宽高比
  String? _cropDragHandle;
  Offset? _cropDragStartPos;
  EditRect? _cropDragStartRect;

  // 涂鸦状态。
  int _brushColor = _brushColors[1];
  double _brushWidth = _brushSizes[1];
  List<EditPoint> _liveStroke = <EditPoint>[];

  _EditorSnapshot get _currentSnapshot => _history[_historyIndex];
  bool get _canUndo => _historyIndex > 0 && !_saving;
  bool get _canRedo =>
      _historyIndex >= 0 && _historyIndex < _history.length - 1 && !_saving;
  bool get _isDirty =>
      _historyIndex > 0 ||
      (_history.isNotEmpty && _history[_historyIndex].ops.isNotEmpty);

  @override
  void initState() {
    super.initState();
    unawaited(_loadInitialPreview());
  }

  Future<void> _loadInitialPreview() async {
    setState(() {
      _loading = true;
      _fatalError = null;
    });
    try {
      final Uint8List bytes = widget.originalBytes;
      final RenderedImage rendered = await renderEditorPreviewInBackground(
        bytes,
        maxDimension: _previewMaxDimension,
      );
      if (!mounted) return;
      setState(() {
        _previewBytes = rendered.bytes;
        _previewWidth = rendered.width;
        _previewHeight = rendered.height;
        _history
          ..clear()
          ..add(
            _EditorSnapshot(
              previewBytes: rendered.bytes,
              width: rendered.width,
              height: rendered.height,
              ops: const <ImageEditOp>[],
              adjustments: const ImageAdjustments(),
              filter: ImageFilterPreset.original,
            ),
          );
        _historyIndex = 0;
        _loading = false;
        _rendering = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // FormatException 的 message 已由数据层本地化，直接展示（去掉
        // toString() 的 "FormatException: " 前缀）；其余异常走包装模板。
        _fatalError = e is FormatException
            ? e.message.toString()
            : l10n(context).viewer_editor_open_error(e.toString());
      });
    }
  }

  void _showError(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(buildDsSnackBar(message: text));
  }

  void _setTool(_EditorTool tool) {
    if (_saving || _rendering || _loading) return;
    setState(() {
      _tool = tool;
      _liveStroke = <EditPoint>[];
      if (tool == _EditorTool.crop) {
        _cropL = 0;
        _cropT = 0;
        _cropR = 1;
        _cropB = 1;
        _cropAspect = 0;
        _cropDragHandle = null;
      }
    });
  }

  void _commitSnapshot({
    required Uint8List previewBytes,
    required int width,
    required int height,
    required List<ImageEditOp> ops,
  }) {
    final _EditorSnapshot snap = _EditorSnapshot(
      previewBytes: previewBytes,
      width: width,
      height: height,
      ops: List<ImageEditOp>.unmodifiable(ops),
      adjustments: _adjust,
      filter: _filter,
    );
    if (_historyIndex < _history.length - 1) {
      _history.removeRange(_historyIndex + 1, _history.length);
    }
    _history.add(snap);
    _historyIndex = _history.length - 1;
  }

  void _rememberAdjustmentChange() {
    if (_loading || _saving) return;
    final _EditorSnapshot last = _currentSnapshot;
    final ImageAdjustments a = last.adjustments;
    if (a.brightness == _adjust.brightness &&
        a.contrast == _adjust.contrast &&
        a.saturation == _adjust.saturation &&
        a.warmth == _adjust.warmth &&
        last.filter == _filter) {
      return;
    }
    if (_historyIndex < _history.length - 1) {
      _history.removeRange(_historyIndex + 1, _history.length);
    }
    setState(() {
      _history.add(
        _EditorSnapshot(
          previewBytes: last.previewBytes,
          width: last.width,
          height: last.height,
          ops: last.ops,
          adjustments: _adjust,
          filter: _filter,
        ),
      );
      _historyIndex = _history.length - 1;
    });
  }

  void _undo() {
    if (!_canUndo || _rendering) return;
    _restoreHistory(_historyIndex - 1);
  }

  void _redo() {
    if (!_canRedo || _rendering) return;
    _restoreHistory(_historyIndex + 1);
  }

  void _restoreHistory(int index) {
    final _EditorSnapshot snap = _history[index];
    setState(() {
      _historyIndex = index;
      _previewBytes = snap.previewBytes;
      _previewWidth = snap.width;
      _previewHeight = snap.height;
      _adjust = snap.adjustments;
      _filter = snap.filter;
      _liveStroke = <EditPoint>[];
      _cropL = 0;
      _cropT = 0;
      _cropR = 1;
      _cropB = 1;
      _cropAspect = 0;
      _croppedModeReset();
    });
  }

  void _croppedModeReset() {
    if (_tool == _EditorTool.crop) _tool = _EditorTool.adjust;
  }

  Future<void> _applyOp(ImageEditOp op) async {
    if (_rendering || _saving || _loading || _previewBytes == null) return;
    final int token = ++_renderToken;
    final Uint8List base = _previewBytes!;
    final List<ImageEditOp> nextOps = <ImageEditOp>[..._ops(), op];
    setState(() => _rendering = true);
    try {
      final RenderedImage rendered = await renderEditorPreviewInBackground(
        base,
        ops: <ImageEditOp>[op],
        maxDimension: _previewMaxDimension,
      );
      if (!mounted || token != _renderToken) return;
      setState(() {
        _commitSnapshot(
          previewBytes: rendered.bytes,
          width: rendered.width,
          height: rendered.height,
          ops: nextOps,
        );
        _previewBytes = rendered.bytes;
        _previewWidth = rendered.width;
        _previewHeight = rendered.height;
        _tool = _EditorTool.adjust;
        _cropL = 0;
        _cropT = 0;
        _cropR = 1;
        _cropB = 1;
        _cropAspect = 0;
        _rendering = false;
      });
    } catch (e) {
      if (!mounted || token != _renderToken) return;
      setState(() => _rendering = false);
      _showError(l10n(context).viewer_editor_process_error(e.toString()));
    }
  }

  List<ImageEditOp> _ops() => _currentSnapshot.ops;

  Future<void> _rotate(int quarterTurns) =>
      _applyOp(ImageEditOp.rotate(quarterTurns));

  Future<void> _flip({required bool horizontal}) =>
      _applyOp(ImageEditOp.flip(horizontal: horizontal));

  // ------------------------------ 裁剪 ------------------------------

  void _setCropAspect(double aspect) {
    setState(() {
      _cropAspect = aspect;
      if (aspect <= 0) return;
      final double ratio = aspect * _previewHeight / _previewWidth;
      double w = 0.88;
      double h = w / ratio;
      if (h > 0.88) {
        h = 0.88;
        w = h * ratio;
      }
      _cropL = (1 - w) / 2;
      _cropR = (1 + w) / 2;
      _cropT = (1 - h) / 2;
      _cropB = (1 + h) / 2;
    });
  }

  String? _hitCropHandle(Offset p, Size size) {
    final double l = _cropL * size.width;
    final double t = _cropT * size.height;
    final double r = _cropR * size.width;
    final double b = _cropB * size.height;
    final Map<String, Offset> handles = <String, Offset>{
      'tl': Offset(l, t),
      'tr': Offset(r, t),
      'bl': Offset(l, b),
      'br': Offset(r, b),
    };
    String? best;
    double bestD = 34;
    for (final MapEntry<String, Offset> e in handles.entries) {
      final double d = (e.value - p).distance;
      if (d < bestD) {
        bestD = d;
        best = e.key;
      }
    }
    if (best != null) return best;
    if (Rect.fromLTRB(l, t, r, b).contains(p)) return 'move';
    return null;
  }

  void _onCropPanStart(DragStartDetails d, Size size) {
    if (_rendering) return;
    final String? hit = _hitCropHandle(d.localPosition, size);
    if (hit == null) return;
    _cropDragHandle = hit;
    _cropDragStartPos = d.localPosition;
    _cropDragStartRect = EditRect(_cropL, _cropT, _cropR, _cropB);
  }

  void _onCropPanUpdate(DragUpdateDetails d, Size size) {
    final String? handle = _cropDragHandle;
    final Offset? startPos = _cropDragStartPos;
    final EditRect? start = _cropDragStartRect;
    if (handle == null || startPos == null || start == null) return;
    final double dx = (d.localPosition.dx - startPos.dx) / size.width;
    final double dy = (d.localPosition.dy - startPos.dy) / size.height;
    final double minW = math.min(0.08, 48 / size.width);
    final double minH = math.min(0.08, 48 / size.height);
    double l = start.left, t = start.top, r = start.right, b = start.bottom;

    if (handle == 'move') {
      final double w = start.width, h = start.height;
      l = (start.left + dx).clamp(0.0, 1.0 - w);
      t = (start.top + dy).clamp(0.0, 1.0 - h);
      r = l + w;
      b = t + h;
    } else if (_cropAspect > 0) {
      final double ratio = _cropAspect * _previewHeight / _previewWidth;
      final bool useX = dx.abs() >= (dy * ratio).abs();
      switch (handle) {
        case 'br':
          final double maxW = math.min(1 - start.left, (1 - start.top) * ratio);
          final double mw = math.min(minW, maxW * 0.5);
          final double desired = useX
              ? start.right + dx - start.left
              : (start.bottom + dy - start.top) * ratio;
          final double w = desired.clamp(mw, maxW);
          l = start.left;
          t = start.top;
          r = l + w;
          b = t + w / ratio;
        case 'tl':
          final double maxW = math.min(start.right, start.bottom * ratio);
          final double mw = math.min(minW, maxW * 0.5);
          final double desired = useX
              ? start.right - (start.left + dx)
              : (start.bottom - (start.top + dy)) * ratio;
          final double w = desired.clamp(mw, maxW);
          r = start.right;
          b = start.bottom;
          l = r - w;
          t = b - w / ratio;
        case 'tr':
          final double maxW = math.min(1 - start.left, start.bottom * ratio);
          final double mw = math.min(minW, maxW * 0.5);
          final double desired = useX
              ? start.right + dx - start.left
              : (start.bottom - (start.top + dy)) * ratio;
          final double w = desired.clamp(mw, maxW);
          l = start.left;
          b = start.bottom;
          r = l + w;
          t = b - w / ratio;
        case 'bl':
          final double maxW = math.min(start.right, (1 - start.top) * ratio);
          final double mw = math.min(minW, maxW * 0.5);
          final double desired = useX
              ? start.right - (start.left + dx)
              : (start.bottom + dy - start.top) * ratio;
          final double w = desired.clamp(mw, maxW);
          r = start.right;
          t = start.top;
          l = r - w;
          b = t + w / ratio;
      }
    } else {
      switch (handle) {
        case 'tl':
          l = (start.left + dx).clamp(0.0, start.right - minW);
          t = (start.top + dy).clamp(0.0, start.bottom - minH);
        case 'tr':
          r = (start.right + dx).clamp(start.left + minW, 1.0);
          t = (start.top + dy).clamp(0.0, start.bottom - minH);
        case 'bl':
          l = (start.left + dx).clamp(0.0, start.right - minW);
          b = (start.bottom + dy).clamp(start.top + minH, 1.0);
        case 'br':
          r = (start.right + dx).clamp(start.left + minW, 1.0);
          b = (start.bottom + dy).clamp(start.top + minH, 1.0);
      }
    }
    setState(() {
      _cropL = l;
      _cropT = t;
      _cropR = r;
      _cropB = b;
    });
  }

  void _onCropPanEnd(DragEndDetails d) {
    _cropDragHandle = null;
    _cropDragStartPos = null;
    _cropDragStartRect = null;
  }

  void _cancelCrop() {
    setState(() {
      _cropL = 0;
      _cropT = 0;
      _cropR = 1;
      _cropB = 1;
      _cropAspect = 0;
      _tool = _EditorTool.adjust;
    });
  }

  void _confirmCrop() {
    if (_cropR - _cropL >= 0.999 && _cropB - _cropT >= 0.999) {
      _cancelCrop();
      return;
    }
    unawaited(
      _applyOp(ImageEditOp.crop(EditRect(_cropL, _cropT, _cropR, _cropB))),
    );
  }

  // ------------------------------ 涂鸦 ------------------------------

  void _onDrawStart(DragStartDetails d, Size size) {
    if (_rendering) return;
    setState(() {
      _liveStroke = <EditPoint>[
        EditPoint(
          (d.localPosition.dx / size.width).clamp(0.0, 1.0),
          (d.localPosition.dy / size.height).clamp(0.0, 1.0),
        ),
      ];
    });
  }

  void _onDrawUpdate(DragUpdateDetails d, Size size) {
    if (_rendering || _liveStroke.isEmpty) return;
    final EditPoint next = EditPoint(
      (d.localPosition.dx / size.width).clamp(0.0, 1.0),
      (d.localPosition.dy / size.height).clamp(0.0, 1.0),
    );
    final EditPoint last = _liveStroke.last;
    final double dx = (next.x - last.x) * _previewWidth;
    final double dy = (next.y - last.y) * _previewHeight;
    if (dx * dx + dy * dy < 4) return; // 2px 内合并，限制点数。
    setState(() => _liveStroke = <EditPoint>[..._liveStroke, next]);
  }

  void _onDrawEnd(DragEndDetails d) {
    if (_liveStroke.isEmpty) return;
    final List<EditPoint> points = List<EditPoint>.unmodifiable(_liveStroke);
    setState(() => _liveStroke = <EditPoint>[]);
    unawaited(
      _applyOp(
        ImageEditOp.stroke(
          points: points,
          colorArgb: _brushColor,
          strokeWidth: _brushWidth,
        ),
      ),
    );
  }

  // ------------------------------ 保存 ------------------------------

  Future<void> _confirmDiscard() async {
    if (!_isDirty) {
      Navigator.of(context).pop();
      return;
    }
    final bool? discard = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(l10n(context).viewer_editor_discard_title),
        content: Text(l10n(context).viewer_editor_discard_message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n(context).viewer_editor_continue_editing),
          ),
          TextButton(
            key: const ValueKey<String>('editor.discard.confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n(context).viewer_editor_discard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  Future<void> _save() async {
    if (_saving || _rendering || _loading || _previewBytes == null) return;
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final int? handle = lib.currentHandle;
    final String? vaultDir = lib.vaultDir;
    if (handle == null || vaultDir == null) {
      _showError(l10n(context).viewer_editor_save_locked);
      return;
    }
    final String sourceName = widget.entry.fileName;
    final bool encodeJpeg =
        sourceName.toLowerCase().endsWith('.jpg') ||
        sourceName.toLowerCase().endsWith('.jpeg');
    final List<ImageEditOp> ops = List<ImageEditOp>.of(_ops());
    final ImageAdjustments adjustments = _adjust;
    final ImageFilterPreset filter = _filter;
    final Uint8List original = widget.originalBytes;
    // 保存前按文件头像素总数预检：超限直接提示，不进入渲染/加密写入流程。
    final String? limitError = editorSaveLimitError(original);
    if (limitError != null) {
      _showError(l10n(context).viewer_editor_save_error(limitError));
      return;
    }
    AppLockGuard.begin();
    setState(() {
      _saving = true;
      _saveStage = l10n(context).viewer_editor_stage_render;
    });
    Entry? saved;
    try {
      final RenderedImage rendered = await renderEditedImageInBackground(
        original,
        ops: ops,
        adjustments: adjustments,
        filter: filter,
        encodeJpeg: encodeJpeg,
      );
      if (!mounted) return;
      if (lib.currentHandle != handle) {
        // 保存中途保险箱被锁：直接提示并留在编辑器（不抛 StateError，
        // 避免 toString() 的 "Bad state: " 前缀进入用户可见文案）。
        setState(() {
          _saving = false;
          _saveStage = '';
        });
        _showError(l10n(context).viewer_editor_save_interrupted);
        return;
      }
      setState(() => _saveStage = l10n(context).viewer_editor_stage_encrypt);
      final ImportService svc = ImportService.fromSettings(
        core: CbxCore.instance(),
        vaultDir: vaultDir,
        handle: handle,
        settings: ref.read(settingsProvider),
      );
      final String editedName = _editedFileName(sourceName, encodeJpeg);
      final Entry copy = await svc.importImageBytesAsync(
        editedName,
        rendered.bytes,
      );
      // 编辑副本继承原图分类/收藏/相簿归属，仍作为独立加密对象保留原图。
      copy
        ..favorite = widget.entry.favorite
        ..note = widget.entry.note
        ..albumIds = List<String>.of(widget.entry.albumIds);
      await lib.addImported(<Entry>[copy]);
      saved = copy;
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _saveStage = '';
        });
        _showError(l10n(context).viewer_editor_save_error(e.toString()));
      }
    } finally {
      AppLockGuard.end();
    }
    if (saved != null && mounted) {
      Navigator.of(context).pop(saved);
    }
  }

  String _editedFileName(String sourceName, bool encodeJpeg) {
    final int dot = sourceName.lastIndexOf('.');
    String stem = dot > 0 ? sourceName.substring(0, dot) : sourceName;
    stem = stem.replaceFirst(RegExp(r'_edited(?:_\d+)?$'), '');
    final String ext = encodeJpeg ? '.jpg' : '.png';
    final String base = '${stem}_edited$ext';
    final Set<String> existing = ref
        .read(libraryProvider)
        .entries
        .map((Entry e) => e.fileName)
        .toSet();
    if (!existing.contains(base)) return base;
    for (int i = 2; i < 10000; i++) {
      final String name = '${stem}_edited_$i$ext';
      if (!existing.contains(name)) return name;
    }
    return '${stem}_edited_${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  // ------------------------------ UI ------------------------------

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDirty && !_saving,
      onPopInvokedWithResult: (bool didPop, Object? _) {
        if (!didPop && !_saving && !_rendering) unawaited(_confirmDiscard());
      },
      child: Scaffold(
        backgroundColor: DsColors.bg,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              Column(
                children: <Widget>[
                  _buildTopBar(),
                  Expanded(child: _buildCanvas()),
                  _buildToolTabs(),
                  _buildToolPanel(),
                ],
              ),
              if (_saving)
                Positioned.fill(child: _SavingOverlay(stage: _saveStage)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      height: 58,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: DsColors.surface,
        border: Border(bottom: BorderSide(color: DsColors.outline)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            key: const ValueKey<String>('editor.back'),
            tooltip: l10n(context).viewer_editor_back,
            onPressed: _saving
                ? null
                : () {
                    if (_isDirty) {
                      unawaited(_confirmDiscard());
                    } else {
                      Navigator.of(context).pop();
                    }
                  },
            icon: const Icon(Icons.close_rounded),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  l10n(context).viewer_edit_image,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  widget.entry.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: DsColors.textSecondary),
                ),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey<String>('editor.undo'),
            tooltip: l10n(context).viewer_editor_undo,
            onPressed: _canUndo && !_rendering ? _undo : null,
            icon: const Icon(Icons.undo_rounded),
          ),
          IconButton(
            key: const ValueKey<String>('editor.redo'),
            tooltip: l10n(context).viewer_editor_redo,
            onPressed: _canRedo && !_rendering ? _redo : null,
            icon: const Icon(Icons.redo_rounded),
          ),
          const SizedBox(width: 4),
          FilledButton(
            key: const ValueKey<String>('editor.save'),
            onPressed: _loading || _rendering || _saving ? null : _save,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              minimumSize: const Size(64, 40),
            ),
            child: Text(l10n(context).viewer_editor_save),
          ),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  Widget _buildCanvas() {
    if (_loading) {
      return const ColoredBox(
        color: Color(0xFF0B0C0E),
        child: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }
    if (_fatalError != null || _previewBytes == null) {
      return ColoredBox(
        color: const Color(0xFF0B0C0E),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(DsSpace.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white70,
                  size: 46,
                ),
                const SizedBox(height: DsSpace.md),
                Text(
                  _fatalError ?? l10n(context).viewer_editor_unavailable,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70, height: 1.5),
                ),
                const SizedBox(height: DsSpace.lg),
                OutlinedButton(
                  onPressed: _loadInitialPreview,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white38),
                  ),
                  child: Text(l10n(context).viewer_editor_retry),
                ),
              ],
            ),
          ),
        ),
      );
    }
    final List<double> matrix = buildEditorColorMatrix(_adjust, _filter);
    final Widget image = ColorFiltered(
      colorFilter: ColorFilter.matrix(matrix),
      child: Image.memory(
        _previewBytes!,
        key: const ValueKey<String>('editor.image'),
        gaplessPlayback: true,
        fit: BoxFit.fill,
        filterQuality: FilterQuality.medium,
      ),
    );
    return ColoredBox(
      color: const Color(0xFF0B0C0E),
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.md),
        child: Center(
          child: AspectRatio(
            aspectRatio: _previewWidth / _previewHeight,
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final Size size = Size(
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                return ClipRect(
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      if (_tool == _EditorTool.crop)
                        GestureDetector(
                          key: const ValueKey<String>('editor.crop.canvas'),
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (DragStartDetails d) =>
                              _onCropPanStart(d, size),
                          onPanUpdate: (DragUpdateDetails d) =>
                              _onCropPanUpdate(d, size),
                          onPanEnd: _onCropPanEnd,
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              IgnorePointer(child: image),
                              CustomPaint(
                                painter: _CropOverlayPainter(
                                  crop: Rect.fromLTRB(
                                    _cropL * size.width,
                                    _cropT * size.height,
                                    _cropR * size.width,
                                    _cropB * size.height,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (_tool == _EditorTool.draw)
                        GestureDetector(
                          key: const ValueKey<String>('editor.draw.canvas'),
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (DragStartDetails d) =>
                              _onDrawStart(d, size),
                          onPanUpdate: (DragUpdateDetails d) =>
                              _onDrawUpdate(d, size),
                          onPanEnd: _onDrawEnd,
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              IgnorePointer(child: image),
                              CustomPaint(
                                painter: _LiveStrokePainter(
                                  points: _liveStroke,
                                  colorArgb: _brushColor,
                                  strokeWidth: _brushWidth,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        image,
                      if (_rendering)
                        const Positioned.fill(
                          child: ColoredBox(
                            color: Color(0x66000000),
                            child: Center(
                              child: SizedBox(
                                width: 30,
                                height: 30,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 3,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildToolTabs() {
    final strings = l10n(context);
    final List<(_EditorTool, IconData, String)> tabs =
        <(_EditorTool, IconData, String)>[
          (_EditorTool.adjust, Icons.tune_rounded, strings.viewer_editor_tool_adjust),
          (
            _EditorTool.filter,
            Icons.auto_awesome_outlined,
            strings.viewer_editor_tool_filter,
          ),
          (_EditorTool.crop, Icons.crop_rounded, strings.viewer_editor_tool_crop),
          (_EditorTool.draw, Icons.brush_rounded, strings.viewer_editor_tool_draw),
          (
            _EditorTool.transform,
            Icons.rotate_right_rounded,
            strings.viewer_editor_tool_transform,
          ),
        ];
    return Container(
      height: 58,
      decoration: BoxDecoration(
        color: DsColors.surface,
        border: Border(top: BorderSide(color: DsColors.outline)),
      ),
      child: Row(
        children: <Widget>[
          for (final (_EditorTool tool, IconData icon, String label) in tabs)
            Expanded(
              child: InkWell(
                key: ValueKey<String>('editor.tool.${tool.name}'),
                onTap: _loading || _saving || _rendering
                    ? null
                    : () => _setTool(tool),
                child: TickerMode(
                  enabled: false,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Icon(
                        icon,
                        size: 21,
                        color: _tool == tool
                            ? DsColors.primary
                            : DsColors.textSecondary,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: _tool == tool
                              ? FontWeight.w800
                              : FontWeight.w500,
                          color: _tool == tool
                              ? DsColors.primary
                              : DsColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildToolPanel() {
    return Container(
      height: 232,
      width: double.infinity,
      decoration: BoxDecoration(
        color: DsColors.surface,
        border: Border(top: BorderSide(color: DsColors.outline)),
      ),
      padding: const EdgeInsets.fromLTRB(
        DsSpace.md,
        DsSpace.sm,
        DsSpace.md,
        DsSpace.sm,
      ),
      child: switch (_tool) {
        _EditorTool.adjust => _buildAdjustPanel(),
        _EditorTool.filter => _buildFilterPanel(),
        _EditorTool.crop => _buildCropPanel(),
        _EditorTool.draw => _buildDrawPanel(),
        _EditorTool.transform => _buildTransformPanel(),
      },
    );
  }

  Widget _buildAdjustPanel() {
    Widget slider(
      String keyName,
      String label,
      double value,
      ValueChanged<double> onChanged,
      IconData icon,
    ) {
      final int shown = value.round();
      return SizedBox(
        height: 43,
        child: Row(
          children: <Widget>[
            Icon(icon, size: 18, color: DsColors.textSecondary),
            const SizedBox(width: 6),
            SizedBox(
              width: 38,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Slider(
                key: ValueKey<String>('editor.adjust.$keyName'),
                value: value,
                min: -100,
                max: 100,
                divisions: 200,
                onChanged: _rendering || _saving
                    ? null
                    : (double v) {
                        setState(() => onChanged(v));
                      },
                onChangeEnd: (double _) => _rememberAdjustmentChange(),
              ),
            ),
            SizedBox(
              width: 32,
              child: Text(
                shown > 0 ? '+$shown' : '$shown',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 11.5,
                  color: shown == 0 ? DsColors.textTertiary : DsColors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              l10n(context).viewer_editor_color_adjust,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            TextButton(
              key: const ValueKey<String>('editor.adjust.reset'),
              onPressed: _adjust.isNeutral || _rendering || _saving
                  ? null
                  : () {
                      setState(() => _adjust = const ImageAdjustments());
                      _rememberAdjustmentChange();
                    },
              child: Text(l10n(context).viewer_editor_adjust_reset),
            ),
          ],
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            physics: const ClampingScrollPhysics(),
            children: <Widget>[
              slider(
                'brightness',
                l10n(context).viewer_editor_adjust_brightness,
                _adjust.brightness,
                (double v) => _adjust = _adjust.copyWith(brightness: v),
                Icons.wb_sunny_outlined,
              ),
              slider(
                'contrast',
                l10n(context).viewer_editor_adjust_contrast,
                _adjust.contrast,
                (double v) => _adjust = _adjust.copyWith(contrast: v),
                Icons.contrast_rounded,
              ),
              slider(
                'saturation',
                l10n(context).viewer_editor_adjust_saturation,
                _adjust.saturation,
                (double v) => _adjust = _adjust.copyWith(saturation: v),
                Icons.water_drop_outlined,
              ),
              slider(
                'warmth',
                l10n(context).viewer_editor_adjust_warmth,
                _adjust.warmth,
                (double v) => _adjust = _adjust.copyWith(warmth: v),
                Icons.thermostat_rounded,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFilterPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          l10n(context).viewer_editor_tool_filter,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: DsSpace.sm),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ImageFilterPreset.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: DsSpace.md),
            itemBuilder: (BuildContext context, int i) {
              final ImageFilterPreset preset = ImageFilterPreset.values[i];
              final bool selected = _filter == preset;
              return InkWell(
                key: ValueKey<String>('editor.filter.${preset.name}'),
                borderRadius: BorderRadius.circular(14),
                onTap: _saving || _rendering
                    ? null
                    : () {
                        setState(() => _filter = preset);
                        _rememberAdjustmentChange();
                      },
                child: SizedBox(
                  width: 64,
                  child: Column(
                    children: <Widget>[
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? DsColors.primary
                                : DsColors.outline,
                            width: selected ? 3 : 1,
                          ),
                        ),
                        padding: const EdgeInsets.all(3),
                        child: ClipOval(
                          child: ColorFiltered(
                            colorFilter: ColorFilter.matrix(
                              filterMatrix(preset),
                            ),
                            child: Image.memory(
                              _previewBytes!,
                              fit: BoxFit.cover,
                              cacheWidth: 160,
                              gaplessPlayback: true,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        preset.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w800
                              : FontWeight.w500,
                          color: selected
                              ? DsColors.primary
                              : DsColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _choicePill({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Key? key,
  }) {
    return Material(
      key: key,
      color: selected ? DsColors.primary : DsColors.surfaceAlt,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : DsColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCropPanel() {
    final strings = l10n(context);
    final List<(String, String, double)> ratios = <(String, String, double)>[
      ('free', strings.viewer_editor_crop_free, 0),
      ('1:1', '1:1', 1),
      ('4:3', '4:3', 4 / 3),
      ('3:4', '3:4', 3 / 4),
      ('16:9', '16:9', 16 / 9),
      (
        'original',
        strings.viewer_editor_crop_original,
        _previewWidth / _previewHeight,
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          l10n(context).viewer_editor_crop_ratio_title,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: DsSpace.sm),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ratios.length,
            separatorBuilder: (_, _) => const SizedBox(width: DsSpace.sm),
            itemBuilder: (BuildContext _, int i) {
              final (String keyName, String label, double value) = ratios[i];
              final bool selected =
                  (value == 0 && _cropAspect == 0) ||
                  (value > 0 && (_cropAspect - value).abs() < 0.001);
              return _choicePill(
                key: ValueKey<String>('editor.crop.ratio.$keyName'),
                label: label,
                selected: selected,
                onTap: () => _setCropAspect(value),
              );
            },
          ),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).viewer_editor_crop_hint,
          style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
        ),
        const Spacer(),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                key: const ValueKey<String>('editor.crop.cancel'),
                onPressed: _rendering ? null : _cancelCrop,
                child: Text(l10n(context).common_cancel),
              ),
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                key: const ValueKey<String>('editor.crop.apply'),
                onPressed: _rendering ? null : _confirmCrop,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: Text(l10n(context).viewer_editor_crop_apply),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDrawPanel() {
    final strings = l10n(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              strings.viewer_editor_brush_color,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              child: SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _brushColors.length,
                  separatorBuilder: (_, _) => const SizedBox(width: DsSpace.sm),
                  itemBuilder: (BuildContext _, int i) {
                    final int c = _brushColors[i];
                    final bool selected = _brushColor == c;
                    return GestureDetector(
                      key: ValueKey<String>('editor.brush.color.$i'),
                      onTap: () => setState(() => _brushColor = c),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected
                                ? DsColors.primary
                                : DsColors.outline,
                            width: selected ? 3 : 1,
                          ),
                        ),
                        child: selected
                            ? Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: c == 0xFFFFFFFF || c == 0xFFFFD60A
                                    ? Colors.black
                                    : Colors.white,
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.md),
        Row(
          children: <Widget>[
            Text(
              strings.viewer_editor_brush_size,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: DsSpace.md),
            for (int i = 0; i < _brushSizes.length; i++) ...<Widget>[
              _choicePill(
                key: ValueKey<String>('editor.brush.size.$i'),
                label: <String>[
                  strings.viewer_editor_brush_thin,
                  strings.viewer_editor_brush_medium,
                  strings.viewer_editor_brush_thick,
                ][i],
                selected: _brushWidth == _brushSizes[i],
                onTap: () => setState(() => _brushWidth = _brushSizes[i]),
              ),
              const SizedBox(width: DsSpace.sm),
            ],
          ],
        ),
        const SizedBox(height: DsSpace.md),
        Text(
          l10n(context).viewer_editor_draw_hint,
          style: TextStyle(
            fontSize: 11.5,
            height: 1.5,
            color: DsColors.textTertiary,
          ),
        ),
      ],
    );
  }

  Widget _buildTransformPanel() {
    Widget action(Key key, IconData icon, String label, VoidCallback onTap) {
      return OutlinedButton.icon(
        key: key,
        onPressed: _rendering || _saving ? null : onTap,
        icon: Icon(icon, size: 19),
        label: Text(label),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(46),
          padding: const EdgeInsets.symmetric(horizontal: 8),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: action(
                const ValueKey<String>('editor.transform.rotateLeft'),
                Icons.rotate_left_rounded,
                l10n(context).viewer_editor_rotate_left,
                () => unawaited(_rotate(3)),
              ),
            ),
            const SizedBox(width: DsSpace.sm),
            Expanded(
              child: action(
                const ValueKey<String>('editor.transform.rotateRight'),
                Icons.rotate_right_rounded,
                l10n(context).viewer_editor_rotate_right,
                () => unawaited(_rotate(1)),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.sm),
        Row(
          children: <Widget>[
            Expanded(
              child: action(
                const ValueKey<String>('editor.transform.flipH'),
                Icons.flip_rounded,
                l10n(context).viewer_editor_flip_h,
                () => unawaited(_flip(horizontal: true)),
              ),
            ),
            const SizedBox(width: DsSpace.sm),
            Expanded(
              child: action(
                const ValueKey<String>('editor.transform.flipV'),
                Icons.flip_camera_android_outlined,
                l10n(context).viewer_editor_flip_v,
                () => unawaited(_flip(horizontal: false)),
              ),
            ),
          ],
        ),
        const SizedBox(height: DsSpace.md),
        Text(
          l10n(context).viewer_editor_transform_hint,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
        ),
      ],
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({required this.crop});
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final Path outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(crop);
    canvas.drawPath(outside, Paint()..color = const Color(0x99000000));
    final Paint grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    for (int i = 1; i < 3; i++) {
      final double x = crop.left + crop.width * i / 3;
      final double y = crop.top + crop.height * i / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), grid);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), grid);
    }
    canvas.drawRect(
      crop,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final Paint handle = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const double len = 18;
    final Offset tl = crop.topLeft, tr = crop.topRight;
    final Offset bl = crop.bottomLeft, br = crop.bottomRight;
    for (final (Offset p, double sx, double sy) in <(Offset, double, double)>[
      (tl, 1, 1),
      (tr, -1, 1),
      (bl, 1, -1),
      (br, -1, -1),
    ]) {
      canvas.drawLine(p, p + Offset(sx * len, 0), handle);
      canvas.drawLine(p, p + Offset(0, sy * len), handle);
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) =>
      oldDelegate.crop != crop;
}

class _LiveStrokePainter extends CustomPainter {
  const _LiveStrokePainter({
    required this.points,
    required this.colorArgb,
    required this.strokeWidth,
  });

  final List<EditPoint> points;
  final int colorArgb;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final Paint paint = Paint()
      ..color = Color(colorArgb)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(
        1.0,
        strokeWidth * math.min(size.width, size.height),
      )
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (points.length == 1) {
      canvas.drawCircle(
        Offset(points.first.x * size.width, points.first.y * size.height),
        paint.strokeWidth / 2,
        paint..style = PaintingStyle.fill,
      );
      return;
    }
    final Path path = Path()
      ..moveTo(points.first.x * size.width, points.first.y * size.height);
    for (final EditPoint p in points.skip(1)) {
      path.lineTo(p.x * size.width, p.y * size.height);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _LiveStrokePainter oldDelegate) =>
      oldDelegate.points.length != points.length ||
      oldDelegate.colorArgb != colorArgb ||
      oldDelegate.strokeWidth != strokeWidth;
}

class _SavingOverlay extends StatelessWidget {
  const _SavingOverlay({required this.stage});
  final String stage;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey<String>('editor.saving'),
      color: Colors.black.withValues(alpha: 0.56),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 300),
          margin: const EdgeInsets.all(DsSpace.xl),
          padding: const EdgeInsets.all(DsSpace.xl),
          decoration: BoxDecoration(
            color: DsColors.surface,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CircularProgressIndicator(),
              const SizedBox(height: DsSpace.lg),
              Text(
                l10n(context).viewer_editor_saving_title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: DsSpace.sm),
              Text(
                stage,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
              ),
              const SizedBox(height: DsSpace.sm),
              Text(
                l10n(context).viewer_editor_saving_note,
                style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
