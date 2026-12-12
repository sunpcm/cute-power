#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d /private/tmp/cute-power-built-in-motion-tests.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT

swiftc -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" \
  -module-cache-path "$scratch/module-cache" \
  -framework AppKit \
  -framework Combine \
  -framework CoreGraphics \
  -framework CoreText \
  -framework ImageIO \
  -framework ApplicationServices \
  "$repo_root/Sources/Core/MotionThemeStore.swift" \
  "$repo_root/Sources/Core/BuiltInMotionLibrary.swift" \
  "$repo_root/Sources/Core/PianoPhraseGesture.swift" \
  "$repo_root/Sources/Core/HeiziVisualState.swift" \
  "$repo_root/Sources/Caret/AccessibilityCaret.swift" \
  "$repo_root/Sources/UI/HeiziArtwork.swift" \
  "$repo_root/Sources/UI/MotionStudioHistory.swift" \
  "$repo_root/Sources/UI/MotionStudioPreview.swift" \
  "$repo_root/Sources/UI/MotionPresetPreviewSession.swift" \
  "$repo_root/Tests/built-in-motion-tests.swift" \
  -o "$scratch/built-in-motion-tests"

"$scratch/built-in-motion-tests" "$repo_root/Resources"
