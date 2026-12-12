#!/bin/zsh
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d /private/tmp/cute-power-library-tests.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
cd "$repo"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx12.0" \
  -module-cache-path "$scratch/cache" \
  -framework AppKit -framework SwiftUI -framework Combine -framework CoreGraphics \
  -framework ImageIO -framework UniformTypeIdentifiers -framework CryptoKit \
  Sources/Core/{MotionThemeStore,BuiltInMotionLibrary,LocalThemeLibrary}.swift \
  Sources/UI/HeiziArtwork.swift Sources/UI/LocalTheme*.swift \
  Tests/local-theme-library-tests.swift -o "$scratch/tests"
"$scratch/tests" "$scratch" "$repo"
