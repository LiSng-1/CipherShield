import 'dart:async';
import 'dart:typed_data';

import 'package:cipher_shield/data/library_controller.dart';
import 'package:cipher_shield/data/models.dart';
import 'package:cipher_shield/ui/widgets/async_thumb.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

Uint8List _png(int seed) {
  final img.Image im = img.Image(width: 4, height: 4);
  img.fill(
    im,
    color: img.ColorRgb8(
      (seed * 37) % 256,
      (seed * 71) % 256,
      (seed * 113) % 256,
    ),
  );
  return Uint8List.fromList(img.encodePng(im));
}

Entry _entry(String id, String thumbRef) => Entry(
  id: id,
  kind: EntryKind.image,
  fileName: '$id.png',
  plainSize: 4,
  plainSha256: id,
  takenAt: 0,
  importedAt: 0,
  objSalt: 'salt',
  thumbRef: thumbRef,
);

/// 可控假库：缓存命中同步返回；未命中返回测试可手动完成的 Future。
class _FakeLibrary extends LibraryController {
  _FakeLibrary(this.entries);

  final List<Entry> entries;
  final Map<String, Uint8List> cache = <String, Uint8List>{};
  final Map<String, List<Completer<Uint8List?>>> pending =
      <String, List<Completer<Uint8List?>>>{};

  static String keyOf(Entry e) => '${e.id}|${e.thumbRef}';

  @override
  LibraryState build() => LibraryState(loaded: true, entries: entries);

  @override
  Uint8List? peekThumb(Entry e) => cache[keyOf(e)];

  @override
  Uint8List? readThumb(Entry e) => cache[keyOf(e)];

  @override
  Future<Uint8List?> loadThumb(Entry e) {
    final Completer<Uint8List?> c = Completer<Uint8List?>();
    pending.putIfAbsent(keyOf(e), () => <Completer<Uint8List?>>[]).add(c);
    // 模拟真实库：加载成功后写入内存缓存。
    return c.future.then((Uint8List? value) {
      if (value != null) cache[keyOf(e)] = value;
      return value;
    });
  }
}

Widget _app(ProviderContainer container, Widget child) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(width: 46, height: 46, child: child),
        ),
      ),
    ),
  );
}

/// 完成闸门后，await/then 续体（含 setState）可能晚于本次 pump 的建帧：
/// 连续 pump 两次，确保请求完成后的状态已反映到 widget 树。
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Uint8List _shownBytes(WidgetTester tester) {
  final Image image = tester.widget<Image>(find.byType(Image));
  final ImageProvider provider = image.image;
  if (provider is ResizeImage) {
    return (provider.imageProvider as MemoryImage).bytes;
  }
  return (provider as MemoryImage).bytes;
}

void main() {
  testWidgets('换条目命中缓存：旧条目延迟返回不得覆盖新条目字节', (
    WidgetTester tester,
  ) async {
    final Entry a = _entry('a', 'ta');
    final Entry b = _entry('b', 'tb');
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b]);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);

    final Uint8List oldBytes = _png(1);
    final Uint8List newBytes = _png(2);

    await tester.pumpWidget(_app(container, CbxThumb(entry: a)));
    // A 未命中缓存 → 占位 + 在途请求。
    expect(find.byType(Image), findsNothing);
    expect(fake.pending[_FakeLibrary.keyOf(a)]!.length, 1);

    // 切到 B：B 命中缓存，应立即显示 B 且不发起加载。
    fake.cache[_FakeLibrary.keyOf(b)] = newBytes;
    await tester.pumpWidget(_app(container, CbxThumb(entry: b)));
    expect(_shownBytes(tester), same(newBytes));
    expect(fake.pending.containsKey(_FakeLibrary.keyOf(b)), isFalse);

    // 旧条目 A 的请求此时才返回：必须丢弃，不得把 A 的字节写到 B 上。
    fake.pending[_FakeLibrary.keyOf(a)]!.single.complete(oldBytes);
    await _flush(tester);
    expect(
      _shownBytes(tester),
      same(newBytes),
      reason: '缓存命中分支也必须递增请求号，旧条目延迟结果不得覆盖新条目',
    );
    expect(fake.pending.containsKey(_FakeLibrary.keyOf(b)), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('同条目 thumbRef 变化且新缩略图命中缓存：旧请求失效', (
    WidgetTester tester,
  ) async {
    final Entry a1 = _entry('a', 't1');
    final Entry a2 = _entry('a', 't2');
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a1, a2]);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);

    final Uint8List oldBytes = _png(3);
    final Uint8List newBytes = _png(4);
    fake.cache[_FakeLibrary.keyOf(a2)] = newBytes;

    await tester.pumpWidget(_app(container, CbxThumb(entry: a1)));
    expect(fake.pending[_FakeLibrary.keyOf(a1)]!.length, 1);

    // 同 id 但 thumbRef 变了 → 当作新条目重新解析，命中新缓存。
    await tester.pumpWidget(_app(container, CbxThumb(entry: a2)));
    expect(_shownBytes(tester), same(newBytes));

    fake.pending[_FakeLibrary.keyOf(a1)]!.single.complete(oldBytes);
    await _flush(tester);
    expect(_shownBytes(tester), same(newBytes));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('换到未命中缓存的新条目：旧条目先/后完成都不得覆盖新条目', (
    WidgetTester tester,
  ) async {
    final Entry a = _entry('a', 'ta');
    final Entry b = _entry('b', 'tb');
    final Entry c = _entry('c', 'tc');
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a, b, c]);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);

    final Uint8List oldBytes = _png(5);
    final Uint8List newBytes = _png(6);

    await tester.pumpWidget(_app(container, CbxThumb(entry: a)));
    await tester.pumpWidget(_app(container, CbxThumb(entry: b)));
    expect(fake.pending[_FakeLibrary.keyOf(a)]!.length, 1);
    expect(fake.pending[_FakeLibrary.keyOf(b)]!.length, 1);
    expect(find.byType(Image), findsNothing, reason: '新条目未就绪仍应是占位');

    // 旧条目 A 先完成：丢弃，仍保持占位等待 B。
    fake.pending[_FakeLibrary.keyOf(a)]!.single.complete(oldBytes);
    await _flush(tester);
    expect(find.byType(Image), findsNothing, reason: '旧条目结果不得显示在新条目上');

    // B 完成：显示 B 的字节。
    fake.pending[_FakeLibrary.keyOf(b)]!.single.complete(newBytes);
    await _flush(tester);
    expect(_shownBytes(tester), same(newBytes));

    // 切到 C（未命中、在途），再让更早的 A 风格场景延迟完成也不得覆盖。
    final Uint8List cBytes = _png(7);
    await tester.pumpWidget(_app(container, CbxThumb(entry: c)));
    expect(find.byType(Image), findsNothing, reason: '切到新条目立即清掉旧字节');
    await tester.pumpWidget(_app(container, CbxThumb(entry: b)));
    // B 此刻仍在缓存中 → 命中并立即显示，不发起新加载。
    expect(_shownBytes(tester), same(newBytes));
    fake.pending[_FakeLibrary.keyOf(c)]!.single.complete(cBytes);
    await _flush(tester);
    expect(_shownBytes(tester), same(newBytes), reason: 'C 的迟到结果不得覆盖 B');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('dispose 后旧请求完成：不调用 setState、不抛异常', (
    WidgetTester tester,
  ) async {
    final Entry a = _entry('a', 'ta');
    final _FakeLibrary fake = _FakeLibrary(<Entry>[a]);
    final ProviderContainer container = ProviderContainer(
      overrides: [libraryProvider.overrideWith(() => fake)],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(_app(container, CbxThumb(entry: a)));
    expect(fake.pending[_FakeLibrary.keyOf(a)]!.length, 1);

    await tester.pumpWidget(const SizedBox());
    fake.pending[_FakeLibrary.keyOf(a)]!.single.complete(_png(8));
    await _flush(tester);
    expect(tester.takeException(), isNull);
  });
}
