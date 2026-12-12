#!/usr/bin/env bash
# 本地 IME 行为验证。
#
# 直接调用 NSTextInputClient 的 marked text / insertText 入口，不弹窗、不启动 App，
# 也不读取用户的真实输入。真实拼音输入法的候选 UI 与按键映射仍需手工复测。

set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "错误：本地 IME 行为验证只能在 macOS 上运行。" >&2
  exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cp heizi-ime-behavior.swift "$tmp/main.swift"

export CLANG_MODULE_CACHE_PATH="$tmp/clang-module-cache"
export SWIFT_MODULE_CACHE_PATH="$tmp/swift-module-cache"

swiftc -Onone -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" \
  -framework AppKit \
  -o "$tmp/heizi-ime-tests" \
  ../Sources/Core/PhysicalKeyClassifier.swift \
  ../Sources/Core/MotionThemeStore.swift \
  ../Sources/Core/BuiltInMotionLibrary.swift \
  ../Sources/UI/HeiziArtwork.swift \
  ../Sources/UI/MotionPresetPreviewSession.swift \
  ../Sources/UI/Trial*.swift \
  ../Sources/UI/HeiziTryWindow.swift \
  trial-window.swift \
  "$tmp/main.swift"

"$tmp/heizi-ime-tests"
