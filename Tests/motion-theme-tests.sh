#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d /private/tmp/cute-power-motion-theme-tests.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT

swiftc -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" \
  -module-cache-path "$scratch/module-cache" \
  -framework AppKit \
  -framework Combine \
  -framework CoreGraphics \
  -framework ImageIO \
  "$repo_root/Sources/Core/MotionThemeStore.swift" \
  "$repo_root/Tests/motion-theme-tests.swift" \
  -o "$scratch/motion-theme-tests"

"$scratch/motion-theme-tests"
