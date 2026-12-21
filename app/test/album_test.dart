import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/isolated_vault_dir.dart';

Entry _entry(String id, String name, int takenAt, {int size = 100}) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: name,
  plainSize: size,
  plainSha256: 'sha-$id',
  takenAt: takenAt,
  importedAt: takenAt,
  objSalt: '',
);

void main() {
  setUp(() => startIsolatedVault('album'));

  tearDown(endIsolatedVault);

  test('album D1-D6: id-keyed create/rename/reorder/cover/bind/unbind/delete + persistence', () async {
    final Directory dir = isolatedVaultRoot;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    dir.createSync(recursive: true);

    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    File('${dir.path}/vault.meta').writeAsStringSync(created.metaJson);
    core.close(created.handle);

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(libraryProvider);
    final bool ok = await container
        .read(vaultControllerProvider.notifier)
        .unlock('abcdefghij');
    expect(ok, isTrue);
    // 等待库控制器随解锁异步加载索引
    await Future<void>.delayed(const Duration(milliseconds: 120));

    final LibraryController ctl = container.read(libraryProvider.notifier);
    await ctl.addImported(<Entry>[
      _entry('ent-a', 'a.png', 100),
      _entry('ent-b', 'b.png', 200),
      _entry('ent-c', 'c.png', 300),
    ]);
    expect(container.read(libraryProvider).active.length, 3);

    // D6：id 为标识，名字仅显示用
    final Album a1 = await ctl.createAlbum(
      '旅行',
      addEntryIds: <String>['ent-a', 'ent-b'],
    );
    expect(a1.id, startsWith('alb-'));
    expect(a1.name, '旅行');
    expect(
      container
          .read(libraryProvider)
          .entries
          .firstWhere((e) => e.id == 'ent-a')
          .albumIds,
      contains(a1.id),
    );

    // 改名不断链
    await ctl.renameAlbum(a1.id, '川西');
    final Album renamed = container
        .read(libraryProvider)
        .albums
        .firstWhere((a) => a.id == a1.id);
    expect(renamed.name, '川西');
    expect(ctl.albumEntries(a1.id).map((e) => e.id).toSet(), <String>{
      'ent-a',
      'ent-b',
    });

    // D1：排序落地 order
    final Album a2 = await ctl.createAlbum('家人');
    expect(a2.order, greaterThan(a1.order));
    await ctl.moveAlbum(a2.id, -1);
    expect(ctl.sortedAlbums.first.id, a2.id);
    expect(ctl.sortedAlbums.map((a) => a.order).toList(), <int>[0, 1]);
    await ctl.moveAlbum(a2.id, -1); // 已到顶：无操作
    expect(ctl.sortedAlbums.first.id, a2.id);
    await ctl.moveAlbum(a2.id, 1);
    expect(ctl.sortedAlbums.first.id, a1.id);

    // D3：设置封面 / 自动封面
    await ctl.setAlbumCover(a1.id, 'ent-b');
    expect(
      ctl
          .albumCover(
            container
                .read(libraryProvider)
                .albums
                .firstWhere((a) => a.id == a1.id),
          )
          ?.id,
      'ent-b',
    );
    await ctl.setAlbumCover(a1.id, null);
    expect(
      ctl
          .albumCover(
            container
                .read(libraryProvider)
                .albums
                .firstWhere((a) => a.id == a1.id),
          )
          ?.id,
      isNotNull,
    );

    // 移入 / 移出（只解绑不删内容）
    await ctl.addToAlbum(a2.id, <String>['ent-c']);
    expect(ctl.albumEntries(a2.id).single.id, 'ent-c');
    await ctl.removeFromAlbum(a2.id, <String>['ent-c']);
    expect(ctl.albumEntries(a2.id), isEmpty);
    expect(container.read(libraryProvider).active.length, 3);

    // D4：输入新名即建册并移入
    final Album a3 = await ctl.moveEntriesToNewAlbum('临时', <String>['ent-c']);
    expect(a3.name, '临时');
    expect(ctl.albumEntries(a3.id).single.id, 'ent-c');

    // 删除相簿：只解绑
    await ctl.deleteAlbum(a1.id);
    expect(
      container.read(libraryProvider).albums.any((a) => a.id == a1.id),
      isFalse,
    );
    expect(
      container
          .read(libraryProvider)
          .entries
          .any((e) => e.albumIds.contains(a1.id)),
      isFalse,
    );
    expect(container.read(libraryProvider).active.length, 3);

    // 索引已加密落盘：不含明文相簿名
    final File idx = File('${dir.path}/index.enc');
    expect(idx.existsSync(), isTrue);
    final Uint8List raw = idx.readAsBytesSync();
    final String rawStr = String.fromCharCodes(raw);
    expect(rawStr.contains('临时'), isFalse);
    expect(rawStr.contains('家人'), isFalse);
    expect(String.fromCharCodes(raw.sublist(0, 4)), 'CBXI');
  });
}
