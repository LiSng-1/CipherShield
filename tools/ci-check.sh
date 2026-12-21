#!/usr/bin/env bash
# CI / 发布前一键门禁（本地与 CI 通用）。分两层：
#
# 【--quick】PR/CI 快速层（不需要任何密钥、不做 release 封闭构建）：
#   1) flutter analyze（0 issue）
#   2) flutter test（全量）
#   3) cargo test（Rust 内核，宿主）
#   4) 完整性工具自测（python tools/test_gen_integrity.py，v3 全量覆盖闭环）
#
# 【默认（全量）】= 快速层 + release 封闭循环：
#   5) tools/build-apk.sh --release → tools/build-release-apk.sh
#      （构建 → generate --from-apk → 再构建 → verify；漂移自动再 generate/构建，默认最多 4 轮，最小 2）
#   6) 上述循环内置收尾门禁：BuildConfig 核对（INTEGRITY_STRICT=true 且 pin == tools/release-cert.sha256）
#      + 最终 verify + check-release-apk.sh（无 ACCESS_NETWORK_STATE / INTERNET 仅本机回环 / allowBackup=false /
#      非 debuggable / 清单 v3 全量覆盖 + RSA 验签 / 单签名器证书钉扎 / apksigner v2-v3）
#
# 全量层进入 release 循环前检测发布密钥可得性：
#   - Android 签名配置: app/android/key.properties（模板见 app/android/key.properties.example）
#   - 完整性私钥:      环境变量 CBX_INTEGRITY_KEY 指向的 PEM，或默认 tools/keys/integrity-dev-private.pem
# 任一不可得 → 打印 SKIP 指引并跳过 release 循环（快速层 4 项仍执行）；CI 无密钥时请直接用 --quick。
#
# 用法（仓库根目录）:
#   bash tools/ci-check.sh            # 全量（发布前自检）
#   bash tools/ci-check.sh --quick    # 快速层（PR/CI，无密钥）
# 环境变量:
#   FLUTTER_BIN        Flutter 可执行文件。默认从 PATH 探测 flutter（PATH 无 flutter 时用本变量兜底）
#   CARGO_TARGET_DIR   Rust 构建产物目录，交由 cargo 默认行为（脚本不预设默认值）
#   CBX_INTEGRITY_KEY  完整性清单 RSA 私钥 PEM 路径（发布用维护者密钥；见 tools/gen-integrity.py）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# FLUTTER_BIN 解析：默认从 PATH 探测 flutter；失败再看 FLUTTER_BIN 环境变量；都无则报错提示。
if command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
elif [ -n "${FLUTTER_BIN:-}" ]; then
  FLUTTER="$FLUTTER_BIN"
else
  echo "ERROR: 未找到 flutter：请把 Flutter SDK 的 bin 目录加入 PATH，或设置 FLUTTER_BIN 指向 flutter 可执行文件" >&2
  exit 1
fi

MODE="full"
for arg in "$@"; do
  case "$arg" in
    --quick) MODE="quick" ;;
    *) echo "ERROR: unknown option '$arg'（支持: --quick）"; exit 2 ;;
  esac
done

# 自动探测带 pycryptodome 的 Python（python / python3 / py -3）
PY=""
for c in python python3 "py -3"; do
  if command -v ${c%% *} >/dev/null 2>&1 && $c -c "import Crypto" >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -z "$PY" ]; then echo "ERROR: 需要带 pycryptodome 的 Python（pip install pycryptodome）" >&2; exit 1; fi
echo "python: $PY"

echo "==> version.g.dart 一致性（pubspec 唯一来源）"
"$PY" tools/gen-version.py --check

echo "==> flutter analyze"
(cd app && "$FLUTTER" analyze --no-pub)

echo "==> flutter test"
(cd app && "$FLUTTER" test --no-pub)

echo "==> cargo test"
if command -v cargo >/dev/null 2>&1; then
  # CARGO_TARGET_DIR 交由 cargo 默认行为（脚本不预设默认值；需要时由调用者 export）
  for m in rust/cbx_core/Cargo.toml rust/cbx_recover/Cargo.toml; do
    if [ -f "$ROOT/$m" ]; then
      echo "-- cargo test --manifest-path $m"
      cargo test --manifest-path "$ROOT/$m"
    fi
  done
else
  echo "WARN: cargo 不在 PATH，跳过 Rust 测试" >&2
fi

echo "==> gen-integrity self test"
$PY tools/test_gen_integrity.py

if [ "$MODE" = "quick" ]; then
  echo
  echo "CI gate PASS（--quick：不含 release 封闭构建）"
  exit 0
fi

# ---- 全量层：进 release 封闭循环前检测发布密钥可得性（不可得则 SKIP 并给指引）----
MISSING=0
if [ ! -f "$ROOT/app/android/key.properties" ]; then
  echo "SKIP-REASON: 缺少 app/android/key.properties（Android 发布签名配置）"
  MISSING=1
fi
if [ -z "${CBX_INTEGRITY_KEY:-}" ] && [ ! -f "$ROOT/tools/keys/integrity-dev-private.pem" ]; then
  echo "SKIP-REASON: 完整性私钥不可得（未设置 CBX_INTEGRITY_KEY，且默认开发密钥 tools/keys/integrity-dev-private.pem 不存在）"
  MISSING=1
fi
if [ "$MISSING" -ne 0 ]; then
  cat <<'EOF'

==> SKIP: release 封闭循环已跳过（发布密钥不可得）
  发布构建需要:
    1) app/android/key.properties  —— 复制 app/android/key.properties.example 为 key.properties 并填入 keystore 配置
    2) 完整性私钥                   —— export CBX_INTEGRITY_KEY=<维护者私钥.pem>（发布必须；默认开发密钥仅限本地调试）
  CI / 无密钥环境请改用: bash tools/ci-check.sh --quick
  快速层 4 项检查（analyze / test / cargo test / gen-integrity 自测）已通过。
EOF
  echo "CI gate PASS（快速层通过；release 循环 SKIP）"
  exit 0
fi

echo "==> release closed loop（build → generate --from-apk → build → verify → BuildConfig → gate）"
# 单入口：build-apk.sh --release 委托 build-release-apk.sh；循环内已含最终 verify 与 check-release-apk.sh 门禁。
(cd app && bash ../tools/build-apk.sh --release)
APK="$ROOT/app/build/app/outputs/flutter-apk/app-release.apk"

echo "==> sha256"
if command -v sha256sum >/dev/null 2>&1; then sha256sum "$APK"; else shasum -a 256 "$APK"; fi
echo "CI gate PASS"
