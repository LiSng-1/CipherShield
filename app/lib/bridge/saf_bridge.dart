import 'package:flutter/services.dart';

class SafEntry {
  SafEntry({
    required this.path,
    required this.uri,
    required this.size,
    this.mime = '',
  });
  final String path; // 相对路径（含文件名，'/' 分隔）
  final String uri; // document uri
  final int size;
  final String mime;

  String get fileName => path.split('/').last;

  static SafEntry fromMap(Map<dynamic, dynamic> m) => SafEntry(
    path: m['path']?.toString() ?? '',
    uri: m['uri']?.toString() ?? '',
    size: (m['size'] as num?)?.toInt() ?? 0,
    mime: m['mime']?.toString() ?? '',
  );
}

/// URI 的 authority（解析失败返回 null）。
String? uriAuthority(String uri) {
  try {
    return Uri.tryParse(uri)?.authority;
  } catch (_) {
    return null;
  }
}

/// `content://media/...` 系 URI：可直接走 `MediaStore.createDeleteRequest`
/// 的系统批量删除确认（含 Photo Picker 的 `content://media/picker/...`）。
bool isMediaStoreDeleteUri(String uri) => uriAuthority(uri) == 'media';

/// MediaProvider 文档 URI（`content://com.android.providers.media.documents/document/...`）：
/// 文件多选 / 下载目录里的图片视频常是这种（如 `document/video%3A123`）。
/// 原生侧会把它转回 MediaStore URI 后再请求系统删除确认，不能直接丢给
/// `MediaStore.createDeleteRequest`（那样会被拒绝且不弹确认框）。
bool isMediaDocumentsDeleteUri(String uri) =>
    uriAuthority(uri) == 'com.android.providers.media.documents';

/// DownloadProvider 文档 URI 中的 `msf:<id>` 形态（Android 10+，如 QQ/下载目录文件）：
/// `<id>` 即 MediaStore files 表 `_ID`，原生侧同样可转回 MediaStore URI 弹系统删除确认。
bool isDownloadMediaFileDeleteUri(String uri) {
  if (uriAuthority(uri) != 'com.android.providers.downloads.documents') {
    return false;
  }
  try {
    final List<String> segments = Uri.tryParse(uri)?.pathSegments ?? <String>[];
    return segments.isNotEmpty && segments.last.startsWith('msf:');
  } catch (_) {
    return false;
  }
}

/// 走「媒体系」系统删除确认的 URI：MediaStore 直连 + MediaProvider 文档 + DownloadProvider
/// 的 MediaStore files 文档（`msf:`）。其余 URI 没有系统删除确认 API，走 SAF 直接删除。
bool isMediaConsentDeleteUri(String uri) =>
    isMediaStoreDeleteUri(uri) ||
    isMediaDocumentsDeleteUri(uri) ||
    isDownloadMediaFileDeleteUri(uri);

/// 走「SAF 直接删除」（`DocumentsContract.deleteDocument`）的 content URI：
/// 外部存储文档树 / 旧式下载文档等非媒体来源。这类 URI 没有系统删除确认 API
///（`DocumentsContract` 无 createDeleteRequest / ACTION_DELETE_DOCUMENT），
/// 有写授权即直接删除，失败则由界面提示手动删除。
bool isSafDocumentDeleteUri(String uri) {
  final String? authority = uriAuthority(uri);
  return authority != null &&
      authority.isNotEmpty &&
      !isMediaConsentDeleteUri(uri);
}

/// 系统删除确认的三态结果：区分「用户在系统框点了取消」与「请求未能发起」。
enum DeleteConsentStatus {
  /// 系统确认框已确认删除，[DeleteConsentResult.approved] 为本次已删除的 URI。
  approved,

  /// 系统确认框已发起但未获用户确认（用户取消/拒绝）：调用方应保留原文件。
  cancelled,

  /// 系统删除确认请求根本未能发起（系统不支持 / URI 不可转换 / 通道异常）：
  /// 调用方可继续尝试来源自身的直接删除。
  unavailable,
}

/// 系统删除确认的结构化结果。
class DeleteConsentResult {
  const DeleteConsentResult({required this.approved, required this.status});

  /// 本次经系统确认后实际已删除的 URI 集合。
  final Set<String> approved;
  final DeleteConsentStatus status;

  /// 解析原生回传：新格式 `{approved: [...], status: "approved|cancelled|unavailable"}`；
  /// 兼容旧格式（纯 URI 列表）与未知格式。
  static DeleteConsentResult fromChannel(Object? raw) {
    if (raw is Map) {
      final List<String> approved = <String>[
        for (final Object? item
            in (raw['approved'] as List<Object?>? ?? const <Object?>[]))
          if (item is String) item,
      ];
      final String status = raw['status']?.toString() ?? '';
      return DeleteConsentResult(
        approved: approved.toSet(),
        status: switch (status) {
          'approved' => DeleteConsentStatus.approved,
          'cancelled' => DeleteConsentStatus.cancelled,
          _ => DeleteConsentStatus.unavailable,
        },
      );
    }
    // 旧格式：纯 URI 列表——有结果即视为已确认，空列表无法区分取消/未发起，按
    // 「已取消」处理（保留原文件，不再绕过系统直接删除）。
    if (raw is List) {
      final List<String> approved = <String>[
        for (final Object? item in raw)
          if (item is String) item,
      ];
      return DeleteConsentResult(
        approved: approved.toSet(),
        status: approved.isEmpty
            ? DeleteConsentStatus.cancelled
            : DeleteConsentStatus.approved,
      );
    }
    return const DeleteConsentResult(
      approved: <String>{},
      status: DeleteConsentStatus.unavailable,
    );
  }
}

/// 分块读取源：SAF 流式读取与测试假实现共用的最小接口。
/// open -> read*（空列表 = EOF）-> close。
abstract class ChunkSource {
  Future<int> open(String uri);
  Future<Uint8List> read(int handle, int maxBytes);
  Future<void> close(int handle);
}

/// 把选择器/listTree 返回的原始列表规范化为 [SafEntry] 列表（纯逻辑，便于单测）。
/// 非 List / 非 Map 项跳过；uri 为空的项跳过（path 允许为空，导入侧用 mime/流兜底）。
List<SafEntry> normalizeSafEntries(Object? raw) {
  if (raw is! List) return <SafEntry>[];
  final List<SafEntry> out = <SafEntry>[];
  for (final Object? item in raw) {
    if (item is! Map) continue;
    final SafEntry e = SafEntry.fromMap(item);
    if (e.uri.isEmpty) continue;
    out.add(e);
  }
  return out;
}

/// Android SAF 桥（MethodChannel 'cbx/saf'）；非 Android 环境调用返回 null/空列表。
class SafBridge {
  static const MethodChannel _ch = MethodChannel('cbx/saf');
  static final SafBridge instance = SafBridge._();
  SafBridge._();

  Future<String?> pickDirectory() async {
    try {
      return await _ch.invokeMethod<String>('pickDirectory');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 系统多选文件（ACTION_OPEN_DOCUMENT，零权限；B1 单/多文件导入基线）。
  /// [mimeTypes] 为空 = 全类型；[multiple] 默认开。取消/通道缺失/异常返回空列表。
  Future<List<SafEntry>> pickFiles({
    List<String>? mimeTypes,
    bool multiple = true,
  }) async {
    try {
      final Object? raw = await _ch.invokeMethod<Object?>(
        'pickFiles',
        <String, dynamic>{'mimeTypes': mimeTypes, 'multiple': multiple},
      );
      return normalizeSafEntries(raw);
    } on MissingPluginException {
      return <SafEntry>[];
    } on PlatformException {
      return <SafEntry>[];
    }
  }

  /// 系统照片选择器（Photo Picker，零权限）：Android 13+ 原生通选图片+视频并多选
  /// （上限为系统 getPickImagesMaxLimit）；旧版本自动降级为 OPEN_DOCUMENT 多选。
  /// 取消/通道缺失/异常返回空列表。
  Future<List<SafEntry>> pickMedia() async {
    try {
      final Object? raw = await _ch.invokeMethod<Object?>('pickMedia');
      return normalizeSafEntries(raw);
    } on MissingPluginException {
      return <SafEntry>[];
    } on PlatformException {
      return <SafEntry>[];
    }
  }

  Future<List<SafEntry>> listTree(String uri) async {
    try {
      final Object? raw = await _ch.invokeMethod<Object?>(
        'listTree',
        <String, dynamic>{'uri': uri},
      );
      return normalizeSafEntries(raw);
    } on MissingPluginException {
      return <SafEntry>[];
    }
  }

  Future<Uint8List> readFile(String uri) async {
    final Uint8List? data = await _ch.invokeMethod<Uint8List>(
      'readFile',
      <String, dynamic>{'uri': uri},
    );
    if (data == null) throw StateError('readFile returned null');
    return data;
  }

  /// 导入移动语义（B8）：仅在条目成功写入索引后调用，删除 SAF 源文档。
  /// 删除失败（无权限/只读 provider）返回 false，不抛；文件已安全入库。
  Future<bool> deleteDocument(String uri) async {
    try {
      return await _ch.invokeMethod<bool>('deleteUri', <String, dynamic>{
            'uri': uri,
          }) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Android 11+ 系统删除确认（`MediaStore.createDeleteRequest`）：用于 Photo Picker /
  /// MediaStore 媒体、MediaProvider 文档 URI 与 DownloadProvider 的 `msf:` 文档
  ///（原生侧会先转回 MediaStore URI）。系统弹窗确认后由 MediaProvider 批量删除；
  /// 返回结构化结果，区分「已确认删除 / 用户取消 / 请求未能发起」（见 [DeleteConsentStatus]）。
  /// 通道缺失或平台异常返回 [DeleteConsentStatus.unavailable]，不抛异常。
  Future<DeleteConsentResult> deleteMediaWithConsent(List<String> uris) async {
    if (uris.isEmpty) {
      return const DeleteConsentResult(
        approved: <String>{},
        status: DeleteConsentStatus.unavailable,
      );
    }
    try {
      final Object? raw = await _ch.invokeMethod<Object?>(
        'deleteMediaWithConsent',
        <String, dynamic>{'uris': uris},
      );
      return DeleteConsentResult.fromChannel(raw);
    } on MissingPluginException {
      return const DeleteConsentResult(
        approved: <String>{},
        status: DeleteConsentStatus.unavailable,
      );
    } on PlatformException {
      return const DeleteConsentResult(
        approved: <String>{},
        status: DeleteConsentStatus.unavailable,
      );
    }
  }

  /// 加密导出第一步：系统保存位置选择器（ACTION_CREATE_DOCUMENT）。
  /// 返回新文档 Uri；用户取消 / 非 Android / 异常返回 null。
  Future<String?> createExportDocument({
    required String fileName,
    required String mime,
  }) async {
    try {
      return await _ch.invokeMethod<String>('createDocument', <String, dynamic>{
        'fileName': fileName,
        'mime': mime,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 打开导出目标 Uri 的输出流（流式写明文，不经过应用私有存储）。
  Future<int> openWrite(String uri) async {
    final int? handle = await _ch.invokeMethod<int>(
      'openWrite',
      <String, dynamic>{'uri': uri},
    );
    if (handle == null) throw StateError('openWrite returned null');
    return handle;
  }

  /// 向输出句柄写入一块明文。
  Future<void> writeChunk(int handle, Uint8List bytes) async {
    await _ch.invokeMethod<void>('writeChunk', <String, dynamic>{
      'handle': handle,
      'bytes': bytes,
    });
  }

  /// 关闭输出句柄（幂等）。
  Future<void> closeWrite(int handle) async {
    try {
      await _ch.invokeMethod<void>('closeWrite', <String, dynamic>{
        'handle': handle,
      });
    } on MissingPluginException {
      // 非 Android 环境忽略
    }
  }

  /// 打开流式读取，返回句柄（配合 [readChunk]/[closeRead]，大文件内存 O(块)）。
  Future<int> openRead(String uri) async {
    final int? handle = await _ch.invokeMethod<int>(
      'openRead',
      <String, dynamic>{'uri': uri},
    );
    if (handle == null) throw StateError('openRead returned null');
    return handle;
  }

  /// 读取最多 maxBytes 字节；空列表表示 EOF。
  Future<Uint8List> readChunk(int handle, int maxBytes) async {
    final Uint8List? data = await _ch.invokeMethod<Uint8List>(
      'readChunk',
      <String, dynamic>{'handle': handle, 'maxBytes': maxBytes},
    );
    return data ?? Uint8List(0);
  }

  /// 关闭读取句柄（幂等）。
  Future<void> closeRead(int handle) async {
    try {
      await _ch.invokeMethod<void>('closeRead', <String, dynamic>{
        'handle': handle,
      });
    } on MissingPluginException {
      // 非 Android 环境忽略
    }
  }
}

/// 基于 [SafBridge] 的分块源（导入管线流式读取用）。
class SafChunkSource implements ChunkSource {
  SafChunkSource(this.bridge);
  final SafBridge bridge;

  @override
  Future<int> open(String uri) => bridge.openRead(uri);

  @override
  Future<Uint8List> read(int handle, int maxBytes) =>
      bridge.readChunk(handle, maxBytes);

  @override
  Future<void> close(int handle) => bridge.closeRead(handle);
}
