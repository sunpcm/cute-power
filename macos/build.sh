#!/bin/bash
# 编译成 .app 包再运行 —— 权限授权（TCC）是按 App 身份记录的，
# 直接跑裸二进制会导致每次重编译都要重新授权。
set -euo pipefail
cd "$(dirname "$0")"

APP="build/PowerMode.app"
BIN="$APP/Contents/MacOS/PowerMode"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -swift-version 5 \
  -framework AppKit -framework ApplicationServices -framework CoreGraphics \
  -o "$BIN" \
  main.swift PixelCaret.swift

cp Info.plist "$APP/Contents/Info.plist"

# 临时签名（ad-hoc）：让 App 在「辅助功能」里有稳定的身份标识
codesign --force --sign - "$APP" >/dev/null 2>&1 || true

echo "构建完成：$APP"
echo "运行：open $APP"
echo
echo "提醒：本 App 用 ad-hoc 临时签名，每次重新编译签名都会变，"
echo "      「辅助功能」与「屏幕录制」两项授权需要重新勾选（系统设置 → 隐私与安全性）。"
echo "      只想快速验证改动、不介意换权限时，也可以直接跑二进制继承终端已有授权："
echo "        $BIN"
