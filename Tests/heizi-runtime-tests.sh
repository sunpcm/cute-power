#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d /private/tmp/heizi-runtime-tests.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT

swiftc -swift-version 5 \
  -module-cache-path "$scratch/module-cache" \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Combine \
  -framework CoreGraphics \
  -framework ImageIO \
  "$repo_root/Sources/Core/HeiziRhythm.swift" \
  "$repo_root/Sources/Core/MotionThemeStore.swift" \
  "$repo_root/Sources/Core/HeiziVisualState.swift" \
  "$repo_root/Sources/Caret/AccessibilityCaret.swift" \
  "$repo_root/Sources/UI/HeiziArtwork.swift" \
  "$repo_root/Tests/heizi-runtime-tests.swift" \
  -o "$scratch/heizi-runtime-tests"

"$scratch/heizi-runtime-tests"

app_delegate="$repo_root/Sources/App/AppDelegate.swift"
if ! grep -Fq 'NSWorkspace.shared.notificationCenter.addObserver' \
  "$app_delegate"; then
  print -u2 "heizi-runtime-tests: FAIL: workspace notifications are not on NSWorkspace center"
  exit 1
fi

if ! grep -Fq 'kCGSSessionOnConsoleKey' "$app_delegate"; then
  print -u2 "heizi-runtime-tests: FAIL: console-session guard is missing"
  exit 1
fi

if ! grep -Fq 'synchronizeGlobalMonitorsWithSystemState' "$app_delegate"; then
  print -u2 "heizi-runtime-tests: FAIL: monitor reconciliation is missing"
  exit 1
fi

caret_source="$repo_root/Sources/Caret/AccessibilityCaret.swift"
if ! awk '
  /^[[:space:]]*case \.skipSubtree:/ { inside = 1; next }
  inside && /^[[:space:]]*continue([[:space:]]|$)/ { found = 1; exit }
  inside && /^[[:space:]]*case / { exit }
  END { exit(found ? 0 : 1) }
' "$caret_source"; then
  print -u2 "heizi-runtime-tests: FAIL: unfocused secure controls do not continue traversal"
  exit 1
fi

if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' \
      "$repo_root/Resources/Info.plist")" != "cute power" ]]; then
  print -u2 "heizi-runtime-tests: FAIL: display name must be exactly cute power"
  exit 1
fi

if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
      "$repo_root/Resources/Info.plist") ( $(/usr/libexec/PlistBuddy \
      -c 'Print :CFBundleVersion' "$repo_root/Resources/Info.plist") )" \
      != "0.3.0 ( 3 )" ]]; then
  print -u2 "heizi-runtime-tests: FAIL: app version and build number are not synchronized"
  exit 1
fi

if ! grep -Fq -- '--universal' "$repo_root/build.sh" \
   || ! grep -Fq -- 'lipo -create' "$repo_root/build.sh"; then
  print -u2 "heizi-runtime-tests: FAIL: universal build path is missing"
  exit 1
fi

for entry_source in \
  "$repo_root/Sources/App/MenuBar.swift" \
  "$repo_root/Sources/UI/HeiziTryWindow.swift"; do
  if ! grep -Fq '动效工作台' "$entry_source"; then
    print -u2 "heizi-runtime-tests: FAIL: motion studio entry is missing"
    exit 1
  fi
done

if ! grep -Fq 'MotionThemeStore.shared' "$repo_root/Sources/App/AppDelegate.swift" \
   || ! grep -Fq 'MotionThemeStore.shared' "$repo_root/Sources/UI/OverlayWindow.swift"; then
  print -u2 "heizi-runtime-tests: FAIL: runtime paths do not share MotionThemeStore.shared"
  exit 1
fi

if ! grep -Fq 'addComposition' "$repo_root/Sources/App/AppDelegate.swift"; then
  print -u2 "heizi-runtime-tests: FAIL: global input does not use the composition runtime"
  exit 1
fi

if grep -R -E -q \
  'PowerMode\.log|appendLog\(|AXUIElementCopyElementAtPosition|CGEventTapCreate|CGRequestScreenCaptureAccess|CGPreflightScreenCaptureAccess|addLocalMonitorForEvents' \
  "$repo_root/Sources"; then
  print -u2 "heizi-runtime-tests: FAIL: legacy logging, interception, or forbidden capture path found"
  exit 1
fi

print "heizi-runtime-static-checks: PASS"
