// Step 3（篡改状态防伪）C/D 组测试：
// - C：TamperStrike 新语义（invalid/unavailable 不销毁不落盘、确凿类仍单次销毁、落盘失败仍销毁、
//      清零落盘失败 → invalidate、destroyed 闩锁仍重试…）——用脚本化 store 精确断言副作用；
// - D：runStartupSecurityChecks 启动编排 E2E（临时目录 + FileTamperStore + fake signer +
//      mock 环境通道 + 注入完整性报告）：首次/环境两次销毁/D1 闩锁消费/降级告警/日志/重置/debug；
// - D2：AccountDeletion.wipeEverything 保留 tamper/。
//
// 全部为 host 测试；真实 Android Keystore / StrongBox / TEE 回退只做编译级验证（见 docs/plans/03-实施记录.md）。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/security/account_deletion.dart';
import 'package:cipher_shield/security/integrity_check.dart';
import 'package:cipher_shield/security/secure_erase.dart';
import 'package:cipher_shield/security/security_log.dart';
import 'package:cipher_shield/security/tamper_response.dart';
import 'package:cipher_shield/security/tamper_runtime.dart';
import 'package:cipher_shield/security/tamper_state_envelope.dart';
import 'package:cipher_shield/security/tamper_state_store.dart';
import 'package:cipher_shield/security/tamper_strike.dart';
import 'package:cipher_shield/ui/widgets/security_settings_section.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _prefix = TamperStateEnvelope.tagPrefix;

/// 纯 Dart fake signer：模型“惰性建钥 + 稳定密钥 + 失败注入 + 换 key/密钥丢失”。
class _RuntimeSigner implements TamperStateSigner {
  _RuntimeSigner({List<int>? key})
    : key = List<int>.from(key ?? List<int>.generate(32, (int i) => i + 101));

  List<int> key;

  /// 别名是否存在；成功后首次 sign 会惰性“建钥”置 true（模拟 Keystore 首签生成）。
  bool present = true;

  int hasKeyCalls = 0;
  int signCalls = 0;
  int verifyCalls = 0;

  String? signMode; // 'null' | 'throw'
  String? hasKeyMode; // 'null' | 'throw'
  String? verifyMode; // 'null' | 'throw'

  String tagFor(String canonical) =>
      _prefix +
      base64.encode(Hmac(sha256, key).convert(utf8.encode(canonical)).bytes);

  @override
  Future<bool?> hasKey() async {
    hasKeyCalls++;
    if (hasKeyMode == 'null') return null;
    if (hasKeyMode == 'throw') throw StateError('hasKey boom');
    return present;
  }

  @override
  Future<String?> sign(String canonical) async {
    signCalls++;
    if (signMode == 'null') return null;
    if (signMode == 'throw') throw StateError('sign boom');
    present = true; // 首次签名 → 密钥已生成/存在。
    return tagFor(canonical);
  }

  @override
  Future<bool?> verify({required String canonical, required String tag}) async {
    verifyCalls++;
    if (verifyMode == 'null') return null;
    if (verifyMode == 'throw') throw StateError('verify boom');
    if (!present) return false;
    return tagFor(canonical) == tag;
  }
}

/// 脚本化 store：精确记录 load/save/invalidate 调用与最后一次保存内容。
class _ScriptedStore implements TamperStore {
  _ScriptedStore(
    this.result, {
    this.saveResult = true,
    this.throwOnSave = false,
  });

  TamperLoad result;
  bool saveResult;
  bool throwOnSave;

  int loadCalls = 0;
  int saveCalls = 0;
  int invalidateCalls = 0;
  TamperState? lastSaved;

  @override
  Future<TamperLoad> load() async {
    loadCalls++;
    return result;
  }

  @override
  Future<bool> save(TamperState state) async {
    saveCalls++;
    lastSaved = state.copy();
    if (throwOnSave) throw StateError('save boom');
    return saveResult;
  }

  @override
  Future<bool> invalidate() async {
    invalidateCalls++;
    return true;
  }
}

/// 只让“写回 clean（清除 destroyed 闩锁）”失败的包装 store；其余保存/加载/失效透传。
class _LatchClearFailingStore implements TamperStore {
  _LatchClearFailingStore(this.inner);

  final FileTamperStore inner;
  int saveCalls = 0;
  int invalidateCalls = 0;

  @override
  Future<TamperLoad> load() => inner.load();

  @override
  Future<bool> save(TamperState state) async {
    saveCalls++;
    if (!state.destroyed) return false;
    return inner.save(state);
  }

  @override
  Future<bool> invalidate() {
    invalidateCalls++;
    return inner.invalidate();
  }
}

/// debug 用例用：确认 store 完全未被触碰。
class _SpyStore implements TamperStore {
  _SpyStore(this.inner);

  final TamperStore inner;
  int loadCalls = 0;
  int saveCalls = 0;
  int invalidateCalls = 0;

  @override
  Future<TamperLoad> load() {
    loadCalls++;
    return inner.load();
  }

  @override
  Future<bool> save(TamperState state) {
    saveCalls++;
    return inner.save(state);
  }

  @override
  Future<bool> invalidate() {
    invalidateCalls++;
    return inner.invalidate();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory support;
  late _RuntimeSigner signer;
  late File stateFile;
  late MethodChannel envChannel;
  late Map<String, Object?> envReport;
  final List<MethodCall> envCalls = <MethodCall>[];

  setUp(() {
    support = Directory.systemTemp.createTempSync('cbx_tamper_runtime_');
    signer = _RuntimeSigner();
    stateFile = File('${support.path}/tamper/tamper.json');
    envReport = <String, Object?>{};
    envCalls.clear();
    startupTamperWarning.value = null;
    envChannel = const MethodChannel('test/cbx/tamper_env');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(envChannel, (MethodCall call) async {
          envCalls.add(call);
          if (call.method == 'environment') return envReport;
          return null;
        });
  });

  tearDown(() {
    try {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(envChannel, null);
    } catch (_) {}
    startupTamperWarning.value = null;
    try {
      if (support.existsSync()) support.deleteSync(recursive: true);
    } catch (_) {}
  });

  // ------------------------- helpers -------------------------

  Map<String, Object?> okReport() => <String, Object?>{
    'ok': true,
    'checked': 5,
    'mismatches': <String>[],
    'missing': <String>[],
    'error': null,
    'strict': true,
  };

  Map<String, Object?> conclusiveReport([
    String path = 'lib/x86_64/libcbx_core.so',
  ]) => <String, Object?>{
    'ok': false,
    'checked': 5,
    'mismatches': <String>[path],
    'missing': <String>[],
    'error': null,
    'strict': true,
  };

  IntegrityInvoke invokeOf(Map<String, Object?> report) =>
      (String method, [Object? arguments]) async => report;

  FileTamperStore fileStore([_RuntimeSigner? s]) =>
      FileTamperStore(stateFile, signer: s ?? signer);

  /// 通过真实启动编排跑一次“冷启动”。
  Future<TamperDecision?> run({
    bool debugMode = false,
    TamperStore? store,
    Map<String, Object?>? report,
    Map<String, Object?> env = const <String, Object?>{},
    IntegrityInvoke? invoke,
  }) {
    envReport = <String, Object?>{...env};
    return runStartupSecurityChecks(
      debugMode: debugMode,
      store: store ?? fileStore(),
      invoke: invoke ?? invokeOf(report ?? okReport()),
      channel: envChannel,
      supportDir: support,
    );
  }

  Future<void> seedVault() async {
    final File meta = File('${support.path}/vault/vault.meta');
    await meta.parent.create(recursive: true);
    meta.writeAsStringSync('{"vault_id":"real-vault"}');
    File('${support.path}/vault/index.enc').writeAsBytesSync(<int>[1, 2, 3, 4]);
    await File('${support.path}/vault/objects/a.cbox').create(recursive: true);
    final File decoyMeta = File('${support.path}/vault_decoy/vault.meta');
    await decoyMeta.parent.create(recursive: true);
    decoyMeta.writeAsStringSync('{"vault_id":"decoy-vault"}');
  }

  bool vaultExists() => Directory('${support.path}/vault').existsSync();
  bool decoyExists() => Directory('${support.path}/vault_decoy').existsSync();

  Future<List<SecurityIncident>> events() => SecurityLog.readRecent(
    supportDir: Directory('${support.path}/security'),
    limit: 100,
  );

  List<String> eventTypes(List<SecurityIncident> list) =>
      list.map((SecurityIncident e) => e.type).toList();

  Future<List<int>> tamperRawState(
    void Function(Map<String, dynamic> state) edit,
  ) async {
    final Map<String, dynamic> decoded =
        jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
    final Map<String, dynamic> st = Map<String, dynamic>.from(
      decoded['state'] as Map<String, dynamic>,
    );
    edit(st);
    decoded['state'] = st;
    await stateFile.writeAsString(jsonEncode(decoded), flush: true);
    return stateFile.readAsBytesSync();
  }

  // =====================================================================
  // C. TamperStrike 新语义（脚本化 store，精确断言副作用）
  // =====================================================================
  group('C. TamperStrike 新语义', () {
    const TamperHit root = TamperHit(TamperClass.environmental, 'env:root');
    const TamperHit frida = TamperHit(TamperClass.environmental, 'env:frida');
    const TamperHit conclusive = TamperHit(
      TamperClass.conclusive,
      'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
    );

    TamperLoad loadOf(
      TamperState state,
      TamperStateKind kind, {
      String? reason,
    }) => TamperLoad(state, kind: kind, reason: reason);

    test(
      'C1 valid + destroyed=true → already-destroyed（任意 hits 均同），不写状态',
      () async {
        final _ScriptedStore store = _ScriptedStore(
          loadOf(
            TamperState(destroyed: true),
            TamperStateKind.valid,
            reason: 'verified',
          ),
        );
        for (final List<TamperHit> hits in <List<TamperHit>>[
          <TamperHit>[],
          <TamperHit>[root],
          <TamperHit>[conclusive],
        ]) {
          final TamperDecision d = await TamperStrike(store).evaluate(hits);
          expect(d.action, TamperAction.destroy);
          expect(d.signature, 'already-destroyed');
          expect(d.strikes, 0);
          expect(d.stateKind, TamperStateKind.valid);
          expect(d.stateTrusted, isTrue);
          expect(d.persistFailed, isFalse);
        }
        expect(store.saveCalls, 0);
        expect(store.invalidateCalls, 0);
      },
    );

    test(
      'C2 invalid + 同环境命中两次 → 两次都 warn/strikes=1，永不销毁，save/invalidate 均 0',
      () async {
        final _ScriptedStore store = _ScriptedStore(
          loadOf(TamperState(), TamperStateKind.invalid, reason: 'bad-tag'),
        );
        for (int i = 0; i < 2; i++) {
          final TamperDecision d = await TamperStrike(store)
              .evaluate(<TamperHit>[root]);
          expect(d.action, TamperAction.warn);
          expect(d.signature, 'env:root');
          expect(d.strikes, 1);
          expect(d.stateKind, TamperStateKind.invalid);
          expect(d.stateReason, 'bad-tag');
          expect(d.stateTrusted, isFalse);
          expect(d.persistFailed, isFalse);
        }
        expect(store.saveCalls, 0);
        expect(store.invalidateCalls, 0);
      },
    );

    test('C3 invalid + 无命中 → none，stateKind=invalid，不保存', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(
          TamperState(),
          TamperStateKind.invalid,
          reason: 'legacy-unsigned',
        ),
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(d.action, TamperAction.none);
      expect(d.signature, isNull);
      expect(d.strikes, 0);
      expect(d.stateKind, TamperStateKind.invalid);
      expect(d.stateReason, 'legacy-unsigned');
      expect(d.stateTrusted, isFalse);
      expect(store.saveCalls, 0);
    });

    test('C4 invalid 但原始 state.destroyed=true（伪造/损坏）→ 丢弃字段，none 而非 already-destroyed', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(
          TamperState(
            lastEnvSignature: 'env:root',
            envStrikes: 2,
            destroyed: true,
          ),
          TamperStateKind.invalid,
          reason: 'bad-tag',
        ),
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(d.action, TamperAction.none);
      expect(d.signature, isNull);
      expect(d.stateKind, TamperStateKind.invalid);
      expect(store.saveCalls, 0);
      expect(store.invalidateCalls, 0);
    });

    test('C5 invalid + 确凿类 → 仍单次销毁；不保存（不洗白），strikes=1', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(TamperState(), TamperStateKind.invalid, reason: 'bad-tag'),
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(<TamperHit>[conclusive]);
      expect(d.action, TamperAction.destroy);
      expect(d.signature, conclusive.signature);
      expect(d.strikes, 1);
      expect(d.stateKind, TamperStateKind.invalid);
      expect(d.stateTrusted, isFalse);
      expect(d.persistFailed, isFalse);
      expect(store.saveCalls, 0);
      expect(store.invalidateCalls, 0);
    });

    test('C6 unavailable：环境两次均 warn 不销毁、无命中 none、确凿仍 destroy；均不保存', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(
          TamperState(),
          TamperStateKind.unavailable,
          reason: 'verify-unavailable',
        ),
      );
      for (int i = 0; i < 2; i++) {
        final TamperDecision d = await TamperStrike(store)
            .evaluate(<TamperHit>[root]);
        expect(d.action, TamperAction.warn);
        expect(d.strikes, 1);
        expect(d.stateKind, TamperStateKind.unavailable);
        expect(d.stateReason, 'verify-unavailable');
        expect(d.stateTrusted, isFalse);
      }
      final TamperDecision none = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(none.action, TamperAction.none);
      expect(none.stateKind, TamperStateKind.unavailable);
      final TamperDecision destroyed = await TamperStrike(store)
          .evaluate(<TamperHit>[conclusive]);
      expect(destroyed.action, TamperAction.destroy);
      expect(destroyed.strikes, 1);
      expect(destroyed.stateKind, TamperStateKind.unavailable);
      expect(store.saveCalls, 0);
      expect(store.invalidateCalls, 0);
    });

    test('C7 valid + 确凿类 + save 返回 false → 仍销毁，persistFailed=true', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(TamperState(), TamperStateKind.firstRun, reason: 'first-run'),
        saveResult: false,
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(<TamperHit>[conclusive]);
      expect(d.action, TamperAction.destroy);
      expect(d.signature, conclusive.signature);
      expect(d.strikes, 1);
      expect(d.persistFailed, isTrue);
      expect(d.stateKind, TamperStateKind.firstRun);
      expect(d.stateTrusted, isTrue);
      expect(store.saveCalls, 1);
      expect(store.lastSaved!.destroyed, isTrue);
    });

    test(
      'C8 valid + 首次环境命中 + save 返回 false → 仍 warn，persistFailed=true，不销毁',
      () async {
        final _ScriptedStore store = _ScriptedStore(
          loadOf(TamperState(), TamperStateKind.valid, reason: 'verified'),
          saveResult: false,
        );
        final TamperDecision d = await TamperStrike(store)
            .evaluate(<TamperHit>[root]);
        expect(d.action, TamperAction.warn);
        expect(d.signature, 'env:root');
        expect(d.strikes, 1);
        expect(d.persistFailed, isTrue);
        expect(store.saveCalls, 1);
        expect(store.lastSaved!.envStrikes, 1);
        expect(store.lastSaved!.destroyed, isFalse);
      },
    );

    test('C9 valid + save 抛异常（确凿 / 环境）→ 不抛出，同 C7/C8', () async {
      final _ScriptedStore s1 = _ScriptedStore(
        loadOf(TamperState(), TamperStateKind.valid),
        throwOnSave: true,
      );
      final TamperDecision d1 = await TamperStrike(s1)
          .evaluate(<TamperHit>[conclusive]);
      expect(d1.action, TamperAction.destroy);
      expect(d1.persistFailed, isTrue);
      expect(s1.saveCalls, 1);

      final _ScriptedStore s2 = _ScriptedStore(
        loadOf(TamperState(), TamperStateKind.valid),
        throwOnSave: true,
      );
      final TamperDecision d2 = await TamperStrike(s2)
          .evaluate(<TamperHit>[root]);
      expect(d2.action, TamperAction.warn);
      expect(d2.persistFailed, isTrue);
      expect(s2.saveCalls, 1);
    });

    test('C10 valid + strikes=1 + 干净启动 + save 失败 → none/clear-persist-failed，invalidate 被调用', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
          TamperStateKind.valid,
          reason: 'verified',
        ),
        saveResult: false,
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(d.action, TamperAction.none);
      expect(d.signature, isNull);
      expect(d.stateReason, 'clear-persist-failed');
      expect(d.stateKind, TamperStateKind.valid);
      expect(d.stateTrusted, isTrue);
      expect(d.persistFailed, isTrue);
      expect(store.saveCalls, 1);
      expect(store.lastSaved!.envStrikes, 0);
      expect(store.lastSaved!.lastEnvSignature, isNull);
      expect(store.invalidateCalls, 1);
    });

    test('C11 InMemory：strikes=1 干净启动清零成功 → 下一次命中重新 warn（不误升级）', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      final TamperStrike strike = TamperStrike(store);
      expect(
        (await strike.evaluate(<TamperHit>[root])).action,
        TamperAction.warn,
      );
      expect(
        (await strike.evaluate(const <TamperHit>[])).action,
        TamperAction.none,
      );
      expect((await store.load()).state.envStrikes, 0);
      expect((await store.load()).state.lastEnvSignature, isNull);
      final TamperDecision d = await strike.evaluate(<TamperHit>[root]);
      expect(d.action, TamperAction.warn);
      expect(d.strikes, 1);
      expect(d.stateKind, TamperStateKind.valid);
    });

    test(
      'C12 InMemory：同签名第二次 → 仍 warn（strikes=2 封顶, destroyed=false，方案 06）',
      () async {
        final InMemoryTamperStore store = InMemoryTamperStore();
        final TamperStrike strike = TamperStrike(store);
        final TamperDecision d1 = await strike.evaluate(<TamperHit>[root]);
        expect(d1.action, TamperAction.warn);
        final TamperDecision d2 = await strike.evaluate(<TamperHit>[root]);
        expect(d2.action, TamperAction.warn);
        expect(d2.strikes, 2);
        expect(d2.persistFailed, isFalse);
        final TamperLoad load = await store.load();
        expect(load.state.destroyed, isFalse);
        expect(load.state.envStrikes, 2);
        expect(load.state.lastEnvSignature, 'env:root');
      },
    );

    test('C13 环境签名排序/去重/不同签名重置；firstRun 可信 + 告警', () async {
      final InMemoryTamperStore store = InMemoryTamperStore();
      final TamperStrike strike = TamperStrike(store);
      // firstRun 属于可信状态。
      final TamperDecision d0 = await strike.evaluate(<TamperHit>[
        root,
        frida,
        root,
      ]);
      expect(d0.action, TamperAction.warn);
      expect(d0.signature, 'env:frida+env:root');
      expect(d0.strikes, 1);
      expect(
        d0.stateKind,
        TamperStateKind.valid,
        reason: 'InMemory load 恒 valid',
      );
      // 不同签名 → 重置为 1。
      final TamperDecision d1 = await strike.evaluate(<TamperHit>[frida]);
      expect(d1.action, TamperAction.warn);
      expect(d1.signature, 'env:frida');
      expect(d1.strikes, 1);
      // 同组合（顺序无关、重复无关）→ 第二次仍只告警（封顶 2，绝不销毁）。
      final TamperDecision d2 = await strike.evaluate(<TamperHit>[frida]);
      expect(d2.action, TamperAction.warn);
      expect(d2.strikes, 2);
    });

    test('C14 干净启动无历史记录：不调用 save（strikes=0/sig=null 时）', () async {
      final _ScriptedStore store = _ScriptedStore(
        loadOf(TamperState(), TamperStateKind.firstRun, reason: 'first-run'),
      );
      final TamperDecision d = await TamperStrike(store)
          .evaluate(const <TamperHit>[]);
      expect(d.action, TamperAction.none);
      expect(d.stateKind, TamperStateKind.firstRun);
      expect(d.stateTrusted, isTrue);
      expect(store.saveCalls, 0);
      expect(store.invalidateCalls, 0);
    });
  });

  // =====================================================================
  // D. 启动编排 E2E
  // =====================================================================
  group('D. runStartupSecurityChecks', () {
    test('D1 首次干净：none/firstRun、无告警、不写状态/不建 key/不建日志', () async {
      await seedVault();
      signer.present = false;
      final TamperDecision? d = await run();
      expect(d, isNotNull);
      expect(d!.action, TamperAction.none);
      expect(d.stateKind, TamperStateKind.firstRun);
      expect(d.stateReason, 'first-run');
      expect(d.stateTrusted, isTrue);
      expect(d.signature, isNull);
      expect(startupTamperWarning.value, isNull);
      expect(stateFile.existsSync(), isFalse);
      expect(signer.signCalls, 0);
      expect(signer.verifyCalls, 0);
      expect(signer.hasKeyCalls, 1);
      expect(vaultExists(), isTrue);
      expect(decoyExists(), isTrue);
      expect(
        File('${support.path}/security/incidents.jsonl').existsSync(),
        isFalse,
      );
      expect(envCalls.map((MethodCall c) => c.method).toList(), <String>[
        'environment',
      ]);
    });

    test(
      'D2 首次环境命中：warn、写 valid strikes=1、告警含“不保证 100% 准确”、落 tamper_warn',
      () async {
        await seedVault();
        signer.present = false;
        final TamperDecision? d = await run(
          env: <String, Object?>{'root': true},
        );
        expect(d!.action, TamperAction.warn);
        expect(d.signature, 'env:root');
        expect(d.strikes, 1);
        expect(d.stateKind, TamperStateKind.firstRun);
        expect(d.stateTrusted, isTrue);
        expect(d.persistFailed, isFalse);
        expect(startupTamperWarning.value, contains('不保证 100% 准确'));
        expect(
          startupTamperWarning.value,
          isNot(contains('连续两次冷启动将清除数据')),
        );
        expect(stateFile.existsSync(), isTrue);
        final TamperLoad load = await fileStore().load();
        expect(load.kind, TamperStateKind.valid);
        expect(load.state.lastEnvSignature, 'env:root');
        expect(load.state.envStrikes, 1);
        expect(load.state.destroyed, isFalse);
        expect(signer.signCalls, 1);
        expect(vaultExists(), isTrue);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>['tamper_warn']);
        expect(ev.single.detail, 'env:root');
      },
    );

    test('D3 连续第二次同环境命中：仍只告警、绝不销毁（方案 06 环境类仅提醒）', () async {
      await seedVault();
      signer.present = false;
      await run(env: <String, Object?>{'root': true});
      final int signsAfterWarn = signer.signCalls;
      final TamperDecision? d = await run(env: <String, Object?>{'root': true});
      expect(d!.action, TamperAction.warn);
      expect(d.signature, 'env:root');
      expect(d.strikes, 2);
      expect(d.stateKind, TamperStateKind.valid);
      expect(d.stateTrusted, isTrue);
      expect(d.persistFailed, isFalse);
      expect(startupTamperWarning.value, contains('多次冷启动'));
      expect(vaultExists(), isTrue);
      expect(decoyExists(), isTrue);
      // 环境类仅提醒：只更新提示计数（1 次签名），绝不写 destroyed 闩锁。
      expect(signer.signCalls, signsAfterWarn + 1);
      TamperLoad load = await fileStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.destroyed, isFalse);
      expect(load.state.envStrikes, 2);
      expect(load.state.lastEnvSignature, 'env:root');
      final List<SecurityIncident> ev = await events();
      expect(eventTypes(ev), <String>['tamper_warn', 'tamper_warn']);
      expect(ev.last.detail, 'env:root');

      // 第三次同环境命中：仍只 warn，strikes 封顶 2。
      final TamperDecision? d3 = await run(
        env: <String, Object?>{'root': true},
      );
      expect(d3!.action, TamperAction.warn);
      expect(d3.signature, 'env:root');
      expect(d3.strikes, 2);
      expect(d3.stateKind, TamperStateKind.valid);

      // 干净启动清零提示计数；之后再命中重新从 warn/strikes=1 开始。
      final TamperDecision? d4 = await run();
      expect(d4!.action, TamperAction.none);
      expect(vaultExists(), isTrue);
      expect(decoyExists(), isTrue);
      expect(startupTamperWarning.value, isNull);
      expect((await fileStore().load()).state.envStrikes, 0);
    });

    test('D4 warn 后干净启动清零落盘；下一次再命中仍为 warn', () async {
      await seedVault();
      signer.present = false;
      await run(env: <String, Object?>{'root': true});
      expect((await fileStore().load()).state.envStrikes, 1);
      final TamperDecision? d2 = await run();
      expect(d2!.action, TamperAction.none);
      expect(startupTamperWarning.value, isNull);
      TamperLoad load = await fileStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.envStrikes, 0);
      expect(load.state.lastEnvSignature, isNull);
      final TamperDecision? d3 = await run(
        env: <String, Object?>{'root': true},
      );
      expect(d3!.action, TamperAction.warn);
      expect(d3.strikes, 1);
      expect(vaultExists(), isTrue);
    });

    test(
      'D5 篡改字段（保留旧 tag）+ 环境命中：不销毁、invalid/bad-tag、文件不覆盖、日志 invalid+warn',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> bytes = await tamperRawState((Map<String, dynamic> st) {
          st['envStrikes'] = 2;
          st['destroyed'] = true;
        });
        final int signs = signer.signCalls;
        final TamperDecision? d = await run(
          env: <String, Object?>{'root': true},
        );
        expect(d!.action, TamperAction.warn);
        expect(d.signature, 'env:root');
        expect(d.strikes, 1);
        expect(d.stateKind, TamperStateKind.invalid);
        expect(d.stateReason, 'bad-tag');
        expect(d.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
        expect(decoyExists(), isTrue);
        expect(startupTamperWarning.value, contains('防篡改状态校验失败'));
        expect(startupTamperWarning.value, isNot(contains('连续两次冷启动将清除数据')));
        expect(stateFile.readAsBytesSync(), bytes, reason: '无效状态不得被改写/洗白');
        expect(signer.signCalls, signs);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'tamper_warn',
          'tamper_state_invalid',
          'tamper_warn',
        ]);
        expect(ev[1].detail, 'bad-tag');
        expect(ev[2].detail, 'env:root');
      },
    );

    test(
      'D6 篡改字段 + 无环境命中：none/invalid、告警非空、仅 tamper_state_invalid、不覆盖',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> bytes = await tamperRawState((Map<String, dynamic> st) {
          st['envStrikes'] = 2;
          st['destroyed'] = true;
        });
        final int signs = signer.signCalls;
        final TamperDecision? d = await run();
        expect(d!.action, TamperAction.none);
        expect(d.signature, isNull);
        expect(d.stateKind, TamperStateKind.invalid);
        expect(d.stateReason, 'bad-tag');
        expect(d.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, contains('防篡改状态校验失败'));
        expect(stateFile.readAsBytesSync(), bytes);
        expect(signer.signCalls, signs);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>['tamper_warn', 'tamper_state_invalid']);
        expect(ev.last.detail, 'bad-tag');
      },
    );

    test(
      'D7 缺文件但别名仍在（先写后删）+ 环境命中 → invalid/missing-file-key-exists，不销毁不重建',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        await stateFile.delete();
        final int signs = signer.signCalls;
        final TamperDecision? d = await run(
          env: <String, Object?>{'root': true},
        );
        expect(d!.action, TamperAction.warn);
        expect(d.stateKind, TamperStateKind.invalid);
        expect(d.stateReason, 'missing-file-key-exists');
        expect(d.strikes, 1);
        expect(d.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, contains('防篡改状态校验失败'));
        expect(stateFile.existsSync(), isFalse);
        expect(signer.signCalls, signs, reason: '不自动重建/不写 clean');
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'tamper_warn',
          'tamper_state_invalid',
          'tamper_warn',
        ]);
        expect(ev[1].detail, 'missing-file-key-exists');
      },
    );

    test('D8 旧明文（含伪造 destroyed=true）+ 环境命中 → legacy-unsigned，不销毁不覆盖', () async {
      await seedVault();
      await stateFile.parent.create(recursive: true);
      await stateFile.writeAsString(
        '{"lastEnvSignature":null,"envStrikes":0,"destroyed":true}',
        flush: true,
      );
      final List<int> bytes = stateFile.readAsBytesSync();
      final TamperDecision? d = await run(env: <String, Object?>{'root': true});
      expect(d!.action, TamperAction.warn);
      expect(d.stateKind, TamperStateKind.invalid);
      expect(d.stateReason, 'legacy-unsigned');
      expect(d.strikes, 1);
      expect(d.stateTrusted, isFalse);
      expect(vaultExists(), isTrue);
      expect(decoyExists(), isTrue);
      expect(startupTamperWarning.value, contains('防篡改状态校验失败'));
      expect(stateFile.readAsBytesSync(), bytes);
      expect(signer.signCalls, 0);
      final List<SecurityIncident> ev = await events();
      expect(eventTypes(ev), <String>['tamper_state_invalid', 'tamper_warn']);
      expect(ev.first.detail, 'legacy-unsigned');
      expect(ev.last.detail, 'env:root');
    });

    test('D9a 无文件 + hasKey 不可判定（null）→ unavailable，告警含“暂时无法校验”，不写文件', () async {
      await seedVault();
      signer.present = false;
      signer.hasKeyMode = 'null';
      final TamperDecision? d = await run(env: <String, Object?>{'root': true});
      expect(d!.action, TamperAction.warn);
      expect(d.stateKind, TamperStateKind.unavailable);
      expect(d.stateReason, 'key-query-unavailable');
      expect(d.strikes, 1);
      expect(d.stateTrusted, isFalse);
      expect(vaultExists(), isTrue);
      expect(stateFile.existsSync(), isFalse);
      expect(signer.signCalls, 0);
      expect(startupTamperWarning.value, contains('暂时无法校验'));
      expect(startupTamperWarning.value, contains('环境提示计数已暂停'));
      expect(startupTamperWarning.value, isNot(contains('连续两次冷启动将清除数据')));
      final List<SecurityIncident> ev = await events();
      expect(eventTypes(ev), <String>[
        'tamper_state_unavailable',
        'tamper_warn',
      ]);
      expect(ev.first.detail, 'key-query-unavailable');
    });

    test(
      'D9b 有效文件 + 验签通道不可用 → unavailable/verify-unavailable，不销毁不覆盖',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> bytes = stateFile.readAsBytesSync();
        signer.verifyMode = 'null';
        final TamperDecision? d = await run(
          env: <String, Object?>{'root': true},
        );
        expect(d!.action, TamperAction.warn);
        expect(d.stateKind, TamperStateKind.unavailable);
        expect(d.stateReason, 'verify-unavailable');
        expect(d.strikes, 1);
        expect(d.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, contains('暂时无法校验'));
        expect(stateFile.readAsBytesSync(), bytes);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'tamper_warn',
          'tamper_state_unavailable',
          'tamper_warn',
        ]);
        expect(ev[1].detail, 'verify-unavailable');
      },
    );

    test(
      'D10 密钥丢失（文件在、别名不在、旧 key 不可用）+ 环境命中 → invalid/key-missing，不销毁不重建',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> bytes = stateFile.readAsBytesSync();
        final _RuntimeSigner lost = _RuntimeSigner(
          key: List<int>.filled(32, 200),
        )..present = false;
        final TamperDecision? d = await run(
          store: FileTamperStore(stateFile, signer: lost),
          env: <String, Object?>{'root': true},
        );
        expect(d!.action, TamperAction.warn);
        expect(d.stateKind, TamperStateKind.invalid);
        expect(d.stateReason, 'key-missing');
        expect(d.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, contains('防篡改状态校验失败'));
        expect(stateFile.readAsBytesSync(), bytes);
        expect(lost.signCalls, 0);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'tamper_warn',
          'tamper_state_invalid',
          'tamper_warn',
        ]);
        expect(ev[1].detail, 'key-missing');
      },
    );

    test(
      'D11 可信状态 + 严格释放态确凿不符 → 销毁并消费闩锁为 clean；error-only / 非 strict 不销毁',
      () async {
        await seedVault();
        signer.present = false;
        final TamperDecision? d = await run(report: conclusiveReport());
        expect(d!.action, TamperAction.destroy);
        expect(
          d.signature,
          'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
        );
        expect(d.strikes, 1);
        expect(d.stateKind, TamperStateKind.firstRun);
        expect(d.stateTrusted, isTrue);
        expect(d.persistFailed, isFalse);
        expect(vaultExists(), isFalse);
        expect(decoyExists(), isFalse);
        expect(startupTamperWarning.value, isNull);
        // D1：销毁成功后写回 clean。
        TamperLoad load = await fileStore().load();
        expect(load.kind, TamperStateKind.valid);
        expect(load.state.destroyed, isFalse);
        expect(load.state.envStrikes, 0);
        expect(load.state.lastEnvSignature, isNull);
        List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'integrity_divergence',
          'tamper_destroy',
        ]);
        expect(
          ev.last.detail,
          'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
        );

        // error-only（无 mismatches/missing）→ 无命中、不销毁。
        await seedVault();
        final TamperDecision? dErr = await run(
          report: <String, Object?>{
            'ok': false,
            'checked': 0,
            'mismatches': <String>[],
            'missing': <String>[],
            'error': 'manifest-missing',
            'strict': true,
          },
        );
        expect(dErr!.action, TamperAction.none);
        expect(dErr.stateTrusted, isTrue);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, isNull);

        // 非严格报告（strict=false）的 mismatch 不产生确凿命中、不销毁。
        final TamperDecision? dNonStrict = await run(
          report: <String, Object?>{
            'ok': false,
            'checked': 5,
            'mismatches': <String>['lib/x86_64/libcbx_core.so'],
            'missing': <String>[],
            'error': null,
            'strict': false,
          },
        );
        expect(dNonStrict!.action, TamperAction.none);
        expect(vaultExists(), isTrue);
        expect(startupTamperWarning.value, isNull);
      },
    );

    test(
      'D12 invalid 状态 + 确凿不符 → 仍销毁（证据独立）；不写状态（不洗白）；日志 invalid+destroy',
      () async {
        await seedVault();
        await stateFile.parent.create(recursive: true);
        await stateFile.writeAsString(
          '{"lastEnvSignature":null,"envStrikes":0,"destroyed":false}',
          flush: true,
        );
        final List<int> bytes = stateFile.readAsBytesSync();
        final int signs = signer.signCalls;
        final TamperDecision? d = await run(report: conclusiveReport());
        expect(d!.action, TamperAction.destroy);
        expect(
          d.signature,
          'integrity:hash-mismatch:lib/x86_64/libcbx_core.so',
        );
        expect(d.strikes, 1);
        expect(d.stateKind, TamperStateKind.invalid);
        expect(d.stateReason, 'legacy-unsigned');
        expect(d.stateTrusted, isFalse);
        expect(d.persistFailed, isFalse);
        expect(vaultExists(), isFalse);
        expect(
          stateFile.readAsBytesSync(),
          bytes,
          reason: 'invalid 状态不得被保存/洗白',
        );
        expect(signer.signCalls, signs);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>[
          'integrity_divergence',
          'tamper_state_invalid',
          'tamper_destroy',
        ]);
        expect(ev[1].detail, 'legacy-unsigned');
        // 再启动（库已被删）：状态仍 invalid，不会误写 clean；重建库后也不被旧状态误销毁。
        await seedVault();
        final TamperDecision? d2 = await run();
        expect(d2!.action, TamperAction.none);
        expect(d2.stateKind, TamperStateKind.invalid);
        expect(d2.stateTrusted, isFalse);
        expect(vaultExists(), isTrue);
      },
    );

    test(
      'D13 debugMode：不读/不写 store、不采集环境、不销毁、不改告警、不写安全日志（除 divergence）',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> bytes = stateFile.readAsBytesSync();
        final _SpyStore spy = _SpyStore(fileStore());
        startupTamperWarning.value = 'sentinel';
        final int envBefore = envCalls.length;
        final int signsBefore = signer.signCalls;
        final TamperDecision? d = await run(
          debugMode: true,
          store: spy,
          report: conclusiveReport(),
          env: <String, Object?>{'root': true},
        );
        expect(d, isNull);
        expect(spy.loadCalls, 0);
        expect(spy.saveCalls, 0);
        expect(spy.invalidateCalls, 0);
        expect(signer.signCalls, signsBefore);
        expect(vaultExists(), isTrue);
        expect(stateFile.readAsBytesSync(), bytes);
        expect(startupTamperWarning.value, 'sentinel');
        expect(envCalls.length, envBefore, reason: 'debug 不采集环境');
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>['tamper_warn', 'integrity_divergence']);
      },
    );

    test(
      'D14 startupTamperWarningFor 纯函数：各 kind × action × persistFailed 文案分支',
      () {
        String? warnFor(
          TamperAction action, {
          TamperStateKind kind = TamperStateKind.valid,
          String? signature,
          bool persistFailed = false,
          int strikes = 1,
        }) => startupTamperWarningFor(
          TamperDecision(
            action,
            signature: signature,
            stateKind: kind,
            persistFailed: persistFailed,
            strikes: strikes,
          ),
        );

        // destroy 恒 null（含 invalid/unavailable/persistFailed）。
        for (final TamperStateKind kind in TamperStateKind.values) {
          for (final bool pf in <bool>[false, true]) {
            expect(
              warnFor(
                TamperAction.destroy,
                kind: kind,
                signature: 'x',
                persistFailed: pf,
              ),
              isNull,
            );
          }
        }
        // invalid：降级告警，明确暂停销毁/不影响解锁/需重置；不含“连续两次”。
        for (final TamperAction action in <TamperAction>[
          TamperAction.none,
          TamperAction.warn,
        ]) {
          final String? w = warnFor(
            action,
            kind: TamperStateKind.invalid,
            signature: 'env:root',
          );
          expect(w, isNotNull);
          expect(w, contains('防篡改状态校验失败'));
          expect(w, contains('环境提示计数已暂停'));
          expect(w, contains('密码解锁不受影响'));
          expect(w, contains('重置防篡改保护'));
          expect(w, isNot(contains('连续两次')));
        }
        // unavailable：暂时无法校验。
        for (final TamperAction action in <TamperAction>[
          TamperAction.none,
          TamperAction.warn,
        ]) {
          final String? w = warnFor(
            action,
            kind: TamperStateKind.unavailable,
            signature: 'env:root',
          );
          expect(w, isNotNull);
          expect(w, contains('防篡改状态暂时无法校验'));
          expect(w, contains('系统密钥服务不可用'));
          expect(w, contains('环境提示计数已暂停'));
          expect(w, contains('密码解锁不受影响'));
          expect(w, isNot(contains('连续两次')));
        }
        // 可信 + warn + 落盘成功：仅提醒（不保证 100% 准确、不影响数据）。
        for (final TamperStateKind kind in <TamperStateKind>[
          TamperStateKind.firstRun,
          TamperStateKind.valid,
        ]) {
          final String? w = warnFor(
            TamperAction.warn,
            kind: kind,
            signature: 'env:root',
          );
          expect(
            w,
            '环境提示（env:root）：检测到可疑环境特征（如 root/调试/模拟器）；'
                '结果仅供参考，不保证 100% 准确，不影响密码解锁与数据',
          );
          // 多次冷启动（strikes>=2）升级为“多次”提示，仍不承诺销毁。
          expect(
            warnFor(
              TamperAction.warn,
              kind: kind,
              signature: 'env:root',
              strikes: 2,
            ),
            '环境提示（env:root）：多次冷启动（2 次及以上）检测到同类环境特征；'
                '结果仅供参考，不保证 100% 准确，不影响密码解锁与数据',
          );
          final String? wf = warnFor(
            TamperAction.warn,
            kind: kind,
            signature: 'env:root',
            persistFailed: true,
          );
          expect(wf, contains('本次未能写入提示状态'));
          expect(wf, contains('不保证 100% 准确'));
          expect(wf, isNot(contains('连续两次冷启动将清除数据')));
          // 可信 + none + persistFailed（清零落盘失败）。
          final String? wc = warnFor(
            TamperAction.none,
            kind: kind,
            persistFailed: true,
          );
          expect(wc, contains('环境提示状态更新失败'));
          expect(wc, contains('重置防篡改保护'));
          // 可信 + none + 正常 → null。
          expect(warnFor(TamperAction.none, kind: kind), isNull);
        }
        // 签名缺失时使用 unknown 占位。
        expect(
          warnFor(TamperAction.warn, signature: null),
          '环境提示（unknown）：检测到可疑环境特征（如 root/调试/模拟器）；'
              '结果仅供参考，不保证 100% 准确，不影响密码解锁与数据',
        );
      },
    );

    test(
      'D15 篡改/旧明文 → resetTamperState → 可信 clean；vault 不动；之后命中重新从 warn 开始',
      () async {
        await seedVault();
        signer.present = false;
        await run(env: <String, Object?>{'root': true});
        final List<int> tampered = await tamperRawState((
          Map<String, dynamic> st,
        ) {
          st['envStrikes'] = 2;
          st['destroyed'] = true;
        });
        // 先走一次 invalid 启动：告警 + 不销毁。
        final TamperDecision? dInv = await run();
        expect(dInv!.action, TamperAction.none);
        expect(dInv.stateKind, TamperStateKind.invalid);
        expect(startupTamperWarning.value, isNotNull);
        expect(vaultExists(), isTrue);
        final FileTamperStore store = fileStore();
        expect((await store.load()).kind, TamperStateKind.invalid);

        // D6 重置入口调用的函数（成功后 UI 清告警；这里断言状态与数据）。
        final bool ok = await resetTamperState(store: store);
        expect(ok, isTrue);
        expect(stateFile.readAsBytesSync(), isNot(tampered));
        expect(vaultExists(), isTrue, reason: '重置不删除数据');
        final TamperLoad load = await store.load();
        expect(load.kind, TamperStateKind.valid);
        expect(load.state.destroyed, isFalse);
        expect(load.state.envStrikes, 0);
        expect(load.state.lastEnvSignature, isNull);
        final Map<String, dynamic> decoded =
            jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
        expect(decoded.keys.toSet(), <String>{'v', 'state', 'tag'});

        // 重置后环境命中重新从 warn（strikes=1）开始，而不是直接销毁。
        final TamperDecision? dAfter = await run(
          env: <String, Object?>{'root': true},
        );
        expect(dAfter!.action, TamperAction.warn);
        expect(dAfter.strikes, 1);
        expect(dAfter.stateKind, TamperStateKind.valid);
        expect(dAfter.stateTrusted, isTrue);
        expect(vaultExists(), isTrue);
      },
    );

    test(
      'D16a destroyed 闩锁 + vault 已不存在 → destroy 返回 true → 消费闩锁写 clean',
      () async {
        signer.present = false;
        final FileTamperStore store = fileStore();
        expect(await store.save(TamperState(destroyed: true)), isTrue);
        expect(vaultExists(), isFalse);
        final int signs = signer.signCalls;
        final TamperDecision? d = await run();
        expect(d!.action, TamperAction.destroy);
        expect(d.signature, 'already-destroyed');
        expect(d.stateKind, TamperStateKind.valid);
        expect(d.stateTrusted, isTrue);
        expect(startupTamperWarning.value, isNull);
        final TamperLoad load = await fileStore().load();
        expect(load.kind, TamperStateKind.valid);
        expect(load.state.destroyed, isFalse);
        expect(load.state.envStrikes, 0);
        expect(load.state.lastEnvSignature, isNull);
        expect(signer.signCalls, signs + 1);
        final List<SecurityIncident> ev = await events();
        expect(eventTypes(ev), <String>['tamper_destroy']);
        expect(ev.single.detail, 'already-destroyed');
        // 再启动：clean，无告警，不再 destroy。
        final TamperDecision? d2 = await run();
        expect(d2!.action, TamperAction.none);
        expect(startupTamperWarning.value, isNull);
        expect((await fileStore().load()).state.destroyed, isFalse);
      },
    );

    test(
      'D16b 销毁失败（vault 内文件被占用，真实库仍在）→ 保留 destroyed 闩锁；释放后下次重试成功并清闩锁',
      () async {
        await seedVault();
        signer.present = false;
        final FileTamperStore store = fileStore();
        expect(await store.save(TamperState(destroyed: true)), isTrue);
        final int signs = signer.signCalls;
        final RandomAccessFile hold = await File(
          '${support.path}/vault/locked.bin',
        ).open(mode: FileMode.write);
        try {
          final TamperDecision? d = await run();
          expect(d!.action, TamperAction.destroy);
          expect(d.signature, 'already-destroyed');
          expect(vaultExists(), isTrue, reason: '销毁未确认成功：vault 目录仍存在');
          expect(startupTamperWarning.value, isNull);
          final TamperLoad load = await fileStore().load();
          expect(load.kind, TamperStateKind.valid);
          expect(load.state.destroyed, isTrue, reason: '销毁未确认成功 → 不得清除闩锁');
          expect(signer.signCalls, signs, reason: '不得写 clean 消费闩锁');
        } finally {
          await hold.close();
        }
        // 释放占用后再次冷启动：闩锁重试 → 成功销毁真实库 → 消费闩锁写 clean。
        final TamperDecision? d2 = await run();
        expect(d2!.action, TamperAction.destroy);
        expect(d2.signature, 'already-destroyed');
        expect(vaultExists(), isFalse);
        final TamperLoad load2 = await fileStore().load();
        expect(load2.kind, TamperStateKind.valid);
        expect(load2.state.destroyed, isFalse);
        expect(signer.signCalls, signs + 1);
      },
      skip: Platform.isWindows ? null : '依赖 Windows 文件占用导致目录删除失败的行为',
    );

    test('D16c 闩锁写回 clean 失败 → invalidate 降级 + tamper_state_persist_failed(latch-clear)', () async {
      await seedVault();
      signer.present = false;
      final FileTamperStore real = fileStore();
      expect(await real.save(TamperState(destroyed: true)), isTrue);
      final _LatchClearFailingStore latchFail = _LatchClearFailingStore(real);
      final int signs = signer.signCalls;
      final TamperDecision? d = await run(store: latchFail);
      expect(d!.action, TamperAction.destroy);
      expect(d.signature, 'already-destroyed');
      expect(vaultExists(), isFalse);
      expect(latchFail.saveCalls, 1);
      expect(latchFail.invalidateCalls, 1);
      expect(signer.signCalls, signs, reason: '签名成功但落盘被注入失败（未产生新有效文件）');
      expect(
        stateFile.existsSync(),
        isFalse,
        reason: 'invalidate 删除状态文件，旧闩锁不留在盘上',
      );
      final TamperLoad load = await fileStore().load();
      expect(load.kind, TamperStateKind.invalid);
      expect(load.reason, 'missing-file-key-exists');
      final List<SecurityIncident> ev = await events();
      expect(eventTypes(ev), <String>[
        'tamper_destroy',
        'tamper_state_persist_failed',
      ]);
      expect(ev.last.detail, 'latch-clear');
    });

    test('D16d consumeDestroyedLatch 边界：非 destroy / 不可信 / 未确认均不写；确认+可信写 clean；失败 invalidate+日志', () async {
      // 非 destroy。
      final _ScriptedStore s1 = _ScriptedStore(TamperLoad(TamperState()));
      await consumeDestroyedLatch(
        store: s1,
        decision: const TamperDecision(
          TamperAction.warn,
          stateKind: TamperStateKind.valid,
        ),
        destroyConfirmed: true,
        supportDir: support,
      );
      expect(s1.saveCalls, 0);
      // 不可信（invalid/unavailable）。
      for (final TamperStateKind kind in <TamperStateKind>[
        TamperStateKind.invalid,
        TamperStateKind.unavailable,
      ]) {
        final _ScriptedStore s = _ScriptedStore(TamperLoad(TamperState()));
        await consumeDestroyedLatch(
          store: s,
          decision: TamperDecision(TamperAction.destroy, stateKind: kind),
          destroyConfirmed: true,
          supportDir: support,
        );
        expect(s.saveCalls, 0, reason: '$kind 不写状态');
        expect(s.invalidateCalls, 0);
      }
      // 销毁未确认成功。
      final _ScriptedStore s3 = _ScriptedStore(TamperLoad(TamperState()));
      await consumeDestroyedLatch(
        store: s3,
        decision: const TamperDecision(
          TamperAction.destroy,
          stateKind: TamperStateKind.valid,
        ),
        destroyConfirmed: false,
        supportDir: support,
      );
      expect(s3.saveCalls, 0);
      // 确认 + 可信 → 写 clean。
      final _ScriptedStore s4 = _ScriptedStore(
        TamperLoad(TamperState(destroyed: true)),
      );
      await consumeDestroyedLatch(
        store: s4,
        decision: const TamperDecision(
          TamperAction.destroy,
          signature: 'already-destroyed',
          stateKind: TamperStateKind.valid,
        ),
        destroyConfirmed: true,
        supportDir: support,
      );
      expect(s4.saveCalls, 1);
      expect(s4.lastSaved!.destroyed, isFalse);
      expect(s4.lastSaved!.envStrikes, 0);
      expect(s4.lastSaved!.lastEnvSignature, isNull);
      expect(s4.invalidateCalls, 0);
      // 写 clean 失败 → invalidate + 日志（detail=latch-clear）。
      final int before = (await events()).length;
      final _ScriptedStore s5 = _ScriptedStore(
        TamperLoad(TamperState()),
        saveResult: false,
      );
      await consumeDestroyedLatch(
        store: s5,
        decision: const TamperDecision(TamperAction.destroy),
        destroyConfirmed: true,
        supportDir: support,
      );
      expect(s5.saveCalls, 1);
      expect(s5.invalidateCalls, 1);
      final List<SecurityIncident> ev = await events();
      expect(ev.length, before + 1);
      expect(ev.last.type, 'tamper_state_persist_failed');
      expect(ev.last.detail, 'latch-clear');
    });
  });

  // =====================================================================
  // D2. 删除密码全量擦除保留 tamper/
  // =====================================================================
  group('D2. AccountDeletion.wipeEverything 保留 tamper/', () {
    test(
      '全量擦除保留 support/tamper/ 内文件；其余（含 vault 内嵌套同名 tamper 目录）照常擦除',
      () async {
        final Directory sup = Directory('${support.path}/wipe')
          ..createSync(recursive: true);
        final File tamperFile = File('${sup.path}/tamper/tamper.json');
        await tamperFile.parent.create(recursive: true);
        await tamperFile.writeAsString('{"v":1,"state":{},"tag":"x"}');
        final File tamperTmp = File('${sup.path}/tamper/tamper.json.tmp');
        await tamperTmp.writeAsString('tmp');
        await File('${sup.path}/settings.json').writeAsString('{"a":1}');
        final File incidents = File('${sup.path}/security/incidents.jsonl');
        await incidents.parent.create(recursive: true);
        await incidents.writeAsString('{}\n');
        final File vaultMeta = File('${sup.path}/vault/vault.meta');
        await vaultMeta.parent.create(recursive: true);
        await vaultMeta.writeAsString('{"vault_id":"x"}');
        final File nested = File('${sup.path}/vault/tamper/nested.txt');
        await nested.parent.create(recursive: true);
        await nested.writeAsString('nested');
        final File backupLike = File('${sup.path}/tamper_backup/x.txt');
        await backupLike.parent.create(recursive: true);
        await backupLike.writeAsString('not preserved');
        final File journal = AccountDeletion.journalFile(sup);
        await journal.writeAsString('{"phase":"overwrite"}');

        final SecureEraseResult r = await AccountDeletion.wipeEverything(
          sup,
          passes: 1,
        );
        expect(r.failures, isEmpty);
        // tamper/ 内文件保留且内容不变。
        expect(tamperFile.existsSync(), isTrue);
        expect(tamperTmp.existsSync(), isTrue);
        expect(tamperFile.readAsStringSync(), '{"v":1,"state":{},"tag":"x"}');
        // 其它全部擦除（含 security 日志、settings、真实库、嵌套同名目录、近似前缀目录）。
        expect(File('${sup.path}/settings.json').existsSync(), isFalse);
        expect(incidents.existsSync(), isFalse);
        expect(Directory('${sup.path}/security').existsSync(), isFalse);
        expect(
          Directory('${sup.path}/vault').existsSync(),
          isFalse,
          reason: 'vault 内嵌套 tamper/ 不豁免',
        );
        expect(Directory('${sup.path}/tamper_backup').existsSync(), isFalse);
        expect(await AccountDeletion.isPending(sup), isFalse);
        expect(journal.existsSync(), isFalse);
      },
    );

    test(
      'beginKeyShred + wipeEverything（含 tamper/）：密钥材料被毁、tamper/ 保留、journal 清除',
      () async {
        final Directory sup = Directory('${support.path}/wipe2')
          ..createSync(recursive: true);
        final File vaultMeta = File('${sup.path}/vault/vault.meta');
        await vaultMeta.parent.create(recursive: true);
        await vaultMeta.writeAsString('{"vault_id":"secret-main"}');
        File('${sup.path}/vault/index.enc')
            .writeAsBytesSync(List<int>.filled(64, 0x33));
        final File tamperFile = File('${sup.path}/tamper/tamper.json');
        await tamperFile.parent.create(recursive: true);
        await tamperFile.writeAsString(
          '{"v":1,"state":{"destroyed":false},"tag":"t"}',
        );

        await AccountDeletion.beginKeyShred(sup);
        expect(vaultMeta.existsSync(), isFalse);
        expect(await AccountDeletion.isPending(sup), isTrue);
        expect(
          tamperFile.existsSync(),
          isTrue,
          reason: '首阶段只毁 vault/vault_decoy 密钥材料',
        );

        final SecureEraseResult r = await AccountDeletion.wipeEverything(
          sup,
          passes: 1,
        );
        expect(r.failures, isEmpty);
        expect(File('${sup.path}/settings.json').existsSync(), isFalse);
        expect(Directory('${sup.path}/vault').existsSync(), isFalse);
        expect(tamperFile.existsSync(), isTrue);
        expect(
          tamperFile.readAsStringSync(),
          '{"v":1,"state":{"destroyed":false},"tag":"t"}',
        );
        expect(await AccountDeletion.isPending(sup), isFalse);
      },
    );
  });

  // =====================================================================
  // D6. 设置页重置入口（UI 级：可见性 / 二次确认 / 取消不重置 / 确认后清告警）
  // =====================================================================
  group('D6. 设置页“重置防篡改保护状态”入口', () {
    Future<ProviderContainer> pumpSection(
      WidgetTester tester, {
      bool decoy = false,
    }) async {
      tester.view.physicalSize = const Size(1080, 6000);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SecurityExtraSection(decoy: decoy),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('非诱饵壳可见；取消不重置；确认后清告警、写成功提示', (WidgetTester tester) async {
      await pumpSection(tester);
      final Finder tile = find.byKey(
        const ValueKey('security.resetTamperState'),
      );
      expect(tile, findsOneWidget);
      expect(find.text('重置防篡改保护状态'), findsOneWidget);
      expect(find.textContaining('清除环境计数与自毁标记'), findsOneWidget);

      // 点开 → 出现二次确认弹窗（说明不清数据/不改密码）。
      startupTamperWarning.value = '待清除告警';
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('重置防篡改保护状态？'), findsOneWidget);
      expect(find.textContaining('不会删除保险箱数据'), findsOneWidget);
      expect(find.textContaining('连续两次冷启动'), findsOneWidget);

      // 取消：不重置、告警保持、弹窗关闭。
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('重置防篡改保护状态？'), findsNothing);
      expect(startupTamperWarning.value, '待清除告警');

      // 确认：host 上 resetTamperState() 走 InMemory 成功 → 清告警 + SnackBar。
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认重置'));
      await tester.pump();
      // resetTamperState()/SecurityLog.append 的异步续体（path_provider 在测试宿主无插件）
      // 需要真实事件循环推进一帧后再让 SnackBar 入场。
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.text('重置防篡改保护状态？'), findsNothing);
      expect(startupTamperWarning.value, isNull);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('已重置防篡改保护状态'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('诱饵壳隐藏重置入口（仅保留通用安全偏好）', (WidgetTester tester) async {
      await pumpSection(tester, decoy: true);
      expect(
        find.byKey(const ValueKey('security.resetTamperState')),
        findsNothing,
      );
      expect(find.text('重置防篡改保护状态'), findsNothing);
      // 通用安全偏好仍在（确认不是整页空白）。
      expect(find.text('切后台立即锁定'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // 直接用 TamperResponse 校验返回值语义（D16 的底层）。
  group('TamperResponse 返回值', () {
    test('shredVaultDir：不存在 → true；存在 → 删除后 true，二调仍 true', () async {
      final Directory v = Directory('${support.path}/v_probe');
      expect(await TamperResponse.shredVaultDir(v), isTrue);
      await v.create(recursive: true);
      await File('${v.path}/vault.meta').writeAsString('{"vault_id":"x"}');
      await File('${v.path}/objects/a.cbox').create(recursive: true);
      expect(await TamperResponse.shredVaultDir(v), isTrue);
      expect(v.existsSync(), isFalse);
      expect(await TamperResponse.shredVaultDir(v), isTrue);
    });

    test('destroy：真实库不存在 → true；诱饵清理失败不影响真实库结论；日志写 tamper_destroy', () async {
      await seedVault();
      final TamperDecision decision = const TamperDecision(
        TamperAction.destroy,
        signature: 'probe',
      );
      expect(
        await TamperResponse.destroy(decision, supportDir: support),
        isTrue,
      );
      expect(vaultExists(), isFalse);
      expect(decoyExists(), isFalse);
      // 真实库已不在 → 再调仍 true。
      expect(
        await TamperResponse.destroy(decision, supportDir: support),
        isTrue,
      );
      final List<SecurityIncident> ev = await events();
      expect(eventTypes(ev), <String>['tamper_destroy', 'tamper_destroy']);
      expect(ev.first.detail, 'probe');
    });
  });
}
