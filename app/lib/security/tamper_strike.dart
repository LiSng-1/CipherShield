/// 防篡改分级护栏（TamperStrike 语义，Step 3 修订版；见 docs/plans/03-篡改状态防伪-设计评审.md）。
///
/// - 确凿类（签名不符 / APK 清单哈希不符 / 降级安装）：单次命中 → 销毁；证据独立于状态，
///   即使状态无效/不可用或落盘失败也照常销毁。
/// - 环境类（root / Frida / Xposed / 模拟器 / debugger）：**只提醒，绝不销毁**。
///   可信状态下记录同摘要连续命中次数用于提示文案，任一次干净启动清除记录；
///   不写 `destroyed` 闩锁，不影响真实库/诱饵库与密码解锁。
/// - 状态无效（invalid：格式/验签失败、缺文件但别名在、旧明文）或不可用（unavailable：
///   通道缺失 / Keystore 异常 / 读取失败）：**不销毁、不落盘、不静默当 clean、不计连续次数**；
///   环境类命中只作为降级告警的一部分报告。`destroyed` 等字段全部丢弃，绝不由其触发销毁。
/// - 可信状态 `destroyed=true`：沿用既有闩锁语义（`already-destroyed` → destroy，每次冷启动重试）；
///   销毁被确认完成后由 `tamper_runtime.dart` 消费闩锁（写回 clean）。
///
/// 本文件只包含纯逻辑，存储通过 [TamperStore] 注入（生产 = 签名文件 store；测试 = 内存/脚本化）。
library;

enum TamperClass { conclusive, environmental }

enum TamperAction { none, warn, destroy }

/// 状态载入的可信等级（`load()` 的判定结果）。
///
/// - [firstRun]：无状态文件且无 Keystore 别名（可信空态）；
/// - [valid]：封装结构合法且 HMAC 验签通过；
/// - [invalid]：格式/结构/标签/验签失败、缺文件但别名仍在、旧版明文状态；
/// - [unavailable]：通道缺失 / Keystore 异常 / 读取失败（暂时不可判定）。
enum TamperStateKind { firstRun, valid, invalid, unavailable }

class TamperHit {
  const TamperHit(this.cls, this.signature);
  final TamperClass cls;
  final String signature;

  /// 确凿类命中：APK 清单哈希不符 / 条目缺失（integrity_check.dart 生成）。
  const TamperHit.conclusiveIntegrity(String detail)
    : this(TamperClass.conclusive, 'integrity:$detail');
}

class TamperState {
  TamperState({
    this.lastEnvSignature,
    this.envStrikes = 0,
    this.destroyed = false,
  });

  String? lastEnvSignature;
  int envStrikes;
  bool destroyed;

  TamperState copy() => TamperState(
    lastEnvSignature: lastEnvSignature,
    envStrikes: envStrikes,
    destroyed: destroyed,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'lastEnvSignature': lastEnvSignature,
    'envStrikes': envStrikes,
    'destroyed': destroyed,
  };

  static TamperState fromJson(Map<String, dynamic> json) => TamperState(
    lastEnvSignature: json['lastEnvSignature'] as String?,
    envStrikes: (json['envStrikes'] as num?)?.toInt() ?? 0,
    destroyed: json['destroyed'] as bool? ?? false,
  );
}

/// `TamperStore.load()` 的结果：状态 + 可信等级 + 机器可读原因码。
///
/// 仅 [isTrusted] 为真时 [state] 才参与决策；invalid/unavailable 时 store 返回空
/// `TamperState()`，原始文件字段一律丢弃。
class TamperLoad {
  const TamperLoad(
    this.state, {
    this.kind = TamperStateKind.valid,
    this.reason,
  });

  final TamperState state;
  final TamperStateKind kind;

  /// 机器可读原因码（仅进日志/测试断言）：`first-run` / `verified` / `missing-file-key-exists`
  /// / `read-failed` / `empty-file` / `oversize-file` / `bad-encoding` / `bad-json` /
  /// `legacy-unsigned` / `bad-format` / `bad-version` / `bad-state` / `bad-tag-format` /
  /// `key-missing` / `bad-tag` / `verify-unavailable` / `key-query-unavailable` 等。
  final String? reason;

  /// firstRun / valid 为可信；invalid / unavailable 不可信。
  bool get isTrusted =>
      kind == TamperStateKind.firstRun || kind == TamperStateKind.valid;
}

/// 篡改状态存储契约（Step 3）。
///
/// - [load]：判定状态可信等级，**绝不抛异常**；无效/不可用不覆盖文件。
/// - [save]：签名并持久化；成功 true，失败 false（不抛；失败时旧文件保持不变）。
/// - [invalidate]：清零落盘失败时的安全失效（File：删状态文件与 `.tmp`，不删 Keystore 别名）。
abstract class TamperStore {
  Future<TamperLoad> load();

  Future<bool> save(TamperState state);

  Future<bool> invalidate();
}

/// 内存 store：纯逻辑单测 / 桌面测试宿主 / `runIntegrityCheck` 注入使用。
/// `load()` 恒为可信（valid），`save/invalidate` 恒成功，不持久化。
class InMemoryTamperStore implements TamperStore {
  InMemoryTamperStore([TamperState? initial])
    : _state = (initial ?? TamperState()).copy();

  TamperState _state;

  @override
  Future<TamperLoad> load() async => TamperLoad(_state.copy());

  @override
  Future<bool> save(TamperState state) async {
    _state = state.copy();
    return true;
  }

  @override
  Future<bool> invalidate() async {
    _state = TamperState();
    return true;
  }
}

class TamperDecision {
  const TamperDecision(
    this.action, {
    this.signature,
    this.strikes = 0,
    this.stateKind = TamperStateKind.valid,
    this.stateReason,
    this.persistFailed = false,
  });

  final TamperAction action;
  final String? signature;
  final int strikes;

  /// 本次载入的可信等级：invalid/unavailable → 运行时展示降级横幅、不写入状态。
  final TamperStateKind stateKind;

  /// 本次载入的原因码（机器可读，仅进日志）。
  final String? stateReason;

  /// 本次必须的落盘是否失败（确凿销毁、环境提示计数、干净启动清零）。
  final bool persistFailed;

  bool get stateTrusted =>
      stateKind == TamperStateKind.firstRun ||
      stateKind == TamperStateKind.valid;
}

class TamperStrike {
  TamperStrike(this._store);

  final TamperStore _store;

  /// 在冷启动时用本次采集到的命中列表调用一次。
  Future<TamperDecision> evaluate(List<TamperHit> hits) async {
    final TamperLoad load = await _store.load();
    final bool trusted = load.isTrusted;
    // invalid/unavailable：原始字段（含伪造的 destroyed=true）全部丢弃。
    final TamperState state = trusted ? load.state : TamperState();
    final TamperStateKind kind = load.kind;

    // 0) 可信的 destroyed 闩锁：沿用既有语义，每次冷启动重试销毁；不写状态。
    if (trusted && state.destroyed) {
      return TamperDecision(
        TamperAction.destroy,
        signature: 'already-destroyed',
        stateKind: kind,
        stateReason: load.reason,
      );
    }

    // 1) 确凿类：单次即销毁。证据来自 APK 校验，与状态文件无关：
    //    - 可信状态：写 destroyed=true（失败仅标记 persistFailed，仍销毁）；
    //    - invalid/unavailable：不保存（不洗白、不覆盖被改文件），仍立即销毁。
    final List<TamperHit> conclusive = hits
        .where((h) => h.cls == TamperClass.conclusive)
        .toList();
    if (conclusive.isNotEmpty) {
      bool failed = false;
      if (trusted) {
        state.destroyed = true;
        failed = !await _safeSave(state);
      }
      return TamperDecision(
        TamperAction.destroy,
        signature: conclusive.first.signature,
        strikes: 1,
        stateKind: kind,
        stateReason: load.reason,
        persistFailed: failed,
      );
    }

    // 2) 环境类：排序去重后拼接为组合签名（顺序无关）。
    final List<String> sigs =
        hits
            .where((h) => h.cls == TamperClass.environmental)
            .map((h) => h.signature)
            .toSet()
            .toList()
          ..sort();
    final String signature = sigs.join('+');

    // 2a) 无效/不可用：不销毁、不保存、不计次数；环境命中只随降级告警一起报告。
    if (!trusted) {
      return sigs.isEmpty
          ? TamperDecision(
              TamperAction.none,
              stateKind: kind,
              stateReason: load.reason,
            )
          : TamperDecision(
              TamperAction.warn,
              signature: signature,
              strikes: 1,
              stateKind: kind,
              stateReason: load.reason,
            );
    }

    // 2b) 可信状态 + 干净启动：清除环境记录。
    if (sigs.isEmpty) {
      if (state.lastEnvSignature != null || state.envStrikes != 0) {
        state
          ..lastEnvSignature = null
          ..envStrikes = 0;
        if (!await _safeSave(state)) {
          // 清零落盘失败：旧 strikes=1 若留在盘上，下一次环境命中会被误算成“连续第二次”。
          // 安全失效（删文件，不删别名）→ 下次 invalid → 环境提示计数暂停并告警。
          await _safeInvalidate();
          return TamperDecision(
            TamperAction.none,
            stateKind: kind,
            stateReason: 'clear-persist-failed',
            persistFailed: true,
          );
        }
      }
      return TamperDecision(
        TamperAction.none,
        stateKind: kind,
        stateReason: load.reason,
      );
    }

    // envStrikes 仅用于提醒分级：1=首次，2=多次（封顶 2，与状态封装校验一致）。
    final int strikes = state.lastEnvSignature == signature
        ? (state.envStrikes >= 2 ? 2 : state.envStrikes + 1)
        : 1;
    state
      ..lastEnvSignature = signature
      ..envStrikes = strikes;

    // 环境类只告警。即使连续多次命中（strikes 任意大）也绝不销毁、不写 destroyed 闩锁。
    // 确凿类（APK 完整性/证书）已在第 1 步独立处理，不受这里影响。
    final bool ok = await _safeSave(state);
    return TamperDecision(
      TamperAction.warn,
      signature: signature,
      strikes: strikes,
      stateKind: kind,
      stateReason: load.reason,
      persistFailed: !ok,
    );
  }

  /// `save` 契约是不抛；这里再兜一层（脚本化 fake store 抛异常也不得中断销毁决策）。
  Future<bool> _safeSave(TamperState state) async {
    try {
      return await _store.save(state);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _safeInvalidate() async {
    try {
      return await _store.invalidate();
    } catch (_) {
      return false;
    }
  }
}
