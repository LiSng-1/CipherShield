import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/painting.dart' show PaintingBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../bridge/cbx_core.dart';
import '../l10n/l10n.dart';
import '../security/secure_erase.dart';
import '../security/security_log.dart';
import 'models.dart';
import 'settings_provider.dart';
import 'thumb_cache.dart';
import 'vault_controller.dart';
import 'veil_cache.dart';

const int _dayMs = 86400000;

/// 判断一个回收站条目是否已超过保留期（纯函数，便于单测）。
bool isRecycleExpired({
  required int? recycledAt,
  required int retentionDays,
  required int nowMs,
}) {
  if (recycledAt == null) return false;
  final int days = retentionDays.clamp(1, 3650);
  return nowMs - recycledAt >= days * _dayMs;
}

class LibraryState {
  const LibraryState({
    required this.loaded,
    this.entries = const <Entry>[],
    this.albums = const <Album>[],
    this.folders = const <Folder>[],
    this.loadFailed = false,
    this.error,
  });
  final bool loaded;
  final List<Entry> entries;
  final List<Album> albums;

  /// M8 虚拟文件夹（旧索引缺失时为空数组；仅作用于 `EntryKind.file`）。
  final List<Folder> folders;

  /// `index.enc` 读取/解密/解析失败。为 true 时 [loaded] 也为 false：
  /// 磁盘上的原索引保持原样，且控制器拒绝任何索引写回，等待用户恢复/重试。
  final bool loadFailed;

  /// 索引加载失败的原因（可展示给用户）；正常/未加载状态为 null。
  final String? error;

  /// 当前状态是否允许修改并写回索引（已加载成功、非失败态；仍需会话句柄）。
  bool get writable => loaded && !loadFailed && error == null;

  List<Entry> get active => entries.where((e) => !e.recycled).toList();
  List<Entry> get recycled => entries.where((e) => e.recycled).toList();

  List<Entry> byKind(EntryKind k) => active.where((e) => e.kind == k).toList();
  int get totalPlainBytes => active.fold(0, (s, e) => s + e.plainSize);
  int get recycledBytes => recycled.fold(0, (s, e) => s + e.plainSize);
}

/// [LibraryController.purge] 的结果：索引已安全移除的条目数 +
/// SecureErase 覆写删除的成功/失败明细（失败不得被当成彻底删除成功）。
class LibraryPurgeResult {
  const LibraryPurgeResult({
    this.requested = 0,
    this.removed = 0,
    this.erasedObjects = 0,
    this.erasedThumbs = 0,
    this.failures = const <String>[],
  });

  /// 调用方请求删除的 id 数量。
  final int requested;

  /// 已从索引移除（并对索引落盘成功）的条目数量。
  final int removed;

  /// SecureErase 成功销毁的密文对象/缩略图数量。
  final int erasedObjects;
  final int erasedThumbs;

  /// SecureErase 失败明细（为空才代表彻底销毁完成）。
  final List<String> failures;

  bool get ok => failures.isEmpty;
}

class LibraryController extends Notifier<LibraryState> {
  late CbxCore _core;
  bool get _isMobile => Platform.isAndroid || Platform.isIOS;
  int? _handle;
  String? _dirPath;
  int _vaultEpoch = 0;
  final ThumbCache _thumbs = ThumbCache();
  final Map<String, Future<Uint8List?>> _thumbInflight =
      <String, Future<Uint8List?>>{};
  int _thumbEpoch = 0;

  /// 可替换的覆写删除实现（默认 [SecureErase.eraseFile]；测试用于模拟失败）。
  Future<SecureEraseResult> Function(File file) eraseFile =
      SecureErase.eraseFile;

  /// 缩略图 LRU 当前占用字节（C11）。
  int get thumbCacheBytes => _thumbs.byteLength;

  /// 清空缩略图/遮挡预览内存缓存，并让在途异步加载结果失效（避免锁定/切库后旧明文回填）。
  void _clearThumbCache() {
    _thumbs.clear();
    _thumbInflight.clear();
    _thumbEpoch++;
    veilCache.clear();
  }

  /// 清空 Flutter 图片解码缓存（锁定/切库时避免旧明文解码结果残留进程内存）。
  void _clearImageCache() {
    try {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    } catch (_) {
      // 未初始化 Flutter 绑定的纯 Dart 测试环境不存在图片缓存。
    }
  }

  /// 锁定/切库/非解锁分支统一清空全部内存中的明文派生缓存。
  void _clearMemoryCaches() {
    _clearThumbCache();
    _clearImageCache();
  }

  @override
  LibraryState build() {
    _core = CbxCore.instance();
    ref.listen<VaultState>(
      vaultControllerProvider,
      (_, next) => _onVault(next),
    );
    final VaultState v = ref.read(vaultControllerProvider);
    if (!_isMobile) {
      final Directory dir = Directory(_desktopDir(false));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _dirPath = dir.path;
      _onVaultSync(v);
      return state;
    }
    Future<void>.microtask(() => _onVault(v));
    return const LibraryState(loaded: false);
  }

  static String _desktopDir(bool decoy) =>
      '${debugDesktopVaultRootOverride ?? '${Directory.systemTemp.path}/cipher_shield_test_vault'}${decoy ? '_decoy' : ''}';

  Future<String> _mobileDir(bool decoy) async {
    final Directory sup = await getApplicationSupportDirectory();
    final Directory base = Directory(
      '${sup.path}/${decoy ? 'vault_decoy' : 'vault'}',
    );
    if (!await base.exists()) await base.create(recursive: true);
    return base.path;
  }

  void _onVaultSync(VaultState v) {
    _vaultEpoch++;
    if (v.phase == VaultPhase.unlocked && v.handle != null) {
      if (_handle != v.handle) _clearThumbCache();
      _handle = v.handle;
      _dirPath = _desktopDir(false);
      state = _loadSync(v.handle!);
      // 解锁后执行到期清理；无到期项时为零写零删除。
      unawaited(purgeExpiredRecycle());
    } else if (v.phase == VaultPhase.decoy) {
      _clearMemoryCaches();
      _handle = v.handle;
      _dirPath = _desktopDir(true);
      Directory(_dirPath!).createSync(recursive: true);
      // 独立诱饵库：与真实库相同布局/索引加密，只是使用它自己的 VMK 与目录。
      state = v.handle == null
          ? const LibraryState(loaded: true)
          : _loadSync(v.handle!);
      if (v.handle != null) unawaited(purgeExpiredRecycle());
    } else {
      _handle = null;
      _clearMemoryCaches();
      state = const LibraryState(loaded: false);
    }
  }

  Future<void> _onVault(VaultState v) async {
    // 每次保险库状态变化推进 epoch：异步加载/持久化期间若已锁定或切库，
    // 旧结果不得写回 state（否则锁定后旧索引仍可被读/写，或旧的解锁态覆盖新会话）。
    final int epoch = ++_vaultEpoch;
    if (v.phase == VaultPhase.unlocked && v.handle != null) {
      final int handle = v.handle!;
      if (_handle != handle) _clearMemoryCaches();
      final String dir = _isMobile
          ? await _mobileDir(false)
          : _desktopDir(false);
      if (epoch != _vaultEpoch) return;
      if (!_isMobile) Directory(dir).createSync(recursive: true);
      _handle = handle;
      _dirPath = dir;
      final LibraryState loaded = await _loadAsync(handle);
      if (epoch != _vaultEpoch || _handle != handle) return;
      state = loaded;
      if (!loaded.loadFailed) await purgeExpiredRecycle();
    } else if (v.phase == VaultPhase.decoy) {
      final int? handle = v.handle;
      _clearMemoryCaches();
      final String dir = _isMobile
          ? await _mobileDir(true)
          : _desktopDir(true);
      if (epoch != _vaultEpoch) return;
      if (!_isMobile) Directory(dir).createSync(recursive: true);
      _handle = handle;
      _dirPath = dir;
      if (handle == null) {
        state = const LibraryState(loaded: true);
      } else {
        final LibraryState loaded = await _loadAsync(handle);
        if (epoch != _vaultEpoch || _handle != handle) return;
        state = loaded;
        if (!loaded.loadFailed) await purgeExpiredRecycle();
      }
    } else {
      _handle = null;
      _clearMemoryCaches();
      state = const LibraryState(loaded: false);
    }
  }

  File _indexFile() => File(
    '${_dirPath ?? debugDesktopVaultRootOverride ?? '${Directory.systemTemp.path}/cipher_shield_test_vault'}/index.enc',
  );

  /// 读取/解密/解析失败时的显式失败态：不冒充“空库”，并以此拒绝任何写回。
  LibraryState _loadFailureState(Object error) => LibraryState(
    loaded: false,
    loadFailed: true,
    error: gL10n?.data_index_load_failed(error) ??
        '索引读取失败：$error',
  );

  LibraryState _loadSync(int handle) {
    try {
      final File f = _indexFile();
      if (!f.existsSync()) return const LibraryState(loaded: true);
      final Uint8List plain = _core.decryptIndex(handle, f.readAsBytesSync());
      final VaultIndex idx = VaultIndex.fromJson(
        jsonDecode(utf8.decode(plain)) as Map<String, dynamic>,
      );
      return LibraryState(
        loaded: true,
        entries: idx.entries,
        albums: idx.albums,
        folders: idx.folders,
      );
    } catch (e) {
      return _loadFailureState(e);
    }
  }

  Future<LibraryState> _loadAsync(int handle) async {
    try {
      String? dir = _dirPath;
      if (dir == null) {
        final Directory sup = await getApplicationSupportDirectory();
        final Directory base = Directory('${sup.path}/vault');
        if (!await base.exists()) await base.create(recursive: true);
        _dirPath = dir = base.path;
      }
      final File f = File('$dir/index.enc');
      if (!await f.exists()) return const LibraryState(loaded: true);
      final Uint8List plain = _core.decryptIndex(handle, await f.readAsBytes());
      final VaultIndex idx = VaultIndex.fromJson(
        jsonDecode(utf8.decode(plain)) as Map<String, dynamic>,
      );
      return LibraryState(
        loaded: true,
        entries: idx.entries,
        albums: idx.albums,
        folders: idx.folders,
      );
    } catch (e) {
      return _loadFailureState(e);
    }
  }

  /// 索引写回前置条件：必须有有效会话句柄、索引已成功加载且不处于失败态。
  /// 不满足时直接抛 [StateError]（绝不静默 return 假装成功）。
  void _ensureWritable() {
    if (_handle == null) {
      throw StateError(
        gL10n?.data_index_write_locked ?? '保险库未解锁：拒绝写入索引',
      );
    }
    if (state.loadFailed || state.error != null) {
      throw StateError(
        '索引读取失败：拒绝写回以保护现有 index.enc${state.error == null ? '' : '（${state.error}）'}',
      );
    }
    if (!state.loaded) {
      throw StateError(
        gL10n?.data_index_write_not_loaded ??
        '索引尚未加载完成：拒绝写入索引',
      );
    }
  }

  Future<void> _persist(LibraryState next) async {
    _ensureWritable();
    if (next.loadFailed || next.error != null) {
      throw StateError('拒绝把失败态索引写入磁盘');
    }
    final int h = _handle!;
    // 真实库/独立诱饵库各自使用自己的 handle 与目录。
    final Uint8List plain = Uint8List.fromList(
      utf8.encode(
        jsonEncode(
          VaultIndex(
            entries: next.entries,
            albums: next.albums,
            folders: next.folders,
          ).toJson(),
        ),
      ),
    );
    final Uint8List cipher = _core.encryptIndex(h, plain);
    String? dir = _dirPath;
    if (dir == null) {
      if (!_isMobile) {
        dir =
            debugDesktopVaultRootOverride ??
            '${Directory.systemTemp.path}/cipher_shield_test_vault';
      } else {
        final Directory sup = await getApplicationSupportDirectory();
        dir = '${sup.path}/vault';
      }
      _dirPath = dir;
    }
    final File f = File('$dir/index.enc');
    if (!_isMobile) {
      final File tmp = File('${f.path}.tmp');
      tmp.writeAsBytesSync(cipher, flush: true);
      tmp.renameSync(f.path);
    } else {
      final File tmp = File('${f.path}.tmp');
      await tmp.writeAsBytes(cipher, flush: true);
      await tmp.rename(f.path);
    }
  }

  /// 先加密落盘、成功后才更新内存 state；写入期间若锁定/切库则不覆盖新会话状态。
  Future<void> _commit(LibraryState next) async {
    _ensureWritable();
    final int epoch = _vaultEpoch;
    final int? handle = _handle;
    await _persist(next);
    if (epoch != _vaultEpoch || handle != _handle) return;
    state = next;
  }

  /// 自动清理超过回收站保留期的项目（真实库/独立诱饵库都可执行）。
  /// 返回本次彻底删除的数量。无会话句柄的锁定态/旧版无库诱饵态返回 0。
  Future<int> purgeExpiredRecycle({int? nowMs}) async {
    if (_handle == null) return 0;
    // 索引读取失败时 entries 为空，绝不能像空库一样继续任何清理/写回。
    if (state.loadFailed || state.error != null || !state.loaded) return 0;
    final int days = ref.read(settingsProvider).recycleRetentionDays;
    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final List<String> expired = state.entries
        .where(
          (Entry e) =>
              e.recycled &&
              isRecycleExpired(
                recycledAt: e.recycledAt,
                retentionDays: days,
                nowMs: now,
              ),
        )
        .map((Entry e) => e.id)
        .toList();
    if (expired.isEmpty) return 0;
    try {
      final LibraryPurgeResult result = await purge(expired);
      return result.removed;
    } catch (_) {
      // 自动清理失败不能影响解锁/打开设置；下次解锁仍会重试，条目不会丢失。
      return 0;
    }
  }

  Future<void> _update(List<Entry> entries) async {
    final LibraryState next = LibraryState(
      loaded: true,
      entries: entries,
      albums: state.albums,
      folders: state.folders,
    );
    await _commit(next);
  }

  Future<void> _updateAll(
    List<Entry> entries,
    List<Album> albums, {
    List<Folder>? folders,
  }) async {
    final LibraryState next = LibraryState(
      loaded: true,
      entries: entries,
      albums: albums,
      folders: folders ?? state.folders,
    );
    await _commit(next);
  }

  /// 追加导入条目并持久化索引。
  Future<void> addImported(List<Entry> imported) async {
    await _update(<Entry>[...state.entries, ...imported]);
  }

  /// 重新加密落盘当前索引（用于导入后已入库条目的缩略图/尺寸被异步回填）。
  Future<void> persistCurrent() async {
    if (_handle == null) return;
    _ensureWritable();
    await _persist(state);
  }

  /// 重命名条目显示文件名（仅改索引显示名，不改已加密对象内容）。
  Future<void> renameEntry(String id, String newName) async {
    final String name = newName.trim();
    if (name.isEmpty) return;
    await _update(
      state.entries.map((e) {
        if (e.id == id) e.fileName = name;
        return e;
      }).toList(),
    );
  }

  Future<void> toggleFavorite(String id) async {
    await _update(
      state.entries.map((e) {
        if (e.id == id) e.favorite = !e.favorite;
        return e;
      }).toList(),
    );
  }

  Future<void> setInbox(List<String> ids, bool inbox) async {
    final Set<String> set = ids.toSet();
    await _update(
      state.entries.map((e) {
        if (set.contains(e.id)) e.inbox = inbox;
        return e;
      }).toList(),
    );
  }

  Future<void> setFavorite(List<String> ids, bool fav) async {
    final Set<String> set = ids.toSet();
    await _update(
      state.entries.map((e) {
        if (set.contains(e.id)) e.favorite = fav;
        return e;
      }).toList(),
    );
  }

  /// 移入回收站（软删除）。
  Future<void> moveToRecycle(List<String> ids) async {
    final Set<String> set = ids.toSet();
    final int now = DateTime.now().millisecondsSinceEpoch;
    await _update(
      state.entries.map((e) {
        if (set.contains(e.id) && !e.recycled) e.recycledAt = now;
        return e;
      }).toList(),
    );
  }

  Future<void> restore(List<String> ids) async {
    final Set<String> set = ids.toSet();
    await _update(
      state.entries.map((e) {
        if (set.contains(e.id)) e.recycledAt = null;
        return e;
      }).toList(),
    );
  }

  /// 永久删除：**先**把移除条目后的新索引加密落盘（失败则抛错中止，尚未销毁任何
  /// 对象，条目仍完整可用）；**成功后再**对密文对象/缩略图做 随机→零→随机 三遍
  /// 覆写并 truncate/删除，并逐文件检查 [SecureEraseResult] 的失败明细。
  ///
  /// 返回 [LibraryPurgeResult]：`ok == false` 时表示索引已移除但部分密文文件未能
  /// 完成安全覆写（残留为孤儿密文，调用方应提示用户）。密文本身已加密；覆写在
  /// Android 闪存上是 best-effort（FTL 磨损均衡不保证同一物理块擦除）。
  Future<LibraryPurgeResult> purge(List<String> ids) async {
    _ensureWritable();
    final Set<String> set = ids.toSet();
    final List<Entry> targets = state.entries
        .where((e) => set.contains(e.id))
        .toList(growable: false);
    if (targets.isEmpty) {
      return LibraryPurgeResult(requested: ids.length);
    }
    final int epoch = _vaultEpoch;
    final int? handle = _handle;
    final List<Entry> remaining = state.entries
        .where((e) => !set.contains(e.id))
        .toList();
    // 拷贝相簿对象：写盘失败时不能已经原地清掉内存里的封面绑定。
    final List<Album> albums = state.albums.map((Album a) {
      final String? cover = a.coverId;
      return Album(
        id: a.id,
        name: a.name,
        coverId: cover != null && set.contains(cover) ? null : cover,
        order: a.order,
      );
    }).toList();
    final LibraryState next = LibraryState(
      loaded: true,
      entries: remaining,
      albums: albums,
      folders: state.folders,
    );
    // 1) 先持久化新索引；失败直接抛错，目标对象/缩略图一个都不动。
    await _persist(next);
    // 2) 索引已安全移除：更新内存状态（写入期间若锁定/切库则不用旧结果覆盖新会话）。
    if (epoch == _vaultEpoch && handle == _handle) {
      state = next;
    }
    // 3) 移出该条目的缩略图/遮挡预览内存缓存。
    for (final Entry e in targets) {
      _thumbs.remove(e.id);
      veilCache.removeByEntry(e.id);
    }
    // 4) 最后销毁密文对象/缩略图，并如实收集 SecureErase 失败。
    final List<String> failures = <String>[];
    int erasedObjects = 0;
    int erasedThumbs = 0;
    final String? dir = _dirPath;
    if (dir != null) {
      for (final Entry e in targets) {
        final List<(String path, bool isObject)> files =
            <(String path, bool isObject)>[
              ('$dir/objects/${e.id}.cbox', true),
              if (e.thumbRef != null)
                ('$dir/thumbs/${e.thumbRef}.cbox', false),
            ];
        for (final (String path, bool isObject) in files) {
          final File f = File(path);
          try {
            if (!await f.exists()) continue;
            final SecureEraseResult r = await eraseFile(f);
            if (!r.ok) {
              failures.addAll(
                r.failures.isEmpty
                    ? <String>['$path: 覆写删除失败']
                    : r.failures,
              );
            } else if (r.files > 0) {
              if (isObject) {
                erasedObjects++;
              } else {
                erasedThumbs++;
              }
            }
          } catch (err) {
            failures.add('$path: $err');
          }
        }
      }
    }
    unawaited(
      SecurityLog.append(
        'op_purge_entry',
        detail:
            '永久删除 ${targets.length} 个条目'
            '${failures.isEmpty ? '' : '（覆写失败 ${failures.length} 项）'}',
      ),
    );
    return LibraryPurgeResult(
      requested: ids.length,
      removed: targets.length,
      erasedObjects: erasedObjects,
      erasedThumbs: erasedThumbs,
      failures: List<String>.unmodifiable(failures),
    );
  }

  LibraryState get current => state;
  int? get currentHandle => _handle;
  String? get vaultDir => _dirPath;

  // ------------------------- 相簿（D1–D6，id 为标识，名字仅显示） -------------------------

  static String _newAlbumId() {
    final String ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final String rnd = Random.secure()
        .nextInt(0x10000)
        .toRadixString(16)
        .padLeft(4, '0');
    return 'alb-$ts-$rnd';
  }

  List<Album> _sortedAlbums([List<Album>? src]) {
    final List<Album> list = <Album>[...(src ?? state.albums)];
    list.sort((a, b) => a.order.compareTo(b.order));
    return list;
  }

  /// 相簿按 order 升序排列（用于总览与上下移排序）。
  List<Album> get sortedAlbums => _sortedAlbums();

  /// 当前活动条目中属于该相簿的条目（按 takenAt 倒序）。
  List<Entry> albumEntries(String albumId) {
    final List<Entry> list = state.active
        .where((e) => e.albumIds.contains(albumId))
        .toList();
    list.sort((a, b) => b.takenAt.compareTo(a.takenAt));
    return list;
  }

  /// 相簿封面：显式 coverId 仍在本册且未回收，否则自动取本册第一张有缩略图的条目。
  Entry? albumCover(Album album) {
    final List<Entry> list = albumEntries(album.id);
    final String? cid = album.coverId;
    if (cid != null) {
      for (final Entry e in list) {
        if (e.id == cid) return e;
      }
    }
    for (final Entry e in list) {
      if (e.thumbRef != null) return e;
    }
    return list.isEmpty ? null : list.first;
  }

  /// 新建相簿（可同时把若干条目移入）；返回新相簿。
  Future<Album> createAlbum(
    String name, {
    List<String> addEntryIds = const <String>[],
  }) async {
    final String clean = name.trim().isEmpty
        ? (gL10n?.data_album_unnamed ?? '未命名相簿')
        : name.trim();
    final List<Album> albums = _sortedAlbums();
    final int nextOrder = albums.isEmpty ? 0 : albums.last.order + 1;
    final Album album = Album(id: _newAlbumId(), name: clean, order: nextOrder);
    final Set<String> add = addEntryIds.toSet();
    final List<Entry> entries = add.isEmpty
        ? state.entries
        : state.entries.map((e) {
            if (add.contains(e.id) && !e.albumIds.contains(album.id)) {
              e.albumIds.add(album.id);
            }
            return e;
          }).toList();
    await _updateAll(entries, <Album>[...state.albums, album]);
    return album;
  }

  /// 重命名相簿（id 不变，条目绑定不断链）。
  Future<void> renameAlbum(String id, String name) async {
    final String clean = name.trim();
    if (clean.isEmpty) return;
    await _updateAll(
      state.entries,
      state.albums.map((a) {
        if (a.id == id) a.name = clean;
        return a;
      }).toList(),
    );
  }

  /// 删除相簿：只解除绑定，不删除任何内容。
  Future<void> deleteAlbum(String id) async {
    final List<Entry> entries = state.entries.map((e) {
      if (e.albumIds.contains(id)) e.albumIds.remove(id);
      return e;
    }).toList();
    final List<Album> albums = _sortedAlbums()
        .where((a) => a.id != id)
        .toList();
    for (int i = 0; i < albums.length; i++) {
      albums[i].order = i;
    }
    await _updateAll(entries, albums);
  }

  /// 相簿上移/下移（delta=-1 上移，+1 下移），重排 order 并持久化。
  Future<void> moveAlbum(String id, int delta) async {
    final List<Album> albums = _sortedAlbums();
    final int i = albums.indexWhere((a) => a.id == id);
    final int j = i + delta;
    if (i < 0 || j < 0 || j >= albums.length) return;
    final Album tmp = albums[i];
    albums[i] = albums[j];
    albums[j] = tmp;
    for (int k = 0; k < albums.length; k++) {
      albums[k].order = k;
    }
    await _updateAll(state.entries, albums);
  }

  /// 设置相簿封面；entryId 为 null 时恢复自动封面。
  Future<void> setAlbumCover(String albumId, String? entryId) async {
    await _updateAll(
      state.entries,
      state.albums.map((a) {
        if (a.id == albumId) a.coverId = entryId;
        return a;
      }).toList(),
    );
  }

  /// 把条目移入相簿（按相簿 id 关联；可多选）。
  Future<void> addToAlbum(String albumId, List<String> entryIds) async {
    final Set<String> add = entryIds.toSet();
    final bool exists = state.albums.any((a) => a.id == albumId);
    if (!exists) return;
    await _update(
      state.entries.map((e) {
        if (add.contains(e.id) && !e.albumIds.contains(albumId)) {
          e.albumIds.add(albumId);
        }
        return e;
      }).toList(),
    );
  }

  /// 从相簿移除条目（只解绑，不删内容）。
  Future<void> removeFromAlbum(String albumId, List<String> entryIds) async {
    final Set<String> rm = entryIds.toSet();
    await _update(
      state.entries.map((e) {
        if (rm.contains(e.id)) e.albumIds.remove(albumId);
        return e;
      }).toList(),
    );
  }

  /// 输入新名即建册并移入（D4）。
  Future<Album> moveEntriesToNewAlbum(String name, List<String> entryIds) =>
      createAlbum(name, addEntryIds: entryIds);

  // ------------------------- M8 文件页虚拟文件夹（仅 EntryKind.file） -------------------------
  // 索引新增 `folders` 数组 {id, name, parentId, createdAt}（树形单归属）；
  // `Entry.folderId == ''` 表示根。图片/视频不参与文件夹组织，始终在根。

  static String _newFolderId() {
    final String ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final String rnd = Random.secure()
        .nextInt(0x10000)
        .toRadixString(16)
        .padLeft(4, '0');
    return 'fld-$ts-$rnd';
  }

  /// 当前全部文件夹（创建顺序）。
  List<Folder> get folders => List<Folder>.unmodifiable(state.folders);

  Folder? folderById(String id) {
    for (final Folder f in state.folders) {
      if (f.id == id) return f;
    }
    return null;
  }

  /// 条目实际归属的文件夹 id：`folderId` 指向的文件夹已被删除时回退根，
  /// 保证条目在任何情况下都能在某个目录里被看到（不“失踪”）。
  String resolveFolderId(Entry e) {
    final String fid = e.folderId;
    if (fid.isEmpty) return '';
    return folderById(fid) == null ? '' : fid;
  }

  /// 指定文件夹（`''` = 根）下的活动 file 条目；回收站条目不列出。
  List<Entry> entriesOfFolder(String folderId) => state.active
      .where(
        (Entry e) =>
            e.kind == EntryKind.file && resolveFolderId(e) == folderId,
      )
      .toList();

  /// 直接子文件夹（按名称升序）。
  List<Folder> childFolders(String parentId) {
    final List<Folder> list = state.folders
        .where((Folder f) => f.parentId == parentId)
        .toList();
    list.sort(
      (Folder a, Folder b) =>
          a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return list;
  }

  /// 面包屑路径：根 → … → 目标文件夹（不含根占位，目标为 `''` 时为空列表）。
  List<Folder> folderPath(String folderId) {
    final List<Folder> path = <Folder>[];
    String cursor = folderId;
    // 环保护：正常数据不会有环，最多走 folders.length + 1 步。
    final int maxDepth = state.folders.length + 1;
    while (cursor.isNotEmpty && path.length <= maxDepth) {
      final Folder? f = folderById(cursor);
      if (f == null) break;
      path.insert(0, f);
      cursor = f.parentId;
    }
    return path;
  }

  /// 子树（含自身）内全部文件夹 id。
  Set<String> subtreeFolderIds(String id) {
    final Set<String> ids = <String>{id};
    bool changed = true;
    while (changed) {
      changed = false;
      for (final Folder f in state.folders) {
        if (ids.contains(f.parentId) && ids.add(f.id)) changed = true;
      }
    }
    return ids;
  }

  /// 新建文件夹（`parentId == ''` = 根级）；返回新文件夹。
  Future<Folder> createFolder(String name, {String parentId = ''}) async {
    final String clean = name.trim().isEmpty
        ? (gL10n?.folder_unnamed ?? '未命名文件夹')
        : name.trim();
    if (parentId.isNotEmpty && folderById(parentId) == null) {
      throw StateError(
        gL10n?.folder_err_not_found(parentId) ?? '目标文件夹不存在：$parentId',
      );
    }
    final Folder folder = Folder(
      id: _newFolderId(),
      name: clean,
      parentId: parentId,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _updateAll(
      state.entries,
      state.albums,
      folders: <Folder>[...state.folders, folder],
    );
    return folder;
  }

  /// 重命名文件夹（id 与父子关系不变，条目绑定不断链）。
  Future<void> renameFolder(String id, String name) async {
    final String clean = name.trim();
    if (clean.isEmpty || folderById(id) == null) return;
    await _updateAll(
      state.entries,
      state.albums,
      folders: state.folders.map((Folder f) {
        if (f.id == id) f.name = clean;
        return f;
      }).toList(),
    );
  }

  /// 删除文件夹：整个子树移除；其中**未回收**的条目一并移入回收站
  /// （与 [moveToRecycle] 相同的软删除语义：只写 `recycledAt`，对象不销毁，
  /// 可在回收站恢复）。已在回收站的条目保持原状；恢复时其 folderId 指向的
  /// 文件夹已不存在，由 [resolveFolderId] 回退到根目录。
  Future<void> deleteFolder(String id) async {
    if (folderById(id) == null) return;
    final Set<String> subtree = subtreeFolderIds(id);
    final int now = DateTime.now().millisecondsSinceEpoch;
    final List<Entry> entries = state.entries.map((Entry e) {
      if (!e.recycled && subtree.contains(e.folderId)) e.recycledAt = now;
      return e;
    }).toList();
    final List<Folder> folders = state.folders
        .where((Folder f) => !subtree.contains(f.id))
        .toList();
    await _updateAll(entries, state.albums, folders: folders);
  }

  /// 把条目移入文件夹（多选批量）。仅 `EntryKind.file` 归属文件夹；
  /// 图片/视频不受影响（保持根目录）。
  Future<void> moveEntriesToFolder(List<String> ids, String folderId) async {
    final Set<String> set = ids.toSet();
    if (set.isEmpty) return;
    if (folderId.isNotEmpty && folderById(folderId) == null) {
      throw StateError(
        gL10n?.folder_err_not_found(folderId) ?? '目标文件夹不存在：$folderId',
      );
    }
    await _update(
      state.entries.map((Entry e) {
        if (set.contains(e.id)) {
          e.folderId = e.kind == EntryKind.file ? folderId : '';
        }
        return e;
      }).toList(),
    );
  }

  Future<void> moveEntryToFolder(String id, String folderId) =>
      moveEntriesToFolder(<String>[id], folderId);

  /// 移动文件夹（改父级）。禁止移入自身或自己的子树（防成环）；
  /// 目标父级必须已存在。目标与当前父级相同则无操作。
  Future<void> moveFolder(String id, String newParentId) async {
    final Folder? folder = folderById(id);
    if (folder == null) return;
    if (newParentId == folder.parentId) return;
    if (newParentId.isNotEmpty) {
      if (folderById(newParentId) == null) {
        throw StateError(
          gL10n?.folder_err_not_found(newParentId) ??
              '目标文件夹不存在：$newParentId',
        );
      }
      if (subtreeFolderIds(id).contains(newParentId)) {
        throw StateError(
          gL10n?.folder_err_cycle ?? '不能把文件夹移动到自身或它的子文件夹',
        );
      }
    }
    await _updateAll(
      state.entries,
      state.albums,
      folders: state.folders.map((Folder f) {
        if (f.id == id) f.parentId = newParentId;
        return f;
      }).toList(),
    );
  }

  /// 导入默认目标：把本次导入的 file 条目标落到 [folderId]（图片/视频不
  /// 受影响，始终根目录）。在 `addImported` **之前**调用，随导入一并加密
  /// 落盘，不单独写索引；[folderId] 为空/不存在或条目已在子文件夹时无操作。
  Future<void> setFolderOfImports(
    List<Entry> imported,
    String folderId,
  ) async {
    if (folderId.isEmpty || imported.isEmpty) return;
    if (folderById(folderId) == null) return;
    for (final Entry e in imported) {
      if (e.kind == EntryKind.file && e.folderId.isEmpty) e.folderId = folderId;
    }
  }

  Future<void> setPhashBatch(Map<String, String> hashes) async {
    if (hashes.isEmpty) return;
    await _update(
      state.entries.map((e) {
        final String? h = hashes[e.id];
        if (h != null) e.phash = h;
        return e;
      }).toList(),
    );
  }

  /// 解密缩略图（供网格加载）；走内存 LRU（按字节计量，null 作为有界 miss 缓存）。
  Uint8List? readThumb(Entry e) {
    final int? h = _handle;
    if (h == null) return null;
    return _thumbs.getOrLoad(
      e.id,
      () => ImportServiceBridge.readThumb(_core, _dirPath, h, e),
    );
  }

  /// 仅取内存缓存命中（刷新 LRU）；首次构建直接探缓存，不阻塞 UI 线程。
  Uint8List? peekThumb(Entry e) => _thumbs.peek(e.id);

  /// 异步解密缩略图：文件读取走 Dart IO（不阻塞 UI），命中/负缓存立即返回；
  /// 同一条目并发请求合并（in-flight 去重）；切换库/锁定时旧结果按 epoch 丢弃。
  Future<Uint8List?> loadThumb(Entry e) {
    final int? h = _handle;
    if (h == null) return Future<Uint8List?>.value(null);
    final Uint8List? hit = _thumbs.peek(e.id);
    if (hit != null) return Future<Uint8List?>.value(hit);
    if (_thumbs.isMiss(e.id)) return Future<Uint8List?>.value(null);
    final Future<Uint8List?>? inflight = _thumbInflight[e.id];
    if (inflight != null) return inflight;
    final int epoch = _thumbEpoch;
    final Future<Uint8List?> f = _loadThumbAsync(e, h, epoch);
    _thumbInflight[e.id] = f;
    f.whenComplete(() {
      if (identical(_thumbInflight[e.id], f)) _thumbInflight.remove(e.id);
    });
    return f;
  }

  Future<Uint8List?> _loadThumbAsync(Entry e, int handle, int epoch) async {
    final String? ref = e.thumbRef;
    final String? dir = _dirPath;
    if (ref == null || dir == null) return null;
    final File f = File('$dir/thumbs/$ref.cbox');
    try {
      if (!await f.exists()) {
        if (epoch == _thumbEpoch) _thumbs.recordMiss(e.id);
        return null;
      }
      final Uint8List cipher = await f.readAsBytes();
      if (epoch != _thumbEpoch || _handle != handle) return null;
      // 解密必须留在持有 VMK 句柄的主 isolate；文件 IO 已异步让出。
      final Uint8List plain = _core.decryptBytes(handle, cipher);
      if (epoch != _thumbEpoch || _handle != handle) return null;
      _thumbs.put(e.id, plain);
      return plain;
    } catch (_) {
      if (epoch == _thumbEpoch) _thumbs.recordMiss(e.id);
      return null;
    }
  }

  /// 网格滚动/首屏预取：不阻塞、不 await；命中/在途/负缓存自动去重。
  /// [limit] 限制本次发起的数量，避免一次预取太多把当前可见项挤出 LRU。
  void prefetchThumbs(Iterable<Entry> entries, {int limit = 12}) {
    if (_handle == null) return;
    int started = 0;
    for (final Entry e in entries) {
      if (started >= limit) break;
      if (_thumbs.containsKey(e.id) ||
          _thumbs.isMiss(e.id) ||
          _thumbInflight.containsKey(e.id)) {
        continue;
      }
      unawaited(loadThumb(e));
      started++;
    }
  }

  /// 记录视频续播位置（毫秒；0 = 从头）。只原地更新 Entry 并落盘，不触发 state 通知：
  /// 播放进度不参与界面展示，避免播放中每几秒重建图片/视频网格。索引落盘仍加密。
  Future<void> savePlaybackPosition(String id, int positionMs) async {
    final int safe = positionMs < 0 ? 0 : positionMs;
    for (final Entry e in state.entries) {
      if (e.id != id) continue;
      if (e.playbackPositionMs == safe) return;
      _ensureWritable();
      final int previous = e.playbackPositionMs;
      e.playbackPositionMs = safe;
      try {
        await _persist(state);
      } catch (_) {
        e.playbackPositionMs = previous; // 落盘失败回滚内存，保持与磁盘一致
        rethrow;
      }
      return;
    }
  }

  /// 关闭「记忆播放位置」时清除所有已存续播点（不保留观看进度）。
  Future<void> clearPlaybackPositions() async {
    final List<Entry> changed = state.entries
        .where((Entry e) => e.playbackPositionMs != 0)
        .toList();
    if (changed.isEmpty) return;
    _ensureWritable();
    final List<int> previous = changed
        .map((Entry e) => e.playbackPositionMs)
        .toList();
    for (final Entry e in changed) {
      e.playbackPositionMs = 0;
    }
    try {
      await _persist(state);
    } catch (_) {
      for (int i = 0; i < changed.length; i++) {
        changed[i].playbackPositionMs = previous[i];
      }
      rethrow;
    }
  }

  /// 解密对象原文（供查看器加载）。
  Uint8List? readObject(Entry e) => _handle == null
      ? null
      : ImportServiceBridge.readObject(_core, _dirPath, _handle!, e);
}

/// 轻量读取桥（与 ImportService 共用同一磁盘布局）。
abstract final class ImportServiceBridge {
  static String _dir(String? d) =>
      d ??
      debugDesktopVaultRootOverride ??
      '${Directory.systemTemp.path}/cipher_shield_test_vault';

  static Uint8List? readThumb(CbxCore core, String? dir, int handle, Entry e) {
    final String? ref = e.thumbRef;
    if (ref == null) return null;
    final File f = File('${_dir(dir)}/thumbs/$ref.cbox');
    if (!f.existsSync()) return null;
    try {
      return core.decryptBytes(handle, f.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  static Uint8List? readObject(CbxCore core, String? dir, int handle, Entry e) {
    final File f = File('${_dir(dir)}/objects/${e.id}.cbox');
    if (!f.existsSync()) return null;
    try {
      return core.decryptBytes(handle, f.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }
}

final NotifierProvider<LibraryController, LibraryState> libraryProvider =
    NotifierProvider<LibraryController, LibraryState>(LibraryController.new);
