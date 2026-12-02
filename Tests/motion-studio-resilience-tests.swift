import AppKit
import Foundation
import SwiftUI

@main
enum MotionStudioResilienceTests {
    @MainActor
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "cute-power-studio-resilience-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: root) }

        try testAutosaveFailureRetainsDraftAndRetries(root: root)
        try testNavigationAndThemeActionsKeepFailedDraft(root: root)
        testWindowCloseRequiresExplicitChoice(root: root)
        testTerminationRequiresExplicitChoice(root: root)
        try testRestorePreviousThemeRefreshesModelAndIsOneShot(root: root)
        try testLayerProbabilityAndFadeEditing(root: root)
        try testCurveDraftAndPreview(root: root)
        try testTimeUnitInput(root: root)
        try testPreviewProbabilityCycles(root: root)
        print("motion-studio-resilience-tests: PASS")
    }

    private static func testAutosaveFailureRetainsDraftAndRetries(
        root: URL
    ) throws {
        let blocker = root.appendingPathComponent("autosave-blocker")
        try Data("not-a-directory".utf8).write(to: blocker)
        let store = MotionThemeStore(directory: blocker)
        let model = MotionStudioModel(store: store)
        let layerID = try require(model.selectedLayer?.id, "initial paw layer")

        model.updateLayer(id: layerID) { $0.size = 33 }
        require(model.saveState == .pending, "edits enter the autosave queue")
        require(model.hasUnsavedChanges, "pending edit is retained")
        require(model.layers.first?.size == 33, "draft remains editable while queued")

        runMainLoop(for: 0.35)
        require(model.layers.first?.size == 33, "failed autosave keeps the draft")
        require(store.settings.layers(for: .paw).first?.size == 19,
                "failed autosave leaves persisted settings intact")
        guard case .failed = model.saveState else {
            require(false, "autosave exposes the real failure state")
            return
        }
        require(!model.retryPendingSettings(), "retry still fails while storage is blocked")
        require(model.layers.first?.size == 33, "failed retry keeps the same draft")

        try FileManager.default.removeItem(at: blocker)
        require(model.retryPendingSettings(), "retry succeeds after storage recovery")
        require(model.saveState == .saved, "successful retry reports saved state")
        require(!model.hasUnsavedChanges, "successful retry clears the saved draft")
        require(store.settings.layers(for: .paw).first?.size == 33,
                "successful retry commits the retained draft")
    }

    private static func testNavigationAndThemeActionsKeepFailedDraft(
        root: URL
    ) throws {
        let blocker = root.appendingPathComponent("action-blocker")
        try Data("not-a-directory".utf8).write(to: blocker)
        let store = MotionThemeStore(directory: blocker)
        let model = MotionStudioModel(store: store)
        let layerID = try require(model.selectedLayer?.id, "initial paw layer")
        model.updateLayer(id: layerID) { $0.size = 42 }

        require(!model.select(part: .head), "group switch stops when saving the draft fails")
        require(model.selectedPart == .paw, "failed group switch stays on the editable draft")
        require(model.layers.first?.size == 42, "failed group switch retains the edit")

        model.importTheme(from: root.appendingPathComponent("missing.cutepower"))
        require(model.selectedPart == .paw, "failed import does not navigate away")
        require(model.layers.first?.size == 42, "failed import keeps the pending draft")

        let exportURL = root.appendingPathComponent("must-not-export.cutepower")
        model.exportTheme(to: exportURL)
        require(!FileManager.default.fileExists(atPath: exportURL.path),
                "export never runs while the pending draft cannot be saved")
        require(model.layers.first?.size == 42, "failed export keeps the draft")
    }

    @MainActor
    private static func testWindowCloseRequiresExplicitChoice(root: URL) {
        let blocker = root.appendingPathComponent("close-blocker")
        try? Data("not-a-directory".utf8).write(to: blocker)
        let store = MotionThemeStore(directory: blocker)
        var prompts: [String] = []
        let studio = MotionStudioWindow(
            store: store,
            onTryTyping: {},
            unsavedChangesPrompt: { details in
                prompts.append(details)
                if prompts.count == 1 {
                    return .keepEditing
                }
                try? FileManager.default.removeItem(at: blocker)
                return .retry
            }
        )
        guard let layerID = studio.model.selectedLayer?.id else {
            require(false, "window model exposes an initial layer")
            return
        }
        studio.model.updateLayer(id: layerID) { $0.size = 51 }
        studio.show()

        guard let window = studio.window else {
            require(false, "studio creates its actual NSWindow")
            return
        }
        require(!studio.windowShouldClose(window), "close is refused while the draft is unsaved")
        require(prompts.count == 1, "close shows a recover-or-discard decision")
        require(studio.model.hasUnsavedChanges, "refused close retains the draft")
        require(store.settings.layers(for: .paw).first?.size == 19,
                "refused close does not silently discard or persist")

        require(studio.windowShouldClose(window), "close proceeds after explicit retry succeeds")
        require(prompts.count == 2, "failed close presents the decision again on retry")
        require(store.settings.layers(for: .paw).first?.size == 51,
                "retry from close commits the draft")
    }

    @MainActor
    private static func testTerminationRequiresExplicitChoice(root: URL) {
        let blocker = root.appendingPathComponent("quit-blocker")
        try? Data("not-a-directory".utf8).write(to: blocker)
        let store = MotionThemeStore(directory: blocker)
        var prompts = 0
        let studio = MotionStudioWindow(
            store: store,
            onTryTyping: {},
            unsavedChangesPrompt: { _ in
                prompts += 1
                return prompts == 1 ? .keepEditing : .discard
            }
        )
        guard let layerID = studio.model.selectedLayer?.id else {
            require(false, "termination model exposes an initial layer")
            return
        }
        studio.model.updateLayer(id: layerID) { $0.size = 57 }
        let delegate = AppDelegate(workbenchWindow: studio)
        let app = NSApplication.shared

        require(
            delegate.applicationShouldTerminate(app) == .terminateCancel,
            "Cmd+Q and menu quit are cancelled when the user keeps editing"
        )
        require(prompts == 1, "quit presents the recover-or-discard decision")
        require(studio.model.hasUnsavedChanges, "cancelled quit retains the draft")
        require(store.settings.layers(for: .paw).first?.size == 19,
                "cancelled quit keeps persisted settings intact")

        require(
            delegate.applicationShouldTerminate(app) == .terminateNow,
            "quit proceeds only after explicit abandonment"
        )
        require(prompts == 2, "quit asks again after the first failed attempt")
        require(!studio.model.hasUnsavedChanges, "explicit abandonment clears the draft")
        require(store.settings.layers(for: .paw).first?.size == 19,
                "explicit abandonment does not silently save")
    }

    private static func testRestorePreviousThemeRefreshesModelAndIsOneShot(
        root: URL
    ) throws {
        let importedSettings = settings(size: 28, pawID: UUID(), headID: UUID())
        let importedStore = MotionThemeStore(
            directory: root.appendingPathComponent("restore-import-source")
        )
        try importedStore.update(importedSettings)
        let importURL = root.appendingPathComponent("restore-import.cutepower")
        try importedStore.exportTheme(to: importURL)

        let currentSettings = settings(size: 47, pawID: UUID(), headID: UUID())
        let directory = root.appendingPathComponent("restore-recipient")
        let store = MotionThemeStore(directory: directory)
        try store.update(currentSettings)
        try store.importTheme(from: importURL)
        require(store.canRestorePreviousTheme, "import records a persistent rollback snapshot")

        let model = MotionStudioModel(store: store)
        let revision = model.assetRevision
        model.restorePreviousTheme()
        require(model.feedback?.kind == .success, "restore reports success")
        require(model.settings == currentSettings, "restore replaces settings with the previous theme")
        require(model.selectedLayer?.id == currentSettings.layers(for: .paw).first?.id,
                "restore rebuilds layer selection from the previous theme")
        require(model.assetRevision > revision, "restore asks the preview to reload assets")
        require(!model.canRestorePreviousTheme, "restore updates the one-shot availability state")

        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == currentSettings, "restored theme survives restart")
        require(!restarted.canRestorePreviousTheme, "one-shot snapshot consumption survives restart")

        model.restorePreviousTheme()
        require(model.feedback?.kind == .error, "second restore honestly reports no snapshot")
        require(model.settings == currentSettings, "failed second restore keeps the current theme")
    }

    private static func testLayerProbabilityAndFadeEditing(root: URL) throws {
        let store = MotionThemeStore(directory: root.appendingPathComponent("fade-edit"))
        let model = MotionStudioModel(store: store)
        let id = try require(model.selectedLayer?.id, "fade layer")
        model.updateLayer(id: id) {
            $0.effect = .fade
            $0.duration = 1
            $0.appearanceProbability = 0.37
        }
        require(motionStudioProbabilityText(0.004) == "<1%"
                && motionStudioProbabilityText(0.996) == ">99%"
                && motionStudioProbabilityText(0) == "0%"
                && motionStudioProbabilityText(1) == "100%",
                "precise imported probability endpoints are not misrepresented")
        model.updateLayer(id: id) { $0.appearanceProbability = 0.004 }
        model.updateLayer(id: id) { $0.effect = .fade }
        require(model.selectedLayer?.appearanceProbability == 0.004,
                "editing another field preserves imported probability precision")
        model.updateAppearanceProbability(id: id, probability: 0.374)
        require(model.selectedLayer?.appearanceProbability == 0.37,
                "manual probability editing quantizes to one percent")
        model.updateFadeDuration(id: id, segment: .fadeIn, seconds: 0.5)
        model.updateFadeDuration(id: id, segment: .fadeOut, seconds: 0.8)
        var layer = try require(model.selectedLayer, "edited layer")
        require(layer.appearanceProbability == 0.37, "probability stored as a fraction")
        require(layer.fadeInFraction == 0.5 && layer.fadeOutFraction == 0.5,
                "editing one fade is limited by the other")
        model.updateLayer(id: id) { $0.duration = 0.4 }
        layer = try require(model.selectedLayer, "shortened layer")
        require(MotionStudioFadeSegment.fadeIn.seconds(for: layer) == 0.2
                && MotionStudioFadeSegment.fadeOut.seconds(for: layer) == 0.2,
                "shortening layer duration proportionally scales both fades")

        model.updateFadeDuration(id: id, segment: .fadeOut, seconds: 0)
        model.updateFadeDuration(id: id, segment: .fadeIn, seconds: 10)
        layer = try require(model.selectedLayer, "full fade-in layer")
        require(layer.fadeInFraction == 1 && layer.fadeOutFraction == 0,
                "one segment can occupy the whole layer")
        require(MotionStudioFadeSegment.fadeOut.maximumSeconds(for: layer) == 0
                && MotionStudioFadeSegment.fadeIn.maximumSeconds(for: layer) == layer.duration,
                "only the opposite segment has a zero slider range")
        model.updateFadeDuration(id: id, segment: .fadeIn, seconds: 0)
        model.updateFadeDuration(id: id, segment: .fadeOut, seconds: 10)
        layer = try require(model.selectedLayer, "full fade-out layer")
        require(layer.fadeOutFraction == 1 && layer.fadeInFraction == 0,
                "full fade-in can be exited to allow full fade-out")
        model.updateFadeDuration(id: id, segment: .fadeOut, seconds: 0.1)
        model.updateFadeDuration(id: id, segment: .fadeIn, seconds: 0.1)
        model.updateLayer(id: id) { $0.effect = .pop }
        model.updateLayer(id: id) { $0.effect = .fade }
        layer = try require(model.selectedLayer, "restored fade effect")
        require(abs(layer.fadeInFraction - 0.25) < 1e-12
                && abs(layer.fadeOutFraction - 0.25) < 1e-12,
                "switching effect preserves configured fade fractions")
        require(model.commitPendingSettings(), "edited probability and fades can be saved")
        require(store.settings.layers(for: .paw).first == layer,
                "saved settings contain final UI edits")
    }

    private static func testCurveDraftAndPreview(root: URL) throws {
        let directory = root.appendingPathComponent("curve-draft")
        // Force an autosave error without touching shared or real user settings.
        try Data("blocked".utf8).write(to: directory)
        let store = MotionThemeStore(directory: directory)
        let model = MotionStudioModel(store: store)
        let id = try require(model.selectedLayer?.id, "curve layer")
        let opacity = [
            MotionKeyframe(time: 0, value: 0.2),
            MotionKeyframe(time: 0.25, value: 0.8),
            MotionKeyframe(time: 0.625, value: 0.35),
            MotionKeyframe(time: 1, value: 0.95)
        ]
        let scale = [
            MotionKeyframe(time: 0, value: 0.4),
            MotionKeyframe(time: 0.125, value: 0.7),
            MotionKeyframe(time: 0.75, value: 1.2),
            MotionKeyframe(time: 1, value: 0.8)
        ]
        model.updateLayer(id: id) {
            $0.duration = 1
            $0.delay = 0.5
            $0.effect = .pop
            $0.opacityKeyframes = opacity
            $0.scaleKeyframes = scale
            $0.positionEasing = .easeInOut
        }
        let edited = try require(model.selectedLayer, "draft curve layer")
        require(edited.opacityKeyframes == opacity && edited.scaleKeyframes == scale
                && edited.positionEasing == .easeInOut, "draft retains independent overrides")
        require(!model.commitPendingSettings(), "failed curve autosave is observable")
        require(model.hasUnsavedChanges && model.selectedLayer == edited,
                "failed autosave keeps entire curve draft")
        require(store.settings == MotionSettings(), "failed autosave does not touch persisted theme")
        require(!model.select(part: .head), "failed save blocks navigation")

        let canvas = MotionStudioCanvasNSView()
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        canvas.configure(part: .paw, settings: model.settings, store: store,
                         background: .paper, zoom: 1)
        // scene = delay 0.5 + duration 1.0, at scene 2/3 the
        // layer-local time is 0.5, not 2/3.
        canvas.render(progress: 0.25)
        require(canvas.makeVisualState(in: bounds).renderedLayers(at: 0).isEmpty,
                "scrubbing before the whole-layer delay shows nothing")
        canvas.render(progress: 2.0 / 3.0)
        let frame = try require(canvas.makeVisualState(in: bounds).renderedLayers(at: 0).first,
                                "scrubbed curve frame")
        require(abs(frame.progress - 0.5) < 1e-9 && abs(frame.opacity - 0.5) < 1e-9
                && abs(frame.scale - 1.0) < 1e-9,
                "preview samples unsaved curves through production layer-local rendering")

        try FileManager.default.removeItem(at: directory)
        require(model.retryPendingSettings(), "curve retry saves after storage recovery")
        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == model.settings, "saved draft survives restart")
        let curveURL = root.appendingPathComponent("studio-curve.cutepower")
        try restarted.exportTheme(to: curveURL)

        // Duration edits must not renormalize already normalized keyframe times.
        model.updateLayer(id: id) {
            $0.duration = 1.5
            $0.effect = .fade
        }
        require(model.selectedLayer?.opacityKeyframes == opacity
                && model.selectedLayer?.scaleKeyframes == scale
                && model.selectedLayer?.positionEasing == .easeInOut,
                "effect/duration edits do not reset custom channels")
        model.updateLayer(id: id) { $0.opacityKeyframes = nil }
        require(model.selectedLayer?.opacityKeyframes == nil
                && model.selectedLayer?.scaleKeyframes == scale
                && model.selectedLayer?.positionEasing == .easeInOut,
                "disabling opacity only keeps scale and path overrides")
        require(model.commitPendingSettings(), "independent channel disable is persistent")
        let disabled = model.settings
        model.importTheme(from: curveURL)
        require(model.feedback?.kind == .success && model.selectedLayer == edited, "import refreshes model with original custom channels")
        model.restorePreviousTheme()
        require(model.settings == disabled && !model.canRestorePreviousTheme,
                "restoring prior snapshot refreshes exact enabled/disabled channel state")
        require(MotionThemeStore(directory: directory).settings == disabled,
                "disabled-channel snapshot survives restart")
    }

    @MainActor
    private static func testTimeUnitInput(root: URL) throws {
        let store = MotionThemeStore(directory: root.appendingPathComponent("curve-time-input"))
        let model = MotionStudioModel(store: store)
        let id = try require(model.selectedLayer?.id, "numeric time layer")
        let opacity = [
            MotionKeyframe(time: 0, value: 0),
            MotionKeyframe(time: 0.17, value: 0.8),
            MotionKeyframe(time: 0.73, value: 0.5),
            MotionKeyframe(time: 1, value: 1)
        ]
        model.updateLayer(id: id) {
            $0.duration = 0.62
            $0.opacityKeyframes = opacity
        }
        typealias Numeric = MotionStudioNumericField
        require(MotionStudioTimeUnit.milliseconds.display(0.62) == "620 ms"
                && MotionStudioTimeUnit.seconds.display(0.62) == "0.62 s",
                "time selector changes display units, not stored seconds")
        let parse = Numeric.Coordinator.parse
        require(parse("750", .milliseconds) == 750, "bare milliseconds stay in visible units")
        require(parse(" 750 MS ", .seconds) == 0.75, "explicit milliseconds convert to seconds")
        require(parse("0.75s", .milliseconds) == 750, "explicit seconds convert to milliseconds")
        require(parse("0.75", .seconds) == 0.75, "bare seconds stay in visible units")
        for value in ["", "abc", "nan", "inf", "1e308s", "1 ms s"] {
            require(parse(value, .milliseconds) == nil, "malformed/non-finite time: \(value)")
        }
        require(parse("25ms", nil) == nil, "time suffix not accepted in percent/size field")

        func durationField(_ unit: MotionStudioTimeUnit) -> Numeric {
            Numeric(value: Binding(get: { (model.selectedLayer?.duration ?? 0) * unit.scale },
                                   set: { displayed in model.updateLayer(id: id) {
                                       $0.duration = displayed / unit.scale
                                   }}),
                    range: (MotionSettings.pawDurationRange.lowerBound * unit.scale)...(MotionSettings.pawDurationRange.upperBound * unit.scale),
                    accessibilityName: "duration", unit: unit.symbol, timeUnit: unit)
        }
        let field = NSTextField()
        let coordinator = durationField(.milliseconds).makeCoordinator()
        func begin(_ text: String) {
            field.stringValue = text
            coordinator.controlTextDidBeginEditing(Notification(name: NSControl.textDidBeginEditingNotification,
                                                                object: field))
        }
        func finish(_ text: String) {
            field.stringValue = text
            coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification,
                                                               object: field))
        }
        func expectDuration(_ seconds: Double, _ message: String) {
            require(abs((model.selectedLayer?.duration ?? 0) - seconds) < 1e-12, message)
        }
        begin("620")
        finish("875")
        expectDuration(0.875, "875 ms commits as 0.875 seconds")
        begin("875")
        finish("0.925s")
        expectDuration(0.925, "explicit seconds work in milliseconds field")
        begin("925")
        finish("99999")
        expectDuration(2, "milliseconds input is clamped in displayed units")
        begin("2000")
        finish("bad")
        expectDuration(2, "invalid text preserves previous duration")

        // A representable refresh during active editing cannot reinterpret
        // the typed milliseconds in the newly visible seconds unit.
        begin("2000")
        coordinator.parent = durationField(.seconds)
        finish("750")
        expectDuration(0.75, "pending edit keeps the unit it began with")
        require(field.stringValue == "0.75", "editor redraw shows the new visible unit")
        begin("0.75")
        finish("620ms")
        expectDuration(0.62, "explicit ms accepted in seconds field")
        require(model.selectedLayer?.opacityKeyframes == opacity,
                "seconds/ms edits do not alter normalized keyframe times")

        // Delay and fade controls use the same visible-unit binding contract,
        // but the fade segment is persisted as a fraction of layer duration.
        let ms = MotionStudioTimeUnit.milliseconds
        let delayField = Numeric(value: Binding(get: { (model.selectedLayer?.delay ?? 0) * ms.scale },
                                                set: { displayed in model.updateLayer(id: id) {
                                                    $0.delay = displayed / ms.scale
                                                }}),
                                 range: 0...2000, accessibilityName: "delay", unit: ms.symbol, timeUnit: ms)
        field.stringValue = "125ms"
        delayField.makeCoordinator().submit(field)
        require(model.selectedLayer?.delay == 0.125, "125 ms delay persists as 0.125 seconds")
        model.updateLayer(id: id) {
            $0.opacityKeyframes = nil
            $0.effect = .fade
            $0.duration = 1
        }
        let segment = MotionStudioFadeSegment.fadeIn
        let fadeField = Numeric(value: Binding(get: {
            guard let layer = model.selectedLayer else { return 0 }
            return segment.seconds(for: layer) * ms.scale
        }, set: { model.updateFadeDuration(id: id, segment: segment, seconds: $0 / ms.scale) }),
                                range: 0...680, accessibilityName: "fade", unit: ms.symbol, timeUnit: ms)
        field.stringValue = "250"
        fadeField.makeCoordinator().submit(field)
        require(model.selectedLayer?.fadeInFraction == 0.25,
                "250 ms fade in is stored as 0.25 of a one-second layer")
        model.updateLayer(id: id) {
            $0.duration = 0.62
            $0.opacityKeyframes = opacity
        }
        require(model.commitPendingSettings(), "numeric duration, delay, fade and keyframes save together")
        let persisted = MotionThemeStore(directory: root.appendingPathComponent("curve-time-input"))
        let layer = try require(persisted.settings.layers(for: .paw).first, "restarted numeric layer")
        require(layer.duration == 0.62 && layer.delay == 0.125 && layer.fadeInFraction == 0.25
                && layer.opacityKeyframes == opacity,
                "duration/delay remain seconds and fade/keyframe time remain normalized")
    }

    private static func testPreviewProbabilityCycles(root: URL) throws {
        let store = MotionThemeStore(directory: root.appendingPathComponent("preview-probability"))
        var a = MotionLayer(part: .paw)
        var b = MotionLayer(part: .paw)
        a.appearanceProbability = 1
        b.appearanceProbability = 0
        let rolls = [0.2, 0.8, 0.9, 0.1, 0.4, 0.6]
        var calls = 0
        let playback = MotionStudioPlaybackController(sampleProbability: {
            defer { calls += 1 }
            return rolls[calls % rolls.count]
        })
        defer { playback.stopClock() }
        let canvas = MotionStudioCanvasNSView()
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)
        func configure() {
            var settings = MotionSettings()
            settings.setLayers([a, b], for: .paw)
            canvas.configure(part: .paw, settings: settings, store: store,
                             background: .paper, zoom: 1)
            playback.attach(canvas)
        }
        func visible() -> [UUID] {
            canvas.makeVisualState(in: bounds).compositions.flatMap { composition in
                composition.layers.map { $0.layer.id }
            }
        }
        configure()
        require(visible() == [a.id] && calls == 2,
                "probability endpoints and per-layer initial rolls")
        a.appearanceProbability = 0.5
        b.appearanceProbability = 0.5
        configure()
        require(visible() == [a.id] && calls == 2,
                "threshold edits reuse the samples even after endpoint probabilities")
        b.appearanceProbability = 0.85
        configure()
        require(visible() == [a.id, b.id] && calls == 2, "threshold change reacts immediately")
        b.appearanceProbability = 0.5
        configure()
        playback.scrub(to: 0.4)
        require(visible() == [a.id] && calls == 2, "scrub does not resample")
        playback.toggle(duration: 1)
        playback.advance(by: 0.2)
        require(visible() == [a.id] && calls == 2, "frames reuse samples")
        playback.pause()
        require(visible() == [a.id] && calls == 2, "pause and redraw reuse samples")
        playback.toggle(duration: 1)
        playback.advance(by: 0.5)
        require(visible() == [b.id] && calls == 4, "loop wrap obtains fresh samples")
        playback.replay(duration: 1)
        require(visible() == [a.id] && calls == 6, "explicit replay obtains fresh samples")
    }

    private static func settings(size: Double, pawID: UUID, headID: UUID) -> MotionSettings {
        let paw = MotionLayer(
            id: pawID,
            size: size,
            duration: 0.7,
            delay: 0,
            path: .rise,
            effect: .classic
        )
        let head = MotionLayer(
            id: headID,
            size: 88,
            duration: 2.1,
            delay: 0.1,
            path: .stationary,
            effect: .fade
        )
        return MotionSettings(layers: [.paw: [paw], .head: [head]])
    }

    private static func runMainLoop(for duration: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.02)))
        }
    }

    private static func require<T>(
        _ value: T?,
        _ message: String
    ) throws -> T {
        guard let value else {
            throw TestFailure(message: message)
        }
        return value
    }

    private static func require(
        _ condition: @autoclosure () -> Bool,
        _ message: String
    ) {
        guard condition() else {
            fputs("motion-studio-resilience-tests: FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}
