import 'dart:async';
import 'dart:typed_data';

import 'package:cipher_shield/data/veil_cache.dart';
import 'package:cipher_shield/ui/widgets/preview_veil.dart';
import 'package:cipher_shield/ui/widgets/veiled_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

/// 生成合法且彼此内容不同的小 PNG（作为 src / 假渲染结果）。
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

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

/// 完成闸门后，await 续体（含 setState）可能晚于本次 pump 的建帧：
/// 连续 pump 两次，确保请求完成后的状态已反映到 widget 树。
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

/// 有纹理的大图：smear / oil 等后处理在其上产出不同结果（纯色图无法区分档位）。
Uint8List _patternPng(int seed) {
  final img.Image im = img.Image(width: 64, height: 64);
  for (int y = 0; y < 64; y++) {
    for (int x = 0; x < 64; x++) {
      im.setPixelRgb(
        x,
        y,
        (x * 37 + y * 11 + seed * 53) % 256,
        (x * 13 + y * 47 + seed * 29) % 256,
        (x * 71 + y * 97 + seed * 7) % 256,
      );
    }
  }
  return Uint8List.fromList(img.encodePng(im));
}

/// 当前显示的 Image 的原始字节（占位路径带 cacheWidth 时被 ResizeImage 包裹）。
Uint8List _shownBytes(WidgetTester tester) {
  final Image image = tester.widget<Image>(find.byType(Image));
  final ImageProvider provider = image.image;
  if (provider is ResizeImage) {
    return (provider.imageProvider as MemoryImage).bytes;
  }
  return (provider as MemoryImage).bytes;
}

bool _sameContent(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 可控假渲染：每次调用按顺序登记一个闸门，由测试决定何时/以何值完成。
class _GatedRenderer {
  final List<Completer<Uint8List?>> gates = <Completer<Uint8List?>>[];
  final List<(Uint8List, PreviewVeilMode, int)> calls =
      <(Uint8List, PreviewVeilMode, int)>[];

  Future<Uint8List?> call(Uint8List src, PreviewVeilMode mode, int width) {
    calls.add((src, mode, width));
    final Completer<Uint8List?> c = Completer<Uint8List?>();
    gates.add(c);
    return c.future;
  }

  Completer<Uint8List?> gate(int index) => gates[index];
}

PreviewVeiledImage _widget(
  _GatedRenderer r, {
  required Uint8List bytes,
  required PreviewVeilMode veil,
  String? cacheKey,
  bool viewer = false,
}) {
  return PreviewVeiledImage(
    bytes: bytes,
    veil: veil,
    viewer: viewer,
    cacheKey: cacheKey,
    renderer: r.call,
  );
}

void main() {
  setUp(veilCache.clear);
  tearDown(veilCache.clear);

  testWidgets('在途时 smear→oil：为新档位发起渲染，旧 smear 结果不覆盖不写缓存', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List src = _png(1);
    final Uint8List smearPng = _png(2);
    final Uint8List oilPng = _png(3);

    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.smear, cacheKey: 'e1')),
    );
    expect(r.calls.length, 1);
    expect(r.calls.single.$2, PreviewVeilMode.smear);
    expect(r.calls.single.$3, 48);
    expect(_shownBytes(tester), same(src), reason: '未就绪前显示安全占位');

    // smear 仍在途时切换 oil：必须为新档位发起自己的渲染。
    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.oil, cacheKey: 'e1')),
    );
    expect(r.calls.length, 2, reason: '旧请求 in-flight 不得挡住新档位渲染');
    expect(r.calls.last.$2, PreviewVeilMode.oil);
    expect(_shownBytes(tester), same(src), reason: 'oil 未就绪前保持占位');

    // 新请求先完成。
    r.gate(1).complete(oilPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(oilPng));
    expect(veilCache.length, 1);

    // 被作废的 smear 请求随后完成：不得覆盖当前 oil 结果，也不得写缓存。
    r.gate(0).complete(smearPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(oilPng), reason: '旧档位结果不得覆盖当前 oil 结果');
    expect(veilCache.length, 1, reason: '被作废的旧结果不得写入缓存');
  });

  testWidgets('在途时 smear→oil：旧 smear 先完成仍保持占位并继续等 oil', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List src = _png(4);
    final Uint8List smearPng = _png(5);
    final Uint8List oilPng = _png(6);

    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.smear, cacheKey: 'e2')),
    );
    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.oil, cacheKey: 'e2')),
    );
    expect(r.calls.length, 2);

    r.gate(0).complete(smearPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(src), reason: '旧档位结果不得显示在 oil 档位下');
    expect(veilCache.length, 0, reason: '旧档位结果不得写入缓存');

    r.gate(1).complete(oilPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(oilPng));
    expect(veilCache.length, 1);
  });

  testWidgets('在途时更换 bytes：为新 bytes 发起渲染，旧 bytes 结果被丢弃', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List a = _png(11);
    final Uint8List b = _png(12);
    final Uint8List outA = _png(13);
    final Uint8List outB = _png(14);

    await tester.pumpWidget(
      _host(_widget(r, bytes: a, veil: PreviewVeilMode.oil, cacheKey: 'e3')),
    );
    await tester.pumpWidget(
      _host(_widget(r, bytes: b, veil: PreviewVeilMode.oil, cacheKey: 'e3')),
    );
    expect(r.calls.length, 2, reason: '新 bytes 必须发起新渲染');
    expect(r.calls.last.$1, same(b));

    // 旧 bytes A 先完成：丢弃，不改变占位/缓存。
    r.gate(0).complete(outA);
    await _flush(tester);
    expect(_shownBytes(tester), same(b), reason: '占位应仍是当前 bytes B');
    expect(veilCache.length, 0, reason: '旧 bytes 结果不得写入缓存');

    // 新 bytes B 完成：显示 B 的结果。
    r.gate(1).complete(outB);
    await _flush(tester);
    expect(_shownBytes(tester), same(outB));
    expect(veilCache.length, 1);
  });

  testWidgets('同一 cacheKey 在旧结果已缓存后更换 bytes：不复用旧内容缓存', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List a = _png(21);
    final Uint8List b = _png(22);
    final Uint8List outA = _png(23);
    final Uint8List outB = _png(24);

    await tester.pumpWidget(
      _host(_widget(r, bytes: a, veil: PreviewVeilMode.smear, cacheKey: 'e4')),
    );
    r.gate(0).complete(outA);
    await _flush(tester);
    expect(_shownBytes(tester), same(outA));
    expect(veilCache.length, 1);

    await tester.pumpWidget(
      _host(_widget(r, bytes: b, veil: PreviewVeilMode.smear, cacheKey: 'e4')),
    );
    expect(r.calls.length, 2, reason: 'bytes 内容变化后不得命中旧内容的后处理缓存');
    expect(r.calls.last.$1, same(b));
    expect(_shownBytes(tester), same(b), reason: '新结果就绪前不得显示旧内容的后处理图');

    r.gate(1).complete(outB);
    await _flush(tester);
    expect(_shownBytes(tester), same(outB));
  });

  testWidgets('在途时切到已缓存档位：命中缓存并作废旧请求，旧结果不覆盖', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List a = _png(31);
    final Uint8List outOil = _png(32);
    final Uint8List outSmear = _png(33);

    // 先渲染 oil 并写入缓存。
    await tester.pumpWidget(
      _host(_widget(r, bytes: a, veil: PreviewVeilMode.oil, cacheKey: 'e5')),
    );
    r.gate(0).complete(outOil);
    await _flush(tester);
    expect(_shownBytes(tester), same(outOil));
    expect(veilCache.length, 1);

    // 切到未缓存的 smear：发起在途请求，此时只有安全占位。
    await tester.pumpWidget(
      _host(_widget(r, bytes: a, veil: PreviewVeilMode.smear, cacheKey: 'e5')),
    );
    expect(r.calls.length, 2);
    expect(r.calls.last.$2, PreviewVeilMode.smear);
    expect(_shownBytes(tester), same(a));

    // smear 仍在途时切回已缓存的 oil：应立即命中缓存、不再发起渲染。
    await tester.pumpWidget(
      _host(_widget(r, bytes: a, veil: PreviewVeilMode.oil, cacheKey: 'e5')),
    );
    expect(r.calls.length, 2, reason: 'oil 已缓存，不应再次发起渲染');
    expect(_shownBytes(tester), same(outOil), reason: '命中缓存应立即显示缓存结果');

    // 被作废的 smear 请求完成：不得覆盖 oil 结果，也不得写入 smear 缓存。
    r.gate(1).complete(outSmear);
    await _flush(tester);
    expect(_shownBytes(tester), same(outOil));
    expect(veilCache.length, 1, reason: '被作废的 smear 结果不得写入缓存');
  });

  testWidgets('在途时切到 off：旧后处理结果作废、不写缓存、不改变清晰显示', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List src = _png(41);
    final Uint8List smearPng = _png(42);

    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.smear, cacheKey: 'e6')),
    );
    await tester.pumpWidget(
      _host(_widget(r, bytes: src, veil: PreviewVeilMode.off, cacheKey: 'e6')),
    );
    expect(r.calls.length, 1, reason: 'off 档不发起后处理渲染');
    expect(_shownBytes(tester), same(src));

    r.gate(0).complete(smearPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(src), reason: 'off 下不得显示/保留后处理结果');
    expect(veilCache.length, 0, reason: '已切走的旧结果不得写入缓存');
  });

  testWidgets('在途时切换 viewer：按新解码宽度重新发起，旧结果丢弃', (
    WidgetTester tester,
  ) async {
    final _GatedRenderer r = _GatedRenderer();
    final Uint8List src = _png(43);
    final Uint8List homePng = _png(44);
    final Uint8List viewerPng = _png(45);

    await tester.pumpWidget(
      _host(
        _widget(
          r,
          bytes: src,
          veil: PreviewVeilMode.smear,
          cacheKey: 'e7',
          viewer: false,
        ),
      ),
    );
    expect(r.calls.single.$3, 48);

    await tester.pumpWidget(
      _host(
        _widget(
          r,
          bytes: src,
          veil: PreviewVeilMode.smear,
          cacheKey: 'e7',
          viewer: true,
        ),
      ),
    );
    expect(r.calls.length, 2, reason: 'viewer 变化也是输入变化，需重新发起');
    expect(r.calls.last.$3, 64);

    // 旧的缩略图宽度请求完成：丢弃，不显示、不写缓存。
    r.gate(0).complete(homePng);
    await _flush(tester);
    expect(_shownBytes(tester), same(src), reason: '旧 viewer 请求不得覆盖当前占位');
    expect(veilCache.length, 0);

    // 新的查看器宽度请求完成：显示新结果。
    r.gate(1).complete(viewerPng);
    await _flush(tester);
    expect(_shownBytes(tester), same(viewerPng));
    expect(veilCache.length, 1);
  });

  testWidgets('渲染抛异常后复位 inflight：不向外抛错，后续输入可正常渲染', (
    WidgetTester tester,
  ) async {
    final Uint8List a = _png(51);
    final Uint8List b = _png(52);
    final Uint8List outB = _png(53);
    int calls = 0;
    final List<Completer<Uint8List?>> gates = <Completer<Uint8List?>>[];
    Future<Uint8List?> fake(Uint8List src, PreviewVeilMode mode, int width) {
      calls++;
      final Completer<Uint8List?> c = Completer<Uint8List?>();
      gates.add(c);
      return c.future;
    }

    Widget w(Uint8List bytes) => PreviewVeiledImage(
      bytes: bytes,
      veil: PreviewVeilMode.oil,
      cacheKey: 'e8',
      renderer: fake,
    );

    await tester.pumpWidget(_host(w(a)));
    gates[0].completeError(StateError('boom'));
    await _flush(tester);
    expect(tester.takeException(), isNull, reason: '渲染异常应按失败处理，不得向外抛');
    expect(_shownBytes(tester), same(a), reason: '失败后保持安全占位');
    expect(veilCache.length, 0);

    await tester.pumpWidget(_host(w(b)));
    expect(calls, 2, reason: '异常后 inflight 必须复位，否则新输入会被挡住');
    gates[1].complete(outB);
    await _flush(tester);
    expect(_shownBytes(tester), same(outB));
  });

  testWidgets('渲染返回 null 后复位 inflight：下一次输入可正常渲染', (
    WidgetTester tester,
  ) async {
    final Uint8List a = _png(61);
    final Uint8List b = _png(62);
    final Uint8List outB = _png(63);
    int calls = 0;
    final Completer<Uint8List?> gate = Completer<Uint8List?>();
    Future<Uint8List?> fake(Uint8List src, PreviewVeilMode mode, int width) {
      calls++;
      if (calls == 1) return Future<Uint8List?>.value(null);
      return gate.future;
    }

    Widget w(Uint8List bytes) => PreviewVeiledImage(
      bytes: bytes,
      veil: PreviewVeilMode.oil,
      cacheKey: 'e9',
      renderer: fake,
    );

    await tester.pumpWidget(_host(w(a)));
    await _flush(tester);
    expect(_shownBytes(tester), same(a), reason: '失败后保持安全占位');
    expect(veilCache.length, 0);

    await tester.pumpWidget(_host(w(b)));
    expect(calls, 2, reason: '失败后 inflight 必须复位，否则新输入会被挡住');
    gate.complete(outB);
    await _flush(tester);
    expect(_shownBytes(tester), same(outB));
    expect(veilCache.length, 1);
  });

  testWidgets('真实渲染管线：smear 在途时切 oil，最终只显示并缓存当前 oil 结果', (
    WidgetTester tester,
  ) async {
    final Uint8List src = _patternPng(71);
    await tester.pumpWidget(
      _host(
        PreviewVeiledImage(
          bytes: src,
          veil: PreviewVeilMode.smear,
          cacheKey: 'real',
        ),
      ),
    );
    // 不等 smear 完成，立即切到 oil（连续重建）。
    await tester.pumpWidget(
      _host(
        PreviewVeiledImage(
          bytes: src,
          veil: PreviewVeilMode.oil,
          cacheKey: 'real',
        ),
      ),
    );

    final Uint8List? oilOnly = await tester.runAsync<Uint8List?>(
      () => renderVeiledPng(src, PreviewVeilMode.oil, 48),
    );
    expect(oilOnly, isNotNull);
    final Uint8List? smearOnly = await tester.runAsync<Uint8List?>(
      () => renderVeiledPng(src, PreviewVeilMode.smear, 48),
    );
    expect(smearOnly, isNotNull);
    expect(
      _sameContent(oilOnly!, smearOnly!),
      isFalse,
      reason: 'smear 与 oil 的像素处理结果应不同，才能区分档位',
    );

    // 等待真实渲染结果就绪（旧 smear 被丢弃，新 oil 写入结果）。
    Uint8List shown = _shownBytes(tester);
    for (int i = 0; i < 300 && !_sameContent(shown, oilOnly); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await _flush(tester);
      shown = _shownBytes(tester);
    }
    expect(
      _sameContent(shown, oilOnly),
      isTrue,
      reason: '最终显示的必须是当前 oil 档位的渲染结果',
    );
    // 再等一段时间，确认迟到的 smear 结果没有覆盖当前显示与缓存。
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await _flush(tester);
    expect(_sameContent(_shownBytes(tester), oilOnly), isTrue);
    expect(veilCache.length, 1, reason: '只应保留当前输入对应的一条缓存');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
