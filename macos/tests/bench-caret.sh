#!/usr/bin/env bash
# 取点性能基准：量截取与差分的真实开销（需要屏幕录制授权）
# 独立编译，不改动 build/PowerMode.app，因此不会推翻已授予的权限。
# 详细说明见 caretbench.swift 顶部注释。
set -euo pipefail
cd "$(dirname "$0")"

# Swift 只允许名为 main.swift 的文件带顶层语句，这里放到临时目录里编译
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp caretbench.swift "$tmp/main.swift"

swiftc -O -o /tmp/powermode-caretbench ../PixelCaret.swift "$tmp/main.swift" \
    -framework CoreGraphics -framework AppKit
/tmp/powermode-caretbench
