import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/data/app_settings.dart';
import 'package:cipher_shield/data/import_service.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/data/playback_resume.dart';
import 'package:cipher_shield/data/vault_controller.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/isolated_vault_dir.dart';

Entry _video(String id) => Entry(
  id: id,
  kind: EntryKind.video,
  fileName: '$id.mp4',
  plainSize: 100,
  plainSha256: 'sha-$id',
  takenAt: 1000,
  importedAt: 1000,
  objSalt: '',
);

void main() {
  setUp(() => startIsolatedVault('ui_behavior'));

  tearDown(endIsolatedVault);

  group('播放进度规则（playback_resume）', () {
    test('保存归一化：正常保留；0/负数/末尾 1s 内/越界记 0', () {
      expect(playbackPositionToSave(12345, 60000), 12345);
      expect(playbackPositionToSave(0, 60000), 0);
      expect(playbackPositionToSave(-5, 60000), 0);
      expect(playbackPositionToSave(59000, 60000), 0); // 末尾 1s 内 = 已看完
      expect(playbackPositionToSave(60000, 60000), 0);
      expect(playbackPositionToSave(70000, 60000), 0);
      expect(playbackPositionToSave(5000, 0), 0); // 时长未知
    });

    test('恢复起始位置：合法续播点优先；看完从 0；无续播点时按原规则跳片头', () {
      // 正常续播
      expect(
        resumeStartPositionMs(
          savedMs: 30000,
          durationMs: 60000,
          introSkipMs: 5000,
        ),
        30000,
      );
      // 续播点贴近结尾/越界 → 丢弃，再尝试片头跳过
      expect(
        resumeStartPositionMs(
          savedMs: 59500,
          durationMs: 60000,
          introSkipMs: 5000,
        ),
        5000,
      );
      expect(
        resumeStartPositionMs(
          savedMs: 99000,
          durationMs: 60000,
          introSkipMs: 5000,
        ),
        5000,
      );
      // 无续播点：原有片头跳过规则（必须片头后仍 >1s）
      expect(
        resumeStartPositionMs(savedMs: 0, durationMs: 60000, introSkipMs: 5000),
        5000,
      );
      expect(
        resumeStartPositionMs(savedMs: 0, durationMs: 6000, introSkipMs: 5000),
        0,
      );
      expect(
        resumeStartPositionMs(savedMs: 0, durationMs: 0, introSkipMs: 5000),
        0,
      );
    });

    test('Entry JSON 往返保留 playbackPositionMs，旧索引缺省为 0', () {
      final Entry e = _video('ent-v')..playbackPositionMs = 43210;
      final Entry back = Entry.fromJson(
        jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>,
      );
      expect(back.playbackPositionMs, 43210);
      final Map<String, dynamic> old = e.toJson()..remove('playbackPositionMs');
      expect(Entry.fromJson(old).playbackPositionMs, 0);
    });
  });

  test('ImportService.fromSettings 读取 thumbQualityPx，异步导入按该宽度生成缩略图', () async {
    final Directory tmp = Directory.systemTemp.createTempSync(
      'cbx_thumb_setting',
    );
    addTearDown(() => tmp.deleteSync(recursive: true));
    final Directory src = Directory('${tmp.path}/src')
      ..createSync(recursive: true);
    final Directory vault = Directory('${tmp.path}/vault')
      ..createSync(recursive: true);
    final img.Image im = img.Image(width: 640, height: 480);
    img.fill(im, color: img.ColorRgb8(30, 120, 220));
    File('${src.path}/photo.jpg')
        .writeAsBytesSync(img.encodeJpg(im, quality: 90));

    final CbxCore core = CbxCore.instance();
    final created = core.createVault('abcdefghij', mKib: 1024, t: 1, p: 1);
    addTearDown(() => core.close(created.handle));
    final AppSettings settings = AppSettings()..thumbQualityPx = 128;
    final ImportService svc = ImportService.fromSettings(
      core: core,
      vaultDir: vault.path,
      handle: created.handle,
      settings: settings,
    );
    expect(svc.thumbPx, 128);

    // importDirectoryAsync 走异步路径（后台 isolate 解码/缩放/编码）。
    final ImportOutcome out = await svc.importDirectoryAsync(src);
    expect(out.errors, isEmpty);
    final Entry e = out.imported.single;
    expect(e.width, 640);
    expect(e.height, 480);
    expect(e.thumbRef, isNotNull);
    final Uint8List thumb = svc.readThumb(e)!;
    final img.Image? decoded = img.decodeJpg(thumb);
    expect(decoded, isNotNull);
    expect(decoded!.width, 128);
  });

  test('LibraryController：续播点写入加密索引，锁定重载后仍在；关闭记忆可清除', () async {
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
    final VaultController vault = container.read(
      vaultControllerProvider.notifier,
    );
    expect(await vault.unlock('abcdefghij'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final LibraryController ctl = container.read(libraryProvider.notifier);
    await ctl.addImported(<Entry>[_video('ent-v')]);

    await ctl.savePlaybackPosition('ent-v', 43210);
    expect(
      container.read(libraryProvider).entries.single.playbackPositionMs,
      43210,
    );

    // 锁定 → 解锁会从加密索引重新加载，验证续播点已落盘。
    vault.lock();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await vault.unlock('abcdefghij'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(
      container.read(libraryProvider).entries.single.playbackPositionMs,
      43210,
    );

    await ctl.clearPlaybackPositions();
    expect(
      container.read(libraryProvider).entries.single.playbackPositionMs,
      0,
    );
  });
}
