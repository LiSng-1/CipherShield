/// APK 完整性自校验（docs/02 §7.8，清单 v3 全量覆盖 + 发布签名证书钉扎）。
///
/// 构建期 `tools/gen-integrity.py generate --from-apk` 从已构建 APK 生成
/// `assets/integrity.json`（清单 v3 / `CBXI3` / `coverage="all"`：APK 内除固定排除集外
/// 全部非目录条目的 SHA-256 + 大小，含全部 `classes*.dex`、`AndroidManifest.xml`、
/// `resources.arsc`、`res/**`、`kotlin/**`、`META-INF/**` 元数据、`lib/**`、`assets/**`），
/// 并用 RSA 私钥签名（RSA-3072 / SHA-256，RSASSA-PKCS1-v1_5；清单 `sig` 字段）。
/// APK 内只带 SPKI 公钥 `assets/integrity.pub`（非秘密，`tools/keys/` 私钥不随包）。
/// 冷启动时经 `cbx/integrity` 通道由 [IntegrityChecker.kt] 读自身 APK：
/// 严格模式下先做**发布签名证书钉扎**（当前签名器恰好 1 个且 SHA-256 == 构建期注入的
/// `BuildConfig.INTEGRITY_CERT_SHA256`），再用随包公钥做 **RSA 验签**，逐条重算哈希，
/// 并做全量覆盖 fail-closed 审计（未列条目 → `__unlisted__:<path>`）。
/// 不符（哈希不符 / 条目缺失 / 未列条目 / 清单签名无效 / 证书不符）
/// → 确凿类 [TamperHit] → [TamperStrike] 单次销毁决策
/// （docs/02 §7.7：确凿类 = 单次命中 → crypto-shred + 假锁屏）。
///
/// **strict 门控（核心 fail-safe）**：原生报告带 `strict` 字段，只有
/// `release + 存在发布签名配置` 时为 true（debug/profile/测试/旧原生缺省 false）。
/// [integrityHits] 在 `report.strict != true` 时恒返回空列表：非严格构建即使清单不符
/// 也不产生销毁命中（诊断字段 hasDivergence 照常保留，只记录）。
///
/// 原生报告 `mismatches` 的标记分类（严格模式下均为确凿类）：
/// - `__signature__` → `integrity:signature-invalid`（RSA 验签失败/缺 sig/缺公钥）；
/// - `__certificate__` → `integrity:certificate-mismatch`（签名证书与 pin 不符/多签名器）；
/// - `__unlisted__:<path>` → `integrity:unlisted:<path>`（未列入全量清单）；
/// - 其余值视为文件路径 → `integrity:hash-mismatch:<path>`；
/// `missing` 中的路径 → `integrity:missing:<path>`。
/// `error`（清单缺失/版本或格式错/重复条目/证书读取失败/pin 缺失等基础设施与格式类）
/// 从不产生命中，只记录（不销毁）。
///
/// 安全边界（docs/02 §7.8）：
/// - 证书钉扎防“换 integrity.pub + 换清单 + 用自备 key 重签”的绕过；RSA 清单覆盖条目内容；
/// - 运行时信任平台安装/更新校验与 PackageManager 返回的当前签名器，不自验 v2/v3 签名；
/// - 防不了 root/Frida hook、攻击者用自己 key 重编译的“另一个 App”、发布 keystore 泄露、
///   同一证书签名的旧版回滚；清单不覆盖 ZIP 结构/签名块；
/// - release 卡点 `tools/check-release-apk.sh` 另行核对实际签名证书/单签名器/v2-v3/debuggable；
/// - 必须走 `tools/build-apk.sh --release`（封闭循环：构建 → generate --from-apk → 构建 → verify），
///   裸 `flutter build apk --release` 可能带陈旧清单（strict=true 下有误销毁风险，禁止用于发布）。
///
/// 硬约束：debug 构建（含 flutter test）绝不触发销毁，只记录。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'tamper_strike.dart';
import 'tamper_response.dart';
// Step 3：生产/测试共用的签名 store 工厂（Android 签名文件 store；桌面/测试 InMemory）。
// 内联明文 FileTamperStore 与 `_defaultStore()` 已移除，避免“两个入口、两种格式”的分裂。
import 'tamper_state_store.dart';

const MethodChannel _integrityChannel = MethodChannel('cbx/integrity');

/// `IntegrityReport.mismatches` 中的非路径标记（与 IntegrityChecker.kt 常量逐字一致）。
const String integritySignatureMarker = '__signature__';
const String integrityCertificateMarker = '__certificate__';
const String integrityUnlistedPrefix = '__unlisted__:';

/// 通道调用抽象（测试可注入假实现）。
typedef IntegrityInvoke = Future<Object?> Function(
  String method, [
  Object? arguments,
]);

/// 销毁决策回调（M4 在此接 crypto-shred + 假锁屏）。
typedef TamperDestroyHandler = void Function(TamperDecision decision);

/// 完整性校验报告（与 IntegrityChecker.kt 返回结构对应）。
class IntegrityReport {
  const IntegrityReport({
    required this.ok,
    required this.checked,
    this.mismatches = const <String>[],
    this.missing = const <String>[],
    this.error,
    this.strict = false,
  });

  final bool ok;
  final int checked;
  final List<String> mismatches;
  final List<String> missing;

  /// 平台/原生错误（如清单缺失、通道不可用、证书读取失败）。error 不算「不符」。
  final String? error;

  /// 原生构建是否处于严格发布模式（release + 存在发布签名配置）。
  /// 缺省 false：debug/profile/测试/旧原生（无该字段）一律不产生销毁命中。
  final bool strict;

  /// 解析原生返回（通道上为 `Map<Object?, Object?>`）。缺 `strict`/非 bool → false（安全默认）。
  static IntegrityReport fromMap(Map<Object?, Object?> map) {
    List<String> strList(Object? v) => v is List
        ? v.map((Object? e) => e.toString()).toList()
        : const <String>[];
    return IntegrityReport(
      ok: map['ok'] == true,
      checked: (map['checked'] as num?)?.toInt() ?? 0,
      mismatches: strList(map['mismatches']),
      missing: strList(map['missing']),
      error: map['error'] as String?,
      strict: map['strict'] == true,
    );
  }

  /// 是否存在「不符」（诊断依据；非严格报告仍照常保留，但不产生命中、不销毁）。
  bool get hasDivergence => mismatches.isNotEmpty || missing.isNotEmpty;

  Map<String, dynamic> toMap() => <String, dynamic>{
    'ok': ok,
    'checked': checked,
    'mismatches': mismatches,
    'missing': missing,
    'error': error,
    'strict': strict,
  };

  @override
  String toString() =>
      'IntegrityReport(ok: $ok, checked: $checked, mismatches: ${mismatches.length}, '
      'missing: ${missing.length}, error: $error, strict: $strict)';
}

/// 报告 → [TamperStrike] 命中列表（仅确凿类；平台 error 不产生命中）。
///
/// **核心 fail-safe**：`strict != true` 时恒返回空列表（debug/profile/测试/旧原生），
/// 即使调用方忘了按 debug/strict 门控、报告中已有 mismatches/missing 也不会触发销毁。
/// strict=true 时按标记分类：`__signature__` → signature-invalid；
/// `__certificate__` → certificate-mismatch；`__unlisted__:<path>` → `unlisted:<path>`；
/// 其余 mismatch 值视为文件路径 → `hash-mismatch:<path>`；missing → `missing:<path>`。
/// 全部为 [TamperClass.conclusive]；`error` 从不产生命中。
List<TamperHit> integrityHits(IntegrityReport report) {
  if (!report.strict) return const <TamperHit>[];
  final List<TamperHit> hits = <TamperHit>[];
  for (final String p in report.mismatches) {
    if (p == integritySignatureMarker) {
      hits.add(TamperHit.conclusiveIntegrity('signature-invalid'));
    } else if (p == integrityCertificateMarker) {
      hits.add(TamperHit.conclusiveIntegrity('certificate-mismatch'));
    } else if (p.startsWith(integrityUnlistedPrefix)) {
      hits.add(
        TamperHit.conclusiveIntegrity(
          'unlisted:${p.substring(integrityUnlistedPrefix.length)}',
        ),
      );
    } else {
      hits.add(TamperHit.conclusiveIntegrity('hash-mismatch:$p'));
    }
  }
  for (final String p in report.missing) {
    hits.add(TamperHit.conclusiveIntegrity('missing:$p'));
  }
  return hits;
}

/// 调原生校验；平台不可用（测试/桌面）或原生报错时返回带 error 的报告，不抛。
Future<IntegrityReport> verifyApkIntegrity({IntegrityInvoke? invoke}) async {
  final IntegrityInvoke call = invoke ?? _defaultInvoke;
  try {
    final Object? raw = await call('verify');
    if (raw is Map) {
      return IntegrityReport.fromMap(Map<Object?, Object?>.from(raw));
    }
    return const IntegrityReport(ok: false, checked: 0, error: 'bad-result');
  } on PlatformException catch (e) {
    return IntegrityReport(ok: false, checked: 0, error: e.message ?? e.code);
  } on MissingPluginException {
    return const IntegrityReport(
      ok: false,
      checked: 0,
      error: 'plugin-missing',
    );
  }
}

/// 冷启动入口（main.dart fire-and-forget 调用，不阻塞首帧）。
Future<TamperDecision?> integrityStartupCheck({
  TamperStore? store,
  IntegrityInvoke? invoke,
  void Function(IntegrityReport)? onReport,
  TamperDestroyHandler? onDestroy,
}) => runIntegrityCheck(
  debugMode: kDebugMode,
  store: store,
  invoke: invoke,
  onReport: onReport,
  onDestroy: onDestroy,
);

/// 核心流程（debugMode 注入便于测试）：
/// - debug：只记录，**绝不销毁**；
/// - 非 debug：仅当报告 `strict == true` 且 [integrityHits] 非空才评估 [TamperStrike]
///   （非严格报告 hits 恒空 → 不销毁；profile/非严格 release 安全）；
/// - 确凿类命中 → 单次销毁决策 → [onDestroy]。
Future<TamperDecision?> runIntegrityCheck({
  required bool debugMode,
  TamperStore? store,
  IntegrityInvoke? invoke,
  void Function(IntegrityReport)? onReport,
  TamperDestroyHandler? onDestroy,
}) async {
  final IntegrityReport report = await verifyApkIntegrity(invoke: invoke);
  onReport?.call(report);
  if (report.hasDivergence) {
    debugPrint(
      '[integrity] 不符（strict=${report.strict}）：${report.mismatches.length} 处不符、'
      '${report.missing.length} 处缺失',
    );
  } else if (report.error != null) {
    debugPrint('[integrity] 未校验：${report.error}');
  }
  if (debugMode) return null; // 硬约束：debug/测试绝不触发销毁

  // 非严格报告（debug/profile/旧原生）恒为空；只有严格 release 的确凿项才会进入销毁决策。
  final List<TamperHit> hits = integrityHits(report);
  if (hits.isEmpty) return null;
  final TamperStrike strike = TamperStrike(store ?? await openTamperStore());
  final TamperDecision decision = await strike.evaluate(hits);
  if (decision.action == TamperAction.destroy) {
    (onDestroy ?? _defaultDestroy)(decision);
  }
  return decision;
}

Future<Object?> _defaultInvoke(String method, [Object? arguments]) =>
    _integrityChannel.invokeMethod<Object?>(method, arguments);

void _defaultDestroy(TamperDecision decision) {
  // M4 接线：crypto-shred（毁掉 vault.meta / index.enc 与密文对象）+ 入侵记录。
  debugPrint('[integrity] 确凿类命中 → 销毁决策：${decision.signature}');
  unawaited(TamperResponse.destroy(decision));
}
