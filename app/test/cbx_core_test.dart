import 'dart:convert';
import 'dart:typed_data';

import 'package:cipher_shield/bridge/cbx_core.dart';
import 'package:flutter_test/flutter_test.dart';

CbxCore? _tryOpen() {
  try {
    return CbxCore.instance();
  } catch (_) {
    return null;
  }
}

void main() {
  final CbxCore? core = _tryOpen();
  const int m = 1024, t = 1, p = 1; // test tier (fast)

  test('native library reports version', () {
    if (core == null) {
      markTestSkipped('libcbx_core not available on this host');
      return;
    }
    expect(core.version, greaterThanOrEqualTo(0x00010000));
  });

  test('create vault -> unlock -> encrypt/decrypt -> close', () {
    if (core == null) return;
    final before = core.sessionCount;
    final created = core.createVault(
      'correct horse battery',
      mKib: m,
      t: t,
      p: p,
    );
    expect(created.handle, greaterThan(0));
    expect(created.metaJson, contains('"schema":1'));
    expect(created.metaJson, isNot(contains('correct horse battery')));
    expect(core.sessionCount, before + 1);

    final meta = created.metaJson;
    expect(
      () => core.unlock(meta, 'wrong password'),
      throwsA(isA<CbxBadPassword>()),
    );
    final h = core.unlock(meta, 'correct horse battery');
    expect(h, greaterThan(0));

    final plain = Uint8List.fromList(
      utf8.encode('secret payload \u4e2d\u6587'),
    );
    final cipher = core.encryptBytes(h, 'note.txt', plain);
    expect(utf8.decode(cipher.sublist(0, 4)), 'CBOX');
    final back = core.decryptBytes(h, cipher);
    expect(back, plain);

    final tampered = Uint8List.fromList(cipher);
    tampered[80] ^= 1;
    expect(() => core.decryptBytes(h, tampered), throwsA(isA<CbxException>()));

    core.close(h);
    core.close(created.handle);
    expect(core.sessionCount, before);
  });

  test('duress password throws CbxDuress and does not yield a session', () {
    if (core == null) return;
    final before = core.sessionCount;
    final created = core.createVault('main-password-123', mKib: m, t: t, p: p);
    final meta2 = core.setDuress(created.metaJson, 'duress-password-9');
    expect(meta2, contains('"duress"'));
    expect(
      () => core.unlock(meta2, 'duress-password-9'),
      throwsA(isA<CbxDuress>()),
    );
    expect(core.sessionCount, before + 1); // 只含创建时的会话，诱饵不建会话
    final h = core.unlock(meta2, 'main-password-123');
    expect(h, greaterThan(0));
    core.close(h);
    core.close(created.handle);
  });

  test('duress policy: cannot equal main password, can be cleared; password change cannot reuse it', () {
    if (core == null) return;
    final created = core.createVault('main-password-123', mKib: m, t: t, p: p);
    // 不能把主密码设为胁迫密码，否则真正的主密码会进入诱饵分支。
    expect(
      () => core.setDuress(created.metaJson, 'main-password-123'),
      throwsA(isA<CbxPolicyViolation>()),
    );
    final withDuress = core.setDuress(created.metaJson, 'duress-password-9');
    // 改主密码时不能改成当前胁迫密码，否则新主密码永远只进诱饵。
    expect(
      () => core.changePassword(
        created.handle,
        withDuress,
        'main-password-123',
        'duress-password-9',
      ),
      throwsA(isA<CbxPolicyViolation>()),
    );
    expect(
      () => core.unlock(withDuress, 'duress-password-9'),
      throwsA(isA<CbxDuress>()),
    );
    // 原主密码仍可解锁（策略失败没有破坏 meta 或会话）。
    final h = core.unlock(withDuress, 'main-password-123');
    expect(h, greaterThan(0));
    core.close(h);

    final cleared = core.clearDuress(withDuress);
    expect((jsonDecode(cleared) as Map<String, dynamic>)['duress'], isNull);
    expect(
      () => core.unlock(cleared, 'duress-password-9'),
      throwsA(isA<CbxBadPassword>()),
    );
    final h2 = core.unlock(cleared, 'main-password-123');
    expect(h2, greaterThan(0));
    core.close(h2);
    // 关闭胁迫后，该旧密码不再占用，可用于新的主密码。
    final changed = core.changePassword(
      created.handle,
      cleared,
      'main-password-123',
      'duress-password-9',
    );
    final h3 = core.unlock(changed, 'duress-password-9');
    expect(h3, greaterThan(0));
    core.close(h3);
    core.close(created.handle);
  });

  test('recovery key: generate, add slot, unlock with recovery', () {
    if (core == null) return;
    final created = core.createVault('main-password-123', mKib: m, t: t, p: p);
    final rk = core.generateRecoveryKey();
    expect(rk, matches(RegExp(r'^([0-9A-F]{8}-){7}[0-9A-F]{8}$')));
    final meta2 = core.addRecoverySlot(created.handle, created.metaJson, rk);
    expect(meta2, contains('recovery_slot'));

    final h = core.unlockWithRecovery(
      meta2,
      rk.toLowerCase().replaceAll('-', ' '),
    );
    expect(h, greaterThan(0));
    expect(
      () => core.unlockWithRecovery(meta2, core.generateRecoveryKey()),
      throwsA(isA<CbxBadPassword>()),
    );
    core.close(h);
    core.close(created.handle);
  });

  test('change password rewraps slot and keeps data readable', () {
    if (core == null) return;
    final created = core.createVault('old-password-123', mKib: m, t: t, p: p);
    final h = core.unlock(created.metaJson, 'old-password-123');
    final cipher = core.encryptBytes(
      h,
      'a.bin',
      Uint8List.fromList(List<int>.filled(3000, 7)),
    );
    final meta2 = core.changePassword(
      h,
      created.metaJson,
      'old-password-123',
      'new-password-456',
    );
    expect(
      () => core.unlock(meta2, 'old-password-123'),
      throwsA(isA<CbxBadPassword>()),
    );
    final h2 = core.unlock(meta2, 'new-password-456');
    expect(
      core.decryptBytes(h2, cipher),
      Uint8List.fromList(List<int>.filled(3000, 7)),
    );
    core.close(h);
    core.close(h2);
    core.close(created.handle);
  });
}
