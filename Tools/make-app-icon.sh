#!/usr/bin/env bash
# Rebuild Resources/AppIcon.icns from the native Core Graphics icon source.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp "$repo_root/Tools/make-app-icon.swift" "$tmp/main.swift"

swiftc -O -swift-version 5 \
  -module-cache-path "$tmp/module-cache" \
  -framework AppKit \
  -framework CoreGraphics \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  -o "$tmp/make-app-icon" \
  "$repo_root/Sources/UI/HeiziArtwork.swift" \
  "$tmp/main.swift"

"$tmp/make-app-icon" "$tmp/Heizi.iconset" "$tmp/AppIcon.icns"
cp "$tmp/AppIcon.icns" "$repo_root/Resources/AppIcon.icns"
echo "Wrote $repo_root/Resources/AppIcon.icns"
