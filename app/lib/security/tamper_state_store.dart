/// 篡改/自毁状态的签名存储（Step 3）。
///
/// - 生产（Android）：`<appSupport>/tamper/tamper.json` 的签名封装，HMAC 由独立
///   Keystore 别名 `ciphershield.tamper.state.v1` 提供（见 `SecurityBridge` /
///   `TamperStateIntegrity.kt`，稳定密钥、不轮换、不参与解锁）。
/// - 非 Android / 测试宿主：`openTamperStore` 返回 [InMemoryTamperStore]（仅测试宿主，
///   不持久化；Android 生产绝不回退到内存信任）。
/// - 读取永不抛异常：任何异常都映射为 [TamperStateKind.invalid] /
///   [TamperStateKind.unavailable]，由上层告警并暂停基于状态的销毁，**不销毁、不覆盖**。
/// - 写入先验签后原子替换（`tamper.json.tmp` → `rename`）；失败保留旧文件并清理临时文件。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../bridge/security_bridge.dart';
import 'tamper_state_envelope.dart';
import 'tamper_strike.dart';

/// 签名/验签抽象：生产 = Android Keystore（[KeystoreTamperStateSigner]），
/// 测试 = 注入纯 Dart fake（不依赖 Keystore / MethodChannel）。
abstract class TamperStateSigner {
  /// 别名是否存在；`null` = 不可判定（通道缺失 / Keystore 异常）。
  Future<bool?> hasKey();

  /// 对 canonical 做 HMAC 并返回带前缀 tag；`null` = 签名失败。
  Future<String?> sign(String canonical);

  /// 校验 tag：`true`/`false`；`null` = 不可判定（不误报篡改）。
  Future<bool?> verify({required String canonical, required String tag});
}

/// Android Keystore 实现：经 `cbx/security` 的 hasTamperStateKey / signTamperState /
/// verifyTamperState 三个独立通道方法（与 vault.meta 的 meta-tag 别名无关）。
class KeystoreTamperStateSigner implements TamperStateSigner {
  const KeystoreTamperStateSigner();

  @override
  Future<bool?> hasKey() => SecurityBridge.instance.hasTamperStateKey();

  @override
  Future<String?> sign(String canonical) =>
      SecurityBridge.instance.signTamperState(canonical);

  @override
  Future<bool?> verify({required String canonical, required String tag}) =>
      SecurityBridge.instance.verifyTamperState(canonical: canonical, tag: tag);
}

/// 文件存储 + 签名封装的 [TamperStore] 实现（路径：`<appSupport>/tamper/tamper.json`）。
///
/// 判定表（与设计 §4.1 一致）：
/// - 无文件 + hasKey=false → firstRun；+ hasKey=true → invalid(`missing-file-key-exists`)；
///   + hasKey=null/异常 → unavailable(`key-query-unavailable`)；
/// - 有文件但读取失败 → unavailable(`read-failed`)；空/超限/坏编码/坏 JSON/结构不符/旧明文 → invalid；
/// - 结构合法：verify=true → valid；verify=false + hasKey=false → invalid(`key-missing`)；
///   verify=false + 其它 → invalid(`bad-tag`)；verify=null/异常 → unavailable(`verify-unavailable`)。
/// invalid/unavailable 一律丢弃原始字段（返回空 [TamperState]），不重写文件。
class FileTamperStore implements TamperStore {
  FileTamperStore(
    this._file, {
    this.signer = const KeystoreTamperStateSigner(),
    this.maxBytes = TamperStateEnvelope.maxFileBytes,
  });

  final File _file;

  /// 签名/验签实现（生产 = Android Keystore；测试注入 fake）。
  final TamperStateSigner signer;

  /// 读取上限（默认 4096 字节）；超过判 invalid(`oversize-file`)。
  final int maxBytes;

  File get _tmp => File('${_file.path}.tmp');

  @override
  Future<TamperLoad> load() async {
    final bool exists;
    try {
      exists = await _file.exists();
    } catch (_) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.unavailable,
        reason: 'stat-failed',
      );
    }
    if (!exists) {
      bool? hasKey;
      try {
        hasKey = await signer.hasKey();
      } catch (_) {
        hasKey = null;
      }
      if (hasKey == false) {
        return TamperLoad(
          TamperState(),
          kind: TamperStateKind.firstRun,
          reason: 'first-run',
        );
      }
      if (hasKey == true) {
        // 文件被删但 Keystore 别名仍在：曾经写过状态，不能当作首次干净。
        return TamperLoad(
          TamperState(),
          kind: TamperStateKind.invalid,
          reason: 'missing-file-key-exists',
        );
      }
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.unavailable,
        reason: 'key-query-unavailable',
      );
    }

    final Uint8List bytes;
    try {
      bytes = await _file.readAsBytes();
    } catch (_) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.unavailable,
        reason: 'read-failed',
      );
    }
    if (bytes.isEmpty) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.invalid,
        reason: 'empty-file',
      );
    }
    if (bytes.length > maxBytes) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.invalid,
        reason: 'oversize-file',
      );
    }
    final String raw;
    try {
      raw = utf8.decode(bytes);
    } on FormatException {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.invalid,
        reason: 'bad-encoding',
      );
    }
    final TamperEnvelopeData env;
    try {
      env = TamperStateEnvelope.parse(raw);
    } on FormatException catch (e) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.invalid,
        reason: e.message,
      );
    }

    bool? ok;
    try {
      ok = await signer.verify(canonical: env.canonical, tag: env.tag);
    } catch (_) {
      ok = null;
    }
    if (ok == null) {
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.unavailable,
        reason: 'verify-unavailable',
      );
    }
    if (ok) {
      return TamperLoad(
        env.state,
        kind: TamperStateKind.valid,
        reason: 'verified',
      );
    }
    bool? hasKey;
    try {
      hasKey = await signer.hasKey();
    } catch (_) {
      hasKey = null;
    }
    if (hasKey == false) {
      // 文件在、别名没了（换机/清数据/Keystore 丢失）：invalid，不重建、不销毁。
      return TamperLoad(
        TamperState(),
        kind: TamperStateKind.invalid,
        reason: 'key-missing',
      );
    }
    return TamperLoad(
      TamperState(),
      kind: TamperStateKind.invalid,
      reason: 'bad-tag',
    );
  }

  /// 签名 → 校验 → 原子写（tmp → rename）。任何失败返回 false：旧文件保持不变，
  /// 并尽力清理 `.tmp`；绝不抛出。
  @override
  Future<bool> save(TamperState state) async {
    // 快照：避免 await 签名期间调用方继续修改同一可变对象导致 tag 与内容不一致。
    final TamperState snapshot = state.copy();
    try {
      TamperStateEnvelope.validateState(snapshot);
      final String canonical = TamperStateEnvelope.canonical(snapshot);
      final String? tag = await signer.sign(canonical);
      if (tag == null || !TamperStateEnvelope.isWellFormedTag(tag)) {
        return false;
      }
      final String raw = TamperStateEnvelope.encode(snapshot, tag);
      await _file.parent.create(recursive: true);
      final File tmp = _tmp;
      await tmp.writeAsString(raw, flush: true);
      await tmp.rename(_file.path);
      return true;
    } catch (_) {
      try {
        final File tmp = _tmp;
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return false;
    }
  }

  /// 尽力删除状态文件与 `.tmp`（**不删 Keystore 别名**），返回最终文件是否已不存在。
  /// 供“可信状态干净启动清零落盘失败”时安全失效旧 strikes；不抛出。
  @override
  Future<bool> invalidate() async {
    try {
      try {
        final File tmp = _tmp;
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      try {
        if (await _file.exists()) await _file.delete();
      } catch (_) {}
      return !await _file.exists();
    } catch (_) {
      return false;
    }
  }
}

/// 生产/测试共用的 store 工厂：
/// - Android：签名文件 store（`<appSupport>/tamper/tamper.json`，Keystore signer）；
/// - 非 Android（桌面/`flutter test` 宿主）：内存 store（不持久化，仅测试宿主）；
/// - 目录解析异常：内存 store（此时 vault 通常也不可用）。
Future<TamperStore> openTamperStore({Directory? supportDir}) async {
  try {
    if (!Platform.isAndroid) return InMemoryTamperStore();
    final Directory sup = supportDir ?? await getApplicationSupportDirectory();
    return FileTamperStore(File('${sup.path}/tamper/tamper.json'));
  } catch (_) {
    return InMemoryTamperStore();
  }
}

/// 显式“重置防篡改保护状态”：写入一份全新可信 clean 状态（`strikes=0`、
/// `destroyed=false`、`sig=null`）。不清保险箱数据、不轮换现有 Keystore 别名
/// （别名丢失时由本次 sign 重建）。成功 true；任何失败 false（状态不变/保留）。
Future<bool> resetTamperState({
  TamperStore? store,
  Directory? supportDir,
}) async {
  try {
    final TamperStore effective =
        store ?? await openTamperStore(supportDir: supportDir);
    return await effective.save(TamperState());
  } catch (_) {
    return false;
  }
}
