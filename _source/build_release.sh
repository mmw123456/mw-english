#!/usr/bin/env bash
# 构建 release APK。
#
# 为什么不在项目目录直接构建：AOT 编译器 gen_snapshot 按 ANSI 读路径，
# 项目路径含中文时 release 必挂（debug 走 JIT 不受影响）。所以同步到英文路径再编。
#
# 用法：bash _source/build_release.sh [--abi arm64-v8a]
set -euo pipefail

PROJ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-/d/build/mw_english}"
export JAVA_HOME="${JAVA_HOME:-D:/Develop/JDK21}"
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
FLUTTER="${FLUTTER:-/d/Develop/flutter/bin/flutter.bat}"

if [[ "$PROJ" =~ [^\x00-\x7F] ]]; then
  echo "项目路径含非 ASCII 字符，需经英文路径构建：$PROJ"
  echo "同步到 $BUILD_DIR ..."
  mkdir -p "$BUILD_DIR"
  # 只同步源码，跳过构建产物与缓存
  if command -v robocopy.exe >/dev/null 2>&1; then
    robocopy.exe "$(cygpath -w "$PROJ/app")" "$(cygpath -w "$BUILD_DIR")" \
      /E /XD build .dart_tool .gradle /NFL /NDL /NJH /NJS /NP >/dev/null || true
  else
    rsync -a --delete --exclude build --exclude .dart_tool --exclude .gradle \
      "$PROJ/app/" "$BUILD_DIR/"
  fi
else
  BUILD_DIR="$PROJ/app"
fi

cd "$BUILD_DIR"
echo "构建目录: $BUILD_DIR"
"$FLUTTER" build apk --release --split-per-abi "${@}"

echo
echo "产物："
ls -lh "$BUILD_DIR/build/app/outputs/flutter-apk/"*release.apk
