#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d /private/tmp/cute-power-piano-melody-tests.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT

export CLANG_MODULE_CACHE_PATH="$scratch/clang-module-cache"
export SWIFT_MODULE_CACHE_PATH="$scratch/swift-module-cache"

swiftc -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" \
  -module-cache-path "$scratch/module-cache" \
  -framework AVFoundation \
  -framework Foundation \
  "$repo_root/Sources/Core/PianoMelody.swift" \
  "$repo_root/Sources/Core/PianoPhraseGesture.swift" \
  "$repo_root/Tests/piano-melody-tests.swift" \
  -o "$scratch/piano-melody-tests"

"$scratch/piano-melody-tests" "$@"
