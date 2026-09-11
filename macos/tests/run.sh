#!/bin/bash
# PixelCaret 合成用例：把测试文件当成 main.swift 跟 PixelCaret.swift 一起编译后执行。
# 不需要辅助功能 / 屏幕录制授权，纯内存计算。
set -euo pipefail
cd "$(dirname "$0")"

OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

swiftc -O -swift-version 5 \
  -framework AppKit -framework CoreGraphics \
  -o "$OUT/pixelcaret-tests" \
  ../PixelCaret.swift main.swift

"$OUT/pixelcaret-tests"
