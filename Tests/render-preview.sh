#!/usr/bin/env bash
# 粒子渲染预览台：把一簇粒子渲染成 PNG，用于肉眼核对爱心/圆点的画法。
# 纯离屏位图，不需要任何授权，也不开窗口。
#
#   ./render-preview.sh [输出路径]     默认 /tmp/powermode-render-preview.png
#
# 改了 ParticleRenderer（尤其动了字形路径或坐标变换）之后跑一次，
# 确认爱心没被画倒、尺寸分档正常。
set -euo pipefail
cd "$(dirname "$0")"

# Swift 只允许名为 main.swift 的文件带顶层语句，这里放到临时目录里编译
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp render-preview.swift "$tmp/main.swift"

OUT="${1:-/tmp/powermode-render-preview.png}"

swiftc -O -swift-version 5 \
  -framework AppKit -framework CoreGraphics -framework CoreText \
  -o "$tmp/render-preview" \
  ../Sources/Core/Style.swift \
  ../Sources/Core/Presets.swift \
  ../Sources/Core/Particle.swift \
  ../Sources/UI/ParticleRenderer.swift \
  "$tmp/main.swift"

"$tmp/render-preview" "$OUT"
