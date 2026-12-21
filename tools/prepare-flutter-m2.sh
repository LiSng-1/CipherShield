#!/usr/bin/env bash
# 从本机 Gradle 缓存构建 Flutter 引擎的本地 Maven 仓库（离线/弱网环境用）。
# 用法:
#   tools/prepare-flutter-m2.sh [目标目录]     # 目标目录默认 $HOME/cbx_flutter_m2（变量展开，不写死用户名/盘符）
# 然后构建 APK 时设置（路径按实际输出目录填写）:
#   export FLUTTER_STORAGE_BASE_URL=file:///<目标目录>
#   bash tools/build-apk.sh ...
#   # Windows Git Bash 提示: file:// URL 需要正斜杠形式，如 file:///C:/work/cbx_flutter_m2
# 说明: Flutter Gradle 插件把引擎仓库拼成 "$FLUTTER_STORAGE_BASE_URL/download.flutter.io"，
#       把缓存里 io.flutter 的 jar/pom 按 Maven 布局摆放即可让 Gradle 直接命中本地文件。
set -euo pipefail
BASE="${1:-$HOME/cbx_flutter_m2}"
SRC="$HOME/.gradle/caches/modules-2/files-2.1/io.flutter"
if [ ! -d "$SRC" ]; then echo "ERROR: gradle cache not found: $SRC"; exit 1; fi
COUNT=0
while IFS= read -r f; do
  rel="${f#"$SRC"/}"            # <artifact>/<version>/<hash>/<file>
  artifact="$(echo "$rel" | cut -d/ -f1)"
  version="$(echo "$rel" | cut -d/ -f2)"
  file="$(basename "$f")"
  dest="$BASE/download.flutter.io/io/flutter/$artifact/$version/$file"
  mkdir -p "$(dirname "$dest")"
  cp -f "$f" "$dest"
  COUNT=$((COUNT+1))
done < <(find "$SRC" -type f \( -name '*.jar' -o -name '*.pom' \))
echo "local maven repo ready: $BASE ($COUNT files)"
