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
  "$repo_root/Sources/Core/PianoPhraseGesture.swift" \
  "$repo_root/Sources/Core/HeiziVisualState.swift" \
  "$repo_root/Sources/Caret/AccessibilityCaret.swift" \
  "$repo_root/Sources/UI/HeiziArtwork.swift" \
  "$repo_root/Tests/heizi-runtime-tests.swift" \
  -o "$scratch/heizi-runtime-tests"

"$scratch/heizi-runtime-tests"

swiftc -swift-version 5 \
  -module-cache-path "$scratch/module-cache" \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Carbon \
  -framework Combine \
  -framework CoreGraphics \
  -framework CoreText \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  "$repo_root/Sources/App/AppDelegate.swift" \
  "$repo_root/Sources/App/MenuBar.swift" \
  "$repo_root/Sources/App/PianoMelodyController.swift" \
  "$repo_root/Sources/App/Settings.swift" \
  "$repo_root/Sources/App/Version.swift" \
  "$repo_root/Sources/Core/"*.swift \
  "$repo_root/Sources/Caret/"*.swift \
  "$repo_root/Sources/UI/"*.swift \
  "$repo_root/Tests/motion-studio-resilience-tests.swift" \
  -o "$scratch/motion-studio-resilience-tests"

"$scratch/motion-studio-resilience-tests"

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

piano_controller="$repo_root/Sources/App/PianoMelodyController.swift"
if ! grep -Fq 'protocol PianoMelodyPlaying: AnyObject' "$piano_controller" \
   || ! grep -Fq 'extension PianoMelodyPlayer: PianoMelodyPlaying {}' \
      "$app_delegate" \
   || ! grep -Fq 'PianoMelodyController(' "$app_delegate" \
   || ! grep -Fq 'pianoMelodyController.play(onPhrase: { [weak self] gesture in' \
      "$app_delegate" \
   || ! grep -Fq 'pianoMelodyController.stopAndWait()' "$app_delegate"; then
  print -u2 "heizi-runtime-tests: FAIL: piano playback does not use the serial controller"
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
      != "0.5.0 ( 11 )" ]]; then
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

studio_window="$repo_root/Sources/UI/MotionStudioWindow.swift"
if ! grep -Fq 'window.isMovableByWindowBackground = false' "$studio_window" \
   || ! grep -Fq 'func commitPendingEdits() -> Bool' "$studio_window" \
   || ! grep -Fq 'guard let window,' "$studio_window" \
   || ! grep -Fq 'return model.commitPendingSettings()' "$studio_window"; then
  print -u2 "heizi-runtime-tests: FAIL: studio window movement or lazy save guard is missing"
  exit 1
fi

menu_bar="$repo_root/Sources/App/MenuBar.swift"
if ! grep -Fq 'MenuBarController.installApplicationMenu()' "$repo_root/Sources/App/main.swift" \
   || ! grep -Fq 'NSApp.mainMenu = mainMenu' "$menu_bar" \
   || [[ "$(grep -Fc 'quit.target = NSApp' "$menu_bar")" -lt 2 ]] \
   || ! grep -Fq 'action: Selector(("undo:"))' "$menu_bar" \
   || ! grep -Fq 'action: Selector(("redo:"))' "$menu_bar"; then
  print -u2 "heizi-runtime-tests: FAIL: application quit menu does not target NSApp"
  exit 1
fi

path_editor="$repo_root/Sources/UI/MotionStudioPathEditor.swift"
if ! awk '
  /\.contentShape\(Circle\(\)\)/ { shape = NR }
  /\.gesture\(/ { gesture = NR }
  /\.position\(position\)/ { position = NR }
  END { exit(shape && gesture && position && shape < gesture && gesture < position ? 0 : 1) }
' "$path_editor"; then
  print -u2 "heizi-runtime-tests: FAIL: path drag hit area is not limited before positioning"
  exit 1
fi

if ! grep -Fq 'translation: value.translation' "$path_editor" \
   || ! grep -Fq 'originOnBoard.x + translation.width' "$path_editor" \
   || ! grep -Fq 'originOnBoard.y + translation.height' "$path_editor"; then
  print -u2 "heizi-runtime-tests: FAIL: path handles do not apply drag translation from the anchor"
  exit 1
fi

if ! grep -Fq 'motionStudioWindow?.prepareForClosing() ?? true' "$app_delegate" \
   || ! grep -Fq 'return .terminateCancel' "$app_delegate"; then
  print -u2 "heizi-runtime-tests: FAIL: app termination can discard a failed studio save"
  exit 1
fi

if ! grep -Fq 'func prepareForClosing() -> Bool' "$studio_window" \
   || ! grep -Fq 'case .retry:' "$studio_window" \
   || ! grep -Fq 'case .discard:' "$studio_window" \
   || ! grep -Fq 'case .keepEditing:' "$studio_window" \
   || ! grep -Fq '放弃未保存编辑' "$studio_window" \
   || ! grep -Fq '恢复上一个主题' "$studio_window"; then
  print -u2 "heizi-runtime-tests: FAIL: studio close or previous-theme recovery UI is incomplete"
  exit 1
fi

if grep -R -E -q \
  'PowerMode\.log|appendLog\(|AXUIElementCopyElementAtPosition|CGEventTapCreate|CGRequestScreenCaptureAccess|CGPreflightScreenCaptureAccess|addLocalMonitorForEvents' \
  "$repo_root/Sources"; then
  print -u2 "heizi-runtime-tests: FAIL: legacy logging, interception, or forbidden capture path found"
  exit 1
fi

"$repo_root/Tests/piano-melody-controller-tests.sh"

print "heizi-runtime-static-checks: PASS"

swiftc -swift-version 5 -module-cache-path "$scratch/module-cache" \
  "$repo_root/Sources/Core/FeedbackPolicy.swift" \
  "$repo_root/Tests/feedback-policy-tests.swift" \
  -o "$scratch/feedback-policy-tests"
"$scratch/feedback-policy-tests"

swiftc -swift-version 5 -module-cache-path "$scratch/module-cache" \
  "$repo_root/Sources/App/AppDelegate.swift" \
  "$repo_root/Sources/App/MenuBar.swift" \
  "$repo_root/Sources/App/PianoMelodyController.swift" \
  "$repo_root/Sources/App/Settings.swift" \
  "$repo_root/Sources/App/Version.swift" \
  "$repo_root/Sources/Core/"*.swift \
  "$repo_root/Sources/Caret/"*.swift \
  "$repo_root/Sources/UI/"*.swift \
  "$repo_root/Tests/feedback-policy-app-tests.swift" \
  -o "$scratch/feedback-policy-app-tests"
"$scratch/feedback-policy-app-tests"
