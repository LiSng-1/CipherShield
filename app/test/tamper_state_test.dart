// Step 3（篡改状态防伪）A/B/E 组测试：
// - A：TamperStateEnvelope 纯编解码/严格校验（canonical 黄金值、篡改字段、旧明文、tag 畸形…）；
// - B：FileTamperStore + 纯 Dart fake signer（有效/篡改/删 tag/损坏/旧明文/缺失 key/密钥丢失/
//      通道不可用/保存失败/原子写/invalidate/稳定密钥回滚边界…）；
// - E：SecurityBridge 三个新方法（mock cbx/security 通道，校验方法名、参数、返回值、异常映射）；
// - 工厂/重置：openTamperStore 宿主行为、resetTamperState。
//
// 全部为 host 测试：不依赖 Android Keystore / 真机；真实 Keystore 行为只做编译级验证。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/bridge/security_bridge.dart';
import 'package:cipher_shield/security/tamper_state_envelope.dart';
import 'package:cipher_shield/security/tamper_state_store.dart';
import 'package:cipher_shield/security/tamper_strike.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const String _prefix = TamperStateEnvelope.tagPrefix;

/// 生成格式合法的假 tag（32 字节 Base64）。
String _dummyTag([int fill = 7]) =>
    _prefix + base64.encode(List<int>.filled(32, fill));

const String _legacyClean =
    '{"lastEnvSignature":null,"envStrikes":0,"destroyed":false}';
const String _legacyDestroyed =
    '{"lastEnvSignature":null,"envStrikes":0,"destroyed":true}';
const String _legacyWarn =
    '{"lastEnvSignature":"env:root","envStrikes":1,"destroyed":false}';

/// 纯 Dart fake signer：HMAC-SHA256(key, utf8(canonical))，不依赖 Keystore / MethodChannel。
/// 支持失败注入（null / throw / 畸形 tag）与“换 key / 密钥丢失”模拟。
class FakeTamperSigner implements TamperStateSigner {
  FakeTamperSigner({List<int>? key})
    : key = List<int>.from(key ?? List<int>.generate(32, (int i) => i + 1));

  List<int> key;

  /// 别名是否存在（“密钥丢失”= present false 且 key 已换）。
  bool present = true;

  int hasKeyCalls = 0;
  int signCalls = 0;
  int verifyCalls = 0;

  String? lastSignedCanonical;
  String? lastVerifiedCanonical;
  String? lastVerifiedTag;

  /// 故障注入：null=正常；'null'=返回 null；'throw'=抛异常；sign 另有 'malformed'。
  String? hasKeyMode;
  String? signMode;
  String? verifyMode;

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
    lastSignedCanonical = canonical;
    if (signMode == 'null') return null;
    if (signMode == 'throw') throw StateError('sign boom');
    if (signMode == 'malformed') return '${_prefix}not-a-valid-tag';
    return tagFor(canonical);
  }

  @override
  Future<bool?> verify({required String canonical, required String tag}) async {
    verifyCalls++;
    lastVerifiedCanonical = canonical;
    lastVerifiedTag = tag;
    if (verifyMode == 'null') return null;
    if (verifyMode == 'throw') throw StateError('verify boom');
    if (verifyMode == 'false') return false;
    if (!present) return false;
    return tagFor(canonical) == tag;
  }
}

/// 不依赖真实文件的 stub（用于覆盖 exists/read 异常分支）。
class _StubFile implements File {
  _StubFile({
    this.existsResult = true,
    this.existsThrows = false,
    this.readThrows = true,
  });

  final bool existsResult;
  final bool existsThrows;
  final bool readThrows;

  @override
  Future<bool> exists() async {
    if (existsThrows) throw const FileSystemException('exists boom');
    return existsResult;
  }

  @override
  Future<Uint8List> readAsBytes() async {
    if (readThrows) throw const FileSystemException('read boom');
    return Uint8List(0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late File stateFile;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cbx_tamper_state_');
    stateFile = File('${tmp.path}/tamper/tamper.json');
  });

  tearDown(() {
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<void> writeRaw(File f, Object content) async {
    await f.parent.create(recursive: true);
    if (content is String) {
      await f.writeAsString(content, flush: true);
    } else if (content is List<int>) {
      await f.writeAsBytes(content, flush: true);
    } else {
      throw ArgumentError('unsupported content');
    }
  }

  /// 用合法 tag 把任意 state map 包成顶层信封（可继续改顶层字段做畸形用例）。
  Map<String, Object?> envelopeOf(Map<String, Object?> state) =>
      <String, Object?>{'v': 1, 'state': state, 'tag': _dummyTag()};

  Map<String, Object?> cleanStateMap() => <String, Object?>{
    'lastEnvSignature': null,
    'envStrikes': 0,
    'destroyed': false,
  };

  group('A. TamperStateEnvelope 纯逻辑', () {
    test('A0 canonical 黄金值与常量', () {
      expect(TamperStateEnvelope.domain, 'ciphershield/tamper-state/v1');
      expect(TamperStateEnvelope.domain, isNot('ciphershield/vault-meta/v1'));
      expect(TamperStateEnvelope.version, 1);
      expect(TamperStateEnvelope.tagPrefix, 'ks-hmac-sha256:v1:');
      expect(TamperStateEnvelope.tagBytes, 32);
      expect(TamperStateEnvelope.maxFileBytes, 4096);
      expect(
        TamperStateEnvelope.canonical(TamperState()),
        '["ciphershield/tamper-state/v1",1,null,0,false]',
      );
      expect(
        TamperStateEnvelope.canonical(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        ),
        '["ciphershield/tamper-state/v1",1,"env:root",1,false]',
      );
      expect(
        TamperStateEnvelope.canonical(TamperState(destroyed: true)),
        '["ciphershield/tamper-state/v1",1,null,0,true]',
      );
      expect(
        TamperStateEnvelope.canonical(
          TamperState(
            lastEnvSignature: 'env:root+env:frida',
            envStrikes: 2,
            destroyed: true,
          ),
        ),
        '["ciphershield/tamper-state/v1",1,"env:root+env:frida",2,true]',
      );
    });

    test('A1 任一字段变化 canonical 必变', () {
      final List<TamperState> variants = <TamperState>[
        TamperState(),
        TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        TamperState(lastEnvSignature: 'env:frida', envStrikes: 1),
        TamperState(
          lastEnvSignature: 'env:root',
          envStrikes: 2,
          destroyed: true,
        ),
        TamperState(destroyed: true),
        TamperState(
          lastEnvSignature: 'env:root',
          envStrikes: 1,
          destroyed: true,
        ),
      ];
      final Set<String> canon = variants
          .map(TamperStateEnvelope.canonical)
          .toSet();
      expect(canon.length, variants.length);
    });

    test('A2 encode → parse 往返：state/tag 原样还原，canonical 由 state 重算', () {
      final String tag = _dummyTag(9);
      final TamperState state = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      final String raw = TamperStateEnvelope.encode(state, tag);
      final Map<String, dynamic> decoded =
          jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded.keys.toList(), <String>['v', 'state', 'tag']);
      expect((decoded['state'] as Map<String, dynamic>).keys.toList(), <String>[
        'lastEnvSignature',
        'envStrikes',
        'destroyed',
      ]);
      final TamperEnvelopeData env = TamperStateEnvelope.parse(raw);
      expect(env.tag, tag);
      expect(env.state.lastEnvSignature, 'env:root');
      expect(env.state.envStrikes, 1);
      expect(env.state.destroyed, isFalse);
      expect(env.canonical, TamperStateEnvelope.canonical(state));
      expect(
        env.canonical,
        '["ciphershield/tamper-state/v1",1,"env:root",1,false]',
      );

      // destroyed=true 且 strikes=1（先前 warn 后确凿命中）也可往返。
      final TamperState s2 = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
        destroyed: true,
      );
      final TamperEnvelopeData e2 = TamperStateEnvelope.parse(
        TamperStateEnvelope.encode(s2, tag),
      );
      expect(e2.state.destroyed, isTrue);
      expect(e2.state.envStrikes, 1);
    });

    test('A3 键重排/加空白同语义可解析；多余键仍拒绝', () {
      final TamperState state = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      final String tag = _dummyTag(3);
      final Map<String, Object?> reordered = <String, Object?>{
        'tag': tag,
        'state': <String, Object?>{
          'destroyed': false,
          'envStrikes': 1,
          'lastEnvSignature': 'env:root',
        },
        'v': 1,
      };
      final String raw = const JsonEncoder.withIndent('  ').convert(reordered);
      final TamperEnvelopeData env = TamperStateEnvelope.parse(raw);
      expect(env.canonical, TamperStateEnvelope.canonical(state));
      expect(env.state.lastEnvSignature, 'env:root');

      final Map<String, Object?> extraTop = envelopeOf(cleanStateMap())
        ..['extra'] = 1;
      expect(
        () => TamperStateEnvelope.parse(jsonEncode(extraTop)),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'bad-format',
          ),
        ),
      );
      final Map<String, Object?> extraState = cleanStateMap()..['extra'] = 1;
      expect(
        () => TamperStateEnvelope.parse(jsonEncode(envelopeOf(extraState))),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'bad-state',
          ),
        ),
      );
    });

    test('A4 顶层/版本/state 字段/不变量非法 → 对应原因码', () {
      void expectReason(String raw, String reason) {
        expect(
          () => TamperStateEnvelope.parse(raw),
          throwsA(
            isA<FormatException>().having(
              (FormatException e) => e.message,
              'message',
              reason,
            ),
          ),
          reason: raw,
        );
      }

      // 顶层不是对象。
      for (final Object? raw in <Object?>[
        '[]',
        'null',
        '"str"',
        '123',
        'true',
      ]) {
        expectReason(raw as String, 'bad-format');
      }
      expect(
        () => TamperStateEnvelope.parse(''),
        throwsA(isA<FormatException>()),
      );
      expectReason('{broken', 'bad-json');
      expectReason('not json', 'bad-json');

      final String tag = _dummyTag();
      // 顶层键缺失/多余。
      expectReason(
        jsonEncode(<String, Object?>{'state': cleanStateMap(), 'tag': tag}),
        'bad-format',
      );
      expectReason(
        jsonEncode(<String, Object?>{'v': 1, 'tag': tag}),
        'bad-format',
      );
      expectReason(
        jsonEncode(<String, Object?>{'v': 1, 'state': cleanStateMap()}),
        'bad-format',
      );
      expectReason(
        jsonEncode(<String, Object?>{
          'v': 1,
          'state': cleanStateMap(),
          'tag': tag,
          'x': 1,
        }),
        'bad-format',
      );
      // 版本：0/2/"1"/1.0 均非法（必须是整数 1）。
      for (final Object? v in <Object?>[0, 2, '1', 1.0, null, true]) {
        expectReason(
          jsonEncode(<String, Object?>{
            'v': v,
            'state': cleanStateMap(),
            'tag': tag,
          }),
          'bad-version',
        );
      }
      // state 不是恰好三键对象。
      expectReason(
        jsonEncode(<String, Object?>{'v': 1, 'state': <Object?>[], 'tag': tag}),
        'bad-state',
      );
      expectReason(
        jsonEncode(<String, Object?>{'v': 1, 'state': null, 'tag': tag}),
        'bad-state',
      );
      expectReason(
        jsonEncode(<String, Object?>{'v': 1, 'state': 'x', 'tag': tag}),
        'bad-state',
      );

      void expectStateReason(Map<String, Object?> state) {
        expectReason(jsonEncode(envelopeOf(state)), 'bad-state');
      }

      expectStateReason(cleanStateMap()..remove('destroyed'));
      expectStateReason(cleanStateMap()..['extra'] = 1);
      expectStateReason(cleanStateMap()..['envStrikes'] = -1);
      expectStateReason(cleanStateMap()..['envStrikes'] = 3);
      expectStateReason(cleanStateMap()..['envStrikes'] = 1.0);
      expectStateReason(cleanStateMap()..['envStrikes'] = '1');
      expectStateReason(cleanStateMap()..['destroyed'] = 0);
      expectStateReason(cleanStateMap()..['destroyed'] = 1);
      expectStateReason(cleanStateMap()..['destroyed'] = 'true');
      expectStateReason(cleanStateMap()..['destroyed'] = null);
      expectStateReason(cleanStateMap()..['lastEnvSignature'] = 123);
      expectStateReason(cleanStateMap()..['lastEnvSignature'] = '');
      expectStateReason(cleanStateMap()..['lastEnvSignature'] = 'x' * 257);
      // 不变量：strikes 与签名同时存在/同时为空；
      // （方案 06）不再要求「两次命中必须已置 destroyed」——环境类仅提醒。
      expectStateReason(cleanStateMap()..['lastEnvSignature'] = 'env:root');
      expectStateReason(cleanStateMap()..['envStrikes'] = 1);
      // validateState（保存前校验）用同一套规则，拒绝类型层面的非法状态。
      for (final TamperState bad in <TamperState>[
        TamperState(lastEnvSignature: 'env:root'),
        TamperState(envStrikes: 1),
        TamperState(envStrikes: -1),
        TamperState(envStrikes: 3),
        TamperState(lastEnvSignature: '', envStrikes: 1),
        TamperState(lastEnvSignature: 'x' * 257, envStrikes: 1),
      ]) {
        expect(
          () => TamperStateEnvelope.validateState(bad),
          throwsA(
            isA<FormatException>().having(
              (FormatException e) => e.message,
              'message',
              'bad-state',
            ),
          ),
          reason: '${bad.lastEnvSignature}/${bad.envStrikes}/${bad.destroyed}',
        );
      }
      // validateState 接受全部合法可达状态。
      for (final TamperState ok in <TamperState>[
        TamperState(),
        TamperState(destroyed: true),
        TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        // 方案 06：环境类仅提醒，(sig, strikes=2, destroyed=false) 是合法可达状态。
        TamperState(lastEnvSignature: 'env:root', envStrikes: 2),
        TamperState(
          lastEnvSignature: 'env:root',
          envStrikes: 2,
          destroyed: true,
        ),
        TamperState(
          lastEnvSignature: 'env:root',
          envStrikes: 1,
          destroyed: true,
        ),
      ]) {
        expect(() => TamperStateEnvelope.validateState(ok), returnsNormally);
      }
      // 合法边界：sig 长度 256 允许。
      final Map<String, Object?> maxSig = cleanStateMap()
        ..['lastEnvSignature'] = 'x' * 256
        ..['envStrikes'] = 1;
      expect(
        TamperStateEnvelope.parse(jsonEncode(envelopeOf(maxSig)))
            .state
            .envStrikes,
        1,
      );
      // 合法边界：(sig,1,true)、(null,0,true)、(sig,2,true)。
      for (final Map<String, Object?> ok in <Map<String, Object?>>[
        <String, Object?>{
          'lastEnvSignature': 'env:root',
          'envStrikes': 1,
          'destroyed': true,
        },
        <String, Object?>{
          'lastEnvSignature': null,
          'envStrikes': 0,
          'destroyed': true,
        },
        <String, Object?>{
          'lastEnvSignature': 'env:root',
          'envStrikes': 2,
          'destroyed': true,
        },
      ]) {
        expect(
          TamperStateEnvelope.parse(jsonEncode(envelopeOf(ok))).state.destroyed,
          isTrue,
        );
      }
      // (sig,2,false)：环境类多次命中不再要求 destroyed（方案 06）。
      final Map<String, Object?> warnTwice = <String, Object?>{
        'lastEnvSignature': 'env:root',
        'envStrikes': 2,
        'destroyed': false,
      };
      final TamperState parsed = TamperStateEnvelope.parse(
        jsonEncode(envelopeOf(warnTwice)),
      ).state;
      expect(parsed.destroyed, isFalse);
      expect(parsed.envStrikes, 2);
    });

    test('A5 旧版明文三字段 → legacy-unsigned，绝不当作有效/干净', () {
      for (final String raw in <String>[
        _legacyClean,
        _legacyDestroyed,
        _legacyWarn,
      ]) {
        expect(
          () => TamperStateEnvelope.parse(raw),
          throwsA(
            isA<FormatException>().having(
              (FormatException e) => e.message,
              'message',
              'legacy-unsigned',
            ),
          ),
          reason: raw,
        );
      }
      // 顶层三字段外多一个键：不是“恰为旧版”，归 bad-format（仍 invalid）。
      expect(
        () => TamperStateEnvelope.parse(
          '{"lastEnvSignature":null,"envStrikes":0,"destroyed":false,"x":1}',
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'bad-format',
          ),
        ),
      );
    });

    test('A6/A7 tag 格式校验：前缀 + Base64(32B) 才合法', () {
      final String good = _dummyTag(5);
      expect(TamperStateEnvelope.isWellFormedTag(good), isTrue);
      expect(good.length, _prefix.length + 44);

      final List<String> bad = <String>[
        '',
        'abc',
        good.substring(_prefix.length), // 无前缀
        'ks-hmac-sha256:v2:${good.substring(_prefix.length)}', // 错前缀
        _prefix, // 空 body
        '$_prefix${base64.encode(List<int>.filled(31, 1))}',
        '$_prefix${base64.encode(List<int>.filled(33, 1))}',
        '$_prefix${List<String>.filled(44, '!').join()}',
        '$_prefix${base64.encode(List<int>.filled(32, 1)).substring(0, 43)}A', // 替换填充位
        '$_prefix${good.substring(_prefix.length)} ', // 尾随空格
        good.substring(0, good.length - 1), // 少填充
      ];
      for (final String tag in bad) {
        expect(TamperStateEnvelope.isWellFormedTag(tag), isFalse, reason: tag);
      }

      final Map<String, Object?> env = envelopeOf(cleanStateMap());
      for (final Object? tag in <Object?>[
        ...bad,
        null,
        123,
        <String, Object?>{},
      ]) {
        env['tag'] = tag;
        expect(
          () => TamperStateEnvelope.parse(jsonEncode(env)),
          throwsA(
            isA<FormatException>().having(
              (FormatException e) => e.message,
              'message',
              'bad-tag-format',
            ),
          ),
          reason: '$tag',
        );
      }
      // encode 也拒绝畸形 tag（防止写出自身无法解析的封装）。
      expect(
        () => TamperStateEnvelope.encode(TamperState(), 'not-a-tag'),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'bad-tag-format',
          ),
        ),
      );
      // encode 拒绝非法 state（strikes 超范围）。
      expect(
        () => TamperStateEnvelope.encode(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 3),
          good,
        ),
        throwsA(
          isA<FormatException>().having(
            (FormatException e) => e.message,
            'message',
            'bad-state',
          ),
        ),
      );
    });
  });

  group('B. FileTamperStore + fake signer', () {
    late FakeTamperSigner fake;
    late FileTamperStore store;

    setUp(() {
      fake = FakeTamperSigner();
      store = FileTamperStore(stateFile, signer: fake);
    });

    // 每次新建 store 实例模拟“下一次冷启动”，但共用同一把 fake key。
    FileTamperStore newStore() => FileTamperStore(stateFile, signer: fake);

    test('B1 无文件 + 无别名 → firstRun，不验签不签名', () async {
      fake.present = false;
      final TamperLoad load = await store.load();
      expect(load.kind, TamperStateKind.firstRun);
      expect(load.reason, 'first-run');
      expect(load.isTrusted, isTrue);
      expect(load.state.lastEnvSignature, isNull);
      expect(load.state.envStrikes, 0);
      expect(load.state.destroyed, isFalse);
      expect(fake.hasKeyCalls, 1);
      expect(fake.verifyCalls, 0);
      expect(fake.signCalls, 0);
      expect(stateFile.existsSync(), isFalse);
    });

    test('B2 无文件 + 别名仍在 → invalid/missing-file-key-exists', () async {
      final TamperLoad load = await store.load();
      expect(load.kind, TamperStateKind.invalid);
      expect(load.reason, 'missing-file-key-exists');
      expect(load.isTrusted, isFalse);
      expect(load.state.destroyed, isFalse);
      expect(fake.verifyCalls, 0);
      expect(fake.signCalls, 0);
      expect(stateFile.existsSync(), isFalse);
    });

    test('B3 无文件 + hasKey 不可判定（null/异常）→ unavailable', () async {
      fake.hasKeyMode = 'null';
      TamperLoad load = await store.load();
      expect(load.kind, TamperStateKind.unavailable);
      expect(load.reason, 'key-query-unavailable');
      expect(load.isTrusted, isFalse);

      fake.hasKeyMode = 'throw';
      load = await store.load();
      expect(load.kind, TamperStateKind.unavailable);
      expect(load.reason, 'key-query-unavailable');
      expect(stateFile.existsSync(), isFalse);
    });

    test('B4 save(clean/warn/destroyed) → valid 且全字段一致；封装结构固定', () async {
      // 目录尚不存在 → save 自动创建（B16 一并覆盖）。
      expect(stateFile.parent.existsSync(), isFalse);
      final TamperState clean = TamperState();
      expect(await store.save(clean), isTrue);
      expect(stateFile.existsSync(), isTrue);
      TamperLoad load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.reason, 'verified');
      expect(load.state.lastEnvSignature, isNull);
      expect(load.state.envStrikes, 0);
      expect(load.state.destroyed, isFalse);

      final TamperState warn = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      expect(await store.save(warn), isTrue);
      load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.lastEnvSignature, 'env:root');
      expect(load.state.envStrikes, 1);
      expect(load.state.destroyed, isFalse);
      expect(fake.lastSignedCanonical, TamperStateEnvelope.canonical(warn));

      final TamperState destroyed = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 2,
        destroyed: true,
      );
      expect(await store.save(destroyed), isTrue);
      load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.destroyed, isTrue);
      expect(load.state.envStrikes, 2);

      final String raw = stateFile.readAsStringSync();
      final Map<String, dynamic> decoded =
          jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded.keys.toSet(), <String>{'v', 'state', 'tag'});
      expect(decoded['v'], 1);
      expect((decoded['state'] as Map<String, dynamic>).keys.toSet(), <String>{
        'lastEnvSignature',
        'envStrikes',
        'destroyed',
      });
      final String tag = decoded['tag'] as String;
      expect(TamperStateEnvelope.isWellFormedTag(tag), isTrue);
      expect(base64.decode(tag.substring(_prefix.length)).length, 32);
      expect(fake.signCalls, 3);
    });

    test(
      'B5 篡改 envStrikes/destroyed（保留旧 tag）→ invalid/bad-tag，字段被丢弃',
      () async {
        expect(
          await store.save(
            TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
          ),
          isTrue,
        );
        final Map<String, dynamic> decoded =
            jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
        final Map<String, dynamic> st = Map<String, dynamic>.from(
          decoded['state'] as Map<String, dynamic>,
        );
        st['envStrikes'] = 2;
        st['destroyed'] = true;
        decoded['state'] = st;
        await writeRaw(stateFile, jsonEncode(decoded));
        final List<int> before = stateFile.readAsBytesSync();
        final int signBefore = fake.signCalls;

        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.invalid);
        expect(load.reason, 'bad-tag');
        expect(load.isTrusted, isFalse);
        // 伪造的 destroyed=true / strikes=2 一律丢弃。
        expect(load.state.destroyed, isFalse);
        expect(load.state.envStrikes, 0);
        expect(load.state.lastEnvSignature, isNull);
        expect(fake.verifyCalls, 1);
        expect(fake.signCalls, signBefore);
        expect(stateFile.readAsBytesSync(), before);
      },
    );

    test('B6 篡改 tag 字符 / 换前缀 → bad-tag / bad-tag-format，不调用 sign', () async {
      expect(
        await store.save(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        ),
        isTrue,
      );
      final String raw = stateFile.readAsStringSync();
      final Map<String, dynamic> decoded =
          jsonDecode(raw) as Map<String, dynamic>;
      final String tag = decoded['tag'] as String;
      final String body = tag.substring(_prefix.length);
      final String flipped = body[0] == 'A' ? 'B' : 'A';
      decoded['tag'] = _prefix + flipped + body.substring(1);
      await writeRaw(stateFile, jsonEncode(decoded));
      TamperLoad load = await newStore().load();
      expect(load.kind, TamperStateKind.invalid);
      expect(load.reason, 'bad-tag');
      expect(load.state.destroyed, isFalse);

      decoded['tag'] = 'ks-hmac-sha256:v2:$body';
      await writeRaw(stateFile, jsonEncode(decoded));
      load = await newStore().load();
      expect(load.kind, TamperStateKind.invalid);
      expect(load.reason, 'bad-tag-format');
      expect(fake.signCalls, 1); // 仅最初 save 一次；load 从不 sign。
    });

    test('B7 删 tag / 删 state / 加顶层多余字段 → bad-format', () async {
      final Map<String, Object?> env = envelopeOf(<String, Object?>{
        'lastEnvSignature': 'env:root',
        'envStrikes': 1,
        'destroyed': false,
      });
      final Map<String, Object?> noTag = Map<String, Object?>.from(env)
        ..remove('tag');
      final Map<String, Object?> noState = Map<String, Object?>.from(env)
        ..remove('state');
      final Map<String, Object?> extra = Map<String, Object?>.from(env)
        ..['x'] = 1;
      for (final Map<String, Object?> m in <Map<String, Object?>>[
        noTag,
        noState,
        extra,
      ]) {
        await writeRaw(stateFile, jsonEncode(m));
        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.invalid);
        expect(load.reason, 'bad-format');
        expect(fake.verifyCalls, 0);
      }
    });

    test('B8 空 / 坏 JSON / 非 UTF-8 / 超 4096B → invalid 对应原因，不抛', () async {
      Future<void> expectInvalid(Object content, String reason) async {
        await writeRaw(stateFile, content);
        final List<int> before = stateFile.readAsBytesSync();
        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.invalid);
        expect(load.reason, reason);
        expect(load.isTrusted, isFalse);
        expect(load.state.destroyed, isFalse);
        expect(stateFile.readAsBytesSync(), before, reason: '不得改写被判定无效的文件');
      }

      await expectInvalid(<int>[], 'empty-file');
      await expectInvalid('{broken', 'bad-json');
      await expectInvalid('hello world', 'bad-json');
      await expectInvalid(<int>[0xff, 0xfe, 0xfd], 'bad-encoding');
      await expectInvalid(' ' * 4097, 'oversize-file');
      // 恰好 4096 字节不做超限判定（但内容不是合法封装 → bad-json）。
      await expectInvalid(' ' * 4096, 'bad-json');
      expect(fake.verifyCalls, 0);
      expect(fake.signCalls, 0);
    });

    test('B9 旧明文三字段 → invalid/legacy-unsigned；文件保持不变', () async {
      for (final String raw in <String>[
        _legacyClean,
        _legacyDestroyed,
        _legacyWarn,
      ]) {
        await writeRaw(stateFile, raw);
        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.invalid, reason: raw);
        expect(load.reason, 'legacy-unsigned');
        expect(load.isTrusted, isFalse);
        expect(load.state.destroyed, isFalse, reason: '旧 destroyed=true 不得被信任');
        expect(load.state.lastEnvSignature, isNull);
        expect(stateFile.readAsStringSync(), raw);
        expect(fake.verifyCalls, 0);
        expect(fake.signCalls, 0);
      }
    });

    test(
      'B10 有效文件 + 密钥丢失（hasKey=false 且验签失败）→ invalid/key-missing，不重建不覆盖',
      () async {
        expect(
          await store.save(
            TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
          ),
          isTrue,
        );
        final List<int> before = stateFile.readAsBytesSync();
        // 换了一台“设备”的 key，别名也不存在。
        final FakeTamperSigner lost = FakeTamperSigner(
          key: List<int>.filled(32, 99),
        )..present = false;
        final FileTamperStore lostStore = FileTamperStore(
          stateFile,
          signer: lost,
        );
        final TamperLoad load = await lostStore.load();
        expect(load.kind, TamperStateKind.invalid);
        expect(load.reason, 'key-missing');
        expect(load.isTrusted, isFalse);
        expect(load.state.destroyed, isFalse);
        expect(lost.verifyCalls, 1);
        expect(lost.hasKeyCalls, 1);
        expect(lost.signCalls, 0);
        expect(stateFile.readAsBytesSync(), before);
      },
    );

    test(
      'B11 verify 返回 null / 抛异常 → unavailable/verify-unavailable，不覆盖',
      () async {
        expect(
          await store.save(
            TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
          ),
          isTrue,
        );
        final List<int> before = stateFile.readAsBytesSync();
        for (final String mode in <String>['null', 'throw']) {
          final FakeTamperSigner f = FakeTamperSigner()..verifyMode = mode;
          final TamperLoad load = await FileTamperStore(
            stateFile,
            signer: f,
          ).load();
          expect(load.kind, TamperStateKind.unavailable, reason: mode);
          expect(load.reason, 'verify-unavailable');
          expect(load.isTrusted, isFalse);
          expect(load.state.destroyed, isFalse);
          expect(f.hasKeyCalls, 0, reason: '验签不可判定时不查询别名');
          expect(f.signCalls, 0);
          expect(stateFile.readAsBytesSync(), before);
        }
      },
    );

    test(
      'B12 exists 抛异常 → stat-failed；read 抛异常 → read-failed（均 unavailable）',
      () async {
        final FileTamperStore statStore = FileTamperStore(
          _StubFile(existsThrows: true),
          signer: fake,
        );
        TamperLoad load = await statStore.load();
        expect(load.kind, TamperStateKind.unavailable);
        expect(load.reason, 'stat-failed');
        expect(load.isTrusted, isFalse);
        expect(fake.hasKeyCalls, 0);

        final FileTamperStore readStore = FileTamperStore(
          _StubFile(existsResult: true, readThrows: true),
          signer: fake,
        );
        load = await readStore.load();
        expect(load.kind, TamperStateKind.unavailable);
        expect(load.reason, 'read-failed');
        expect(load.isTrusted, isFalse);
        expect(fake.hasKeyCalls, 0);
        expect(fake.verifyCalls, 0);
        expect(fake.signCalls, 0);
      },
    );

    test('B13 无文件 sign 成功 → save true、文件存在、load valid、signCalls==1', () async {
      expect(
        await store.save(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        ),
        isTrue,
      );
      expect(fake.signCalls, 1);
      expect(stateFile.existsSync(), isTrue);
      expect(File('${stateFile.path}.tmp').existsSync(), isFalse);
      final TamperLoad load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.envStrikes, 1);
    });

    test('B14 第二次 save 同 key：新旧状态各自可验（稳定密钥的“回滚不防”边界）', () async {
      final TamperState warn = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      expect(await store.save(warn), isTrue);
      final String oldCanonical = TamperStateEnvelope.canonical(warn);
      // 对旧 canonical 重算 tag（等价于保存旧快照的 tag）并先确认其有效。
      final String realOldTag = fake.tagFor(oldCanonical);
      expect(
        await fake.verify(canonical: oldCanonical, tag: realOldTag),
        isTrue,
      );

      final TamperState clean = TamperState();
      expect(await store.save(clean), isTrue);
      expect(fake.signCalls, 2);
      // 新文件为新状态签名，旧 tag 与新 canonical 不匹配。
      final TamperLoad load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.envStrikes, 0);
      expect(
        await fake.verify(
          canonical: TamperStateEnvelope.canonical(clean),
          tag: realOldTag,
        ),
        isFalse,
      );
      // 但稳定密钥下，把文件回滚成“(旧 state + 旧 tag)”仍能通过验签——固定该事实。
      final Map<String, Object?> oldSnapshot = <String, Object?>{
        'v': 1,
        'state': <String, Object?>{
          'lastEnvSignature': 'env:root',
          'envStrikes': 1,
          'destroyed': false,
        },
        'tag': realOldTag,
      };
      await writeRaw(stateFile, jsonEncode(oldSnapshot));
      final TamperLoad rolledBack = await newStore().load();
      expect(rolledBack.kind, TamperStateKind.valid);
      expect(rolledBack.state.lastEnvSignature, 'env:root');
      expect(rolledBack.state.envStrikes, 1);
    });

    test(
      'B15 sign 返回 null / 抛异常 / 畸形 tag → save false，旧文件字节不变，无 .tmp 残留',
      () async {
        final TamperState warn = TamperState(
          lastEnvSignature: 'env:root',
          envStrikes: 1,
        );
        expect(await store.save(warn), isTrue);
        final List<int> before = stateFile.readAsBytesSync();
        final int signBefore = fake.signCalls;

        for (final String mode in <String>['null', 'throw', 'malformed']) {
          fake.signMode = mode;
          expect(await store.save(TamperState()), isFalse, reason: mode);
        }
        expect(fake.signCalls, signBefore + 3);
        expect(stateFile.readAsBytesSync(), before);
        expect(File('${stateFile.path}.tmp').existsSync(), isFalse);
        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.valid);
        expect(load.state.envStrikes, 1);
      },
    );

    test('B15b save 非法 state → false 且不签名、不建文件', () async {
      expect(
        await store.save(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 3),
        ),
        isFalse,
      );
      expect(
        await store.save(TamperState(lastEnvSignature: 'env:root')),
        isFalse,
      );
      expect(fake.signCalls, 0);
      expect(stateFile.existsSync(), isFalse);
      expect(File('${stateFile.path}.tmp').existsSync(), isFalse);
    });

    test(
      'B17 invalidate：删文件与 .tmp、不删别名、再 load 为 invalid/missing-file-key-exists',
      () async {
        expect(
          await store.save(
            TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
          ),
          isTrue,
        );
        final String canonicalBefore = fake.lastSignedCanonical!;
        final String tagBefore =
            jsonDecode(stateFile.readAsStringSync())['tag'] as String;
        final File tmp = File('${stateFile.path}.tmp')
          ..writeAsStringSync('leftover');
        final int signBefore = fake.signCalls;
        expect(await store.invalidate(), isTrue);
        expect(stateFile.existsSync(), isFalse);
        expect(tmp.existsSync(), isFalse);
        expect(fake.signCalls, signBefore, reason: 'invalidate 不签名、不轮换密钥');
        expect(fake.present, isTrue, reason: '别名保留（本步无删别名通道）');
        // 旧 tag 对新状态无效、且文件已不存在；别名仍在 → invalid（不是 firstRun）。
        expect(
          await fake.verify(
            canonical: TamperStateEnvelope.canonical(TamperState()),
            tag: tagBefore,
          ),
          isFalse,
        );
        expect(canonicalBefore, isNotEmpty);
        final TamperLoad load = await newStore().load();
        expect(load.kind, TamperStateKind.invalid);
        expect(load.reason, 'missing-file-key-exists');
        // 幂等：再 invalidate 仍 true。
        expect(await store.invalidate(), isTrue);
      },
    );

    test('B18 有效文件 + 另一把 key（别名仍在）→ invalid/bad-tag', () async {
      expect(
        await store.save(
          TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
        ),
        isTrue,
      );
      final FileTamperStore other = FileTamperStore(
        stateFile,
        signer: FakeTamperSigner(key: List<int>.filled(32, 42)),
      );
      final TamperLoad load = await other.load();
      expect(load.kind, TamperStateKind.invalid);
      expect(load.reason, 'bad-tag');
      expect(load.state.destroyed, isFalse);
    });

    test('B19 JSON 键重排/缩进但 canonical 不变 → 仍 valid（语义 canonical）', () async {
      final TamperState state = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      final String tag = fake.tagFor(TamperStateEnvelope.canonical(state));
      final Map<String, Object?> m = <String, Object?>{
        'tag': tag,
        'state': <String, Object?>{
          'destroyed': false,
          'envStrikes': 1,
          'lastEnvSignature': 'env:root',
        },
        'v': 1,
      };
      await writeRaw(stateFile, const JsonEncoder.withIndent('  ').convert(m));
      final int signBefore = fake.signCalls;
      final TamperLoad load = await newStore().load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.reason, 'verified');
      expect(load.state.lastEnvSignature, 'env:root');
      expect(load.state.envStrikes, 1);
      expect(fake.signCalls, signBefore);
    });

    test('B20 save 不修改传入 state 对象（快照签名）', () async {
      final TamperState state = TamperState(
        lastEnvSignature: 'env:root',
        envStrikes: 1,
      );
      expect(await store.save(state), isTrue);
      expect(state.envStrikes, 1);
      expect(state.destroyed, isFalse);
    });
  });

  group('工厂与重置（host 行为）', () {
    test('openTamperStore：非 Android 宿主返回 InMemory，不落盘不依赖通道', () async {
      final TamperStore a = await openTamperStore();
      final TamperStore b = await openTamperStore(supportDir: tmp);
      expect(a, isA<InMemoryTamperStore>());
      expect(b, isA<InMemoryTamperStore>());
      final TamperLoad load = await b.load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.isTrusted, isTrue);
      expect(
        await b.save(TamperState(lastEnvSignature: 'env:root', envStrikes: 1)),
        isTrue,
      );
      expect((await b.load()).state.envStrikes, 1);
      expect(await b.invalidate(), isTrue);
      expect((await b.load()).state.envStrikes, 0);
      expect(Directory('${tmp.path}/tamper').existsSync(), isFalse);
    });

    test('InMemoryTamperStore 初始状态与副本语义', () async {
      final InMemoryTamperStore m = InMemoryTamperStore(
        TamperState(lastEnvSignature: 'env:root', envStrikes: 1),
      );
      final TamperLoad l = await m.load();
      expect(l.kind, TamperStateKind.valid);
      expect(l.state.envStrikes, 1);
      l.state.envStrikes = 99;
      expect((await m.load()).state.envStrikes, 1, reason: 'load 返回副本');
    });

    test('D15 resetTamperState：旧明文 → 可信 clean 封装；load valid；不影响其它文件', () async {
      final FakeTamperSigner fake = FakeTamperSigner();
      final FileTamperStore store = FileTamperStore(stateFile, signer: fake);
      await writeRaw(stateFile, _legacyDestroyed);
      // 其它文件（模拟保险箱数据）不得被重置触碰。
      final File vaultMeta = File('${tmp.path}/vault/vault.meta')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"vault_id":"keep-me"}');
      final List<int> before = stateFile.readAsBytesSync();
      expect((await store.load()).kind, TamperStateKind.invalid);

      expect(await resetTamperState(store: store), isTrue);
      expect(stateFile.readAsBytesSync(), isNot(before));
      expect(vaultMeta.readAsStringSync(), '{"vault_id":"keep-me"}');
      final TamperLoad load = await store.load();
      expect(load.kind, TamperStateKind.valid);
      expect(load.state.lastEnvSignature, isNull);
      expect(load.state.envStrikes, 0);
      expect(load.state.destroyed, isFalse);
      expect(fake.signCalls, 1);
      // 被重置的文件是合法封装（不是旧明文）。
      final Map<String, dynamic> decoded =
          jsonDecode(stateFile.readAsStringSync()) as Map<String, dynamic>;
      expect(decoded.keys.toSet(), <String>{'v', 'state', 'tag'});
    });

    test('D15b resetTamperState：签名失败 → false，原文件/状态不变', () async {
      final FakeTamperSigner fake = FakeTamperSigner()..signMode = 'null';
      final FileTamperStore store = FileTamperStore(stateFile, signer: fake);
      await writeRaw(stateFile, _legacyDestroyed);
      final List<int> before = stateFile.readAsBytesSync();
      expect(await resetTamperState(store: store), isFalse);
      expect(stateFile.readAsBytesSync(), before);
      expect((await store.load()).kind, TamperStateKind.invalid);
    });

    test('D15c resetTamperState：无参在 host 走 InMemory → true 且不落盘', () async {
      expect(await resetTamperState(), isTrue);
      expect(Directory('${tmp.path}/tamper').existsSync(), isFalse);
    });
  });

  group('E. SecurityBridge 新方法（mock cbx/security）', () {
    const MethodChannel channel = MethodChannel('cbx/security');
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final List<MethodCall> calls = <MethodCall>[];
    Object? Function(MethodCall call)? responder;

    setUp(() {
      calls.clear();
      responder = null;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        calls.add(call);
        final Object? Function(MethodCall)? r = responder;
        return r == null ? null : r(call);
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('E1 方法名/参数/返回值：true/false 透传，null/空 tag 归一为 null', () async {
      final String goodTag = _prefix + base64.encode(List<int>.filled(32, 0));
      responder = (MethodCall call) {
        switch (call.method) {
          case 'hasTamperStateKey':
            return true;
          case 'signTamperState':
            return goodTag;
          case 'verifyTamperState':
            return true;
        }
        return null;
      };
      expect(await SecurityBridge.instance.hasTamperStateKey(), isTrue);
      expect(calls.last.method, 'hasTamperStateKey');

      expect(await SecurityBridge.instance.signTamperState('canon-x'), goodTag);
      expect(calls.last.method, 'signTamperState');
      expect(calls.last.arguments, <String, String>{'canonical': 'canon-x'});

      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 'canon-x',
          tag: 'tag-x',
        ),
        isTrue,
      );
      expect(calls.last.method, 'verifyTamperState');
      expect(calls.last.arguments, <String, String>{
        'canonical': 'canon-x',
        'tag': 'tag-x',
      });

      // false 不得被归一成 null。
      responder = (MethodCall call) {
        switch (call.method) {
          case 'hasTamperStateKey':
            return false;
          case 'verifyTamperState':
            return false;
        }
        return null;
      };
      expect(await SecurityBridge.instance.hasTamperStateKey(), isFalse);
      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 'c',
          tag: 't',
        ),
        isFalse,
      );

      // sign 返回 null / 空串 → null。
      responder = (MethodCall call) => null;
      expect(await SecurityBridge.instance.signTamperState('c'), isNull);
      responder = (MethodCall call) =>
          call.method == 'signTamperState' ? '' : null;
      expect(await SecurityBridge.instance.signTamperState('c'), isNull);

      // 空 tag 直接 null 且不发起调用。
      final int before = calls.length;
      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 'c',
          tag: '',
        ),
        isNull,
      );
      expect(calls.length, before);
    });

    test('E2 通道缺失（MissingPluginException）→ 三方法均 null', () async {
      messenger.setMockMethodCallHandler(channel, null);
      expect(await SecurityBridge.instance.hasTamperStateKey(), isNull);
      expect(await SecurityBridge.instance.signTamperState('c'), isNull);
      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 'c',
          tag: 't',
        ),
        isNull,
      );
    });

    test('E3 Keystore 异常（PlatformException）→ 三方法均 null（不误报 false）', () async {
      responder = (MethodCall call) =>
          throw PlatformException(code: 'keystore_unavailable', message: 'x');
      expect(await SecurityBridge.instance.hasTamperStateKey(), isNull);
      expect(await SecurityBridge.instance.signTamperState('c'), isNull);
      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 'c',
          tag: 't',
        ),
        isNull,
      );
    });

    test('E4 与 meta-tag 方法并列：方法名不同、不串线', () async {
      responder = (MethodCall call) {
        switch (call.method) {
          case 'hasMetaTagKey':
            return false;
          case 'hasTamperStateKey':
            return true;
          case 'signMetaTag':
            return 'meta-tag';
          case 'signTamperState':
            return 'tamper-tag';
          case 'verifyMetaTag':
            return true;
          case 'verifyTamperState':
            return false;
        }
        return null;
      };
      expect(await SecurityBridge.instance.hasMetaIntegrityKey(), isFalse);
      expect(await SecurityBridge.instance.hasTamperStateKey(), isTrue);
      expect(await SecurityBridge.instance.signMetaTag('m'), 'meta-tag');
      expect(await SecurityBridge.instance.signTamperState('t'), 'tamper-tag');
      expect(
        await SecurityBridge.instance.verifyMetaTag(canonical: 'm', tag: 'mt'),
        isTrue,
      );
      expect(
        await SecurityBridge.instance.verifyTamperState(
          canonical: 't',
          tag: 'tt',
        ),
        isFalse,
      );
      expect(calls.map((MethodCall c) => c.method).toList(), <String>[
        'hasMetaTagKey',
        'hasTamperStateKey',
        'signMetaTag',
        'signTamperState',
        'verifyMetaTag',
        'verifyTamperState',
      ]);
      expect(calls[2].arguments, <String, String>{'canonical': 'm'});
      expect(calls[3].arguments, <String, String>{'canonical': 't'});
      expect(calls[4].arguments, <String, String>{
        'canonical': 'm',
        'tag': 'mt',
      });
      expect(calls[5].arguments, <String, String>{
        'canonical': 't',
        'tag': 'tt',
      });
    });
  });
}
