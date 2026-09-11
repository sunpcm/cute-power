#!/bin/bash
# 构建 PowerMode.app
#
# 为什么要打成 .app 而不是跑裸二进制：权限授权（TCC）是按 App 身份记录的，
# 直接跑裸二进制会导致每次重编译都要重新授权。
#
# 用法：
#   ./build.sh              构建到 build/PowerMode.app
#   ./build.sh --run        构建后直接启动
#   ./build.sh --dmg        构建后额外打包成 dmg
set -euo pipefail
cd "$(dirname "$0")"

APP="build/PowerMode.app"
BIN="$APP/Contents/MacOS/PowerMode"
RES="$APP/Contents/Resources"

echo "==> 编译"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES"

# 全部源码编译进同一个模块（入口由 Sources/App/main.swift 提供，
# Swift 规定顶层代码只能写在名为 main.swift 的文件里）。
swiftc -O -swift-version 5 \
  -framework AppKit -framework ApplicationServices \
  -framework CoreGraphics -framework CoreText \
  -o "$BIN" \
  Sources/App/*.swift Sources/Core/*.swift Sources/Caret/*.swift Sources/UI/*.swift

echo "==> 装配 App 包"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$RES/AppIcon.icns"
cp Resources/MenuBarIcon.png Resources/MenuBarIcon@2x.png "$RES/"

# 临时签名（ad-hoc）：让 App 在「辅助功能」里有稳定的身份标识
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
echo "==> 完成：$APP （版本 ${VERSION}，$(du -sh "$APP" | cut -f1)）"

if [[ "${1:-}" == "--dmg" ]]; then
  echo "==> 打包 dmg"
  rm -rf build/dmg
  mkdir -p build/dmg
  cp -R "$APP" build/dmg/
  ln -s /Applications build/dmg/Applications
  rm -f "build/PowerMode-${VERSION}.dmg"
  hdiutil create -volname "Power Mode" -srcfolder build/dmg \
    -ov -format UDZO "build/PowerMode-${VERSION}.dmg" >/dev/null
  echo "==> dmg：build/PowerMode-${VERSION}.dmg"
fi

if [[ "${1:-}" == "--run" ]]; then
  echo "==> 启动"
  open "$APP"
fi

echo
echo "提醒：本 App 用 ad-hoc 临时签名，每次重新编译签名都会变，"
echo "      「辅助功能」授权需要重新勾选（系统设置 → 隐私与安全性）。"
echo "      只想快速验证改动、不介意换权限时，也可以直接跑二进制继承终端已有授权："
echo "        $BIN"
