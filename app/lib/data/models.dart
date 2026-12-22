/// 库条目与相簿模型（索引 JSON 结构，对应 docs/02 §5.1）。
enum EntryKind { image, video, file }

EntryKind entryKindFromString(String s) => switch (s) {
  'image' => EntryKind.image,
  'video' => EntryKind.video,
  _ => EntryKind.file,
};

class Entry {
  Entry({
    required this.id,
    required this.kind,
    required this.fileName,
    this.relPath,
    required this.plainSize,
    required this.plainSha256,
    required this.takenAt,
    required this.importedAt,
    this.favorite = false,
    this.inbox = false,
    this.note = '',
    List<String>? albumIds,
    required this.objSalt,
    this.width = 0,
    this.height = 0,
    this.durationMs,
    this.thumbRef,
    this.phash,
    this.recycledAt,
    this.playbackPositionMs = 0,
    this.folderId = '',
  }) : albumIds = albumIds ?? <String>[];

  String id;
  EntryKind kind;
  String fileName;
  String? relPath;
  int plainSize;
  String plainSha256;
  int takenAt; // ms since epoch
  int importedAt;
  bool favorite;
  bool inbox;
  String note;
  List<String> albumIds;
  String objSalt;
  int width;
  int height;
  int? durationMs;
  String? thumbRef;
  String? phash;
  int? recycledAt; // non-null = 在回收站
  int playbackPositionMs; // 视频续播位置（毫秒；0 = 从头）

  /// M8 虚拟文件夹归属（仅 `EntryKind.file` 有意义）：`''` = 根目录。
  /// 旧索引缺该字段时由 [fromJson] 容错回退为根，新旧索引互相可读。
  String folderId;

  bool get recycled => recycledAt != null;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'kind': kind.name,
    'fileName': fileName,
    'relPath': relPath,
    'plainSize': plainSize,
    'plainSha256': plainSha256,
    'takenAt': takenAt,
    'importedAt': importedAt,
    'favorite': favorite,
    'inbox': inbox,
    'note': note,
    'albumIds': albumIds,
    'objSalt': objSalt,
    'width': width,
    'height': height,
    'durationMs': durationMs,
    'thumbRef': thumbRef,
    'phash': phash,
    'recycledAt': recycledAt,
    'playbackPositionMs': playbackPositionMs,
    'folderId': folderId,
  };

  static Entry fromJson(Map<String, dynamic> j) => Entry(
    id: j['id'] as String,
    kind: entryKindFromString(j['kind'] as String? ?? 'file'),
    fileName: j['fileName'] as String? ?? '',
    relPath: j['relPath'] as String?,
    plainSize: (j['plainSize'] as num?)?.toInt() ?? 0,
    plainSha256: j['plainSha256'] as String? ?? '',
    takenAt: (j['takenAt'] as num?)?.toInt() ?? 0,
    importedAt: (j['importedAt'] as num?)?.toInt() ?? 0,
    favorite: j['favorite'] as bool? ?? false,
    inbox: j['inbox'] as bool? ?? false,
    note: j['note'] as String? ?? '',
    albumIds: (j['albumIds'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .toList(),
    objSalt: j['objSalt'] as String? ?? '',
    width: (j['width'] as num?)?.toInt() ?? 0,
    height: (j['height'] as num?)?.toInt() ?? 0,
    durationMs: (j['durationMs'] as num?)?.toInt(),
    thumbRef: j['thumbRef'] as String?,
    phash: j['phash'] as String?,
    recycledAt: (j['recycledAt'] as num?)?.toInt(),
    playbackPositionMs: (j['playbackPositionMs'] as num?)?.toInt() ?? 0,
    // 旧索引没有 folderId：容错回退根目录（不得抛错）。
    folderId: j['folderId'] as String? ?? '',
  );
}

class Album {
  Album({required this.id, required this.name, this.coverId, this.order = 0});
  String id;
  String name;
  String? coverId;
  int order;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'coverId': coverId,
    'order': order,
  };
  static Album fromJson(Map<String, dynamic> j) => Album(
    id: j['id'] as String,
    name: j['name'] as String? ?? '',
    coverId: j['coverId'] as String?,
    order: (j['order'] as num?)?.toInt() ?? 0,
  );
}

/// M8 虚拟文件夹（索引 `folders` 数组元素，树形单归属）。
/// `parentId == ''` 表示根级；文件夹仅作用于 `EntryKind.file`。
class Folder {
  Folder({
    required this.id,
    required this.name,
    this.parentId = '',
    this.createdAt = 0,
  });

  String id;
  String name;
  String parentId;
  int createdAt; // ms since epoch

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'parentId': parentId,
    'createdAt': createdAt,
  };

  /// 容错解析：任一字段缺失/类型不符都回退默认值，旧解析器读新索引同理
  /// （未知字段被忽略），往返不丢数据。
  static Folder fromJson(Map<String, dynamic> j) => Folder(
    id: j['id'] as String? ?? '',
    name: j['name'] as String? ?? '',
    parentId: j['parentId'] as String? ?? '',
    createdAt: (j['createdAt'] as num?)?.toInt() ?? 0,
  );
}

class VaultIndex {
  VaultIndex({List<Entry>? entries, List<Album>? albums, List<Folder>? folders})
    : entries = entries ?? <Entry>[],
      albums = albums ?? <Album>[],
      folders = folders ?? <Folder>[];

  int schema = 1;
  List<Entry> entries;
  List<Album> albums;

  /// M8 文件夹（旧索引缺失时为空数组）。
  List<Folder> folders;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema': schema,
    'entries': entries.map((e) => e.toJson()).toList(),
    'albums': albums.map((a) => a.toJson()).toList(),
    'folders': folders.map((f) => f.toJson()).toList(),
  };

  static VaultIndex fromJson(Map<String, dynamic> j) => VaultIndex(
    entries: (j['entries'] as List<dynamic>? ?? <dynamic>[])
        .map((e) => Entry.fromJson(e as Map<String, dynamic>))
        .toList(),
    albums: (j['albums'] as List<dynamic>? ?? <dynamic>[])
        .map((e) => Album.fromJson(e as Map<String, dynamic>))
        .toList(),
    folders: (j['folders'] as List<dynamic>? ?? <dynamic>[])
        .map((e) => Folder.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}
