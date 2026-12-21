import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cipher_shield/security/integrity_check.dart';
import 'package:cipher_shield/security/tamper_strike.dart';

/// 严格 release 报告（默认 strict=true，保留既有命中用例语义）。
Map<Object?, Object?> badReportMap({bool strict = true}) => <Object?, Object?>{
  'ok': false,
  'checked': 3,
  'mismatches': <Object?>['lib/x86_64/libcbx_core.so'],
  'missing': <Object?>['assets/hello.txt'],
  'error': null,
  'strict': strict,
};

/// 证书不符报告（确凿类标记 `__certificate__`）。
Map<Object?, Object?> certMismatchMap({bool strict = true}) =>
    <Object?, Object?>{
      'ok': false,
      'checked': 0,
      'mismatches': <Object?>[integrityCertificateMarker],
      'missing': <Object?>[],
      'error': null,
      'strict': strict,
    };

/// 非严格报告：即使含证书标记 + 哈希不符 + 缺失，也不得产生任何命中。
IntegrityReport strictFalseReport() =>
    IntegrityReport.fromMap(<Object?, Object?>{
      'ok': false,
      'checked': 5,
      'mismatches': <Object?>[
        integrityCertificateMarker,
        integritySignatureMarker,
        'classes.dex',
        '${integrityUnlistedPrefix}classes2.dex',
      ],
      'missing': <Object?>['assets/hello.txt'],
      'error': null,
      'strict': false,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IntegrityReport.fromMap（含 strict）', () {
    test('D1 完整字段解析（strict:true）', () {
      final IntegrityReport r = IntegrityReport.fromMap(badReportMap());
      expect(r.ok, isFalse);
      expect(r.checked, 3);
      expect(r.mismatches, <String>['lib/x86_64/libcbx_core.so']);
      expect(r.missing, <String>['assets/hello.txt']);
      expect(r.error, isNull);
      expect(r.strict, isTrue);
      expect(r.hasDivergence, isTrue);
    });

    test('D1b toMap 往返保留 strict 与五字段', () {
      final IntegrityReport r = IntegrityReport.fromMap(badReportMap());
      final Map<String, dynamic> m = r.toMap();
      expect(m['strict'], isTrue);
      expect(m['ok'], isFalse);
      expect(m['checked'], 3);
      expect(m['mismatches'], r.mismatches);
      expect(m['missing'], r.missing);
      expect(m['error'], isNull);
      final IntegrityReport back = IntegrityReport.fromMap(m);
      expect(back.strict, isTrue);
      expect(back.ok, isFalse);
      expect(back.checked, 3);
      expect(back.mismatches, r.mismatches);
      expect(back.missing, r.missing);
      expect(back.error, isNull);
      expect(r.toString(), contains('strict: true'));
    });

    test('D2 缺 strict / 非 bool → strict=false（安全默认）', () {
      // 缺字段（旧原生 / 旧测试 map）
      final IntegrityReport missingStrict = IntegrityReport.fromMap(
        const <Object?, Object?>{
          'ok': false,
          'checked': 2,
          'mismatches': <Object?>['classes.dex'],
          'missing': <Object?>['assets/hello.txt'],
          'error': null,
        },
      );
      expect(missingStrict.strict, isFalse);
      expect(missingStrict.hasDivergence, isTrue);
      expect(integrityHits(missingStrict), isEmpty);

      // 非 bool 一律按 false；只有字面 true 才是严格模式
      for (final Object? v in <Object?>[
        null,
        'true',
        1,
        0,
        <String>['true'],
        <String, Object?>{'value': true},
      ]) {
        final IntegrityReport r = IntegrityReport.fromMap(<Object?, Object?>{
          'ok': false,
          'mismatches': <Object?>[integrityCertificateMarker],
          'strict': v,
        });
        expect(r.strict, isFalse, reason: 'strict=$v 应为非严格');
        expect(integrityHits(r), isEmpty, reason: 'strict=$v 不得产生命中');
      }
    });

    test('缺字段容错（不提供 strict / mismatches / missing）', () {
      final IntegrityReport r = IntegrityReport.fromMap(
        const <Object?, Object?>{'ok': true},
      );
      expect(r.ok, isTrue);
      expect(r.checked, 0);
      expect(r.mismatches, isEmpty);
      expect(r.missing, isEmpty);
      expect(r.strict, isFalse);
      expect(r.hasDivergence, isFalse);
      expect(integrityHits(r), isEmpty);
    });

    test('error 报告不算不符（strict=true 也不产生命中）', () {
      final IntegrityReport r = IntegrityReport.fromMap(
        const <Object?, Object?>{
          'ok': false,
          'error': 'manifest-missing',
          'strict': true,
        },
      );
      expect(r.error, 'manifest-missing');
      expect(r.strict, isTrue);
      expect(r.hasDivergence, isFalse);
      expect(integrityHits(r), isEmpty);
    });
  });

  group('integrityHits（strict 门控 + 确凿类映射）', () {
    test('D3 strict=true 的哈希不符 + missing → 两条确凿命中', () {
      final List<TamperHit> hits = integrityHits(
        IntegrityReport.fromMap(badReportMap()),
      );
      expect(hits, hasLength(2));
      expect(
        hits.every((TamperHit h) => h.cls == TamperClass.conclusive),
        isTrue,
      );
      expect(hits.map((TamperHit h) => h.signature), <String>[
        'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
        'integrity:missing:assets/hello.txt',
      ]);
    });

    test('D4 strict=false（含 mismatches + missing + 证书标记）→ 命中为空，但诊断保留', () {
      final IntegrityReport r = strictFalseReport();
      expect(r.strict, isFalse);
      expect(r.hasDivergence, isTrue);
      expect(r.mismatches, hasLength(4));
      expect(r.missing, hasLength(1));
      expect(integrityHits(r), isEmpty);

      // 构造器缺省 strict=false：即使不经过 fromMap 也不产生命中
      const IntegrityReport constructed = IntegrityReport(
        ok: false,
        checked: 2,
        mismatches: <String>[integrityCertificateMarker],
        missing: <String>['assets/hello.txt'],
      );
      expect(constructed.strict, isFalse);
      expect(integrityHits(constructed), isEmpty);
    });

    test('D5 标记映射（strict=true）：签名/证书/未列条目各自分类，全部确凿', () {
      final IntegrityReport r = IntegrityReport.fromMap(<Object?, Object?>{
        'ok': false,
        'checked': 7,
        'mismatches': <Object?>[
          integritySignatureMarker,
          integrityCertificateMarker,
          '${integrityUnlistedPrefix}classes2.dex',
          '${integrityUnlistedPrefix}res/layout/evil.xml',
        ],
        'missing': <Object?>[],
        'error': null,
        'strict': true,
      });
      final List<TamperHit> hits = integrityHits(r);
      expect(hits.map((TamperHit h) => h.signature).toList(), <String>[
        'integrity:signature-invalid',
        'integrity:certificate-mismatch',
        'integrity:unlisted:classes2.dex',
        'integrity:unlisted:res/layout/evil.xml',
      ]);
      expect(
        hits.every((TamperHit h) => h.cls == TamperClass.conclusive),
        isTrue,
      );
      // 标记本身不得被误分类为 hash-mismatch
      expect(
        hits
            .map((TamperHit h) => h.signature)
            .any((String s) => s.contains('hash-mismatch')),
        isFalse,
      );
    });

    test('D5b 普通路径 + 缺失混合：哈希与缺失各归其类', () {
      final IntegrityReport r = IntegrityReport.fromMap(<Object?, Object?>{
        'ok': false,
        'checked': 2,
        'mismatches': <Object?>['classes.dex', 'resources.arsc'],
        'missing': <Object?>['AndroidManifest.xml'],
        'error': null,
        'strict': true,
      });
      expect(
        integrityHits(r).map((TamperHit h) => h.signature).toList(),
        <String>[
          'integrity:hash-mismatch:classes.dex',
          'integrity:hash-mismatch:resources.arsc',
          'integrity:missing:AndroidManifest.xml',
        ],
      );
    });

    test('ok 报告（strict=true）无命中', () {
      expect(
        integrityHits(
          const IntegrityReport(ok: true, checked: 2, strict: true),
        ),
        isEmpty,
      );
    });
  });

  group('TamperStrike 对接（单次销毁）', () {
    test('确凿类单次命中→destroy，且销毁标记持久化；后续空命中为 already-destroyed', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      final TamperStrike strike = TamperStrike(store);
      final TamperDecision d = await strike.evaluate(
        integrityHits(IntegrityReport.fromMap(badReportMap())),
      );
      expect(d.action, TamperAction.destroy);
      expect(d.strikes, 1);
      expect((await store.load()).state.destroyed, isTrue);
      final TamperDecision d2 = await strike.evaluate(const <TamperHit>[]);
      expect(d2.action, TamperAction.destroy);
      expect(d2.signature, 'already-destroyed');
    });
  });

  group('runIntegrityCheck', () {
    test(
      'D6 debugMode:true + strict=true + __certificate__ → 不销毁（onDestroy 未调用）',
      () async {
        final InMemoryTamperStore store = InMemoryTamperStore();
        TamperDecision? destroyed;
        IntegrityReport? seen;
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: true,
          store: store,
          invoke: (String method, [Object? arguments]) async =>
              certMismatchMap(),
          onReport: (IntegrityReport r) => seen = r,
          onDestroy: (TamperDecision x) => destroyed = x,
        );
        expect(d, isNull);
        expect(destroyed, isNull);
        expect(seen, isNotNull);
        expect(seen!.strict, isTrue);
        expect(seen!.mismatches, <String>[integrityCertificateMarker]);
        expect((await store.load()).state.destroyed, isFalse);
      },
    );

    test('D7 debugMode:false + strict=false + __certificate__（profile/非严格 release）→ 不销毁', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      TamperDecision? destroyed;
      IntegrityReport? seen;
      final TamperDecision? d = await runIntegrityCheck(
        debugMode: false,
        store: store,
        invoke: (String method, [Object? arguments]) async =>
            certMismatchMap(strict: false),
        onReport: (IntegrityReport r) => seen = r,
        onDestroy: (TamperDecision x) => destroyed = x,
      );
      expect(d, isNull);
      expect(destroyed, isNull);
      expect(seen, isNotNull);
      expect(seen!.strict, isFalse);
      expect(seen!.hasDivergence, isTrue); // 诊断保留
      expect((await store.load()).state.destroyed, isFalse);
    });

    test('D7b debugMode:false + strict=false + 全套不符标记 → 仍不销毁', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      TamperDecision? destroyed;
      final TamperDecision? d = await runIntegrityCheck(
        debugMode: false,
        store: store,
        invoke: (String method, [Object? arguments]) async =>
            strictFalseReport().toMap(),
        onDestroy: (TamperDecision x) => destroyed = x,
      );
      expect(d, isNull);
      expect(destroyed, isNull);
      expect((await store.load()).state.destroyed, isFalse);
    });

    test('D8 debugMode:false + strict=true + __certificate__ → destroy，且后续空命中为 already-destroyed', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      TamperDecision? destroyed;
      final TamperDecision? d = await runIntegrityCheck(
        debugMode: false,
        store: store,
        invoke: (String method, [Object? arguments]) async => certMismatchMap(),
        onDestroy: (TamperDecision x) => destroyed = x,
      );
      expect(d?.action, TamperAction.destroy);
      expect(d?.signature, 'integrity:certificate-mismatch');
      expect(d?.strikes, 1);
      expect(destroyed?.action, TamperAction.destroy);
      expect((await store.load()).state.destroyed, isTrue);
      final TamperDecision d2 = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(d2.action, TamperAction.destroy);
      expect(d2.signature, 'already-destroyed');
    });

    test(
      'D8b debugMode:false + strict=true + 哈希不符/缺失 → destroy（沿用既有语义）',
      () async {
        final InMemoryTamperStore store = InMemoryTamperStore();
        TamperDecision? destroyed;
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: false,
          store: store,
          invoke: (String method, [Object? arguments]) async => badReportMap(),
          onDestroy: (TamperDecision x) => destroyed = x,
        );
        expect(d?.action, TamperAction.destroy);
        expect(
          d?.signature,
          'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
        );
        expect(destroyed?.action, TamperAction.destroy);
        expect((await store.load()).state.destroyed, isTrue);
      },
    );

    test('D8c debugMode:false + strict=true + __unlisted__ / __signature__ → destroy 且分类正确', () async {
      for (final (String marker, String expected) in <(String, String)>[
        (
          '${integrityUnlistedPrefix}classes2.dex',
          'integrity:unlisted:classes2.dex',
        ),
        (integritySignatureMarker, 'integrity:signature-invalid'),
      ]) {
        final InMemoryTamperStore store = InMemoryTamperStore();
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: false,
          store: store,
          invoke: (String method, [Object? arguments]) async =>
              <Object?, Object?>{
                'ok': false,
                'checked': 2,
                'mismatches': <Object?>[marker],
                'missing': <Object?>[],
                'error': null,
                'strict': true,
              },
          onDestroy: (TamperDecision x) {},
        );
        expect(d?.action, TamperAction.destroy, reason: marker);
        expect(d?.signature, expected, reason: marker);
        expect((await store.load()).state.destroyed, isTrue, reason: marker);
      }
    });

    test('D9 debugMode:false + strict=true + 仅 error（cert-unavailable / cert-pin-missing）→ 不销毁', () async {
      for (final String err in <String>[
        'cert-unavailable: SecurityException',
        'cert-unavailable: no-signers',
        'cert-pin-missing',
      ]) {
        final InMemoryTamperStore store = InMemoryTamperStore();
        TamperDecision? destroyed;
        IntegrityReport? seen;
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: false,
          store: store,
          invoke: (String method, [Object? arguments]) async =>
              <Object?, Object?>{
                'ok': false,
                'checked': 0,
                'mismatches': <Object?>[],
                'missing': <Object?>[],
                'error': err,
                'strict': true,
              },
          onReport: (IntegrityReport r) => seen = r,
          onDestroy: (TamperDecision x) => destroyed = x,
        );
        expect(d, isNull, reason: err);
        expect(destroyed, isNull, reason: err);
        expect(seen!.error, err);
        expect(seen!.strict, isTrue);
        expect(integrityHits(seen!), isEmpty, reason: err);
        expect((await store.load()).state.destroyed, isFalse, reason: err);
      }
    });

    test(
      'D10 strict=true + cert-unavailable 且存在独立哈希不符 → 仍销毁（error 不抑制确凿项）',
      () async {
        final InMemoryTamperStore store = InMemoryTamperStore();
        TamperDecision? destroyed;
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: false,
          store: store,
          invoke: (String method, [Object? arguments]) async =>
              <Object?, Object?>{
                'ok': false,
                'checked': 1,
                'mismatches': <Object?>['classes.dex'],
                'missing': <Object?>[],
                'error': 'cert-unavailable: SecurityException',
                'strict': true,
              },
          onDestroy: (TamperDecision x) => destroyed = x,
        );
        expect(d?.action, TamperAction.destroy);
        expect(d?.signature, 'integrity:hash-mismatch:classes.dex');
        expect(destroyed?.action, TamperAction.destroy);
        expect((await store.load()).state.destroyed, isTrue);
      },
    );

    test('D11 strict=true + 仅格式/平台类 error（manifest-missing/version/duplicate-entry 等）→ 不销毁', () async {
      for (final String err in <String>[
        'manifest-missing',
        'manifest-invalid',
        'manifest-version',
        'manifest-alg',
        'manifest-sig-alg',
        'manifest-coverage',
        'manifest-duplicate-path',
        'manifest-entry-invalid',
        'duplicate-entry',
      ]) {
        final InMemoryTamperStore store = InMemoryTamperStore();
        TamperDecision? destroyed;
        final TamperDecision? d = await runIntegrityCheck(
          debugMode: false,
          store: store,
          invoke: (String method, [Object? arguments]) async =>
              <Object?, Object?>{
                'ok': false,
                'checked': 0,
                'mismatches': <Object?>[],
                'missing': <Object?>[],
                'error': err,
                'strict': true,
              },
          onDestroy: (TamperDecision x) => destroyed = x,
        );
        expect(d, isNull, reason: err);
        expect(destroyed, isNull, reason: err);
        expect((await store.load()).state.destroyed, isFalse, reason: err);
      }
    });

    test('D12 旧原生返回（无 strict 字段）+ 各类不符 → strict=false，无命中、不销毁', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      TamperDecision? destroyed;
      IntegrityReport? seen;
      final TamperDecision? d = await runIntegrityCheck(
        debugMode: false,
        store: store,
        invoke: (String method, [Object? arguments]) async =>
            <Object?, Object?>{
              'ok': false,
              'checked': 3,
              'mismatches': <Object?>[
                integritySignatureMarker,
                integrityCertificateMarker,
                '${integrityUnlistedPrefix}classes3.dex',
                'classes.dex',
              ],
              'missing': <Object?>['assets/hello.txt'],
              'error': null,
            },
        onReport: (IntegrityReport r) => seen = r,
        onDestroy: (TamperDecision x) => destroyed = x,
      );
      expect(d, isNull);
      expect(destroyed, isNull);
      expect(seen!.strict, isFalse);
      expect(seen!.hasDivergence, isTrue);
      expect(integrityHits(seen!), isEmpty);
      expect((await store.load()).state.destroyed, isFalse);
    });

    test('D14 debugMode:false + strict=true + 正常 ok:true → 无命中、不销毁', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      TamperDecision? destroyed;
      final TamperDecision? d = await runIntegrityCheck(
        debugMode: false,
        store: store,
        invoke: (String method, [Object? arguments]) async =>
            <Object?, Object?>{
              'ok': true,
              'checked': 714,
              'mismatches': <Object?>[],
              'missing': <Object?>[],
              'error': null,
              'strict': true,
            },
        onDestroy: (TamperDecision x) => destroyed = x,
      );
      expect(d, isNull);
      expect(destroyed, isNull);
      expect((await store.load()).state.destroyed, isFalse);
    });
  });

  group('通道（verifyApkIntegrity）', () {
    test('D13a 原生 map 带 strict:true 透传，字段解析不变', () async {
      const MethodChannel channel = MethodChannel('cbx/integrity');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            expect(call.method, 'verify');
            return badReportMap();
          });
      final IntegrityReport r = await verifyApkIntegrity();
      expect(r.hasDivergence, isTrue);
      expect(r.checked, 3);
      expect(r.strict, isTrue);
      expect(r.mismatches, <String>['lib/x86_64/libcbx_core.so']);
      expect(r.missing, <String>['assets/hello.txt']);
      expect(integrityHits(r), hasLength(2));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('D13b 原生 map 缺 strict（旧原生）→ strict=false，无命中', () async {
      const MethodChannel channel = MethodChannel('cbx/integrity');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
            return <Object?, Object?>{
              'ok': false,
              'checked': 1,
              'mismatches': <Object?>[integrityCertificateMarker],
              'missing': <Object?>[],
              'error': null,
            };
          });
      final IntegrityReport r = await verifyApkIntegrity();
      expect(r.strict, isFalse);
      expect(r.hasDivergence, isTrue);
      expect(integrityHits(r), isEmpty);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('D13c MissingPluginException → error 报告不抛、strict=false、无命中', () async {
      final IntegrityReport r = await verifyApkIntegrity(
        invoke: (String method, [Object? arguments]) async =>
            throw MissingPluginException(),
      );
      expect(r.ok, isFalse);
      expect(r.error, 'plugin-missing');
      expect(r.strict, isFalse);
      expect(r.hasDivergence, isFalse);
      expect(integrityHits(r), isEmpty);
    });

    test('D13d PlatformException → error 报告不抛、strict=false、无命中', () async {
      final IntegrityReport r = await verifyApkIntegrity(
        invoke: (String method, [Object? arguments]) async =>
            throw PlatformException(code: 'boom', message: 'verify failed'),
      );
      expect(r.ok, isFalse);
      expect(r.error, 'verify failed');
      expect(r.strict, isFalse);
      expect(integrityHits(r), isEmpty);
    });

    test('D13e 非法返回 → bad-result、strict=false、无命中', () async {
      final IntegrityReport r = await verifyApkIntegrity(
        invoke: (String method, [Object? arguments]) async => 42,
      );
      expect(r.ok, isFalse);
      expect(r.error, 'bad-result');
      expect(r.strict, isFalse);
      expect(r.hasDivergence, isFalse);
      expect(integrityHits(r), isEmpty);
    });
  });
}
