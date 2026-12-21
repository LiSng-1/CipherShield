#!/usr/bin/env bash
# Release APK 安全卡点（CI / 发布用，docs/02 §7.8）：
#   1) 合并后的 Manifest 不得含 ACCESS_NETWORK_STATE；INTERNET 仅用于 127.0.0.1 本机回环（允许且记录）
#   2) allowBackup=false、usesCleartextTraffic 声明；不得为 application-debuggable
#   3) assets/integrity.json + assets/integrity.pub 必须已打包，并经 gen-integrity.py verify
#      （清单 v3 / CBXI3 / coverage=all：信任根 RSA 公钥验签 + APK 内嵌公钥一致 + 逐条 SHA-256/大小
#      + 未列条目 fail-closed + 必需类别 classes*.dex/AndroidManifest.xml/resources.arsc 审计）
#   4) apksigner verify：APK Signature Scheme v2/v3 至少一种通过（--min-sdk-version 26）
#   5) 签名证书钉扎：恰好 1 个签名器，且实际签名证书 SHA-256 == 期望文件（默认 tools/release-cert.sha256；
#      可用 CBX_EXPECTED_CERT_FILE 指向副本做负向测试/轮换演练）
#
# 缺工具即失败（不再静默跳过）：Python + pycryptodome、aapt/aapt2、apksigner/java 任一不可用 → FAIL。
# 用法: tools/check-release-apk.sh path/to/app-release.apk
set -euo pipefail
if [ "$#" -lt 1 ] || [ -z "$1" ]; then echo "usage: check-release-apk.sh <apk>" >&2; exit 2; fi
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APK="$1"
if [ ! -f "$APK" ]; then echo "ERROR: APK not found: $APK"; exit 1; fi
CERT_FILE="${CBX_EXPECTED_CERT_FILE:-$SCRIPT_DIR/release-cert.sha256}"

FAIL=0

# ---- 期望发布证书指纹（公开信息；与 apksigner --print-certs 的 certificate SHA-256 digest 同一定义）----
# 文件：去注释/空白后必须恰好是 64 位 hex；缺失/格式错 → FAIL（不跳过证书校验）。
EXPECTED=""
if [ ! -f "$CERT_FILE" ]; then
  echo "FAIL: 期望证书文件不存在: $CERT_FILE（默认应为 tools/release-cert.sha256；CBX_EXPECTED_CERT_FILE 仅用于负向测试/轮换演练）"
  FAIL=1
else
  EXPECTED="$(sed -e 's/#.*$//' "$CERT_FILE" | tr -d '[:space:]' | tr 'A-F' 'a-f')"
  if ! printf '%s' "$EXPECTED" | grep -Eq '^[0-9a-f]{64}$'; then
    echo "FAIL: 期望证书文件格式错误（需要恰好 64 位 hex）: $CERT_FILE"
    EXPECTED=""
    FAIL=1
  fi
fi

# Android SDK 探测：ANDROID_SDK_ROOT → ANDROID_HOME → 平台默认安装位置（变量展开，不写死用户名）。
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [ -z "$SDK" ]; then
  for d in "${LOCALAPPDATA:-}/Android/Sdk" "$HOME/AppData/Local/Android/Sdk" \
           "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
    if [ -d "$d" ]; then SDK="$d"; break; fi
  done
fi
BT=""
if [ -n "$SDK" ] && [ -d "$SDK/build-tools" ]; then
  BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1)" || BT=""
fi
if [ -z "$BT" ] || [ ! -d "$BT" ]; then
  echo "ERROR: Android build-tools not found under SDK=${SDK:-<unset>} (set ANDROID_SDK_ROOT or ANDROID_HOME)"; exit 1
fi
AAPT="$BT/aapt2"
if [ ! -x "$AAPT" ]; then AAPT="$BT/aapt"; fi
if [ ! -x "$AAPT" ]; then echo "ERROR: aapt/aapt2 not found under $BT"; exit 1; fi
# aapt2 没有 `list` 子命令；列 ZIP 条目用经典 aapt（dump 用哪个都可以）。
AAPT_LIST="$BT/aapt"
if [ ! -x "$AAPT_LIST" ]; then AAPT_LIST="$AAPT"; fi

BADGING="$("$AAPT" dump badging "$APK" 2>/dev/null)" || BADGING=""
if echo "$BADGING" | grep -qE "android.permission.ACCESS_NETWORK_STATE"; then
  echo "FAIL: ACCESS_NETWORK_STATE permission present"; FAIL=1
else
  echo "PASS: no ACCESS_NETWORK_STATE permission"
fi
if echo "$BADGING" | grep -qE "android.permission.INTERNET"; then
  echo "PASS: INTERNET declared (仅本机 127.0.0.1 loopback；应用无外网请求)"
else
  echo "WARN: INTERNET not declared（视频 loopback 播放将不可用）"
fi
echo "$BADGING" | grep -E "^package:|^application-label:|^sdkVersion:|^targetSdkVersion:" || true

# release 包不得可调试（debuggable=true 会允许 run-as / JDWP 附加，绕过大部分运行时保护）
if grep -q "application-debuggable" <<<"$BADGING"; then
  echo "FAIL: application-debuggable present（release 包必须 debuggable=false）"; FAIL=1
else
  echo "PASS: not debuggable (no application-debuggable in badging)"
fi

XML="$("$AAPT" dump xmltree "$APK" --file AndroidManifest.xml 2>/dev/null)" || XML=""
if grep -q "allowBackup.*false\|allowBackup.*0x0" <<<"$XML"; then
  echo "PASS: allowBackup=false"
else
  echo "FAIL: allowBackup not explicitly false (check merged manifest)"; FAIL=1
fi
if grep -q "usesCleartextTraffic" <<<"$XML"; then echo "PASS: usesCleartextTraffic declared"; fi
# integrity.json + integrity.pub 在 Android assets/（构建期 tools/gen-integrity.py generate --from-apk 生成）
if "$AAPT_LIST" list "$APK" 2>/dev/null | grep -qx "assets/integrity.json"; then
  echo "PASS: integrity.json bundled"
else
  echo "FAIL: integrity.json missing (先跑: python tools/gen-integrity.py generate --from-apk <apk> 再构建)"; FAIL=1
fi
if "$AAPT_LIST" list "$APK" 2>/dev/null | grep -qx "assets/integrity.pub"; then
  echo "PASS: integrity.pub bundled"
else
  echo "FAIL: integrity.pub missing (RSA 验签公钥必须随包；先跑: python tools/gen-integrity.py generate --from-apk <apk> 再构建)"; FAIL=1
fi

# ---- 逐条哈希 + RSA 公钥验签 + 覆盖审计（需要带 pycryptodome 的 Python；缺失即 FAIL，不再跳过）----
# 统一 UTF-8 输出：避免 Windows 下重定向时 gen-integrity.py 的中文日志按 cp936 输出而与脚本日志混编码
export PYTHONUTF8=1
export PYTHONIOENCODING=utf-8
PY=""
for c in python python3 "py -3"; do
  if command -v ${c%% *} >/dev/null 2>&1 && $c -c "import Crypto" >/dev/null 2>&1; then PY="$c"; break; fi
done
if [ -n "$PY" ]; then
  echo "python: $PY"
  if $PY "$SCRIPT_DIR/gen-integrity.py" verify "$APK"; then
    echo "PASS: integrity verify"
  else
    echo "FAIL: integrity verify"; FAIL=1
  fi
else
  echo "FAIL: python/pycryptodome 不可用，无法执行 integrity 校验（需要带 pycryptodome 的 Python；pip install pycryptodome）"; FAIL=1
fi

# ---- APK Signature Scheme v2/v3 + 证书指纹钉扎（apksigner）----
# Git Bash 下 build-tools 里只有 apksigner.bat，不能直接 exec：
# 优先原生 apksigner（Linux/macOS），否则用 java -jar lib/apksigner.jar，最后才尝试 cmd.exe 调 .bat。
APKSIGNER_LABEL=""
if [ -x "$BT/apksigner" ]; then
  APKSIGNER_LABEL="$BT/apksigner"
elif [ -f "$BT/lib/apksigner.jar" ] && command -v java >/dev/null 2>&1; then
  APKSIGNER_LABEL="java -jar $BT/lib/apksigner.jar"
elif [ -f "$BT/apksigner.bat" ] && command -v cmd.exe >/dev/null 2>&1; then
  APKSIGNER_LABEL="$BT/apksigner.bat (via cmd.exe)"
fi

apksigner_verify() {
  if [ -x "$BT/apksigner" ]; then
    "$BT/apksigner" verify --min-sdk-version 26 --verbose --print-certs "$APK"
  elif [ -f "$BT/lib/apksigner.jar" ] && command -v java >/dev/null 2>&1; then
    java -jar "$BT/lib/apksigner.jar" verify --min-sdk-version 26 --verbose --print-certs "$APK"
  elif [ -f "$BT/apksigner.bat" ] && command -v cmd.exe >/dev/null 2>&1; then
    local bat_win
    bat_win="$(cygpath -w "$BT/apksigner.bat" 2>/dev/null)" || bat_win="$BT/apksigner.bat"
    cmd.exe //c "$bat_win" verify --min-sdk-version 26 --verbose --print-certs "$APK"
  else
    return 127
  fi
}

if [ -z "$APKSIGNER_LABEL" ]; then
  echo "FAIL: apksigner 不可用（需要 $BT/apksigner、$BT/lib/apksigner.jar + java 或 $BT/apksigner.bat + cmd.exe）；APK Signature Scheme v2/v3 与证书钉扎无法校验"
  FAIL=1
else
  echo "apksigner: $APKSIGNER_LABEL"
  if AS_OUT="$(apksigner_verify 2>&1)"; then
    AS_RC=0
  else
    AS_RC=$?
  fi
  printf '%s\n' "$AS_OUT" | sed -n '1,60p'
  if [ "$AS_RC" -ne 0 ]; then
    echo "FAIL: apksigner verify failed (exit $AS_RC)"; FAIL=1
  else
    SCHEME=""
    if printf '%s\n' "$AS_OUT" | grep -Eq 'Verified using v2 scheme \(APK Signature Scheme v2\): true'; then SCHEME="v2"; fi
    if printf '%s\n' "$AS_OUT" | grep -Eq 'Verified using v3 scheme \(APK Signature Scheme v3\): true'; then
      if [ -n "$SCHEME" ]; then SCHEME="$SCHEME+v3"; else SCHEME="v3"; fi
    fi
    if [ -n "$SCHEME" ]; then
      echo "PASS: APK Signature Scheme verified ($SCHEME, min-sdk 26)"
    else
      echo "FAIL: no APK Signature Scheme v2/v3 verified (仅 v1 或未签名不合格)"; FAIL=1
    fi

    # 证书钉扎：恰好 1 个签名器、恰好 1 行证书 SHA-256、且等于期望指纹。
    # 全部用已捕获的 $AS_OUT 解析（here-string / printf），避免 pipefail 下 grep -q 的 SIGPIPE 误判。
    SIGNER_NUM="$(printf '%s\n' "$AS_OUT" | sed -n 's/^Number of signers: \([0-9][0-9]*\)$/\1/p' | head -1 || true)"
    CERT_LINES="$(printf '%s\n' "$AS_OUT" | grep -E '^Signer #[0-9]+ certificate SHA-256 digest: [0-9a-fA-F]{64}$' || true)"
    CERT_COUNT="$(printf '%s\n' "$CERT_LINES" | grep -c . || true)"
    ACTUAL="$(printf '%s\n' "$CERT_LINES" | sed -n 's/^Signer #[0-9][0-9]* certificate SHA-256 digest: //p' | head -1 | tr 'A-F' 'a-f' || true)"
    if [ "$SIGNER_NUM" = "1" ] && [ "$CERT_COUNT" = "1" ]; then
      if [ -n "$EXPECTED" ] && [ "$ACTUAL" = "$EXPECTED" ]; then
        echo "PASS: APK signer certificate SHA-256 matches expected ($EXPECTED)"
      else
        echo "FAIL: 证书指纹不符: actual=${ACTUAL:-<none>} expected=${EXPECTED:-<missing-or-invalid>} (expected file: $CERT_FILE)"
        FAIL=1
      fi
    else
      echo "FAIL: 签名器数量异常: Number of signers=${SIGNER_NUM:-<missing>}, certificate SHA-256 lines=${CERT_COUNT}（要求恰好 1 个签名器、1 行证书指纹；多签名器/轮换历史一律不接受）"
      echo "  actual=${ACTUAL:-<none>} expected=${EXPECTED:-<missing-or-invalid>} (expected file: $CERT_FILE)"
      FAIL=1
    fi
  fi
fi
exit $FAIL
