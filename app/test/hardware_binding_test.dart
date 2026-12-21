import 'dart:convert';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:cipher_shield/security/hardware_key_store.dart';
import 'package:cipher_shield/security/vault_meta_integrity.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const MethodChannel _hwChannel = MethodChannel('cbx/vault-hw');

CbxCore? _tryOpen() {
  try {
    return CbxCore.instance();
  } catch (_) {
    return null;
  }
}

Uint8List _h(int fill) => Uint8List.fromList(List<int>.filled(32, fill));

String _hexBytes(int fill, int count) =>
    List<String>.filled(count, fill.toRadixString(16).padLeft(2, '0')).join();

String _hexOf(List<int> bytes) =>
    bytes.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();

String _slotJson({int nonceFill = 0x0a, int ctFill = 0x0b}) =>
    jsonEncode(<String, Object?>{
      'v': 1,
      'nonce': _hexBytes(nonceFill, 12),
      'ct': _hexBytes(ctFill, 48),
    });

Map<String, dynamic> _map(String json) =>
    (jsonDecode(json) as Map).cast<String, dynamic>();

Map<String, dynamic> _deepCopy(Map<String, dynamic> m) =>
    (jsonDecode(jsonEncode(m)) as Map).cast<String, dynamic>();

Matcher _hasCode(int code) => throwsA(
  isA<CbxException>().having((CbxException e) => e.code, 'code', code),
);

// ------------------------- canonical 夹具 -------------------------

const String _v1Canonical =
    '["ciphershield/vault-meta/v1",1,"v-test",[1024,1,1],'
    '"00000000000000000000000000000000",'
    '["010101010101010101010101",'
    '"0202020202020202020202020202020202020202020202020202020202020202'
    '0202020202020202020202020202020202020202020202020202020202020202"],'
    'null,null,null,0]';

const String _v1DeleteCanonical =
    '["ciphershield/vault-meta/v1",1,"v-test",[1024,1,1],'
    '"00000000000000000000000000000000",'
    '["010101010101010101010101",'
    '"0202020202020202020202020202020202020202020202020202020202020202'
    '0202020202020202020202020202020202020202020202020202020202020202"],'
    'null,null,null,0,'
    '["03030303030303030303030303030303",'
    '"0404040404040404040404040404040404040404040404040404040404040404"]]';

/// 硬件三元组：`[1, "0a"×12, "0b"×48]`（显式长度，避免手抄 hex 数量出错）。
final String _v2HwTriple = '[1,"${'0a' * 12}","${'0b' * 48}"]]';

final String _v2Canonical =
    '["ciphershield/vault-meta/v1",2,"v2-0123456789abcdef",[1024,1,1],'
    '"00000000000000000000000000000000",'
    '["010101010101010101010101",'
    '"0202020202020202020202020202020202020202020202020202020202020202'
    '0202020202020202020202020202020202020202020202020202020202020202"],'
    'null,null,null,0,"hardware-slot/v1",$_v2HwTriple';

final String _v2DeleteCanonical =
    '["ciphershield/vault-meta/v1",2,"v2-0123456789abcdef",[1024,1,1],'
    '"00000000000000000000000000000000",'
    '["010101010101010101010101",'
    '"0202020202020202020202020202020202020202020202020202020202020202'
    '0202020202020202020202020202020202020202020202020202020202020202"],'
    'null,null,null,0,'
    '["03030303030303030303030303030303",'
    '"0404040404040404040404040404040404040404040404040404040404040404"],'
    '"hardware-slot/v1",$_v2HwTriple';

const Map<String, Object?> _deleteVerifier = <String, Object?>{
  'argon_salt': '03030303030303030303030303030303',
  'hash': '0404040404040404040404040404040404040404040404040404040404040404',
};

Map<String, Object?> _metaFixture({
  int schema = 1,
  String vaultId = 'v-test',
  Map<String, Object?>? hardwareSlot,
  Map<String, Object?>? delete,
}) => <String, Object?>{
  'schema': schema,
  'vault_id': vaultId,
  'kdf': <String, Object?>{'m_kib': 1024, 't': 1, 'p': 1},
  'argon_salt': '00000000000000000000000000000000',
  'password_slot': <String, Object?>{
    'nonce': '010101010101010101010101',
    'ct':
        '0202020202020202020202020202020202020202020202020202020202020202'
        '0202020202020202020202020202020202020202020202020202020202020202',
  },
  'recovery_slot': null,
  'recovery_salt': null,
  'duress': null,
  'delete': ?delete,
  'hardware_slot': ?hardwareSlot,
  'fail_count': 0,
};

Map<String, Object?> _hwSlotFixture() => <String, Object?>{
  'v': 1,
  'nonce': _hexBytes(0x0a, 12),
  'ct': _hexBytes(0x0b, 48),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final CbxCore? core = _tryOpen();
  const int m = 1024, t = 1, p = 1;
  const String mainPw = 'main-password-123';
  const String duressPw = 'duress-password-9';
  const String deletePw = 'delete-password-7';

  // =====================================================================
  // A. CbxCore v2 FFI（真实 host DLL）
  // =====================================================================
  group('CbxCore v2 FFI（真实 host DLL）', () {
    test(
      'cbx_version ≥ 0x00020000；generateVaultId 为 v2- + 16 位小写 hex 且不重复',
      () {
        if (core == null) {
          markTestSkipped('libcbx_core not available on this host');
          return;
        }
        expect(core.version, greaterThanOrEqualTo(0x00020000));
        final Set<String> ids = <String>{};
        for (int i = 0; i < 8; i++) {
          final String id = core.generateVaultId();
          expect(id, matches(RegExp(r'^v2-[0-9a-f]{16}$')));
          ids.add(id);
        }
        expect(ids.length, 8);
      },
    );

    test('createVaultV2：schema 2 + hardware_slot + v2 id；正确密码+H 可解锁，错密码/错 H → 8，H 长度≠32 → 17', () {
      if (core == null) return;
      final String id = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final String slotJson = _slotJson();
      final created = core.createVaultV2(
        mainPw,
        id,
        hw,
        slotJson,
        mKib: m,
        t: t,
        p: p,
      );
      final Map<String, dynamic> meta = _map(created.metaJson);
      expect(meta['schema'], 2);
      expect(meta['vault_id'], id);
      expect(meta['vault_id'], startsWith('v2-'));
      expect(meta['hardware_slot'], jsonDecode(slotJson));
      expect(meta['recovery_slot'], isNull);
      expect(meta['recovery_salt'], isNull);
      expect(created.metaJson, isNot(contains(mainPw)));
      // H 明文（32B 十六进制）不得出现在 meta。
      expect(created.metaJson, isNot(contains(_hexBytes(0x22, 32))));

      final int h = core.unlockV2(created.metaJson, mainPw, hw);
      expect(h, greaterThan(0));
      final Uint8List plain = Uint8List.fromList(<int>[1, 2, 3, 4, 5]);
      final Uint8List cipher = core.encryptBytes(h, 'a.bin', plain);
      expect(core.decryptBytes(h, cipher), plain);

      expect(
        () => core.unlockV2(created.metaJson, 'wrong-password-xx', hw),
        throwsA(isA<CbxBadPassword>()),
      );
      // 正确密码 + 错 H：密码槽 GCM 失败统一 8（不区分密码错/H 错）。
      expect(
        () => core.unlockV2(created.metaJson, mainPw, _h(0x33)),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(
        () => core.unlockV2(created.metaJson, mainPw, Uint8List(31)),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(
        () => core.unlockV2(created.metaJson, mainPw, Uint8List(33)),
        throwsA(isA<CbxHardwareRequired>()),
      );
      // 错密码 + 错 H 也只会是 8；结构非法 id → 10。
      final Map<String, dynamic> badId = _deepCopy(meta);
      badId['vault_id'] = 'v-0123456789abcdef';
      expect(() => core.unlockV2(jsonEncode(badId), mainPw, hw), _hasCode(10));
      final Map<String, dynamic> noHw = _deepCopy(meta);
      noHw.remove('hardware_slot');
      expect(() => core.unlockV2(jsonEncode(noHw), mainPw, hw), _hasCode(10));
      core.close(h);
      core.close(created.handle);
    });

    test('旧 v1 FFI 遇 v2 → 17 且不建会话；v2 FFI 遇 v1 → 10', () {
      if (core == null) return;
      final String id = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final created = core.createVaultV2(
        mainPw,
        id,
        hw,
        _slotJson(),
        mKib: m,
        t: t,
        p: p,
      );
      final String v2Meta = created.metaJson;
      final int before = core.sessionCount;
      expect(
        () => core.unlock(v2Meta, mainPw),
        throwsA(isA<CbxHardwareRequired>()),
      );
      // 错误密码也先被 v2 守卫挡住，绝不用 v1 KEK 探测。
      expect(
        () => core.unlock(v2Meta, 'wrong-password-xx'),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(
        () => core.setDuress(v2Meta, duressPw),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(
        () => core.setDelete(v2Meta, deletePw),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(
        () => core.changePassword(
          created.handle,
          v2Meta,
          mainPw,
          'new-password-456',
        ),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(core.sessionCount, before); // 未新建任何会话

      final v1 = core.createVault(mainPw, mKib: m, t: t, p: p);
      expect(() => core.unlockV2(v1.metaJson, mainPw, hw), _hasCode(10));
      expect(() => core.setDuressV2(v1.metaJson, hw, duressPw), _hasCode(10));
      expect(() => core.setDeleteV2(v1.metaJson, hw, deletePw), _hasCode(10));
      expect(
        () => core.changePasswordV2(
          v1.handle,
          v1.metaJson,
          hw,
          mainPw,
          'new-password-456',
        ),
        _hasCode(10),
      );
      core.close(created.handle);
      core.close(v1.handle);
    });

    test('precheckPassword：duress → 9 / delete → 16 / 正常 → 不抛；删/坏 hardware_slot 仍命中；unlockV2 对 duress/delete → 8 且不建会话', () {
      if (core == null) return;
      final String id = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final created = core.createVaultV2(
        mainPw,
        id,
        hw,
        _slotJson(),
        mKib: m,
        t: t,
        p: p,
      );
      String meta = core.setDuressV2(created.metaJson, hw, duressPw);
      meta = core.setDeleteV2(meta, hw, deletePw);
      expect(
        () => core.precheckPassword(meta, duressPw),
        throwsA(isA<CbxDuress>()),
      );
      expect(
        () => core.precheckPassword(meta, deletePw),
        throwsA(isA<CbxDelete>()),
      );
      // 未命中（含正确主密码）返回 0，但不代表密码正确。
      core.precheckPassword(meta, mainPw);
      core.precheckPassword(meta, 'definitely-wrong-pw');

      // 宽松解析：删除 hardware_slot / 改坏其 hex / 改坏形状，duress/delete 仍可命中。
      final Map<String, dynamic> noHw = _deepCopy(_map(meta));
      noHw.remove('hardware_slot');
      expect(
        () => core.precheckPassword(jsonEncode(noHw), duressPw),
        throwsA(isA<CbxDuress>()),
      );
      expect(
        () => core.precheckPassword(jsonEncode(noHw), deletePw),
        throwsA(isA<CbxDelete>()),
      );
      final Map<String, dynamic> badShape = _deepCopy(_map(meta));
      (badShape['hardware_slot'] as Map)['ct'] = 'zz';
      expect(
        () => core.precheckPassword(jsonEncode(badShape), duressPw),
        throwsA(isA<CbxDuress>()),
      );
      expect(
        () => core.precheckPassword(jsonEncode(badShape), deletePw),
        throwsA(isA<CbxDelete>()),
      );
      final Map<String, dynamic> badV = _deepCopy(_map(meta));
      (badV['hardware_slot'] as Map)['v'] = 2;
      expect(
        () => core.precheckPassword(jsonEncode(badV), deletePw),
        throwsA(isA<CbxDelete>()),
      );

      // unlockV2 单独调用不查 verifier：duress/delete 密码只得到 8，不建会话。
      final int before = core.sessionCount;
      expect(
        () => core.unlockV2(meta, duressPw, hw),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(
        () => core.unlockV2(meta, deletePw, hw),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(core.sessionCount, before);
      // 但 unlockV2 对合法 v2 结构 + 坏硬件槽形状 → 10（结构先于 H 校验）。
      final Map<String, dynamic> badShapeFull = _deepCopy(_map(meta));
      (badShapeFull['hardware_slot'] as Map)['ct'] = 'zz';
      expect(
        () => core.unlockV2(jsonEncode(badShapeFull), mainPw, hw),
        _hasCode(10),
      );
      // precheck 对损坏 JSON → 10。
      expect(() => core.precheckPassword('{not json', mainPw), _hasCode(10));
      core.close(created.handle);
    });

    test('enableHardware：v1→v2 保留 VMK/恢复槽/verifier；fail_count 清零；旧 meta 仍可 v1 解锁；旧密码+H 可解', () {
      if (core == null) return;
      const String legacyPw = 'legacy-pass-10';
      final v1 = core.createVault(legacyPw, mKib: m, t: t, p: p);
      final String rk = core.generateRecoveryKey();
      String meta = core.addRecoverySlot(v1.handle, v1.metaJson, rk);
      meta = core.setDuress(meta, duressPw);
      meta = core.setDelete(meta, deletePw);
      final Map<String, dynamic> bumped = _deepCopy(_map(meta));
      bumped['fail_count'] = 3;
      final String oldMeta = jsonEncode(bumped);
      final Uint8List cipher = core.encryptBytes(
        v1.handle,
        'm.bin',
        Uint8List.fromList(List<int>.filled(128, 5)),
      );
      final String newId = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final String slot = _slotJson();
      final String migrated = core.enableHardware(
        v1.handle,
        oldMeta,
        legacyPw,
        hw,
        slot,
        newId,
      );
      final Map<String, dynamic> before = _map(oldMeta);
      final Map<String, dynamic> after = _map(migrated);
      expect(after['schema'], 2);
      expect(after['vault_id'], newId);
      expect(after['hardware_slot'], jsonDecode(slot));
      expect(after['fail_count'], 0);
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(after['argon_salt'], isNot(before['argon_salt']));
      for (final String key in <String>[
        'recovery_slot',
        'recovery_salt',
        'duress',
        'delete',
      ]) {
        expect(after[key], before[key], reason: '$key 应原样保留');
      }
      // 迁移函数不修改入参/磁盘语义：旧 v1 meta 仍可用旧密码解锁。
      final int hOld = core.unlock(oldMeta, legacyPw);
      expect(hOld, greaterThan(0));
      // 同一 VMK：迁移前后的句柄都能解同一份密文。
      final List<int> expected = List<int>.filled(128, 5);
      expect(core.decryptBytes(v1.handle, cipher), expected);
      final int hV2 = core.unlockV2(migrated, legacyPw, hw);
      expect(hV2, greaterThan(0));
      expect(core.decryptBytes(hV2, cipher), expected);
      // 旧 10 位密码 + 错 H 失败；v1 FFI 对 v2 → 17；恢复密钥仍可解。
      expect(
        () => core.unlockV2(migrated, legacyPw, _h(0x33)),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(
        () => core.unlock(migrated, legacyPw),
        throwsA(isA<CbxHardwareRequired>()),
      );
      final int hRec = core.unlockWithRecovery(migrated, rk);
      expect(hRec, greaterThan(0));

      // 已 v2 meta 再迁移 → 10（不是 17），不产生新 meta。
      expect(
        () => core.enableHardware(
          v1.handle,
          migrated,
          legacyPw,
          hw,
          slot,
          core.generateVaultId(),
        ),
        _hasCode(10),
      );

      // 失败路径：错旧密码 → 8；旧密码命中 duress → 9；非 v2- 新 id → 10。
      final v1b = core.createVault(legacyPw, mKib: m, t: t, p: p);
      expect(
        () => core.enableHardware(
          v1b.handle,
          v1b.metaJson,
          'wrong-password-xx',
          hw,
          slot,
          core.generateVaultId(),
        ),
        throwsA(isA<CbxBadPassword>()),
      );
      final String v1bDuress = core.setDuress(v1b.metaJson, duressPw);
      expect(
        () => core.enableHardware(
          v1b.handle,
          v1bDuress,
          duressPw,
          hw,
          slot,
          core.generateVaultId(),
        ),
        throwsA(isA<CbxDuress>()),
      );
      expect(
        () => core.enableHardware(
          v1b.handle,
          v1b.metaJson,
          legacyPw,
          hw,
          slot,
          'v-0123456789abcdef',
        ),
        _hasCode(10),
      );
      // 错 H 长度 → 17。
      expect(
        () => core.enableHardware(
          v1b.handle,
          v1b.metaJson,
          legacyPw,
          Uint8List(31),
          slot,
          core.generateVaultId(),
        ),
        throwsA(isA<CbxHardwareRequired>()),
      );
      core.close(hOld);
      core.close(hV2);
      core.close(hRec);
      core.close(v1.handle);
      core.close(v1b.handle);
    });

    test('changePasswordV2：错旧密码 8；旧=duress 9 / 旧=delete 16；新冲突 15；成功保留 H/硬件槽/vault_id/恢复槽；旧密码失效', () {
      if (core == null) return;
      final String id = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final String slot = _slotJson();
      final created = core.createVaultV2(
        mainPw,
        id,
        hw,
        slot,
        mKib: m,
        t: t,
        p: p,
      );
      final String rk = core.generateRecoveryKey();
      String meta = core.addRecoverySlot(created.handle, created.metaJson, rk);
      meta = core.setDuressV2(meta, hw, duressPw);
      meta = core.setDeleteV2(meta, hw, deletePw);
      final int h = core.unlockV2(meta, mainPw, hw);
      final Map<String, dynamic> before = _map(meta);
      expect(
        () => core.changePasswordV2(
          h,
          meta,
          hw,
          'wrong-password-xx',
          'new-password-456',
        ),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(
        () => core.changePasswordV2(h, meta, hw, duressPw, 'new-password-456'),
        throwsA(isA<CbxDuress>()),
      );
      expect(
        () => core.changePasswordV2(h, meta, hw, deletePw, 'new-password-456'),
        throwsA(isA<CbxDelete>()),
      );
      expect(
        () => core.changePasswordV2(h, meta, hw, mainPw, duressPw),
        throwsA(isA<CbxPolicyViolation>()),
      );
      expect(
        () => core.changePasswordV2(h, meta, hw, mainPw, deletePw),
        throwsA(isA<CbxPolicyViolation>()),
      );
      // 错 H → 8（无法解 v2 槽）。
      expect(
        () => core.changePasswordV2(
          h,
          meta,
          _h(0x33),
          mainPw,
          'new-password-456',
        ),
        throwsA(isA<CbxBadPassword>()),
      );
      final String changed = core.changePasswordV2(
        h,
        meta,
        hw,
        mainPw,
        'new-password-456',
      );
      final Map<String, dynamic> after = _map(changed);
      for (final String key in <String>[
        'hardware_slot',
        'vault_id',
        'recovery_slot',
        'recovery_salt',
        'duress',
        'delete',
      ]) {
        expect(after[key], before[key], reason: '$key 应保持不变');
      }
      expect(after['hardware_slot'], jsonDecode(slot));
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(after['argon_salt'], isNot(before['argon_salt']));
      expect(
        () => core.unlockV2(changed, mainPw, hw),
        throwsA(isA<CbxBadPassword>()),
      );
      final int h2 = core.unlockV2(changed, 'new-password-456', hw);
      expect(h2, greaterThan(0));
      expect(
        () => core.unlockV2(changed, 'new-password-456', _h(0x33)),
        throwsA(isA<CbxBadPassword>()),
      );
      // 无效 handle → 13。
      expect(
        () => core.changePasswordV2(
          0x7fffffffffff,
          meta,
          hw,
          mainPw,
          'new-password-456',
        ),
        _hasCode(13),
      );
      core.close(h);
      core.close(h2);
      core.close(created.handle);
    });

    test('resetPassword：v2 重建 H/槽/密码并保留恢复槽/verifier；v2 无 H → 17；降级标记无 H → 17；纯 v1 无 H → v1 原地；v1+H → v2；新=duress → 15；无效会话 → 13', () {
      if (core == null) return;
      // ---- v2 ----
      final String id = core.generateVaultId();
      final Uint8List hw = _h(0x22);
      final String slot = _slotJson();
      final created = core.createVaultV2(
        mainPw,
        id,
        hw,
        slot,
        mKib: m,
        t: t,
        p: p,
      );
      final String rk = core.generateRecoveryKey();
      String meta = core.addRecoverySlot(created.handle, created.metaJson, rk);
      meta = core.setDuressV2(meta, hw, duressPw);
      meta = core.setDeleteV2(meta, hw, deletePw);
      final Map<String, dynamic> bumped = _deepCopy(_map(meta));
      bumped['fail_count'] = 4;
      final String beforeStr = jsonEncode(bumped);
      final Map<String, dynamic> before = _map(beforeStr);
      final int rh = core.unlockWithRecovery(beforeStr, rk);
      final Uint8List h2 = _h(0x44);
      final String slot2 = _slotJson(nonceFill: 0x1a, ctFill: 0x1b);
      final String id2 = core.generateVaultId();
      final String reset = core.resetPassword(
        rh,
        beforeStr,
        'reset-password-789',
        hwSecret: h2,
        hardwareSlotJson: slot2,
        newVaultId: id2,
      );
      final Map<String, dynamic> after = _map(reset);
      expect(after['schema'], 2);
      expect(after['vault_id'], id2);
      expect(after['hardware_slot'], jsonDecode(slot2));
      expect(after['fail_count'], 0);
      expect(after['password_slot'], isNot(before['password_slot']));
      expect(after['argon_salt'], isNot(before['argon_salt']));
      for (final String key in <String>[
        'recovery_slot',
        'recovery_salt',
        'duress',
        'delete',
      ]) {
        expect(after[key], before[key], reason: '$key 应原样保留');
      }
      expect(
        () => core.unlockV2(reset, mainPw, h2),
        throwsA(isA<CbxBadPassword>()),
      );
      expect(
        () => core.unlockV2(reset, 'reset-password-789', hw),
        throwsA(isA<CbxBadPassword>()),
      );
      final int hNew = core.unlockV2(reset, 'reset-password-789', h2);
      expect(hNew, greaterThan(0));
      final int hRec = core.unlockWithRecovery(reset, rk);
      expect(hRec, greaterThan(0));
      // v2 无 H → 17；新密码冲突 duress → 15。
      expect(
        () => core.resetPassword(rh, beforeStr, 'reset-password-789'),
        throwsA(isA<CbxHardwareRequired>()),
      );
      expect(
        () => core.resetPassword(
          rh,
          beforeStr,
          duressPw,
          hwSecret: h2,
          hardwareSlotJson: slot2,
          newVaultId: id2,
        ),
        throwsA(isA<CbxPolicyViolation>()),
      );
      // 降级标记（schema=1 + hardware_slot / v2- id）：无 H → 17；给 H → 重建 v2。
      final Map<String, dynamic> downgraded = _deepCopy(before);
      downgraded['schema'] = 1;
      final String downStr = jsonEncode(downgraded);
      final int rhDown = core.unlockWithRecovery(downStr, rk);
      expect(
        () => core.resetPassword(rhDown, downStr, 'reset-password-789'),
        throwsA(isA<CbxHardwareRequired>()),
      );
      final String upgraded = core.resetPassword(
        rhDown,
        downStr,
        'reset-password-789',
        hwSecret: h2,
        hardwareSlotJson: slot2,
        newVaultId: id2,
      );
      expect(_map(upgraded)['schema'], 2);
      final int hUp = core.unlockV2(upgraded, 'reset-password-789', h2);
      expect(hUp, greaterThan(0));
      // 无效会话 → 13。
      expect(
        () => core.resetPassword(
          0x7fffffffffff,
          beforeStr,
          'reset-password-789',
          hwSecret: h2,
          hardwareSlotJson: slot2,
          newVaultId: id2,
        ),
        _hasCode(13),
      );

      // ---- 纯 v1：无 H 原地重置 ----
      const String legacyPw = 'legacy-pass-10';
      final v1 = core.createVault(legacyPw, mKib: m, t: t, p: p);
      final String v1Rk = core.generateRecoveryKey();
      final String v1Meta = core.addRecoverySlot(v1.handle, v1.metaJson, v1Rk);
      final int v1Rh = core.unlockWithRecovery(v1Meta, v1Rk);
      final String v1Reset = core.resetPassword(
        v1Rh,
        v1Meta,
        'v1-reset-pass-123',
      );
      final Map<String, dynamic> v1After = _map(v1Reset);
      expect(v1After['schema'], 1);
      expect(v1After.containsKey('hardware_slot'), isFalse);
      expect(v1After['vault_id'], _map(v1Meta)['vault_id']);
      expect(v1After['recovery_slot'], _map(v1Meta)['recovery_slot']);
      expect(
        () => core.unlock(v1Reset, legacyPw),
        throwsA(isA<CbxBadPassword>()),
      );
      final int v1h = core.unlock(v1Reset, 'v1-reset-pass-123');
      expect(v1h, greaterThan(0));
      // ---- 纯 v1 + H：升级为 v2 ----
      final int v1Rh2 = core.unlockWithRecovery(v1Reset, v1Rk);
      final String v1Upgraded = core.resetPassword(
        v1Rh2,
        v1Reset,
        'v1-upgraded-pass-123',
        hwSecret: h2,
        hardwareSlotJson: slot2,
        newVaultId: id2,
      );
      final Map<String, dynamic> v1Up = _map(v1Upgraded);
      expect(v1Up['schema'], 2);
      expect(v1Up['vault_id'], id2);
      expect(v1Up['hardware_slot'], jsonDecode(slot2));
      final int v1UpH = core.unlockV2(v1Upgraded, 'v1-upgraded-pass-123', h2);
      expect(v1UpH, greaterThan(0));
      expect(
        () => core.unlockWithRecovery(v1Upgraded, core.generateRecoveryKey()),
        throwsA(isA<CbxBadPassword>()),
      );
      // 纯 v1 无 H 但新 == duress → 15。
      final String v1Dur = core.setDuress(v1Reset, duressPw);
      final int v1Rh3 = core.unlockWithRecovery(v1Dur, v1Rk);
      expect(
        () => core.resetPassword(v1Rh3, v1Dur, duressPw),
        throwsA(isA<CbxPolicyViolation>()),
      );

      for (final int x in <int>[
        rh,
        hNew,
        hRec,
        rhDown,
        hUp,
        v1Rh,
        v1h,
        v1Rh2,
        v1UpH,
        v1Rh3,
        created.handle,
        v1.handle,
      ]) {
        core.close(x);
      }
    });

    test(
      'resetPassword 绑定层：三个可选参数（hwSecret/hardwareSlotJson/newVaultId）必须全传或全不传',
      () {
        if (core == null) return;
        final Uint8List hw = _h(0x22);
        expect(
          () => core.resetPassword(1, '{}', 'new-password-456', hwSecret: hw),
          throwsArgumentError,
        );
        expect(
          () => core.resetPassword(
            1,
            '{}',
            'new-password-456',
            hardwareSlotJson: _slotJson(),
          ),
          throwsArgumentError,
        );
        expect(
          () => core.resetPassword(
            1,
            '{}',
            'new-password-456',
            newVaultId: 'v2-0123456789abcdef',
          ),
          throwsArgumentError,
        );
        expect(
          () => core.resetPassword(
            1,
            '{}',
            'new-password-456',
            hwSecret: hw,
            newVaultId: 'v2-0123456789abcdef',
          ),
          throwsArgumentError,
        );
      },
    );
  });

  // =====================================================================
  // B. VaultMetaIntegrity canonical：v1 逐字节不变 + v2 hardware_slot 覆盖
  // =====================================================================
  group('VaultMetaIntegrity canonical（v2）', () {
    test('旧 v1 canonical 逐字节不变（无 delete / 有 delete 硬编码期望）', () {
      final String plain = jsonEncode(_metaFixture());
      expect(VaultMetaIntegrityService.canonicalPayload(plain), _v1Canonical);
      final String withDelete = jsonEncode(
        _metaFixture(delete: _deleteVerifier),
      );
      expect(
        VaultMetaIntegrityService.canonicalPayload(withDelete),
        _v1DeleteCanonical,
      );
      // 键顺序/空白/tag 不影响 canonical。
      final Map<String, dynamic> reordered = <String, dynamic>{
        'fail_count': 0,
        'duress': null,
        'vault_id': 'v-test',
        'schema': 1,
        'recovery_salt': null,
        'recovery_slot': null,
        'argon_salt': '00000000000000000000000000000000',
        'password_slot': <String, Object?>{
          'ct':
              '0202020202020202020202020202020202020202020202020202020202020202'
              '0202020202020202020202020202020202020202020202020202020202020202',
          'nonce': '010101010101010101010101',
        },
        'kdf': <String, Object?>{'p': 1, 't': 1, 'm_kib': 1024},
        'meta_tag': 'ks-hmac-sha256:v1:whatever',
      };
      expect(
        VaultMetaIntegrityService.canonicalPayload(jsonEncode(reordered)),
        _v1Canonical,
      );
    });

    test('v2 canonical 追加 hardware-slot/v1 + [v, nonce, ct]；schema/vault_id/delete 顺序稳定', () {
      final Map<String, Object?> v2 = _metaFixture(
        schema: 2,
        vaultId: 'v2-0123456789abcdef',
        hardwareSlot: _hwSlotFixture(),
      );
      final String v2Json = jsonEncode(v2);
      expect(VaultMetaIntegrityService.canonicalPayload(v2Json), _v2Canonical);
      // 无 delete 时 delete 三元组不存在；hardware 三元组位于 fail_count 之后。
      expect(_v2Canonical, isNot(contains('03030303030303030303030303030303')));

      final Map<String, Object?> v2Delete = _metaFixture(
        schema: 2,
        vaultId: 'v2-0123456789abcdef',
        hardwareSlot: _hwSlotFixture(),
        delete: _deleteVerifier,
      );
      final String v2DeleteJson = jsonEncode(v2Delete);
      expect(
        VaultMetaIntegrityService.canonicalPayload(v2DeleteJson),
        _v2DeleteCanonical,
      );
      // 顺序固定：delete 先、hardware 后（indexOf 比较）。
      expect(
        _v2DeleteCanonical.indexOf('03030303030303030303030303030303'),
        lessThan(_v2DeleteCanonical.indexOf('hardware-slot/v1')),
      );
      expect(
        _v2DeleteCanonical.indexOf('hardware-slot/v1'),
        lessThan(
          _v2DeleteCanonical.indexOf('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b'),
        ),
      );
    });

    test('v2 任一敏感字段变化都改变 canonical：hardware_slot.v/nonce/ct、schema、vault_id、delete、密码槽、盐、fail_count', () {
      final Map<String, Object?> base = _metaFixture(
        schema: 2,
        vaultId: 'v2-0123456789abcdef',
        hardwareSlot: _hwSlotFixture(),
        delete: _deleteVerifier,
      );
      final String baseCanonical = VaultMetaIntegrityService.canonicalPayload(
        jsonEncode(base),
      );
      expect(baseCanonical, _v2DeleteCanonical);

      String mutate(void Function(Map<String, dynamic> m) change) {
        final Map<String, dynamic> m = _deepCopy(_map(jsonEncode(base)));
        change(m);
        return VaultMetaIntegrityService.canonicalPayload(jsonEncode(m));
      }

      final Map<String, String Function()> cases = <String, String Function()>{
        'hardware_slot.v': () => mutate(
          (Map<String, dynamic> m) => (m['hardware_slot'] as Map)['v'] = 2,
        ),
        'hardware_slot.nonce': () => mutate(
          (Map<String, dynamic> m) =>
              (m['hardware_slot'] as Map)['nonce'] = '0c0c0c0c0c0c0c0c0c0c0c0c',
        ),
        'hardware_slot.ct': () => mutate(
          (Map<String, dynamic> m) =>
              (m['hardware_slot'] as Map)['ct'] = '0d' * 48,
        ),
        'schema': () => mutate((Map<String, dynamic> m) => m['schema'] = 1),
        'vault_id': () => mutate(
          (Map<String, dynamic> m) => m['vault_id'] = 'v2-fedcba9876543210',
        ),
        'delete.argon_salt': () => mutate(
          (Map<String, dynamic> m) => (m['delete'] as Map)['argon_salt'] =
              '05050505050505050505050505050505',
        ),
        'delete.hash': () => mutate(
          (Map<String, dynamic> m) => (m['delete'] as Map)['hash'] = '06' * 32,
        ),
        'delete.removed': () =>
            mutate((Map<String, dynamic> m) => m.remove('delete')),
        'password_slot.ct': () => mutate(
          (Map<String, dynamic> m) =>
              (m['password_slot'] as Map)['ct'] = '07' * 48,
        ),
        'argon_salt': () =>
            mutate((Map<String, dynamic> m) => m['argon_salt'] = '08' * 16),
        'fail_count': () =>
            mutate((Map<String, dynamic> m) => m['fail_count'] = 1),
      };
      cases.forEach((String name, String Function() run) {
        expect(run(), isNot(baseCanonical), reason: '$name 变化应改变 canonical');
      });

      // 新增/移除 hardware_slot 均改变 canonical（对 v1 与 v2 都成立）。
      final String v1NoHw = VaultMetaIntegrityService.canonicalPayload(
        jsonEncode(_metaFixture()),
      );
      final Map<String, dynamic> v1PlusHw = _deepCopy(
        _map(jsonEncode(_metaFixture())),
      );
      v1PlusHw['hardware_slot'] = _hwSlotFixture();
      expect(
        VaultMetaIntegrityService.canonicalPayload(jsonEncode(v1PlusHw)),
        isNot(v1NoHw),
      );
      expect(
        VaultMetaIntegrityService.canonicalPayload(jsonEncode(v1PlusHw)),
        endsWith('"hardware-slot/v1",$_v2HwTriple'),
      );
    });

    test('hardware_slot 形状非法时 canonicalPayload 抛 FormatException（verify 会转 mismatch 而非抛）', () {
      final Map<String, Object?> bad = _metaFixture(
        schema: 2,
        vaultId: 'v2-0123456789abcdef',
        hardwareSlot: <String, Object?>{'v': 1, 'nonce': '00'},
      );
      // 缺 ct 也能编码（字段取 null），但非 Map 的 hardware_slot 必须抛。
      expect(
        () => VaultMetaIntegrityService.canonicalPayload(jsonEncode(bad)),
        returnsNormally,
      );
      final Map<String, Object?> notMap = _metaFixture(
        schema: 2,
        vaultId: 'v2-0123456789abcdef',
      );
      notMap['hardware_slot'] = 'not-a-map';
      expect(
        () => VaultMetaIntegrityService.canonicalPayload(jsonEncode(notMap)),
        throwsA(isA<FormatException>()),
      );
    });

    test('withTag/readTag 在 v2 上照常工作，tag 不参与 canonical', () {
      final String v2Json = jsonEncode(
        _metaFixture(
          schema: 2,
          vaultId: 'v2-0123456789abcdef',
          hardwareSlot: _hwSlotFixture(),
        ),
      );
      final String tagged = VaultMetaIntegrityService.withTag(
        v2Json,
        'ks-hmac-sha256:v1:abc',
      );
      expect(
        VaultMetaIntegrityService.readTag(tagged),
        'ks-hmac-sha256:v1:abc',
      );
      expect(VaultMetaIntegrityService.canonicalPayload(tagged), _v2Canonical);
      final String removed = VaultMetaIntegrityService.withTag(tagged, null);
      expect(VaultMetaIntegrityService.readTag(removed), isNull);
      expect(VaultMetaIntegrityService.canonicalPayload(removed), _v2Canonical);
      expect(VaultMetaIntegrityService.readTag(v2Json), isNull);
    });
  });

  // =====================================================================
  // C. AndroidHardwareKeyStore 通道映射（mock cbx/vault-hw）
  // =====================================================================
  group('AndroidHardwareKeyStore（mock cbx/vault-hw 通道）', () {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const String vid = 'v2-0123456789abcdef';

    tearDown(() {
      messenger.setMockMethodCallHandler(_hwChannel, null);
    });

    test('createSecret：解析 h/nonce/ct，生成 v1 hardware_slot JSON；回传参数为 vaultId；wipe 清零 H', () async {
      final Uint8List h = _h(0x11);
      final Uint8List nonce = Uint8List.fromList(
        List<int>.generate(12, (int i) => i),
      );
      final Uint8List ct = Uint8List.fromList(
        List<int>.generate(48, (int i) => i),
      );
      String? method;
      Map<Object?, Object?>? args;
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        method = call.method;
        args = (call.arguments as Map).cast<Object?, Object?>();
        return <String, Object?>{
          'h': h,
          'nonce': nonce,
          'ct': ct,
          'backing': 'strongbox',
        };
      });
      final HardwareSecret secret = await AndroidHardwareKeyStore()
          .createSecret(vid);
      expect(method, 'createHardwareSecret');
      expect(args?['vaultId'], vid);
      expect(secret.h, h);
      expect(secret.h, isNot(same(h))); // 复制，不与通道缓冲共享
      expect(secret.backing, 'strongbox');
      final Map<String, dynamic> slot = (jsonDecode(secret.slotJson) as Map)
          .cast<String, dynamic>();
      expect(slot['v'], 1);
      expect(slot['nonce'], _hexOf(nonce));
      expect(slot['ct'], _hexOf(ct));
      expect(slot['nonce'], hasLength(24));
      expect(slot['ct'], hasLength(96));
      secret.wipe();
      expect(secret.h.every((int b) => b == 0), isTrue);
    });

    test('unwrap：hex → 字节传参；返回 H 副本；原生响应长度非法 → invalid', () async {
      final Uint8List h = _h(0x55);
      Map<Object?, Object?>? args;
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        args = (call.arguments as Map).cast<Object?, Object?>();
        if (call.method == 'unwrapHardwareSecret') {
          return <String, Object?>{'h': h};
        }
        throw PlatformException(code: 'unexpected');
      });
      final Uint8List nonce = Uint8List.fromList(
        List<int>.generate(12, (int i) => 0x20 + i),
      );
      final Uint8List ct = Uint8List.fromList(
        List<int>.generate(48, (int i) => 0x40 + i),
      );
      final Uint8List out = await AndroidHardwareKeyStore().unwrap(
        vid,
        nonceHex: _hexOf(nonce),
        ctHex: _hexOf(ct),
      );
      expect(out, h);
      expect(args?['vaultId'], vid);
      expect(args?['nonce'], nonce);
      expect(args?['ct'], ct);

      // 响应 h 长度不是 32 → invalid。
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        return <String, Object?>{'h': Uint8List(31)};
      });
      await expectLater(
        AndroidHardwareKeyStore().unwrap(
          vid,
          nonceHex: _hexOf(nonce),
          ctHex: _hexOf(ct),
        ),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.invalid,
          ),
        ),
      );
    });

    test('Dart 侧严格 hex 形状校验：长度/非法字符 → invalidArgument 且不调用通道', () async {
      int calls = 0;
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        calls++;
        return <String, Object?>{'h': _h(1)};
      });
      final AndroidHardwareKeyStore store = AndroidHardwareKeyStore();
      final List<(String, String)> bad = <(String, String)>[
        ('00' * 11, '00' * 48),
        ('zz' * 12, '00' * 48),
        ('00' * 12, '00' * 47),
        ('00' * 12, '0g' * 48),
        ('', ''),
      ];
      for (final (String nonce, String ct) in bad) {
        await expectLater(
          store.unwrap(vid, nonceHex: nonce, ctHex: ct),
          throwsA(
            isA<HardwareKeyException>().having(
              (HardwareKeyException e) => e.kind,
              'kind',
              HardwareKeyErrorKind.invalidArgument,
            ),
          ),
        );
      }
      expect(calls, 0);
    });

    test('错误码映射：missing/invalid/unavailable/invalid_argument/未知；MissingPlugin → channelUnavailable', () async {
      final AndroidHardwareKeyStore store = AndroidHardwareKeyStore();
      const String nonce = '000000000000000000000000';
      const String ct =
          '0000000000000000000000000000000000000000000000000000000000000000'
          '00000000000000000000000000000000';
      Future<void> expectKind(String code, HardwareKeyErrorKind kind) async {
        messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
          throw PlatformException(
            code: code,
            message: 'native detail should not leak',
          );
        });
        await expectLater(
          store.unwrap(vid, nonceHex: nonce, ctHex: ct),
          throwsA(
            isA<HardwareKeyException>()
                .having((HardwareKeyException e) => e.kind, 'kind', kind)
                .having((HardwareKeyException e) => e.detail, 'detail', code),
          ),
        );
      }

      await expectKind('hardware_key_missing', HardwareKeyErrorKind.missing);
      await expectKind(
        'hardware_binding_invalid',
        HardwareKeyErrorKind.invalid,
      );
      await expectKind(
        'hardware_unavailable',
        HardwareKeyErrorKind.unavailable,
      );
      await expectKind(
        'invalid_argument',
        HardwareKeyErrorKind.invalidArgument,
      );
      await expectKind('some_future_code', HardwareKeyErrorKind.unavailable);

      // createSecret / recreateSecret / hasKey 也走同一映射。
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        throw PlatformException(code: 'invalid_argument');
      });
      await expectLater(
        store.createSecret(vid),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.invalidArgument,
          ),
        ),
      );
      await expectLater(
        store.hasKey(),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.invalidArgument,
          ),
        ),
      );

      // 通道缺失 → channelUnavailable（不静默降级、不当作密码错误）。
      messenger.setMockMethodCallHandler(_hwChannel, null);
      await expectLater(
        store.unwrap(vid, nonceHex: nonce, ctHex: ct),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.channelUnavailable,
          ),
        ),
      );
      await expectLater(
        store.createSecret(vid),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.channelUnavailable,
          ),
        ),
      );
    });

    test('hasKey / recreateSecret 路由与响应校验', () async {
      final List<String> methods = <String>[];
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        methods.add(call.method);
        if (call.method == 'hasHardwareKey') return true;
        return <String, Object?>{
          'h': _h(0x22),
          'nonce': Uint8List(12),
          'ct': Uint8List(48),
          'backing': 'existing',
        };
      });
      final AndroidHardwareKeyStore store = AndroidHardwareKeyStore();
      expect(await store.hasKey(), isTrue);
      final HardwareSecret s = await store.recreateSecret(vid);
      expect(s.backing, 'existing');
      expect(s.slotJson, contains('"nonce":"000000000000000000000000"'));
      expect(methods, <String>['hasHardwareKey', 'recreateHardwareSecret']);

      // 响应不是 Map → invalidArgument；h 长度错 → invalidArgument。
      messenger.setMockMethodCallHandler(
        _hwChannel,
        (MethodCall call) async => 'oops',
      );
      await expectLater(
        store.createSecret(vid),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.invalidArgument,
          ),
        ),
      );
      messenger.setMockMethodCallHandler(_hwChannel, (MethodCall call) async {
        return <String, Object?>{
          'h': Uint8List(31),
          'nonce': Uint8List(12),
          'ct': Uint8List(48),
        };
      });
      await expectLater(
        store.createSecret(vid),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.invalidArgument,
          ),
        ),
      );
    });

    test('UnsupportedHardwareKeyStore / 桌面 provider：isSupported=false，方法抛 channelUnavailable', () async {
      const UnsupportedHardwareKeyStore store = UnsupportedHardwareKeyStore();
      expect(store.isSupported, isFalse);
      await expectLater(
        store.hasKey(),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.channelUnavailable,
          ),
        ),
      );
      await expectLater(
        store.createSecret(vid),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.channelUnavailable,
          ),
        ),
      );
      await expectLater(
        store.unwrap(
          vid,
          nonceHex: '000000000000000000000000',
          ctHex: '00' * 48,
        ),
        throwsA(
          isA<HardwareKeyException>().having(
            (HardwareKeyException e) => e.kind,
            'kind',
            HardwareKeyErrorKind.channelUnavailable,
          ),
        ),
      );
      await expectLater(
        store.recreateSecret(vid),
        throwsA(isA<HardwareKeyException>()),
      );
      final ProviderContainer c = ProviderContainer();
      addTearDown(c.dispose);
      final HardwareKeyStore ks = c.read(hardwareKeyStoreProvider);
      expect(ks, isA<UnsupportedHardwareKeyStore>());
      expect(ks.isSupported, isFalse);
    });
  });
}
