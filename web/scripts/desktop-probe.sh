#!/bin/bash
set -euo pipefail
if [[ "$(uname -s)" != Darwin || $# == 0 ]]; then
  echo "请在 macOS 上运行 bash scripts/desktop-probe.sh 文件.cutepower [...]" >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/../.." && pwd)"
files=()
for file in "$@"; do
  case "$file" in
    /*) files+=("$file") ;;
    *) files+=("$PWD/$file") ;;
  esac
done

umask 077
scratch="$(mktemp -d "${TMPDIR:-/tmp}/cute-power-web-read.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
export TMPDIR="$scratch" HOME="$scratch"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx12.0" \
  -module-cache-path "$scratch/modules" \
  -framework AppKit -framework Combine -framework CoreGraphics -framework ImageIO \
  "$root/Sources/Core/MotionThemeStore.swift" "$root/web/scripts/desktop-probe.swift" \
  -o "$scratch/read"
"$scratch/read" "${files[@]}"
