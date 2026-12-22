// M1 · 压缩包预览与解压（docs/21 §0 M1 / §1 红线 / §2 分发 / §4 本模块 / §7 i18n）
//
// - 明文不落盘（红线 1）：zip/tar/gz/tgz 目录解析、条目读取、递归预览全部在内存完成；
//   只有用户主动「解压到保险库」（加密入库）或「导出到系统文件夹」（既有 SAF 链路）
//   才离开内存/离开 app。
// - 解压炸弹防护（§4）：条目数 > 20000、单条目解压后 > 512 MiB、累计 > 2 GiB
//   任一超限即拒绝并提示（不展开）。声明值在打开时检查，实际值在读取时复查。
// - 中文文案硬编码（红线 3）：i18n 由 lead 在全部模块完成后统一提取接线。
// - 分发由 lead 统一接入 file_viewer_page.dart；本文件只提供 `ArchivePane`。
// - rar/bz2/xz/zst 不内置解压（许可/依赖白名单 §6）：信息页提示导出后外部打开。

import 'dart:async' show unawaited;
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../bridge/cbx_core.dart';
import '../../bridge/saf_bridge.dart';
import '../../data/export_service.dart';
import '../../data/import_service.dart';
import '../../data/library_controller.dart';
import '../../data/media_actions.dart';
import '../../data/models.dart';
import '../../data/settings_provider.dart';
import '../../l10n/l10n.dart';
import '../../security/app_lock.dart';
import '../../security/security_log.dart';
import 'epub_pane.dart';
import 'markdown_pane.dart';
import 'office_pane.dart';
import '../ds/ds_button.dart';
import '../ds/ds_card.dart';
import '../ds/ds_misc.dart';
import '../file_type_icons.dart';
import '../theme/ds_tokens.dart';
import '../widgets/ds_snack_bar.dart';
import '../widgets/pdf_pane.dart';

// ---------------------------------------------------------------------------
// 中文文案（测试断言用；§7 由 lead 统一提取）
// ---------------------------------------------------------------------------

/// rar/bz2/xz/zst 等不支持格式信息页的固定提示（§4）。
const String archiveUnsupportedText = '暂不支持预览，可导出后用外部工具打开';

/// 损坏包错误态文案。
const String archiveCorruptText = '无法打开压缩包：文件损坏或不是有效的压缩格式';

/// 空包错误态标题文案。
const String archiveEmptyText = '压缩包内没有文件';

/// 空包错误态补充文案。
const String archiveEmptyHintText = '该压缩包没有任何可浏览的条目';

/// 扩展名与魔数都无法识别时的错误态文案。
const String archiveUnknownFormatText = '无法识别的压缩格式，暂不支持预览';

/// 列表行「暂不可预览」角标（Office/EPUB/Markdown 等 pane 未接入前的标注）。
const String archivePreviewPendingText = '暂不可预览';

/// 点开暂不可预览文件时的提示。
const String archiveNotPreviewableToast = '暂不可预览，可解压后用外部工具打开';

/// 库未解锁时的提示。
const String archiveLockedToast = '保险库已锁定，请先解锁后重试';

/// 文本预览失败（超 256 KiB / 非 UTF-8）提示。
const String archiveTextUnreadableToast = '无法预览该文件：内容过大或不是文本';

/// 解压进度弹层标题。
const String archiveExtractingTitle = '正在解压到保险库…';

/// 解压进度弹层提示（明文不落盘）。
const String archiveExtractingHint = '明文仅在内存中处理，完成后加密入库';

/// 解压结果标题。
const String archiveExtractDoneTitle = '解压完成';

/// 导出结果前缀（后接数量）。
const String archiveExportDonePrefix = '已导出 ';

/// 导出结果后缀。
const String archiveExportDoneSuffix = ' 个文件到系统文件夹';

/// 导出取消提示（前缀 + 已导出数量）。
const String archiveExportCancelledPrefix = '已取消导出（已导出 ';

/// 解压失败弹层标题。
const String archiveExtractFailedTitle = '解压失败';

/// 解压弹层关闭按钮。
const String archiveCloseText = '关闭';

/// 解压弹层完成按钮。
const String archiveDoneText = '完成';

/// 解压成功 SnackBar（前缀 + 数量 + 后缀）。
const String archiveExtractSnackPrefix = '已解压 ';

/// 解压成功 SnackBar 后缀。
const String archiveExtractSnackSuffix = ' 个文件到保险库';

/// 底部选择栏标题（前缀 + 数量 + 后缀）。
const String archiveSelectedPrefix = '已选择 ';

/// 底部选择栏标题后缀。
const String archiveSelectedSuffix = ' 个文件';

/// 「选择」按钮（进入多选模式）。
const String archiveSelectText = '选择';

/// 「全选」按钮。
const String archiveSelectAllText = '全选';

/// 「取消」按钮（退出多选模式）。
const String archiveCancelText = '取消';

/// 「解压到保险库」按钮。
const String archiveExtractActionText = '解压到保险库';

/// 「导出到系统文件夹」按钮。
const String archiveExportActionText = '导出到系统文件夹';

/// 返回上一级 tooltip。
const String archiveBackUpTooltip = '返回上一级';

/// 图片解码失败文案。
const String archiveImageDecodeErrorText = '无法解码该图片';

/// 文件夹行副标题。
const String archiveFolderLabel = '文件夹';

// ---------------------------------------------------------------------------
// 解压炸弹防护（§4 三阈值）
// ---------------------------------------------------------------------------

/// 条目数上限（含目录条目），超过即拒绝打开。
const int kArchiveMaxEntries = 20000;

/// 单条目解压后字节上限（512 MiB），超过即拒绝。
const int kArchiveMaxEntryBytes = 512 * 1024 * 1024;

/// 累计解压字节上限（2 GiB），超过即拒绝。
const int kArchiveMaxTotalBytes = 2 * 1024 * 1024 * 1024;

/// 三阈值（可注入小值便于测试；生产默认用 [kArchiveMaxEntries] 等常量）。
class ArchiveLimits {
  const ArchiveLimits({
    this.maxEntries = kArchiveMaxEntries,
    this.maxEntryBytes = kArchiveMaxEntryBytes,
    this.maxTotalBytes = kArchiveMaxTotalBytes,
  });

  final int maxEntries;
  final int maxEntryBytes;
  final int maxTotalBytes;
}

/// 字节数 → 限额展示文案（GB/MB/KB/B）。
String archiveLimitSizeText(int bytes) {
  const int kGiB = 1024 * 1024 * 1024;
  const int kMiB = 1024 * 1024;
  const int kKiB = 1024;
  if (bytes >= kGiB) return '${bytes ~/ kGiB} GB';
  if (bytes >= kMiB) return '${bytes ~/ kMiB} MB';
  if (bytes >= kKiB) return '${bytes ~/ kKiB} KB';
  return '$bytes B';
}

/// 条目数超限文案。
String archiveBombEntriesText(int max) =>
    gL10n?.archive_bomb_entries(max) ??
    '压缩包条目数超过 $max 个，已拒绝打开（疑似解压炸弹）';

/// 单条目超限文案。
String archiveBombEntrySizeText(int bytes) {
  final String size = archiveLimitSizeText(bytes);
  return gL10n?.archive_bomb_entry_size(size) ??
      '单个文件解压后超过 $size，已拒绝解压（疑似解压炸弹）';
}

/// 累计超限文案。
String archiveBombTotalText(int bytes) {
  final String size = archiveLimitSizeText(bytes);
  return gL10n?.archive_bomb_total(size) ??
      '解压后总大小超过 $size，已拒绝解压（疑似解压炸弹）';
}

/// 打开/读取被炸弹防护拒绝（message 为上面三种文案之一）。
class ArchiveBombException implements Exception {
  const ArchiveBombException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 压缩包无法解析（损坏 / 未知格式 / 条目缺失；message 为中文错误态文案）。
class ArchiveParseException implements Exception {
  const ArchiveParseException(this.message);

  final String message;

  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------
// 格式识别
// ---------------------------------------------------------------------------

/// 可浏览/可继续进入的压缩格式（含嵌套；apk 等 zip 容器自动获得浏览能力）。
enum ArchiveFormat {
  /// zip 容器（zip/apk/aab/xapk）。
  zip,

  /// 纯 tar。
  tar,

  /// gzip 包裹的 tar（.tgz / .tar.gz）。
  tgz,

  /// gzip 单文件流（.gz）。
  gz,

  /// 不支持的信息页格式（rar/bz2/xz/zst）。
  unsupported,

  /// 无法识别。
  unknown,
}

bool _endsWithAny(String lower, List<String> suffixes) {
  for (final String s in suffixes) {
    if (lower.endsWith(s)) return true;
  }
  return false;
}

bool _isZipMagic(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 && // P
    bytes[1] == 0x4B && // K
    ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
        (bytes[2] == 0x05 && bytes[3] == 0x06) ||
        (bytes[2] == 0x07 && bytes[3] == 0x08));

bool _isGzipMagic(Uint8List bytes) =>
    bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;

bool _isTarMagic(Uint8List bytes) =>
    bytes.length > 262 &&
    bytes[257] == 0x75 && // u
    bytes[258] == 0x73 && // s
    bytes[259] == 0x74 && // t
    bytes[260] == 0x61 && // a
    bytes[261] == 0x72; // r

/// 按扩展名（优先）+ 魔数嗅探判定压缩格式。
ArchiveFormat detectArchiveFormat(String sourceName, Uint8List bytes) {
  final String lower = sourceName.toLowerCase();
  if (_endsWithAny(lower, <String>['.rar', '.bz2', '.xz', '.zst'])) {
    return ArchiveFormat.unsupported;
  }
  if (_endsWithAny(lower, <String>['.zip', '.apk', '.aab', '.xapk'])) {
    return ArchiveFormat.zip;
  }
  if (lower.endsWith('.tar')) return ArchiveFormat.tar;
  if (lower.endsWith('.tgz') || lower.endsWith('.tar.gz')) {
    return ArchiveFormat.tgz;
  }
  if (lower.endsWith('.gz')) return ArchiveFormat.gz;
  // 扩展名未知 → 魔数兜底（嵌套条目/改名文件仍可进入）。
  if (_isZipMagic(bytes)) return ArchiveFormat.zip;
  if (_isGzipMagic(bytes)) return ArchiveFormat.gz;
  if (_isTarMagic(bytes)) return ArchiveFormat.tar;
  return ArchiveFormat.unknown;
}

// ---------------------------------------------------------------------------
// 目录树模型
// ---------------------------------------------------------------------------

/// 压缩包内条目（文件或目录；path 为包内相对路径，`/` 分隔、无前导斜杠）。
class ArchiveNode {
  const ArchiveNode({
    required this.path,
    required this.name,
    required this.isDir,
    required this.size,
  });

  /// 包内完整相对路径（如 `docs/readme.txt`）。
  final String path;

  /// 基名（如 `readme.txt`）。
  final String name;

  /// 是否目录。
  final bool isDir;

  /// 解压后字节数（目录恒 0）。
  final int size;
}

String _baseOf(String path) {
  final int i = path.lastIndexOf('/');
  return i < 0 ? path : path.substring(i + 1);
}

String _parentOf(String path) {
  final int i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// 归一化包内路径：`\` → `/`、去掉 `./` 前缀与前导 `/`、去掉尾部 `/`。
String normalizeArchivePath(String raw) {
  String p = raw.replaceAll('\\', '/');
  while (p.startsWith('./')) {
    p = p.substring(2);
  }
  while (p.startsWith('/')) {
    p = p.substring(1);
  }
  while (p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// 解析后的压缩包：平铺文件节点 + 推导目录集合 + 惰性读取（含炸弹复查）。
class ArchiveListing {
  ArchiveListing._({
    required this.sourceName,
    required this.format,
    required this.limits,
    required this.entries,
    required this.directories,
    Map<String, ArchiveFile>? byPath,
  }) : _byPath = byPath ?? const <String, ArchiveFile>{};

  /// 来源文件名（面包屑根段）。
  final String sourceName;

  /// 判定出的格式。
  final ArchiveFormat format;

  /// 打开时生效的炸弹限额。
  final ArchiveLimits limits;

  /// 全部文件节点（不含目录；目录由 [directories] 表达）。
  final List<ArchiveNode> entries;

  /// 目录相对路径集合（显式目录条目 ∪ 文件路径推导的中间目录）。
  final Set<String> directories;

  final Map<String, ArchiveFile> _byPath;

  /// 实际读取过的条目 path（累计去重，重复读取同一文件不重复计数）。
  final Set<String> _readPaths = <String>{};

  int _totalRead = 0;

  /// 包内没有任何文件（含「只有空目录」的情形按空处理）。
  bool get isEmpty => entries.isEmpty && directories.isEmpty;

  /// 当前目录的直接子节点：目录在前、文件在后，各按名称升序。
  List<ArchiveNode> childrenOf(String dirPath) {
    final List<ArchiveNode> dirs = <ArchiveNode>[
      for (final String d in directories)
        if (_parentOf(d) == dirPath)
          ArchiveNode(path: d, name: _baseOf(d), isDir: true, size: 0),
    ];
    final List<ArchiveNode> files = <ArchiveNode>[
      for (final ArchiveNode f in entries)
        if (_parentOf(f.path) == dirPath) f,
    ];
    dirs.sort((ArchiveNode a, ArchiveNode b) => a.name.compareTo(b.name));
    files.sort((ArchiveNode a, ArchiveNode b) => a.name.compareTo(b.name));
    return <ArchiveNode>[...dirs, ...files];
  }

  /// 读取条目解压字节（内存内）。每次读取都复查炸弹三阈值中的
  /// 单条目与累计两条（声明值已在打开时检查过）；超限抛 [ArchiveBombException]。
  Uint8List readEntry(String path) {
    final Uint8List bytes;
    try {
      final ArchiveFile? f = _byPath[path];
      if (f == null) {
        throw ArchiveParseException(
          gL10n?.archive_entry_missing(path) ?? '压缩包内不存在该条目：$path',
        );
      }
      bytes = f.readBytes() ?? Uint8List(0);
    } on ArchiveParseException {
      rethrow;
    } catch (_) {
      throw ArchiveParseException(gL10n?.archive_corrupt ?? archiveCorruptText);
    }
    if (bytes.length > limits.maxEntryBytes) {
      throw ArchiveBombException(
        archiveBombEntrySizeText(limits.maxEntryBytes),
      );
    }
    if (!_readPaths.contains(path)) {
      _readPaths.add(path);
      _totalRead += bytes.length;
    }
    if (_totalRead > limits.maxTotalBytes) {
      throw ArchiveBombException(archiveBombTotalText(limits.maxTotalBytes));
    }
    return bytes;
  }
}

bool _isDirEntry(ArchiveFile f) =>
    f.isDirectory ||
    f.name.endsWith('/') ||
    f.name.endsWith('\\') ||
    (f.mode & 0xF000) == 0x4000;

void _checkEntryCount(int count, ArchiveLimits limits) {
  if (count > limits.maxEntries) {
    throw ArchiveBombException(archiveBombEntriesText(limits.maxEntries));
  }
}

/// 打开时按声明值检查单条目与累计阈值（超限不展开）。
void _checkDeclaredSizes(Iterable<ArchiveFile> files, ArchiveLimits limits) {
  int total = 0;
  for (final ArchiveFile f in files) {
    if (_isDirEntry(f)) continue;
    if (f.size > limits.maxEntryBytes) {
      throw ArchiveBombException(
        archiveBombEntrySizeText(limits.maxEntryBytes),
      );
    }
    total += f.size;
    if (total > limits.maxTotalBytes) {
      throw ArchiveBombException(archiveBombTotalText(limits.maxTotalBytes));
    }
  }
}

Set<String> _deriveDirectories(
  List<ArchiveNode> fileNodes,
  Iterable<String> explicitDirs,
) {
  final Set<String> dirs = <String>{};
  for (final String d in explicitDirs) {
    if (d.isNotEmpty) dirs.add(d);
  }
  for (final ArchiveNode n in fileNodes) {
    String p = _parentOf(n.path);
    while (p.isNotEmpty) {
      dirs.add(p);
      p = _parentOf(p);
    }
  }
  return dirs;
}

ArchiveListing _listingFromArchive({
  required Archive archive,
  required String sourceName,
  required ArchiveFormat format,
  required ArchiveLimits limits,
}) {
  final List<ArchiveNode> nodes = <ArchiveNode>[];
  final List<String> explicitDirs = <String>[];
  final Map<String, ArchiveFile> byPath = <String, ArchiveFile>{};
  for (final ArchiveFile f in archive.files) {
    final String path = normalizeArchivePath(f.name);
    if (path.isEmpty) continue;
    if (_isDirEntry(f)) {
      explicitDirs.add(path);
      continue;
    }
    final ArchiveNode node = ArchiveNode(
      path: path,
      name: _baseOf(path),
      isDir: false,
      size: f.size,
    );
    nodes.add(node);
    byPath[path] = f;
  }
  return ArchiveListing._(
    sourceName: sourceName,
    format: format,
    limits: limits,
    entries: nodes,
    directories: _deriveDirectories(nodes, explicitDirs),
    byPath: byPath,
  );
}

Uint8List _gunzip(
  Uint8List bytes,
  ArchiveLimits limits, {
  required bool single,
}) {
  try {
    return const GZipDecoder().decodeBytes(
      bytes,
      throwOnError: true,
      maxOutputSize: single ? limits.maxEntryBytes : limits.maxTotalBytes,
    );
  } on ArchiveLimitException {
    throw single
        ? ArchiveBombException(archiveBombEntrySizeText(limits.maxEntryBytes))
        : ArchiveBombException(archiveBombTotalText(limits.maxTotalBytes));
  } catch (_) {
    throw ArchiveParseException(gL10n?.archive_corrupt ?? archiveCorruptText);
  }
}

/// `.gz` 单文件流的展示名：去掉末尾 `.gz`（如 `notes.txt.gz` → `notes.txt`）。
String gzInnerName(String sourceName) {
  final String lower = sourceName.toLowerCase();
  if (lower.endsWith('.gz')) {
    final String inner = sourceName.substring(0, sourceName.length - 3);
    if (inner.isNotEmpty) return inner;
  }
  return sourceName;
}

/// 解析压缩包为目录树。
///
/// 按 [detectArchiveFormat] 分发：zip/tar/tgz/gz 各自解码；unsupported 抛
/// [ArchiveParseException]（信息页文案），unknown 抛无法识别文案；损坏数据抛
/// [ArchiveParseException(archiveCorruptText)]；炸弹三阈值任一超限抛
/// [ArchiveBombException]（不展开）。
ArchiveListing parseArchive(
  Uint8List bytes,
  String sourceName, {
  ArchiveLimits limits = const ArchiveLimits(),
}) {
  final ArchiveFormat format = detectArchiveFormat(sourceName, bytes);
  switch (format) {
    case ArchiveFormat.unsupported:
      throw ArchiveParseException(
        gL10n?.archive_unsupported ?? archiveUnsupportedText,
      );
    case ArchiveFormat.unknown:
      throw ArchiveParseException(
        gL10n?.archive_unknown_format ?? archiveUnknownFormatText,
      );
    case ArchiveFormat.zip:
      {
        final Archive archive;
        try {
          archive = ZipDecoder().decodeBytes(bytes, throwOnError: true);
        } catch (_) {
          throw ArchiveParseException(
            gL10n?.archive_corrupt ?? archiveCorruptText,
          );
        }
        _checkEntryCount(archive.files.length, limits);
        _checkDeclaredSizes(archive.files, limits);
        return _listingFromArchive(
          archive: archive,
          sourceName: sourceName,
          format: format,
          limits: limits,
        );
      }
    case ArchiveFormat.tar:
      {
        final Archive archive;
        try {
          archive = TarDecoder().decodeBytes(
            bytes,
            verify: true,
            throwOnError: true,
          );
        } catch (_) {
          throw ArchiveParseException(
            gL10n?.archive_corrupt ?? archiveCorruptText,
          );
        }
        _checkEntryCount(archive.files.length, limits);
        _checkDeclaredSizes(archive.files, limits);
        return _listingFromArchive(
          archive: archive,
          sourceName: sourceName,
          format: format,
          limits: limits,
        );
      }
    case ArchiveFormat.tgz:
      {
        final Uint8List tarBytes = _gunzip(bytes, limits, single: false);
        final Archive archive;
        try {
          archive = TarDecoder().decodeBytes(
            tarBytes,
            verify: true,
            throwOnError: true,
          );
        } catch (_) {
          throw ArchiveParseException(
            gL10n?.archive_corrupt ?? archiveCorruptText,
          );
        }
        _checkEntryCount(archive.files.length, limits);
        _checkDeclaredSizes(archive.files, limits);
        return _listingFromArchive(
          archive: archive,
          sourceName: sourceName,
          format: format,
          limits: limits,
        );
      }
    case ArchiveFormat.gz:
      {
        final Uint8List single = _gunzip(bytes, limits, single: true);
        final String path = normalizeArchivePath(gzInnerName(sourceName));
        if (path.isEmpty) {
          throw ArchiveParseException(
            gL10n?.archive_corrupt ?? archiveCorruptText,
          );
        }
        // 单文件流也走 byPath 统一读取（ArchiveFile.bytes 内容即解压结果）。
        final ArchiveFile file = ArchiveFile.bytes(path, single);
        return ArchiveListing._(
          sourceName: sourceName,
          format: format,
          limits: limits,
          entries: <ArchiveNode>[
            ArchiveNode(
              path: path,
              name: _baseOf(path),
              isDir: false,
              size: single.length,
            ),
          ],
          directories: const <String>{},
          byPath: <String, ArchiveFile>{path: file},
        );
      }
  }
}

// ---------------------------------------------------------------------------
// 递归预览分类（§4：图片/PDF/文本走既有查看器；Office/EPUB/Markdown 标注跳过）
// ---------------------------------------------------------------------------

/// 点开条目后的预览分发类别。
enum ArchivePreviewKind {
  /// 嵌套压缩包：继续进入。
  archive,

  /// 图片：内存查看器。
  image,

  /// PDF：既有 [PdfPane]。
  pdf,

  /// 文本：既有 SelectableText 构造（点击时再做 UTF-8/大小验证）。
  text,

  /// Office（docx/xlsx/pptx）：[OfficePane]。
  office,

  /// EPUB：[EpubPane]。
  epub,

  /// Markdown：[MarkdownPane]。
  markdown,

  /// 暂不可预览（音视频/老格式等）：列表标注。
  unsupported,
}

const Set<String> _archiveExt = <String>{
  'zip',
  'apk',
  'aab',
  'xapk',
  'tar',
  'gz',
  'tgz',
};

/// 尚无可用查看器的扩展（Office 老格式 / 非 EPUB 电子书 / 包内音视频 /
/// 其余二进制）。OOXML、EPUB、Markdown 已改判至对应 pane（docs/21 分发接入）。
const Set<String> _unsupportedExt = <String>{
  // Office 老格式（M3 仅支持 OOXML：docx/xlsx/pptx）
  'doc',
  'odt',
  'wps',
  'rtf',
  'xls',
  'xlsm',
  'ods',
  'et',
  'ppt',
  'odp',
  'dps',
  // 电子书（M5 仅支持 EPUB）
  'mobi',
  'azw',
  'azw3',
  // 音频（M4）
  'mp3',
  'wav',
  'flac',
  'aac',
  'ogg',
  'opus',
  'm4a',
  'amr',
  'mid',
  'midi',
  'wma',
  'ape',
  // 视频（既有播放器基于库条目，包内字节暂无入口）
  'mp4',
  'mkv',
  'mov',
  'avi',
  'webm',
  'm4v',
  '3gp',
  'flv',
  'wmv',
  'mpg',
  'mpeg',
  // 其他压缩变体（§4 信息页由源级处理；包内条目同样标注）
  'rar',
  '7z',
  'bz2',
  'xz',
  'zst',
  // 安装包 / 镜像 / 数据库 / 字体 / 设计稿等二进制
  'exe',
  'msi',
  'dmg',
  'iso',
  'img',
  'bin',
  'deb',
  'rpm',
  'db',
  'sqlite',
  'sqlite3',
  'ttf',
  'otf',
  'woff',
  'woff2',
  'psd',
  'ai',
  'sketch',
};

String _extOf(String name) {
  final String n = name.toLowerCase();
  final int dot = n.lastIndexOf('.');
  final int slash = n.lastIndexOf('/');
  return dot > slash + 1 && dot >= 0 ? n.substring(dot + 1) : '';
}

/// 按扩展名判定包内文件的预览分发类别。
ArchivePreviewKind archivePreviewKindFor(String name) {
  final String ext = _extOf(name);
  if (_archiveExt.contains(ext)) return ArchivePreviewKind.archive;
  if (ImportService.imageExt.contains('.$ext')) {
    return ArchivePreviewKind.image;
  }
  if (ext == 'pdf') return ArchivePreviewKind.pdf;
  if (ext == 'docx' || ext == 'xlsx' || ext == 'pptx') {
    return ArchivePreviewKind.office;
  }
  if (ext == 'epub') return ArchivePreviewKind.epub;
  if (ext == 'md' || ext == 'markdown') return ArchivePreviewKind.markdown;
  if (_unsupportedExt.contains(ext)) return ArchivePreviewKind.unsupported;
  return ArchivePreviewKind.text;
}

// ---------------------------------------------------------------------------
// 重名去重（复用 media_actions `_dedupTarget` 的 `stem (n).ext` 逻辑）
// ---------------------------------------------------------------------------

/// 与 `media_actions._dedupTarget` 同语义的重名命名：冲突时返回首个可用的
/// `stem (n).ext`（n 从 1 递增）。[exists] 判定候选名是否已被占用。
String dedupTargetName(bool Function(String name) exists, String name) {
  if (!exists(name)) return name;
  int n = 1;
  String candidate() {
    final int dot = name.lastIndexOf('.');
    final String stem = dot > 0 ? name.substring(0, dot) : name;
    final String ext = dot > 0 ? name.substring(dot) : '';
    return '$stem ($n)$ext';
  }

  while (exists(candidate())) {
    n++;
  }
  return candidate();
}

/// relPath 重名去重：整段路径已存在时对末段做 `stem (n).ext`
/// （`docs/a.txt` → `docs/a (1).txt`），复用 `_dedupTarget` 逻辑。
String dedupRelPath(Set<String> taken, String relPath) {
  if (!taken.contains(relPath)) return relPath;
  final int slash = relPath.lastIndexOf('/');
  final String dir = slash >= 0 ? relPath.substring(0, slash + 1) : '';
  final String base = slash >= 0 ? relPath.substring(slash + 1) : relPath;
  final String renamed = dedupTargetName(
    (String name) => taken.contains('$dir$name'),
    base,
  );
  return '$dir$renamed';
}

// ---------------------------------------------------------------------------
// 解压到保险库（§4：走既有导入管线，relPath 保留包内相对路径）
// ---------------------------------------------------------------------------

/// 解压结果：已入库条目 + 逐条失败明细（炸弹中止也记入 errors）。
class ArchiveExtractOutcome {
  const ArchiveExtractOutcome({required this.imported, required this.errors});

  final List<Entry> imported;
  final List<String> errors;
}

/// 解压 [paths] 到保险库：逐条读取（读取时复查炸弹阈值）→ relPath 保留包内
/// 相对路径（重名按 `_dedupTarget` 语义去重）→ [ImportService.importBytes]
/// 加密入库。炸弹异常不外抛：停止剩余条目并写入 [ArchiveExtractOutcome.errors]，
/// 已入库条目照常返回（调用方负责写索引，不留孤儿对象）。
Future<ArchiveExtractOutcome> extractArchiveEntriesToVault({
  required ImportService service,
  required ArchiveListing listing,
  required List<String> paths,
  required Set<String> existingRelPaths,
  void Function(int done, int total)? onProgress,
}) async {
  final Set<String> taken = Set<String>.of(existingRelPaths);
  final List<Entry> imported = <Entry>[];
  final List<String> errors = <String>[];
  int done = 0;
  for (final String path in paths) {
    try {
      final Uint8List bytes = listing.readEntry(path);
      final String relPath = dedupRelPath(taken, path);
      taken.add(relPath);
      final String fileName = _baseOf(relPath);
      final Entry entry = service.importBytes(
        fileName,
        bytes,
        relPath: relPath,
      );
      imported.add(entry);
    } on ArchiveBombException catch (e) {
      // 超限即停（§4 不展开），已完成的入库结果保留并返回给调用方。
      errors.add(e.message);
      done++;
      onProgress?.call(done, paths.length);
      break;
    } catch (e) {
      errors.add('$path: $e');
    }
    done++;
    onProgress?.call(done, paths.length);
    await Future<void>.delayed(Duration.zero);
  }
  return ArchiveExtractOutcome(imported: imported, errors: errors);
}

// ---------------------------------------------------------------------------
// ArchivePane UI
// ---------------------------------------------------------------------------

String _fmtSize(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(1)} KB';
  if (n < 1024 * 1024 * 1024) {
    return '${(n / 1024 / 1024).toStringAsFixed(2)} MB';
  }
  return '${(n / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

/// 压缩包预览面板：目录浏览（面包屑/进入返回/大小列）+ 递归预览分发 +
/// 多选解压到保险库 / 导出到系统文件夹 + 解压炸弹防护 + 不支持格式信息页。
class ArchivePane extends ConsumerStatefulWidget {
  const ArchivePane({super.key, required this.bytes, required this.sourceName});

  /// 压缩包原文（已解密，仅驻内存，不写明文临时文件）。
  final Uint8List bytes;

  /// 来源文件名（面包屑根段与格式识别依据）。
  final String sourceName;

  @override
  ConsumerState<ArchivePane> createState() => _ArchivePaneState();
}

class _ArchivePaneState extends ConsumerState<ArchivePane> {
  ArchiveListing? _listing;
  bool _loading = true;
  String? _error;
  bool _unsupported = false;

  /// 当前目录（包内相对路径，`''` = 根）。
  String _path = '';

  bool _selecting = false;
  final Set<String> _selected = <String>{};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_parse);
  }

  void _parse() {
    if (!mounted) return;
    try {
      final ArchiveFormat format = detectArchiveFormat(
        widget.sourceName,
        widget.bytes,
      );
      if (format == ArchiveFormat.unsupported) {
        setState(() {
          _unsupported = true;
          _loading = false;
        });
        return;
      }
      final ArchiveListing listing = parseArchive(
        widget.bytes,
        widget.sourceName,
      );
      setState(() {
        _listing = listing;
        _loading = false;
      });
    } on ArchiveBombException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } on ArchiveParseException catch (e) {
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      setState(() {
        _error = gL10n?.archive_corrupt ?? archiveCorruptText;
        _loading = false;
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(buildDsSnackBar(message: message));
  }

  // ------------------------- 导航 -------------------------

  List<String> get _segments => <String>[
    widget.sourceName,
    if (_path.isNotEmpty) ..._path.split('/'),
  ];

  void _jumpTo(int index) {
    final String next = index <= 0
        ? ''
        : _segments.sublist(1, index + 1).join('/');
    if (next != _path) {
      setState(() => _path = next);
    }
  }

  void _goUp() {
    final int i = _path.lastIndexOf('/');
    setState(() => _path = i < 0 ? '' : _path.substring(0, i));
  }

  // ------------------------- 选择 -------------------------

  void _enterSelect() => setState(() {
    _selecting = true;
    _selected.clear();
  });

  void _exitSelect() => setState(() {
    _selecting = false;
    _selected.clear();
  });

  void _toggleSelect(String path) => setState(() {
    if (!_selected.remove(path)) _selected.add(path);
  });

  void _selectAll() {
    final ArchiveListing? listing = _listing;
    if (listing == null) return;
    setState(() {
      _selected
        ..clear()
        ..addAll(<String>[for (final ArchiveNode n in listing.entries) n.path]);
    });
  }

  // ------------------------- 行为分发 -------------------------

  void _onRowTap(ArchiveNode node) {
    if (node.isDir) {
      setState(() => _path = node.path);
      return;
    }
    if (_selecting) {
      _toggleSelect(node.path);
      return;
    }
    _openFile(node);
  }

  Uint8List? _readEntryOrNull(String path) {
    final ArchiveListing? listing = _listing;
    if (listing == null) return null;
    try {
      return listing.readEntry(path);
    } on ArchiveBombException catch (e) {
      _toast(e.message);
      return null;
    } on ArchiveParseException catch (e) {
      _toast(e.message);
      return null;
    }
  }

  Future<void> _openFile(ArchiveNode node) async {
    switch (archivePreviewKindFor(node.name)) {
      case ArchivePreviewKind.office:
        {
          final Uint8List? data = _readEntryOrNull(node.path);
          if (data == null || !mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: _archiveAppBar(node.name),
                body: OfficePane(bytes: data, sourceName: node.name),
              ),
            ),
          );
          return;
        }
      case ArchivePreviewKind.epub:
        {
          final Uint8List? data = _readEntryOrNull(node.path);
          if (data == null || !mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: _archiveAppBar(node.name),
                body: EpubPane(bytes: data, sourceName: node.name),
              ),
            ),
          );
          return;
        }
      case ArchivePreviewKind.markdown:
        {
          final Uint8List? data = _readEntryOrNull(node.path);
          if (data == null || !mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: _archiveAppBar(node.name),
                body: MarkdownPane(bytes: data, sourceName: node.name),
              ),
            ),
          );
          return;
        }
      case ArchivePreviewKind.unsupported:
        _toast(l10n(context).archive_not_previewable);
        return;
      case ArchivePreviewKind.archive:
        {
          final Uint8List? inner = _readEntryOrNull(node.path);
          if (inner == null || !mounted) return;
          // 嵌套包自带 Scaffold（返回键 + Material 祖先），面包屑根段 = 内层包名。
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: _archiveAppBar(node.name),
                body: ArchivePane(bytes: inner, sourceName: node.name),
              ),
            ),
          );
          return;
        }
      case ArchivePreviewKind.image:
        {
          final Uint8List? img = _readEntryOrNull(node.path);
          if (img == null || !mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => _ArchiveImagePage(bytes: img, name: node.name),
            ),
          );
          return;
        }
      case ArchivePreviewKind.pdf:
        {
          final Uint8List? pdf = _readEntryOrNull(node.path);
          if (pdf == null || !mounted) return;
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: _archiveAppBar(node.name),
                body: PdfPane(data: pdf, sourceName: node.name),
              ),
            ),
          );
          return;
        }
      case ArchivePreviewKind.text:
        {
          final Uint8List? raw = _readEntryOrNull(node.path);
          if (raw == null || !mounted) return;
          final String? text = previewText(raw);
          if (text == null) {
            _toast(l10n(context).archive_text_unreadable);
            return;
          }
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => _ArchiveTextPage(text: text, name: node.name),
            ),
          );
          return;
        }
    }
  }

  AppBar _archiveAppBar(String title) => AppBar(
    backgroundColor: DsColors.bg,
    surfaceTintColor: Colors.transparent,
    title: Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    ),
  );

  // ------------------------- 解压 / 导出 -------------------------

  Future<void> _extractSelected() async {
    final LibraryController lib = ref.read(libraryProvider.notifier);
    final int? handle = lib.currentHandle;
    final String? vaultDir = lib.vaultDir;
    if (handle == null || vaultDir == null) {
      _toast(l10n(context).archive_locked);
      return;
    }
    final ArchiveListing? listing = _listing;
    if (listing == null || _selected.isEmpty) return;
    final List<String> paths = _selected.toList()..sort();
    final Set<String> existing = <String>{
      for (final Entry e in lib.current.entries) e.relPath ?? e.fileName,
    };
    setState(() => _busy = true);
    ArchiveExtractOutcome? outcome;
    try {
      outcome = await showDsSheet<ArchiveExtractOutcome>(
        context: context,
        builder: (_) => _ExtractProgressSheet(
          run: (void Function(int done, int total) onProgress) async {
            final ImportService service = ImportService.fromSettings(
              core: CbxCore.instance(),
              vaultDir: vaultDir,
              handle: handle,
              settings: ref.read(settingsProvider),
            );
            final ArchiveExtractOutcome res = await AppLockGuard.protectAsync(
              () => extractArchiveEntriesToVault(
                service: service,
                listing: listing,
                paths: paths,
                existingRelPaths: existing,
                onProgress: onProgress,
              ),
            );
            if (res.imported.isNotEmpty) {
              await lib.addImported(res.imported);
            }
            if (res.errors.isEmpty) {
              unawaited(
                SecurityLog.append(
                  'op_import',
                  detail: '压缩包解压入库 ${res.imported.length} 个文件',
                ),
              );
            }
            return res;
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (outcome == null || !mounted) return;
    if (outcome.errors.isNotEmpty) {
      _toast(
        l10n(context).archive_extract_failed_summary(
          outcome.imported.length,
          outcome.errors.first,
        ),
      );
    } else {
      _toast(l10n(context).archive_extract_snack(outcome.imported.length));
    }
  }

  Future<ExportSink?> _pickExportSink(String fileName, String mime) async {
    if (Platform.isAndroid) {
      final String? uri = await SafBridge.instance.createExportDocument(
        fileName: fileName,
        mime: mime,
      );
      return uri == null ? null : SafExportSink(uri);
    }
    final Directory dir = await resolveExportDir();
    final String target = dedupTargetName(
      (String n) => File('${dir.path}/$n').existsSync(),
      fileName,
    );
    return FileExportSink(File('${dir.path}/$target'));
  }

  /// 把若干内存文件写到系统保存目标（Android 逐个 ACTION_CREATE_DOCUMENT，
  /// 桌面/测试落到导出目录；同名按 `_dedupTarget` 语义去重）。
  Future<void> _exportItems(List<(String, Uint8List)> items) async {
    if (_busy || items.isEmpty) return;
    setState(() => _busy = true);
    int exported = 0;
    int totalBytes = 0;
    bool cancelled = false;
    String? failure;
    try {
      await AppLockGuard.protectAsync(() async {
        for (final (String rawName, Uint8List bytes) in items) {
          final String name = sanitizeExportFileName(rawName);
          final ExportSink? sink = await _pickExportSink(
            name,
            exportMimeFor(name),
          );
          if (sink == null) {
            cancelled = true;
            break;
          }
          try {
            const int chunk = 256 * 1024;
            for (int off = 0; off < bytes.length; off += chunk) {
              final int end = off + chunk < bytes.length
                  ? off + chunk
                  : bytes.length;
              await sink.write(Uint8List.sublistView(bytes, off, end));
            }
            await sink.close();
            exported++;
            totalBytes += bytes.length;
          } catch (e) {
            try {
              await sink.abort();
            } catch (_) {}
            failure = '$name: $e';
            break;
          }
        }
      });
      unawaited(
        SecurityLog.append(
          'op_export_plain',
          detail: '压缩包导出 $exported 个文件 · 明文 $totalBytes 字节',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final String? exportFailure = failure;
    if (cancelled) {
      _toast(l10n(context).archive_export_cancelled(exported));
    } else if (exportFailure != null) {
      _toast(
        l10n(context).archive_export_interrupted(exported, exportFailure),
      );
    } else {
      _toast(l10n(context).archive_export_done(exported));
    }
  }

  Future<void> _exportSelected() async {
    final ArchiveListing? listing = _listing;
    if (listing == null || _selected.isEmpty) return;
    final List<String> paths = _selected.toList()..sort();
    final List<(String, Uint8List)> items = <(String, Uint8List)>[];
    for (final String path in paths) {
      final Uint8List? bytes = _readEntryOrNull(path);
      if (bytes == null) return;
      items.add((_baseOf(path), bytes));
    }
    await _exportItems(items);
  }

  Future<void> _exportSource() async {
    await _exportItems(<(String, Uint8List)>[
      (widget.sourceName, widget.bytes),
    ]);
  }

  // ------------------------- 构建 -------------------------

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_unsupported) return _buildUnsupported();
    final String? error = _error;
    if (error != null) return _buildError(error);
    final ArchiveListing listing = _listing!;
    if (listing.isEmpty) return _buildEmpty();
    return _buildBrowser(listing);
  }

  Widget _buildUnsupported() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.folder_zip_rounded,
              size: 56,
              color: DsColors.textTertiary,
            ),
            const SizedBox(height: DsSpace.lg),
            Text(
              widget.sourceName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: DsSpace.sm),
            Text(
              l10n(context).archive_unsupported,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: DsSpace.xl),
            DsButton(
              label: l10n(context).archive_export_action,
              icon: Icons.file_download_outlined,
              onPressed: _busy ? null : _exportSource,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(DsSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 52, color: DsColors.danger),
            const SizedBox(height: DsSpace.md),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.55,
                color: DsColors.danger,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return DsEmptyState(
      icon: Icons.folder_zip_outlined,
      title: l10n(context).archive_empty_title,
      message: l10n(context).archive_empty_hint,
    );
  }

  Widget _buildBrowser(ArchiveListing listing) {
    final List<ArchiveNode> children = listing.childrenOf(_path);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(),
        Expanded(
          child: children.isEmpty
              ? Center(
                  child: Text(
                    l10n(context).archive_empty_hint,
                    style: const TextStyle(fontSize: 13),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: DsSpace.xs),
                  itemCount: children.length,
                  separatorBuilder: (_, _) => const Padding(
                    padding: EdgeInsets.only(left: 60),
                    child: Divider(height: 1),
                  ),
                  itemBuilder: (BuildContext context, int i) =>
                      _buildRow(children[i]),
                ),
        ),
        if (_selecting) _buildSelectionBar(),
      ],
    );
  }

  Widget _buildHeader() {
    final List<String> segs = _segments;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: DsSpace.xs,
        vertical: DsSpace.xs,
      ),
      child: Row(
        children: <Widget>[
          if (_path.isNotEmpty)
            IconButton(
              tooltip: l10n(context).archive_back_up_tooltip,
              onPressed: _goUp,
              icon: const Icon(Icons.arrow_upward_rounded, size: 20),
            ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: <Widget>[
                  for (int i = 0; i < segs.length; i++) ...<Widget>[
                    if (i > 0)
                      Text(
                        ' / ',
                        style: TextStyle(
                          fontSize: 12,
                          color: DsColors.textTertiary,
                        ),
                      ),
                    GestureDetector(
                      onTap: () => _jumpTo(i),
                      child: Text(
                        segs[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: i == segs.length - 1 ? 14 : 13,
                          fontWeight: i == segs.length - 1
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: i == segs.length - 1
                              ? DsColors.text
                              : DsColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_selecting)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                TextButton(
                  onPressed: _selectAll,
                  child: Text(
                    l10n(context).common_select_all,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
                TextButton(
                  onPressed: _exitSelect,
                  child: Text(
                    l10n(context).common_cancel,
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ],
            )
          else
            TextButton(
              onPressed: _enterSelect,
              child: Text(
                l10n(context).archive_select,
                style: const TextStyle(fontSize: 14),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRow(ArchiveNode node) {
    final FileTypeVisual visual = fileTypeVisualFor(node.name);
    final bool pending =
        !node.isDir &&
        archivePreviewKindFor(node.name) == ArchivePreviewKind.unsupported;
    return InkWell(
      key: ValueKey<String>('archive.row.${node.path}'),
      onTap: () => _onRowTap(node),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: DsSpace.lg,
          vertical: 10,
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: visual.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(visual.icon, size: 19, color: visual.color),
            ),
            const SizedBox(width: DsSpace.md),
            Expanded(
              child: Text(
                node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (pending) ...<Widget>[
              const SizedBox(width: DsSpace.sm),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: DsColors.warningSoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  l10n(context).archive_preview_pending,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: DsColors.warning,
                  ),
                ),
              ),
            ],
            const SizedBox(width: DsSpace.sm),
            if (_selecting && !node.isDir)
              Checkbox(
                value: _selected.contains(node.path),
                onChanged: (_) => _toggleSelect(node.path),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              )
            else
              SizedBox(
                width: 62,
                child: Text(
                  node.isDir
                      ? l10n(context).archive_folder_label
                      : _fmtSize(node.size),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: DsColors.textTertiary,
                  ),
                ),
              ),
            if (node.isDir) ...<Widget>[
              const SizedBox(width: DsSpace.xs),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: DsColors.textTertiary,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSelectionBar() {
    final bool canAct = _selected.isNotEmpty && !_busy;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        DsSpace.lg,
        DsSpace.sm,
        DsSpace.lg,
        DsSpace.md,
      ),
      decoration: BoxDecoration(
        color: DsColors.surface,
        border: Border(top: BorderSide(color: DsColors.outline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            l10n(context).archive_selected_count(_selected.length),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: DsColors.textSecondary),
          ),
          const SizedBox(height: DsSpace.sm),
          Row(
            children: <Widget>[
              Expanded(
                child: DsButton(
                  label: l10n(context).archive_extract_action,
                  icon: Icons.lock_outline_rounded,
                  onPressed: canAct ? _extractSelected : null,
                ),
              ),
              const SizedBox(width: DsSpace.md),
              Expanded(
                child: DsButton(
                  label: l10n(context).archive_export_action,
                  icon: Icons.file_download_outlined,
                  tone: DsButtonTone.tonal,
                  onPressed: canAct ? _exportSelected : null,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 预览子页面（图片 / 文本；PDF 复用既有 PdfPane）
// ---------------------------------------------------------------------------

AppBar _previewAppBar(String title) => AppBar(
  backgroundColor: DsColors.bg,
  surfaceTintColor: Colors.transparent,
  title: Text(
    title,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
  ),
);

/// 包内图片预览：内存字节直喂 `Image.memory`（捏合缩放，不落盘）。
class _ArchiveImagePage extends StatelessWidget {
  const _ArchiveImagePage({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _previewAppBar(name),
      body: ColoredBox(
        color: DsColors.surfaceAlt,
        child: InteractiveViewer(
          maxScale: 8,
          child: Center(
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.broken_image_outlined,
                      size: 48,
                      color: DsColors.textTertiary,
                    ),
                    SizedBox(height: DsSpace.sm),
                    Text(
                      l10n(context).archive_image_decode_error,
                      style: TextStyle(
                        fontSize: 13,
                        color: DsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 包内文本预览：与 file_viewer_page 相同的 DsCard + SelectableText 构造。
class _ArchiveTextPage extends StatelessWidget {
  const _ArchiveTextPage({required this.text, required this.name});

  final String text;
  final String name;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _previewAppBar(name),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          DsSpace.lg,
          DsSpace.sm,
          DsSpace.lg,
          DsSpace.xxl,
        ),
        child: DsCard(
          child: SelectableText(
            text,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.55,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 解压进度弹层
// ---------------------------------------------------------------------------

/// 解压进度弹层：进行中显示条目进度，完成显示入库摘要，失败显示中文错误。
class _ExtractProgressSheet extends StatefulWidget {
  const _ExtractProgressSheet({required this.run});

  final Future<ArchiveExtractOutcome> Function(
    void Function(int done, int total) onProgress,
  )
  run;

  @override
  State<_ExtractProgressSheet> createState() => _ExtractProgressSheetState();
}

class _ExtractProgressSheetState extends State<_ExtractProgressSheet> {
  int _done = 0;
  int _total = 0;
  ArchiveExtractOutcome? _outcome;
  String? _error;

  bool get _busy => _outcome == null && _error == null;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_start);
  }

  Future<void> _start() async {
    try {
      final ArchiveExtractOutcome res = await widget.run((int done, int total) {
        if (mounted) {
          setState(() {
            _done = done;
            _total = total;
          });
        }
      });
      if (mounted) setState(() => _outcome = res);
    } catch (e) {
      if (mounted) {
        final String message =
            e is ArchiveBombException || e is ArchiveParseException
              ? e.toString()
              : l10n(context).archive_extract_error(e.toString());
        setState(() {
          _error = message;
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
    return <Widget>[
      const Icon(Icons.lock_outline_rounded, size: 44, color: DsColors.primary),
      const SizedBox(height: DsSpace.md),
      Text(
        l10n(context).archive_extracting_title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: DsSpace.xs),
      Text(
        '$_done / $_total',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      const SizedBox(height: DsSpace.lg),
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: LinearProgressIndicator(
          value: _total <= 0 ? null : _done / _total,
          minHeight: 10,
        ),
      ),
      const SizedBox(height: DsSpace.md),
      Text(
        l10n(context).archive_extracting_hint,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 11.5, color: DsColors.textTertiary),
      ),
    ];
  }

  List<Widget> _buildDone() {
    final String? error = _error;
    if (error != null) {
      return <Widget>[
        Icon(Icons.error_outline_rounded, size: 44, color: DsColors.danger),
        const SizedBox(height: DsSpace.md),
        Text(
          l10n(context).archive_extract_failed_title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: DsSpace.sm),
        Text(
          error,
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
    final ArchiveExtractOutcome outcome = _outcome!;
    return <Widget>[
      Icon(Icons.check_circle_rounded, size: 48, color: DsColors.success),
      const SizedBox(height: DsSpace.md),
      Text(
        l10n(context).archive_extract_done_title,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: DsSpace.sm),
      Text(
        l10n(context).archive_extract_done_summary(outcome.imported.length),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: DsColors.textSecondary,
        ),
      ),
      if (outcome.errors.isNotEmpty) ...<Widget>[
        const SizedBox(height: DsSpace.sm),
        Text(
          l10n(context).archive_extract_failed_list(
            outcome.errors.length,
            outcome.errors.take(3).join('；'),
          ),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, height: 1.45, color: DsColors.danger),
        ),
      ],
      const SizedBox(height: DsSpace.xl),
      DsButton(
        label: l10n(context).common_done,
        onPressed: () => Navigator.of(context).pop(outcome),
      ),
    ];
  }
}
