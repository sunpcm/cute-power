#!/usr/bin/env bash
# Repeatable, offline-only render of the Heizi artwork sample.
# Usage: Tests/heizi-art-preview.sh [output.gif]
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output_path="${1:-$repo_root/docs/typing-demo.gif}"
output_dir="$(dirname "$output_path")"
mkdir -p "$output_dir"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp "$repo_root/Tests/heizi-art-preview.swift" "$tmp/main.swift"

swiftc -O -swift-version 5 \
  -module-cache-path "$tmp/module-cache" \
  -framework AppKit \
  -framework CoreGraphics \
  -framework CoreText \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  -o "$tmp/heizi-art-preview" \
  "$repo_root/Sources/UI/HeiziArtwork.swift" \
  "$tmp/main.swift"

"$tmp/heizi-art-preview" "$output_path"
if [[ "$(stat -f%z "$output_path")" -gt 1048576 ]]; then
  echo "typing-demo.gif exceeds 1 MiB" >&2
  exit 1
fi
