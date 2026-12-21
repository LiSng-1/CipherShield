// 视频也能归入相簿（用户需求：相簿 Album ≠ 文件夹 relPath，本文件只覆盖相簿）：
// ① 数据契约：视频条目移入/移出相簿、相簿内视频计数——albumIds 为通用多对多
//    关联，addToAlbum/removeFromAlbum/albumEntries 均无类型过滤，图片视频共用。
// ② 多选批量：视频条目选中后批量条的「加入相簿」按钮可用（无类型分支隐藏）。
// ③ 播放器入口（本次核心）：视频播放页顶部显示相簿状态（未加入/相簿名），
//    点击「移入相簿」打开与图片侧共用的 showMoveToAlbumSheet，选册后状态即时刷新。
// ④ 相簿详情：视频条目正常显示（缩略图占位）、计数正确、点击跳转视频播放器；
//    长按菜单「移动到其他相簿…」→「从「X」移除」可把视频移出本相簿。
//
// 库控制器用内存 fake（覆写 build 与相簿增删为内存实现，不落盘）：真实
// LibraryController 的索引写回绑定共享桌面测试目录 cipher_shield_test_vault，
// 与 album_test / media_multiselect_gesture_test 等并行运行时会互删对方库文件；
// 真实相簿方法本身无类型过滤（见 library_controller.addToAlbum/removeFromAlbum，
// 已由 album_test 在图片条目上覆盖），本文件在视频条目上验证同一契约与 UI 接线。

import 'package:cipher_shield/bridge/pip_bridge.dart';
import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/security/privacy_signal.dart';
import 'package:cipher_shield/ui/ds/ds_list_tile.dart';
import 'package:cipher_shield/ui/pages/album_detail_page.dart';
import 'package:cipher_shield/ui/pages/video_player_page.dart';
import 'package:cipher_shield/ui/widgets/sel_batch_bar.dart';
import 'package:cipher_shield/ui/widgets/sel_selection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// 视频条目（默认未加入任何相簿）。
Entry _video(String id, {List<String> albumIds = const <String>[]}) => Entry(
  id: id,
  kind: EntryKind.video,
  fileName: '$id.mp4',
  plainSize: 2048,
  plainSha256: 'sha-$id',
  takenAt: 1000,
  importedAt: 1000,
  albumIds: List<String>.of(albumIds),
  objSalt: '',
);

/// 图片条目（用于混合相簿计数）。
Entry _image(String id) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: '$id.jpg',
  plainSize: 1024,
  plainSha256: 'sha-$id',
  takenAt: 2000,
  importedAt: 2000,
  objSalt: '',
);

/// 内存版库控制器：状态与相簿增删全部在内存完成（不写 index.enc、不碰共享
/// 测试目录）；读取类方法（albumEntries/albumCover/sortedAlbums）走真实实现。
class _AlbumFakeLibrary extends LibraryController {
  _AlbumFakeLibrary({
    required List<Entry> entries,
    required List<Album> albums,
  }) : _entries = List<Entry>.of(entries),
       _albums = List<Album>.of(albums);

  final List<Entry> _entries;
  final List<Album> _albums;
  int _seq = 0;

  /// 重建 LibraryState 以通知监听方（相簿状态行/相簿详情随库变化刷新）。
  void _emit() {
    state = LibraryState(
      loaded: true,
      entries: List<Entry>.of(_entries),
      albums: List<Album>.of(_albums),
    );
  }

  @override
  LibraryState build() => LibraryState(
    loaded: true,
    entries: List<Entry>.of(_entries),
    albums: List<Album>.of(_albums),
  );

  /// 播放器无可播句柄：走「保险箱未解锁」错误分支，只验证相簿 UI/状态接线。
  @override
  int? get currentHandle => null;

  @override
  String? get vaultDir => null;

  @override
  Future<void> savePlaybackPosition(String id, int positionMs) async {}

  @override
  Future<Album> createAlbum(
    String name, {
    List<String> addEntryIds = const <String>[],
  }) async {
    final String clean = name.trim().isEmpty ? '未命名相簿' : name.trim();
    final Album album = Album(
      id: 'alb-fake-${_seq++}',
      name: clean,
      order: _albums.length,
    );
    _albums.add(album);
    final Set<String> add = addEntryIds.toSet();
    for (final Entry e in _entries) {
      if (add.contains(e.id) && !e.albumIds.contains(album.id)) {
        e.albumIds.add(album.id);
      }
    }
    _emit();
    return album;
  }

  @override
  Future<void> addToAlbum(String albumId, List<String> entryIds) async {
    if (!_albums.any((Album a) => a.id == albumId)) return;
    final Set<String> add = entryIds.toSet();
    for (final Entry e in _entries) {
      if (add.contains(e.id) && !e.albumIds.contains(albumId)) {
        e.albumIds.add(albumId);
      }
    }
    _emit();
  }

  @override
  Future<void> removeFromAlbum(String albumId, List<String> entryIds) async {
    final Set<String> rm = entryIds.toSet();
    for (final Entry e in _entries) {
      if (rm.contains(e.id)) e.albumIds.remove(albumId);
    }
    _emit();
  }
}

/// 挂载页面（不作用域共享，各用例自建 container）。
Future<void> _pumpPage(
  WidgetTester tester,
  ProviderContainer container,
  Widget page,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: page),
    ),
  );
  // 让 _open 等 initState 微任务跑完（错误分支/状态行落定）。
  await tester.pump();
  await tester.pump();
}

/// 卸载整棵树 + 让 SnackBar 的 4s 关闭定时器走完，避免用例收尾残留定时器。
Future<void> _tearDownTree(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

/// 播放页/详情页等价收尾（无 SnackBar 场景也可直接调用）。
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

/// 真实手机视口（600×1200 逻辑像素）：默认 800×600 过矮，相簿条目菜单等
/// 不可滚动弹层在矮屏下会溢出（与视频无关的既有短屏布局限制）。
void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
}

/// 等待目标文案出现（弹层路由在点击后约一两帧才构建，pumpAndSettle 直接接
/// 在 tap 后可能过早返回；这里按帧推进直到出现或超时）。
Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (int i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(finder, findsOneWidget);
}

void main() {
  setUp(() {
    // 拦截发往原生的 cbx/pip 调用（isSupported/isInPip/setAutoPip/setActions），
    // 让播放页的平台媒体初始化在 FakeAsync 下确定完成（与 video_keepalive 同法）。
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('cbx/pip'), (
          MethodCall call,
        ) async {
          switch (call.method) {
            case 'isSupported':
              return true;
            case 'isInPip':
              return PipBridge.instance.inPip.value;
            default:
              return null;
          }
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('cbx/pip'), null);
      mediaKeepAlive.value = false;
      PipBridge.instance.inPip.value = false;
    });
  });

  test('视频条目移入/移出相簿与相簿内视频计数（albumIds 通用关联）', () async {
    final Entry video = _video('vid-1');
    final Entry image = _image('img-1');
    final _AlbumFakeLibrary lib = _AlbumFakeLibrary(
      entries: <Entry>[video, image],
      albums: <Album>[Album(id: 'alb-a', name: '旅行', order: 0)],
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => lib)],
    );
    addTearDown(container.dispose);
    final LibraryController ctl = container.read(libraryProvider.notifier);

    expect(ctl.albumEntries('alb-a'), isEmpty);

    // 移入视频：相簿内视频计数 = 1
    await ctl.addToAlbum('alb-a', <String>['vid-1']);
    expect(ctl.albumEntries('alb-a').single.id, 'vid-1');
    expect(ctl.albumEntries('alb-a').single.kind, EntryKind.video);
    expect(video.albumIds, contains('alb-a'));

    // 混合相簿：图片与视频共存计数
    await ctl.addToAlbum('alb-a', <String>['img-1']);
    expect(ctl.albumEntries('alb-a'), hasLength(2));

    // 移出视频：只解绑不删内容，图片仍在册内
    await ctl.removeFromAlbum('alb-a', <String>['vid-1']);
    expect(
      ctl.albumEntries('alb-a').map((Entry e) => e.id).toList(),
      <String>['img-1'],
    );
    expect(video.albumIds, isEmpty);
    expect(container.read(libraryProvider).active, hasLength(2));

    // 新建相簿并直接移入视频
    final Album created = await ctl.createAlbum(
      '夜景',
      addEntryIds: <String>['vid-1'],
    );
    expect(ctl.albumEntries(created.id).single.kind, EntryKind.video);
    expect(created.name, '夜景');
  });

  testWidgets('视频多选批量条：「加入相簿」按钮可用（无类型分支隐藏）', (
    WidgetTester tester,
  ) async {
    final SelectionCapabilities caps = selectionCapabilitiesFor(<Entry>[
      _video('vid-1'),
      _video('vid-2'),
    ]);
    expect(caps.count, 2);
    expect(caps.canAddToAlbum, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelBatchBar(
            capabilities: caps,
            allSelected: false,
            onToggleSelectAll: () {},
            onFavorite: () {},
            onUnfavorite: () {},
            onAddToAlbum: () {},
            onExportEncrypted: () {},
            onRecycle: () {},
            onExit: () {},
          ),
        ),
      ),
    );
    final Finder albumAction = find.ancestor(
      of: find.text('加入相簿'),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(albumAction.first).onTap, isNotNull);

    // 提交中（busy）→ 按钮禁用（可用态只与忙碌/选中有关，与类型无关）。
    final SelectionCapabilities busy = selectionCapabilitiesFor(<Entry>[
      _video('vid-1'),
    ], busy: true);
    expect(busy.canAddToAlbum, isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SelBatchBar(
            capabilities: busy,
            allSelected: false,
            onToggleSelectAll: () {},
            onFavorite: () {},
            onUnfavorite: () {},
            onAddToAlbum: () {},
            onExportEncrypted: () {},
            onRecycle: () {},
            onExit: () {},
          ),
        ),
      ),
    );
    expect(tester.widget<InkWell>(albumAction.first).onTap, isNull);
    await _unmount(tester);
  });

  testWidgets('视频播放页：相簿状态行 + 「移入相簿」入口（打开弹层并移入）', (
    WidgetTester tester,
  ) async {
    _usePhoneViewport(tester);
    final Entry video = _video('vid-1');
    final _AlbumFakeLibrary lib = _AlbumFakeLibrary(
      entries: <Entry>[video],
      albums: <Album>[Album(id: 'alb-a', name: '旅行', order: 0)],
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => lib)],
    );
    addTearDown(container.dispose);

    await _pumpPage(
      tester,
      container,
      VideoPlayerPage(entries: <Entry>[video], initialIndex: 0),
    );

    // 相簿状态行（未加入）+ 相簿入口按钮都在顶部控制条内。
    expect(find.byKey(const ValueKey('video.albumStatus')), findsOneWidget);
    expect(find.text('未加入相簿'), findsOneWidget);
    expect(find.byKey(const ValueKey('video.moveToAlbum')), findsOneWidget);

    // 点击入口 → 与图片侧共用的「添加到相簿」弹层。
    await tester.tap(find.byKey(const ValueKey('video.moveToAlbum')));
    await _waitFor(tester, find.text('添加到相簿'));
    await tester.pumpAndSettle();

    // 点选已有相簿 → 当前视频移入，弹层关闭并提示。
    await tester.tap(find.widgetWithText(DsListTile, '旅行'));
    await _waitFor(tester, find.text('相簿：旅行'));
    await tester.pumpAndSettle();

    expect(video.albumIds, contains('alb-a'));
    expect(find.text('未加入相簿'), findsNothing);

    await _tearDownTree(tester);
  });

  testWidgets('相簿详情：视频条目显示 / 计数 / 点击进播放器 / 移出本相簿', (
    WidgetTester tester,
  ) async {
    _usePhoneViewport(tester);
    final Entry video = _video('vid-1', albumIds: <String>['alb-a']);
    final _AlbumFakeLibrary lib = _AlbumFakeLibrary(
      entries: <Entry>[video],
      albums: <Album>[Album(id: 'alb-a', name: '旅行', order: 0)],
    );
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => lib)],
    );
    addTearDown(container.dispose);

    await _pumpPage(tester, container, AlbumDetailPage(albumId: 'alb-a'));

    // 册内统计与视频缩略图占位。
    expect(find.textContaining('1 项'), findsOneWidget);
    expect(find.byIcon(Icons.movie_outlined), findsOneWidget);

    // 点击视频条目 → 进入视频播放器（只接收视频条目）。
    await tester.tap(find.byIcon(Icons.movie_outlined));
    await _waitFor(tester, find.byType(VideoPlayerPage));
    await tester.pump(); // 等 _open 微任务走完（无可播句柄 → 错误态，无转圈）
    expect(find.byType(VideoPlayerPage), findsOneWidget);

    // 返回相簿详情（路由退场有动画，需 pumpAndSettle 后页面才真正卸载）。
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(VideoPlayerPage), findsNothing);

    // 长按条目 → 移动到其他相簿… → 从「旅行」移除（只移出本相簿，不删内容）。
    await tester.longPress(find.byIcon(Icons.movie_outlined));
    await _waitFor(tester, find.text('移动到其他相簿…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到其他相簿…'));
    await _waitFor(tester, find.text('从「旅行」移除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从「旅行」移除'));
    await _waitFor(tester, find.text('相簿里还没有内容'));
    await tester.pumpAndSettle();

    expect(video.albumIds, isEmpty);
    expect(container.read(libraryProvider).active, hasLength(1));

    await _tearDownTree(tester);
  });
}
