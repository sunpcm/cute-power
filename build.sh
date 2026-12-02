#!/bin/bash
# 构建 cute power。
#
# 用法：
#   ./build.sh          构建到 build/CutePower.app
#   ./build.sh --run    构建后启动
#   ./build.sh --dmg    构建并额外生成 dmg
#   ./build.sh --universal 构建 Apple Silicon + Intel 通用包
#   ./build.sh --help   显示帮助
#
# 产物使用 ad-hoc 签名，不读取或申请开发者证书。

set -euo pipefail
SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cd "$(dirname "$SCRIPT_PATH")"

LOCK_FILE="build/.CutePower.build.lock"
if [[ "${CUTE_POWER_BUILD_LOCKED:-}" != "1" ]]; then
  mkdir -p build
  export CUTE_POWER_BUILD_LOCKED=1

  # lockf 的 -k 会保留同一个锁文件 inode，所有并发调用因而争用同一把锁。
  if /usr/bin/lockf -k -w -t 900 "$LOCK_FILE" /bin/bash "$SCRIPT_PATH" "$@"; then
    exit 0
  else
    status=$?
    if (( status == 75 )); then
      echo "错误：等待另一个构建超过 15 分钟，请稍后重新运行 ./build.sh。" >&2
    else
      echo "错误：构建未完成，请修复上方错误后重新运行 ./build.sh。" >&2
    fi
    exit "$status"
  fi
fi

APP_NAME="CutePower"
APP="build/${APP_NAME}.app"
STAGE="build/.${APP_NAME}.app.staging.$$"
PREVIOUS_APP="build/.${APP_NAME}.app.previous.$$"
DMG_ROOT="build/.dmg-staging.$$"
MODULE_CACHE="build/.swift-module-cache.$$"
DMG_TMP=""

RUN_AFTER_BUILD=false
MAKE_DMG=false
MAKE_UNIVERSAL=false

usage() {
  cat <<'EOF'
用法：
  ./build.sh          构建到 build/CutePower.app
  ./build.sh --run    构建后启动
  ./build.sh --dmg    构建并额外生成 dmg
  ./build.sh --universal [--dmg] 构建 arm64 + x86_64 通用包
  ./build.sh --help   显示帮助
EOF
}

cleanup() {
  local status=$?
  trap - EXIT HUP INT TERM

  rm -rf "$STAGE" "$DMG_ROOT" "$MODULE_CACHE"
  if [[ -n "$DMG_TMP" ]]; then
    rm -f "$DMG_TMP"
  fi

  # 只有成功安装新 App 后才删除备份；安装失败时恢复上一次产物。
  if [[ -e "$PREVIOUS_APP" && ! -e "$APP" ]]; then
    mv "$PREVIOUS_APP" "$APP"
  fi
  rm -rf "$PREVIOUS_APP"
  exit "$status"
}

trap cleanup EXIT
trap 'exit 130' HUP INT TERM

for argument in "$@"; do
  case "$argument" in
    --run)
      RUN_AFTER_BUILD=true
      ;;
    --dmg)
      MAKE_DMG=true
      ;;
    --universal)
      MAKE_UNIVERSAL=true
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      echo "未知选项：$argument" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：cute power 只能在 macOS 上构建。" >&2
  exit 1
fi

for tool in swiftc codesign /usr/libexec/PlistBuddy; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "错误：找不到构建工具 ${tool}。请先安装 Xcode Command Line Tools。" >&2
    exit 1
  fi
done
if [[ "$MAKE_UNIVERSAL" == true ]] && ! command -v lipo >/dev/null 2>&1; then
  echo "错误：找不到 lipo，无法生成 Universal 包。" >&2
  exit 1
fi
if [[ "$MAKE_DMG" == true ]] && ! command -v hdiutil >/dev/null 2>&1; then
  echo "错误：找不到 hdiutil，无法生成 dmg。" >&2
  exit 1
fi

mkdir -p build
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"

echo "==> 编译 CutePower"
mkdir -p "$MODULE_CACHE/clang" "$MODULE_CACHE/swift"
export CLANG_MODULE_CACHE_PATH="$PWD/$MODULE_CACHE/clang"
export SWIFT_MODULE_CACHE_PATH="$PWD/$MODULE_CACHE/swift"
BUILD_ARCH="$(uname -m)"
MIN_MACOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Resources/Info.plist)"
if [[ -z "$BUILD_ARCH" || -z "$MIN_MACOS" ]]; then
  echo "错误：无法确定本机架构或最低 macOS 版本。" >&2
  exit 1
fi

compile_binary() {
  local target_arch="$1"
  local output_path="$2"

  swiftc -O -swift-version 5 \
    -target "${target_arch}-apple-macosx${MIN_MACOS}" \
    -framework AppKit -framework ApplicationServices \
    -framework CoreGraphics -framework CoreText \
    -o "$output_path" \
    Sources/App/*.swift \
    Sources/Core/*.swift \
    Sources/Caret/*.swift \
    Sources/UI/*.swift
}

verify_minos() {
  local binary_path="$1"
  local expected_arch="$2"
  local actual_minos
  actual_minos="$(
    xcrun vtool -arch "$expected_arch" -show-build "$binary_path" \
      | awk '$1 == "minos" { print $2; exit }'
  )"
  if [[ "$actual_minos" != "$MIN_MACOS" ]]; then
    echo "错误：${expected_arch} slice 的最低 macOS 版本为 ${actual_minos:-未知}，预期 ${MIN_MACOS}。" >&2
    return 1
  fi
}

if [[ "$MAKE_UNIVERSAL" == true ]]; then
  ARM_SLICE="$STAGE/Contents/MacOS/.${APP_NAME}.arm64"
  INTEL_SLICE="$STAGE/Contents/MacOS/.${APP_NAME}.x86_64"
  compile_binary "arm64" "$ARM_SLICE"
  compile_binary "x86_64" "$INTEL_SLICE"
  verify_minos "$ARM_SLICE" "arm64"
  verify_minos "$INTEL_SLICE" "x86_64"
  lipo -create "$ARM_SLICE" "$INTEL_SLICE" \
    -output "$STAGE/Contents/MacOS/${APP_NAME}"
  for arch in arm64 x86_64; do
    lipo "$STAGE/Contents/MacOS/${APP_NAME}" -verify_arch "$arch"
    verify_minos "$STAGE/Contents/MacOS/${APP_NAME}" "$arch"
  done
  rm -f "$ARM_SLICE" "$INTEL_SLICE"
else
  compile_binary "$BUILD_ARCH" "$STAGE/Contents/MacOS/${APP_NAME}"
  verify_minos "$STAGE/Contents/MacOS/${APP_NAME}" "$BUILD_ARCH"
fi

echo "==> 装配 App"
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
cp Resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png "$STAGE/Contents/Resources/"

# Keep the portable v2 themes and selectable PNG assets in separate,
# bundle-relative directories, rather than relying on the checkout or dist.
for resource in \
  BuiltInThemes/doublePaw.cutepower \
  BuiltInThemes/stardust.cutepower \
  BuiltInThemes/comboFirework.cutepower \
  BuiltInAssets/玫瑰爪印.png \
  BuiltInAssets/金色星星.png; do
  mkdir -p "$STAGE/Contents/Resources/$(dirname "$resource")"
  cp "Resources/$resource" "$STAGE/Contents/Resources/$resource"
done

DISPLAY_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$STAGE/Contents/Info.plist")"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$STAGE/Contents/Info.plist")"
EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$STAGE/Contents/Info.plist")"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$STAGE/Contents/Info.plist")"
BUILD_NUMBER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$STAGE/Contents/Info.plist")"
if [[ "$DISPLAY_NAME" != "cute power" \
   || "$BUNDLE_ID" != "io.github.sunpcm.cute-power" \
   || "$EXECUTABLE" != "CutePower" \
   || "$VERSION" != "0.4.0" \
   || "$BUILD_NUMBER" != "10" ]]; then
  echo "错误：App 元数据不符合 cute power 0.4.0 (10) 的版本约定。" >&2
  exit 1
fi

echo "==> ad-hoc 签名"
if ! codesign --force --sign - --timestamp=none "$STAGE"; then
  echo "错误：ad-hoc 签名失败，未生成 ${APP}。" >&2
  exit 1
fi
codesign --verify --strict "$STAGE"

echo "==> 安装 App"
rm -rf "$PREVIOUS_APP"
if [[ -e "$APP" ]]; then
  mv "$APP" "$PREVIOUS_APP"
fi
if ! mv "$STAGE" "$APP"; then
  echo "错误：安装新 App 失败，正在恢复上一次产物。" >&2
  exit 1
fi
rm -rf "$PREVIOUS_APP"

echo "==> 完成：${APP}（版本 ${VERSION}，$(du -sh "$APP" | cut -f1)）"

if [[ "$MAKE_DMG" == true ]]; then
  echo "==> 打包 dmg"
  mkdir -p "$DMG_ROOT"
  cp -R "$APP" "$DMG_ROOT/"
  ln -s /Applications "$DMG_ROOT/Applications"
  DMG_TMP="build/.${APP_NAME}-${VERSION}.$$.dmg"
  DMG_FINAL="build/${APP_NAME}-${VERSION}.dmg"
  hdiutil create -volname "cute power" -srcfolder "$DMG_ROOT" \
    -ov -format UDZO "$DMG_TMP" >/dev/null
  mv -f "$DMG_TMP" "$DMG_FINAL"
  echo "==> dmg：${DMG_FINAL}"
fi

if [[ "$RUN_AFTER_BUILD" == true ]]; then
  echo "==> 启动"
  open "$APP"
fi
