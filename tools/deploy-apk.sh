#!/usr/bin/env bash
# 密盾 CipherShield 发布脚本（M6）：
#   1) 复制 release APK 到 dist/，生成带版本号文件、latest 与 SHA-256 清单
#   2) 生成 dist/download/index.html 静态下载页（无外部资源、无网络请求）
#   3) 可选：设置 CIPHERSHIELD_CDN_DIR=/path 时，把 dist 产物同步到该目录（或 rclone remote:path）
#
# 用法:
#   tools/deploy-apk.sh [app-release.apk] [version]
# 先决条件: 已运行 tools/build-apk.sh --release（封闭循环：构建 → generate --from-apk → 构建 → verify/gate）。
#           复制前本脚本会再次执行 check-release-apk.sh 门禁（证书钉扎/单签名器/v2-v3/清单 v3 全量/非 debuggable），
#           未通过则拒绝部署（不使用裸 `flutter build apk --release` 的产物）。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="${1:-$ROOT/app/build/app/outputs/flutter-apk/app-release.apk}"
VERSION="${2:-$(sed -n 's/^version: *//p' "$ROOT/app/pubspec.yaml" | tr -d '\r' | head -1)}"
if [ -z "$VERSION" ]; then VERSION="1.0.0+1"; fi
SAFE_VERSION="${VERSION//+/_}"
if [ ! -f "$APK" ]; then echo "ERROR: APK not found: $APK" >&2; exit 1; fi
echo "==> release gate before deploy（check-release-apk.sh）"
if ! bash "$ROOT/tools/check-release-apk.sh" "$APK"; then
  echo "ERROR: release gate 未通过，禁止部署: $APK" >&2
  exit 1
fi
cd "$ROOT"
mkdir -p dist/download
cp "$APK" "dist/ciphershield-v${SAFE_VERSION}-release.apk"
cp "$APK" "dist/ciphershield-latest.apk"
if command -v sha256sum >/dev/null 2>&1; then
  SUM="$(sha256sum dist/ciphershield-latest.apk | awk '{print $1}')"
else
  SUM="$(shasum -a 256 dist/ciphershield-latest.apk | awk '{print $1}')"
fi
printf '%s  ciphershield-latest.apk\n' "$SUM" > dist/ciphershield-latest.apk.sha256
printf '%s\n' "$SUM" > dist/ciphershield-latest.apk.sha256.txt
PY="python"
if ! "$PY" --version >/dev/null 2>&1; then PY="python3"; fi
"$PY" "$ROOT/tools/gen-download-page.py" --version "$VERSION" --sha256 "$SUM" --out "$ROOT/dist/download/index.html"
echo "deployed: dist/ciphershield-latest.apk ($VERSION)"
echo "sha256:  $SUM"
if [ -n "${CIPHERSHIELD_CDN_DIR:-}" ]; then
  mkdir -p "$CIPHERSHIELD_CDN_DIR"
  cp -r dist/* "$CIPHERSHIELD_CDN_DIR"/
  echo "copied dist/* -> $CIPHERSHIELD_CDN_DIR"
fi
