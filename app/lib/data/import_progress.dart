import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 批量导入当前所处阶段。界面据此显示文件进度或处理中的不确定进度。
enum ImportPhase { preparing, reading, thumbnails, indexing }

/// 一次导入的实时进度快照（不可变）。
///
/// [completed] 是已处理完的文件数，[currentBytesDone] / [currentBytesTotal]
/// 是正在读取文件的字节进度。总进度同时计入当前文件，避免大文件期间进度条
/// 长时间停在同一个整数上。
class ImportProgress {
  const ImportProgress({
    required this.phase,
    required this.total,
    this.completed = 0,
    this.currentName,
    this.currentBytesDone = 0,
    this.currentBytesTotal = 0,
  });

  final ImportPhase phase;
  final int total;
  final int completed;
  final String? currentName;
  final int currentBytesDone;
  final int currentBytesTotal;

  /// 0..1；未知总大小时返回 null（界面显示不确定进度）。
  double? get fraction {
    if (total <= 0) return null;
    double current = 0;
    if (phase == ImportPhase.reading &&
        currentName != null &&
        currentBytesTotal > 0) {
      current = (currentBytesDone / currentBytesTotal).clamp(0.0, 1.0);
    }
    return ((completed + current) / total).clamp(0.0, 1.0);
  }

  double? get currentFileFraction => currentBytesTotal > 0
      ? (currentBytesDone / currentBytesTotal).clamp(0.0, 1.0)
      : null;

  String get title => switch (phase) {
    ImportPhase.preparing => '正在准备导入',
    ImportPhase.reading => '正在加密导入',
    ImportPhase.thumbnails => '正在生成缩略图',
    ImportPhase.indexing => '正在写入保险箱索引',
  };
}

class ImportProgressNotifier extends Notifier<ImportProgress?> {
  @override
  ImportProgress? build() => null;

  void update(ImportProgress progress) => state = progress;

  void clear() => state = null;
}

final NotifierProvider<ImportProgressNotifier, ImportProgress?>
importProgressProvider =
    NotifierProvider<ImportProgressNotifier, ImportProgress?>(
      ImportProgressNotifier.new,
    );
