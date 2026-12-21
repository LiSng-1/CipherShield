// 失败旁路签名状态（vault_fail_guard.dart）纯逻辑/文件存储测试：
// canonical golden、严格解析、篡改/损坏判 invalid、保存原子性与失败保留旧文件。
import 'dart:convert';
import 'dart:io';

import 'package:cipher_shield/security/fail_policy.dart';
import 'package:cipher_shield/security/vault_fail_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_fail_guard_signer.dart';

void main() {
  group('VaultFailGuardCodec', () {
    const VaultFailGuardState sample = VaultFailGuardState(
      failCount: 3,
      locked: true,
      policy: FailPolicy.lock,
      threshold: 5,
      hasPolicyBinding: true,
      delayMs: 750,
    );

    test('canonical 固定顺序与 domain 隔离', () {
      expect(
        VaultFailGuardCodec.canonical(sample),
        '["ciphershield/vault-fail-guard/v1",1,3,true,"lock",5,true,750]',
      );
      expect(
        VaultFailGuardCodec.canonical(VaultFailGuardState.empty),
        '["ciphershield/vault-fail-guard/v1",1,0,false,"lock",0,false,0]',
      );
      expect(
        VaultFailGuardCodec.canonical(
          sample.copyWith(policy: FailPolicy.lockAndDestroy),
        ),
        contains('"lockAndDestroy"'),
      );
      expect(
        VaultFailGuardCodec.canonical(sample.copyWith(policy: FailPolicy.delayOnly)),
        contains('"delayOnly"'),
      );
    });

    test('encode/parse roundtrip；不同状态不同 canonical', () {
      final String tag =
          'ks-hmac-sha256:v1:${base64Encode(List<int>.filled(32, 7))}';
      final String raw = VaultFailGuardCodec.encode(sample, tag);
      final parsed = VaultFailGuardCodec.parse(raw);
      expect(parsed.tag, tag);
      expect(parsed.state.failCount, 3);
      expect(parsed.state.locked, isTrue);
      expect(parsed.state.policy, FailPolicy.lock);
      expect(parsed.state.threshold, 5);
      expect(parsed.state.hasPolicyBinding, isTrue);
      expect(parsed.state.delayMs, 750);
      expect(
        VaultFailGuardCodec.canonical(parsed.state),
        VaultFailGuardCodec.canonical(sample),
      );
      // 任一字段变化都会改变 canonical。
      final Set<String> seen = <String>{
        VaultFailGuardCodec.canonical(sample),
        VaultFailGuardCodec.canonical(sample.copyWith(failCount: 2)),
        VaultFailGuardCodec.canonical(sample.copyWith(locked: false)),
        VaultFailGuardCodec.canonical(sample.copyWith(threshold: 6)),
        VaultFailGuardCodec.canonical(sample.copyWith(policy: FailPolicy.delayOnly)),
        VaultFailGuardCodec.canonical(sample.copyWith(hasPolicyBinding: false)),
        VaultFailGuardCodec.canonical(sample.copyWith(delayMs: 0)),
      };
      expect(seen.length, 7);
    });

    test('严格解析：坏 JSON / 缺字段 / 多字段 / 非法值 / 畸形 tag 全部拒绝', () {
      final String tag =
          'ks-hmac-sha256:v1:${base64Encode(List<int>.filled(32, 1))}';
      final Map<String, dynamic> base =
          jsonDecode(VaultFailGuardCodec.encode(sample, tag))
              as Map<String, dynamic>;
      Map<String, dynamic> cloned() =>
          jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
      expect(() => VaultFailGuardCodec.parse('not-json'), throwsFormatException);
      expect(() => VaultFailGuardCodec.parse('[]'), throwsFormatException);

      final Map<String, dynamic> extra = cloned()..['x'] = 1;
      expect(() => VaultFailGuardCodec.parse(jsonEncode(extra)),
          throwsFormatException);

      final Map<String, dynamic> stateExtra = cloned();
      (stateExtra['state'] as Map)['x'] = 1;
      expect(() => VaultFailGuardCodec.parse(jsonEncode(stateExtra)),
          throwsFormatException);

      for (final String field in <String>['failCount', 'locked', 'policy',
          'threshold', 'hasPolicyBinding', 'delayMs']) {
        final Map<String, dynamic> missing = cloned();
        (missing['state'] as Map).remove(field);
        expect(() => VaultFailGuardCodec.parse(jsonEncode(missing)),
            throwsFormatException, reason: 'missing $field');
      }

      for (final MapEntry<String, Object?> bad in <String, Object?>{
        'failCount': -1,
        'locked': 'true',
        'policy': 'nuke',
        'threshold': 999,
        'hasPolicyBinding': 1,
        'delayMs': 70000,
      }.entries) {
        final Map<String, dynamic> m = cloned();
        (m['state'] as Map)[bad.key] = bad.value;
        expect(() => VaultFailGuardCodec.parse(jsonEncode(m)),
            throwsFormatException, reason: 'bad ${bad.key}');
      }

      final Map<String, dynamic> badVersion = cloned()..['v'] = 2;
      expect(() => VaultFailGuardCodec.parse(jsonEncode(badVersion)),
          throwsFormatException);

      final Map<String, dynamic> badTag = cloned()..['tag'] = 'ks-hmac-sha256:v1:short';
      expect(() => VaultFailGuardCodec.parse(jsonEncode(badTag)),
          throwsFormatException);
    });
  });

  group('FileVaultFailGuardStore', () {
    late Directory dir;
    late File file;
    late FakeFailGuardSigner signer;
    late FileVaultFailGuardStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('cbx_guard_test_');
      file = File('${dir.path}/vault_guard/fail_guard.json');
      signer = FakeFailGuardSigner();
      store = FileVaultFailGuardStore(file, signer: signer);
    });

    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    test('无文件 → absent 空状态；save 后 load → valid 同状态；无 .tmp 残留', () async {
      final VaultFailGuardLoad before = await store.load();
      expect(before.kind, VaultFailGuardLoadKind.absent);
      expect(before.state.failCount, 0);
      const VaultFailGuardState s = VaultFailGuardState(
        failCount: 4,
        locked: true,
        policy: FailPolicy.lockAndDestroy,
        threshold: 2,
        hasPolicyBinding: true,
      );
      expect(await store.save(s), isTrue);
      final VaultFailGuardLoad after = await store.load();
      expect(after.kind, VaultFailGuardLoadKind.valid);
      expect(after.state.failCount, 4);
      expect(after.state.locked, isTrue);
      expect(after.state.policy, FailPolicy.lockAndDestroy);
      expect(after.state.threshold, 2);
      expect(after.state.hasPolicyBinding, isTrue);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      expect(signer.signCalls, 1);
      expect(signer.verifyCalls, 1);
    });

    test('篡改 failCount/locked/threshold → 验签失败 invalid 空状态（不抛）', () async {
      expect(
        await store.save(
          const VaultFailGuardState(
            failCount: 2,
            locked: true,
            policy: FailPolicy.lock,
            threshold: 2,
            hasPolicyBinding: true,
          ),
        ),
        isTrue,
      );
      final Map<String, dynamic> raw =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final Map<String, dynamic> tampered = jsonDecode(jsonEncode(raw))
          as Map<String, dynamic>;
      (tampered['state'] as Map)['failCount'] = 0;
      (tampered['state'] as Map)['locked'] = false;
      file.writeAsStringSync(jsonEncode(tampered));
      final VaultFailGuardLoad load = await store.load();
      expect(load.kind, VaultFailGuardLoadKind.invalid);
      expect(load.reason, 'bad-tag');
      expect(load.state.failCount, 0);
      expect(load.state.locked, isFalse);
    });

    test('剥离/篡改 tag、坏编码、空文件、超大文件 → invalid；读异常不抛出', () async {
      expect(await store.save(const VaultFailGuardState(failCount: 1)), isTrue);
      final String good = file.readAsStringSync();

      final Map<String, dynamic> noTag = jsonDecode(good) as Map<String, dynamic>
        ..remove('tag');
      file.writeAsStringSync(jsonEncode(noTag));
      expect((await store.load()).kind, VaultFailGuardLoadKind.invalid);

      final Map<String, dynamic> badTag = jsonDecode(good) as Map<String, dynamic>
        ..['tag'] = 'ks-hmac-sha256:v1:${base64Encode(List<int>.filled(32, 9))}';
      file.writeAsStringSync(jsonEncode(badTag));
      expect((await store.load()).kind, VaultFailGuardLoadKind.invalid);

      file.writeAsStringSync('garbage');
      expect((await store.load()).kind, VaultFailGuardLoadKind.invalid);

      file.writeAsBytesSync(<int>[]);
      final VaultFailGuardLoad empty = await store.load();
      expect(empty.kind, VaultFailGuardLoadKind.invalid);
      expect(empty.state.failCount, 0);

      file.writeAsStringSync('x' * 50000);
      final VaultFailGuardLoad oversize = await store.load();
      expect(oversize.kind, VaultFailGuardLoadKind.invalid);
      expect(oversize.reason, 'bad-size');
    });

    test('验签不可判定（signer 返回 null）→ unavailable 空状态；签名失败 save=false 保留旧文件', () async {
      expect(
        await store.save(
          const VaultFailGuardState(
            failCount: 1,
            locked: false,
            policy: FailPolicy.lock,
            threshold: 5,
            hasPolicyBinding: true,
          ),
        ),
        isTrue,
      );
      final String old = file.readAsStringSync();

      // 签名失败：不覆盖旧文件、不残留 .tmp。
      signer.present = false;
      expect(await store.save(const VaultFailGuardState(failCount: 2)), isFalse);
      expect(file.readAsStringSync(), old);
      expect(File('${file.path}.tmp').existsSync(), isFalse);

      // verify 不可判定：unavailable（不是 invalid，不误报篡改）。
      final VaultFailGuardLoad unavailable = await store.load();
      expect(unavailable.kind, VaultFailGuardLoadKind.unavailable);
      expect(unavailable.state.failCount, 0);

      // 恢复后（同 key）仍可验签为 valid。
      signer.present = true;
      final VaultFailGuardLoad valid = await store.load();
      expect(valid.kind, VaultFailGuardLoadKind.valid);
      expect(valid.state.failCount, 1);
    });

    test('InMemoryVaultFailGuardStore 读写 roundtrip', () async {
      final InMemoryVaultFailGuardStore mem = InMemoryVaultFailGuardStore();
      expect((await mem.load()).kind, VaultFailGuardLoadKind.valid);
      expect(await mem.save(const VaultFailGuardState(failCount: 7, locked: true)),
          isTrue);
      final VaultFailGuardLoad load = await mem.load();
      expect(load.state.failCount, 7);
      expect(load.state.locked, isTrue);
    });
  });
}
