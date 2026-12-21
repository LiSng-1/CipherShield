#!/usr/bin/env bash
# 交叉编译 cbx_core 到 Android 三 ABI，并把 libcbx_core.so 复制到 jniLibs。
# 用法: tools/build-rust-android.sh [ABI ...]
#   不带参数 = 三 ABI 全建（发版用）；日常调试只建当前设备的 ABI，例如：
#   tools/build-rust-android.sh arm64      # 真机/aarch64 模拟器
#   tools/build-rust-android.sh x86_64     # 常见 x86_64 模拟器
#   可选 ABI: arm64 | armv7 | x86_64 | all
# 前提: rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
#
# 环境变量（全部可选；脚本不含任何本机绝对路径）:
#   ANDROID_SDK_ROOT / ANDROID_HOME   Android SDK 位置（都不设则探测平台默认安装位置）
#   ANDROID_NDK_HOME                  NDK 位置（不设则取 SDK/ndk/27.x，回退 ndk/* 最新）
#   CARGO_TARGET_DIR                  Rust 构建产物目录（不设则用仓库内 rust/target，cargo 默认行为不外乎此）。
#                                     Windows 沙箱注意事项：若仓库所在盘只读或被 ACL 拦截，
#                                     可 export CARGO_TARGET_DIR 指向可写目录（如 %LOCALAPPDATA% 下）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MANIFEST="$ROOT/rust/cbx_core/Cargo.toml"
JNI_DIR="$ROOT/app/android/app/src/main/jniLibs"
TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/rust/target}"

# --- locate NDK ---
# Android SDK 探测：ANDROID_SDK_ROOT → ANDROID_HOME → 平台默认安装位置（变量展开，不写死用户名）。
SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [ -z "$SDK" ]; then
  for d in "${LOCALAPPDATA:-}/Android/Sdk" "$HOME/AppData/Local/Android/Sdk" \
           "$HOME/Android/Sdk" "$HOME/Library/Android/sdk"; do
    if [ -d "$d" ]; then SDK="$d"; break; fi
  done
fi
NDK="${ANDROID_NDK_HOME:-}"
if [ -z "$NDK" ]; then
  # 优先 27.x（与 build.gradle.kts 的 ndkVersion 一致）
  for d in "$SDK"/ndk/27.* "$SDK"/ndk/*; do
    if [ -d "$d" ]; then NDK="$d"; break; fi
  done
fi
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then echo "ERROR: Android NDK not found (set ANDROID_NDK_HOME)"; exit 1; fi

HOST_TAG="windows-x86_64"
case "$(uname -s)" in Linux*) HOST_TAG="linux-x86_64" ;; Darwin*) HOST_TAG="darwin-x86_64" ;; esac
BIN="$NDK/toolchains/llvm/prebuilt/$HOST_TAG/bin"
export PATH="$BIN:$PATH"
echo "NDK: $NDK"

# 注意：Windows 上 NDK 的 aarch64-linux-android26-clang 只是 .cmd 包装脚本，
# rustc/CreateProcess 无法直接执行 .cmd，因此统一用 clang.exe + --target 链接参数。
CLANG="$BIN/clang"; [ -f "$BIN/clang.exe" ] && CLANG="$BIN/clang.exe"
AR_BIN="$BIN/llvm-ar"; [ -f "$BIN/llvm-ar.exe" ] && AR_BIN="$BIN/llvm-ar.exe"

build_one() {
  local triple="$1" abi="$2" cc_target="$3"
  local upper
  upper="$(echo "$triple" | tr 'a-z-' 'A-Z_')"
  echo "==> $triple ($abi) target=$cc_target"
  env \
    "CARGO_TARGET_${upper}_LINKER=$CLANG" \
    "CARGO_TARGET_${upper}_RUSTFLAGS=-C link-arg=--target=$cc_target" \
    "CC_${triple//-/_}=$CLANG" \
    "AR_${triple//-/_}=$AR_BIN" \
    cargo build --release --target "$triple" --manifest-path "$MANIFEST" \
      --target-dir "$TARGET_DIR"
  mkdir -p "$JNI_DIR/$abi"
  cp "$TARGET_DIR/$triple/release/libcbx_core.so" "$JNI_DIR/$abi/libcbx_core.so"
}

build_abi() {
  case "$1" in
    arm64)  build_one aarch64-linux-android arm64-v8a aarch64-linux-android26 ;;
    armv7)  build_one armv7-linux-androideabi armeabi-v7a armv7a-linux-androideabi26 ;;
    x86_64) build_one x86_64-linux-android x86_64 x86_64-linux-android26 ;;
    all)    build_abi arm64; build_abi armv7; build_abi x86_64 ;;
    *) echo "ERROR: unknown ABI '$1' (use arm64 | armv7 | x86_64 | all)"; exit 1 ;;
  esac
}

if [ "$#" -eq 0 ]; then
  build_abi all
else
  for abi in "$@"; do build_abi "$abi"; done
fi

echo "OK: jniLibs ->"
ls -la "$JNI_DIR"/*/libcbx_core.so

# ---------------------------------------------------------------------------
# 构建顺序提示（APK integrity 清单 v3 全量覆盖 + 证书钉扎，docs/02 §7.8）:
#   1) tools/build-rust-android.sh                # 本脚本：3 ABI libcbx_core.so → jniLibs
#   2) bash tools/build-apk.sh --release          # 唯一发布入口（委托 build-release-apk.sh 封闭循环）：
#        flutter build apk --release → generate --from-apk <apk> → 再构建 → verify
#        → 漂移自动重试（默认最多 4 轮）→ 核对 BuildConfig pin/strict → 最终 verify → check-release-apk.sh 门禁
#   禁止裸 `flutter build apk --release` 发布：v3 清单覆盖 dex/manifest/arsc 等全量条目，
#   陈旧清单在 strict release 下会按确凿类触发销毁；清单 v3 只能由 `generate --from-apk` 生成。
