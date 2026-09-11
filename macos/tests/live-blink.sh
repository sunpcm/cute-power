#!/usr/bin/env bash
# 实机验证插入符的连拍定位（需要屏幕录制授权 + 会把 TextEdit 叫到前台）
# 详细说明见 blinklive.swift 顶部注释。
set -euo pipefail
cd "$(dirname "$0")"

# Swift 只允许名为 main.swift 的文件带顶层语句，这里放到临时目录里编译
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp blinklive.swift "$tmp/main.swift"

swiftc -O -o /tmp/powermode-blinklive ../PixelCaret.swift "$tmp/main.swift"
/tmp/powermode-blinklive
