#!/usr/bin/env bash
# CipherShield 发布 APK 封闭构建循环（Step 1 完整性闭环，docs/02 §7.8）：
#
#   for round in 1..MAX_ROUNDS:
#     flutter build apk --release（三 ABI）
#     round >= 2 时：gen-integrity.py verify <APK>
#        通过 → 稳定，break（最终 APK 内嵌清单 == 源清单 == 校验通过的清单）
#        失败 → WARN（打印漂移条目）→ 继续 generate
#     gen-integrity.py generate --from-apk <APK>   # 从本轮 APK 最终字节重算全量清单并重签
#   MAX 轮内不稳定 → 非零退出，禁止发布
#
#   稳定后：
#     1) 核对生成的 release BuildConfig.java：INTEGRITY_STRICT=true 且 pin == tools/release-cert.sha256
#     2) gen-integrity.py verify <APK>（最终再验一次）
#     3) check-release-apk.sh <APK>（权限/备份/非 debuggable/清单 v3 全量/证书钉扎/单签名器/v2-v3）
#     4) 打印 APK 大小/SHA-256、证书 SHA-256、稳定轮次
#
# 为什么必须走本脚本（而不是裸 `flutter build apk --release`）：
#   key.properties 存在时 release 恒为严格模式（INTEGRITY_STRICT=true），清单覆盖 dex/manifest/arsc
#   等全部条目；裸构建不会刷新清单，陈旧清单在真实库上会按确凿类触发销毁。发布只允许本脚本/ `build-apk.sh --release`。
#
# 用法:
#   bash tools/build-apk.sh --release        # 推荐入口（debug 选项仍走 build-apk.sh）
#   bash tools/build-release-apk.sh          # 直接调用
# 环境变量（全部可选；脚本不含任何本机绝对路径）:
#   FLUTTER_BIN                 Flutter 可执行文件。默认从 PATH 探测 flutter；
#                               PATH 无 flutter 时用本变量兜底；都没有则报错提示
#   FLUTTER_STORAGE_BASE_URL    Flutter 引擎/依赖下载源或本地 Maven 仓库（离线/弱网可先跑
#                               tools/prepare-flutter-m2.sh）；默认不设置（走官方默认源）
#   CBX_INTEGRITY_KEY           完整性清单 RSA 私钥 PEM 路径（维护者发布密钥，注入方式见
#                               tools/gen-integrity.py；不设则退回默认开发密钥并打印 WARNING）
#   CBX_INTEGRITY_MAX_ROUNDS    最多构建轮数（默认 4，最小 2；仅 CI/调试调大，不要靠无限重试掩盖系统性漂移）
#   CBX_EXPECTED_CERT_FILE      期望发布证书文件（默认 tools/release-cert.sha256；仅负向测试/轮换演练）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# FLUTTER_BIN 解析：默认从 PATH 探测 flutter；失败再看 FLUTTER_BIN 环境变量；都无则报错提示。
if command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
elif [ -n "${FLUTTER_BIN:-}" ]; then
  FLUTTER="$FLUTTER_BIN"
else
  echo "ERROR: 未找到 flutter：请把 Flutter SDK 的 bin 目录加入 PATH，或设置 FLUTTER_BIN 指向 flutter 可执行文件" >&2
  exit 1
fi
# FLUTTER_STORAGE_BASE_URL 默认不设置（开源构建走 Flutter 官方默认源；本地镜像/弱网环境自行 export）。
# 统一 Python 日志为 UTF-8（Windows 重定向/CI 日志下中文不按 cp936 混编码）
export PYTHONUTF8=1
export PYTHONIOENCODING=utf-8
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy 2>/dev/null || true

APK="$ROOT/app/build/app/outputs/flutter-apk/app-release.apk"
TARGET="android-arm,android-arm64,android-x64"
EXPECTED_FILE="${CBX_EXPECTED_CERT_FILE:-$ROOT/tools/release-cert.sha256}"

# ---- 参数/环境预检（尽量在开始耗时构建前失败）----
MAX_ROUNDS="${CBX_INTEGRITY_MAX_ROUNDS:-4}"
case "$MAX_ROUNDS" in
  ''|*[!0-9]*)
    echo "ERROR: CBX_INTEGRITY_MAX_ROUNDS 必须为整数（当前: '$MAX_ROUNDS'）" >&2; exit 2 ;;
esac
if [ "$MAX_ROUNDS" -lt 2 ]; then
  echo "ERROR: CBX_INTEGRITY_MAX_ROUNDS 最小为 2（至少需要“构建→generate→再构建→verify”；当前: $MAX_ROUNDS）" >&2; exit 2
fi

PY=""
for c in python python3 "py -3"; do
  if command -v ${c%% *} >/dev/null 2>&1 && $c -c "import Crypto" >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -z "$PY" ]; then
  echo "ERROR: 需要带 pycryptodome 的 Python（pip install pycryptodome）；发布封闭循环无法生成/校验清单" >&2; exit 1
fi
echo "python: $PY"

# 版本号单一来源：pubspec → version.g.dart（「关于」页显示与降级检测常量）
"$PY" "$(dirname "$0")/gen-version.py"

if [ ! -f "$EXPECTED_FILE" ]; then
  echo "ERROR: 期望发布证书文件不存在: $EXPECTED_FILE（默认应为 tools/release-cert.sha256）" >&2; exit 1
fi
EXPECTED="$(sed -e 's/#.*$//' "$EXPECTED_FILE" | tr -d '[:space:]' | tr 'A-F' 'a-f')"
if ! printf '%s' "$EXPECTED" | grep -Eq '^[0-9a-f]{64}$'; then
  echo "ERROR: 期望发布证书文件格式错误（需要恰好 64 位 hex）: $EXPECTED_FILE" >&2; exit 1
fi
echo "expected release cert sha256: $EXPECTED"
echo "integrity max rounds: $MAX_ROUNDS"

# 生成 release BuildConfig.java 的查找：AGP 输出到 app/build/app/generated/source/buildConfig/release/...
find_release_buildconfig() {
  local f
  f="$(find "$ROOT/app/build" -type f -path '*buildConfig/release*com/ciphershield/app/BuildConfig.java' 2>/dev/null | head -1 || true)"
  if [ -z "$f" ]; then
    f="$(find "$ROOT/app/build" -type f -path '*release*' -path '*com/ciphershield/app/BuildConfig.java' 2>/dev/null | head -1 || true)"
  fi
  printf '%s' "$f"
}

STABLE=0
ROUND=0
VERIFY_OUT=""
for ROUND in $(seq 1 "$MAX_ROUNDS"); do
  echo
  echo "==> [$ROUND/$MAX_ROUNDS] flutter build apk --release --target-platform $TARGET"
  # 中间轮次允许清单暂时陈旧（本脚本紧接着 generate --from-apk 再重建并自行 verify）；
  # 裸 `flutter build apk --release` 不设此开关，Gradle 收尾校验不通过会直接让构建失败。
  (cd "$ROOT/app" && ORG_GRADLE_PROJECT_CBX_ALLOW_STALE_INTEGRITY=1 "$FLUTTER" build apk --release --target-platform "$TARGET")
  if [ ! -f "$APK" ]; then
    echo "FAIL: 构建完成但 APK 不存在: $APK" >&2
    exit 1
  fi
  echo "==> [$ROUND/$MAX_ROUNDS] APK: $(wc -c < "$APK" | tr -d ' ') 字节"

  if [ "$ROUND" -ge 2 ]; then
    # 对上一轮 generate 的清单做独立校验：通过 = 本轮 APK 与上一轮清单逐条字节一致（稳定）
    if VERIFY_OUT="$($PY "$ROOT/tools/gen-integrity.py" verify "$APK" 2>&1)"; then
      STABLE=1
      echo "PASS: integrity stable at round $ROUND/$MAX_ROUNDS"
      break
    else
      echo "WARN: 第 $ROUND 轮 APK 与上一轮清单不一致（哈希/大小漂移或未列/缺失条目）→ 重新生成清单后再构建"
      printf '%s\n' "$VERIFY_OUT" | sed -n '1,40p'
    fi
  fi

  echo "==> [$ROUND/$MAX_ROUNDS] generate --from-apk（从本轮 APK 最终字节重算全量清单并重签）"
  if ! $PY "$ROOT/tools/gen-integrity.py" generate --from-apk "$APK"; then
    echo "FAIL: generate --from-apk 失败，停止发布" >&2
    exit 1
  fi
done

if [ "$STABLE" -ne 1 ]; then
  echo
  echo "FAIL: $MAX_ROUNDS 轮内仍不稳定（最后一轮 APK 与上一轮清单不一致），禁止发布。"
  echo "      排查 verify 报出的漂移条目（如工具链时间戳/路径/缓存）；不要手工改清单或绕过门禁。"
  if [ -n "$VERIFY_OUT" ]; then printf '%s\n' "$VERIFY_OUT" | sed -n '1,40p'; fi
  exit 1
fi

echo
echo "==> 核对 release BuildConfig：INTEGRITY_STRICT=true 且 INTEGRITY_CERT_SHA256 == 期望发布证书"
BC_FILE="$(find_release_buildconfig)"
if [ -z "$BC_FILE" ] || [ ! -f "$BC_FILE" ]; then
  echo "FAIL: 未找到 release 变体的 BuildConfig.java（查找 $ROOT/app/build 下 *buildConfig/release*com/ciphershield/app/BuildConfig.java）" >&2
  exit 1
fi
echo "BuildConfig: $BC_FILE"
if ! grep -q 'INTEGRITY_STRICT = true;' "$BC_FILE"; then
  echo "FAIL: BuildConfig.INTEGRITY_STRICT 不是 true（release + 存在 key.properties 时必须为严格模式；检查 key.properties/发布签名配置）" >&2
  grep -n 'INTEGRITY_' "$BC_FILE" || true
  exit 1
fi
if ! grep -q "INTEGRITY_CERT_SHA256 = \"$EXPECTED\";" "$BC_FILE"; then
  echo "FAIL: BuildConfig.INTEGRITY_CERT_SHA256 与期望发布证书不一致（key.properties 指向的 keystore 不是期望发布 key，或尚未评审更新 tools/release-cert.sha256）" >&2
  echo "  expected=$EXPECTED (from $EXPECTED_FILE)" >&2
  grep -n 'INTEGRITY_CERT_SHA256' "$BC_FILE" >&2 || true
  exit 1
fi
echo "PASS: BuildConfig 注入核对通过（INTEGRITY_STRICT=true；pin == expected release cert）"

echo
echo "==> 最终 verify"
if ! $PY "$ROOT/tools/gen-integrity.py" verify "$APK"; then
  echo "FAIL: 最终 gen-integrity.py verify 未通过" >&2; exit 1
fi

echo
echo "==> release gate（check-release-apk.sh）"
if ! bash "$ROOT/tools/check-release-apk.sh" "$APK"; then
  echo "FAIL: check-release-apk.sh 门禁未通过，禁止发布" >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  APK_SHA="$(sha256sum "$APK" | awk '{print $1}')"
else
  APK_SHA="$(shasum -a 256 "$APK" | awk '{print $1}')"
fi
APK_SIZE="$(wc -c < "$APK" | tr -d ' ')"

echo
echo "PASS: release APK 封闭循环完成（verify + gate 全通过，允许发布）"
echo "  stable round : $ROUND/$MAX_ROUNDS"
echo "  APK          : $APK"
echo "  APK size     : $APK_SIZE bytes"
echo "  APK sha256   : $APK_SHA"
echo "  cert sha256  : $EXPECTED"
echo "  BuildConfig  : $BC_FILE"
echo "  rounds       : $ROUND"
