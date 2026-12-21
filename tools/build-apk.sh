#!/usr/bin/env bash
# 快速 APK 构建：默认单 ABI(arm64-v8a) debug 包，日常迭代够用、打包体积 ~1/3、
# 原生 hooks / CMake / 打包都只跑一个架构。
#
# 用法:
#   tools/build-apk.sh                # debug · 仅 arm64（日常迭代推荐）
#   tools/build-apk.sh --x86_64       # debug · 仅 x86_64（模拟器）
#   tools/build-apk.sh --all-abi      # debug · 三 ABI 完整包（模拟器/真机通用）
#   tools/build-apk.sh --release      # release · 三 ABI **封闭循环**（委托 tools/build-release-apk.sh）：
#                                     #   构建 → generate --from-apk → 再构建 → verify → BuildConfig 核对 → gate；
#                                     #   漂移自动重试（默认最多 4 轮，CBX_INTEGRITY_MAX_ROUNDS 可调，最小 2）
#                                     #   ★ 发布唯一推荐入口：裸 `flutter build apk --release` 不会刷新 v3 全量清单，
#                                     #     strict release 下陈旧清单会按确凿类触发销毁（见 docs/02 §7.8）
#
# 环境变量（全部可选；脚本不含任何本机绝对路径）:
#   FLUTTER_BIN                 Flutter 可执行文件。默认从 PATH 探测 flutter；
#                               PATH 无 flutter 时用本变量兜底；都没有则报错提示
#   FLUTTER_STORAGE_BASE_URL    Flutter 引擎/依赖下载源或本地 Maven 仓库（离线/弱网可先跑
#                               tools/prepare-flutter-m2.sh 再 export 指向其输出目录）；
#                               默认不设置（走 Flutter 官方默认源）
#   CARGO_TARGET_DIR            Rust 构建产物目录，交由 cargo 默认行为（不预设；
#                               Windows 沙箱/只读盘注意事项见 tools/build-rust-android.sh 头注释）
#
# 可选环境怪癖处理（需要时自行 export，脚本不内置任何默认值）:
#   - FLUTTER_STORAGE_BASE_URL 指向本地 maven 仓库可绕开 Google 存储下载停滞
#   - 清空代理变量（直连 + 镜像更稳，下面默认执行）
set -euo pipefail

# FLUTTER_BIN 解析：默认从 PATH 探测 flutter；失败再看 FLUTTER_BIN 环境变量；都无则报错提示。
if command -v flutter >/dev/null 2>&1; then
  FLUTTER="$(command -v flutter)"
elif [ -n "${FLUTTER_BIN:-}" ]; then
  FLUTTER="$FLUTTER_BIN"
else
  echo "ERROR: 未找到 flutter：请把 Flutter SDK 的 bin 目录加入 PATH，或设置 FLUTTER_BIN 指向 flutter 可执行文件" >&2
  exit 1
fi
MODE="debug"
TARGET="android-arm64"

for arg in "$@"; do
  case "$arg" in
    --x86_64)  TARGET="android-x64" ;;
    --all-abi) TARGET="android-arm,android-arm64,android-x64" ;;
    --release) MODE="release"; TARGET="android-arm,android-arm64,android-x64" ;;
    *) echo "ERROR: unknown option '$arg'"; exit 1 ;;
  esac
done

# release 不再单遍构建：统一委托封闭循环脚本（构建 → generate --from-apk → 构建 → verify/gate）。
if [ "$MODE" = "release" ]; then
  exec bash "$(dirname "$0")/build-release-apk.sh"
fi

# FLUTTER_STORAGE_BASE_URL 默认不设置（开源构建走 Flutter 官方默认源；本地镜像/弱网环境自行 export）。
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY all_proxy 2>/dev/null || true

# 版本号单一来源：pubspec → version.g.dart（「关于」页显示与降级检测常量）
PY_BIN="python"; command -v python >/dev/null 2>&1 || PY_BIN="python3"
"$PY_BIN" "$(dirname "$0")/gen-version.py"

echo "==> flutter build apk --$MODE --target-platform $TARGET"
time "$FLUTTER" build apk "--$MODE" --target-platform "$TARGET"
