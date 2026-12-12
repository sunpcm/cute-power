import AppKit
import Foundation
import SwiftUI

@main
enum MotionStudioResilienceTests {
    // Only the opt-in menu integration run may take desktop focus.
    private static let activate = ProcessInfo.processInfo.environment["STUDIO_TEST_ACTIVATE"] == "1"

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        if activate {
            NSApp.setActivationPolicy(.accessory)
            NSApp.finishLaunching()
        } else {
            NSApp.setActivationPolicy(.prohibited)
        }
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

        try testEditHistory(root: root)
        try testWindowHistoryAndLayout(root: root)
        try testThemeProtection(root: root)
        try testWarningRecovery(root: root)
        try testConcurrentThemeRecovery(root: root)
        try testPlaybackTools(root: root)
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

    @MainActor
    private static func testWindowHistoryAndLayout(root: URL) throws {
        let oldMenu = NSApp.mainMenu
        if activate { MenuBarController.installApplicationMenu() }
        defer { if activate { NSApp.mainMenu = oldMenu } }
        let store = MotionThemeStore(directory: root.appendingPathComponent("menu"))
        let studio = MotionStudioWindow(store: store, onTryTyping: {})
        let window = studio.makeWindowIfNeeded()
        if activate {
            window.alphaValue = 0
            studio.show()
            // Process the normal AppKit activation events. The application's
            // menu and its nil targets must resolve through the real key window.
            let deadline = Date().addingTimeInterval(2)
            while NSApp.keyWindow !== window && Date() < deadline {
                if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02),
                                               inMode: .default, dequeue: true) {
                    NSApp.sendEvent(event)
                }
            }
            require(NSApp.keyWindow === window, "AppKit focused the real studio window")
        }
        defer { window.orderOut(nil) }
        let content = try require(window.contentView, "hosting view")
        window.setContentSize(NSSize(width: 960, height: 608))
        func views(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(views)
        }
        func checkLayout(_ name: String) throws {
            runMainLoop(for: 0.12)
            content.layoutSubtreeIfNeeded()
            require(content.bounds.size == NSSize(width: 960, height: 608),
                    "studio fits minimum size \(name) \(content.bounds)")
            let canvas = try require(views(content).compactMap { $0 as? MotionStudioCanvasNSView }.first,
                                     "real production canvas")
            require(canvas.bounds.width >= 470 && canvas.bounds.height >= 250,
                    "minimum editor preserves usable canvas \(canvas.bounds)")
            if let path = ProcessInfo.processInfo.environment["STUDIO_TEST_ARTIFACTS"] {
                let bitmap = try require(content.bitmapImageRepForCachingDisplay(in: content.bounds), "bitmap")
                content.cacheDisplay(in: content.bounds, to: bitmap)
                try require(bitmap.representation(using: .png, properties: [:]), "render")
                    .write(to: URL(fileURLWithPath: path).appendingPathComponent("\(name).png"))
            }
        }
        func key(_ redo: Bool, viaMenu: Bool = false) throws {
            let event = try require(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: redo ? [.command, .shift] : [.command], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: redo ? "Z" : "z",
                charactersIgnoringModifiers: redo ? "Z" : "z", isARepeat: false, keyCode: 6),
                "menu key event")
            if activate {
                let menu = try require(NSApp.mainMenu, "application menu")
                let edit = try require(menu.item(at: 1)?.submenu, "edit menu")
                edit.update()
                let item = try require(edit.item(at: redo ? 1 : 0), "edit action")
                require(item.target == nil && item.isEnabled && item.keyEquivalent.lowercased() == "z" &&
                        item.keyEquivalentModifierMask == event.modifierFlags,
                        "edit action enabled with matching modifiers")
                if viaMenu {
                    edit.performActionForItem(at: redo ? 1 : 0)
                } else {
                    NSApp.sendEvent(event)
                }
            } else {
                // Exercise the actual NSWindow and native field editor locally.
                // Never post a key to the application or redirect a menu target.
                require(!viaMenu && !window.isVisible && !window.isKeyWindow,
                        "offscreen shortcut requires a hidden non-key window")
                require(window.performKeyEquivalent(with: event), "studio handled offscreen shortcut")
            }
            runMainLoop(for: 0.04)
        }
        window.appearance = NSAppearance(named: .aqua)
        try checkLayout("light")
        let model = studio.model
        let id = try require(model.selectedLayerID, "menu layer")
        model.updateLayer(id: id) { $0.size = 41 }
        require(studio.commitPendingEdits(), "commit before menu")
        _ = window.makeFirstResponder(nil)
        try key(false)
        require(model.settings.pawSize == 19, "command-Z reaches studio history")
        try key(true)
        require(model.settings.pawSize == 41, "shift-command-Z redoes studio edit")

        if activate {
            try key(false, viaMenu: true)
            require(model.settings.pawSize == 19, "menu undo resolves to studio window")
            try key(true, viaMenu: true)
            require(model.settings.pawSize == 41, "menu redo resolves to studio window")
        }
        let field = try require(views(content).compactMap { $0 as? NSTextField }
            .first { $0.isEditable && $0.isEnabled }, "numeric field")
        field.selectText(nil)
        let editor = try require(window.firstResponder as? NSTextView, "native field editor")
        let original = editor.string
        editor.insertText("83", replacementRange: NSRange(location: 0, length: original.utf16.count))
        editor.breakUndoCoalescing()
        runMainLoop(for: 0.03)
        try key(false)
        require(editor.string == original && model.settings.pawSize == 41 && !model.canRedoEdit,
                "numeric editor consumes text undo")
        try key(true)
        require(editor.string == "83" && model.settings.pawSize == 41, "numeric editor consumes text redo")
        if activate {
            try key(false, viaMenu: true)
            require(editor.string == original, "menu undo targets numeric editor")
            try key(true, viaMenu: true)
            require(editor.string == "83", "menu redo targets numeric editor")
        }
        require(studio.commitPendingEdits() && model.settings != MotionSettings(pawSize: 41),
                "numeric field commits before switching")
        try key(false)
        require(model.settings == MotionSettings(pawSize: 41), "committed number is a studio step")
        let files = try makePNGs(root: root)
        require(model.replaceSequence(for: id, with: files), "layout sequence")
        window.appearance = NSAppearance(named: .darkAqua)
        try checkLayout("sequence-dark")
        try Data("broken".utf8).write(to: root.appendingPathComponent("menu/state.json"))
        store.retryLoad()
        require(store.loadWarning != nil, "warning layout fixture")
        try checkLayout("warning")
        if activate {
            print("studio: 960x608 light/dark/warning, AppKit shortcuts, menus and native text undo/redo PASS")
        } else {
            require(!window.isVisible && !window.isKeyWindow, "layout checks remained offscreen")
            print("studio: offscreen 960x608 light/dark/warning, window shortcuts and native text undo/redo PASS")
        }
    }

    private static func makePNGs(root: URL) throws -> [URL] {
        try [2, 10].map { number in
            let bitmap = try require(NSBitmapImageRep(bitmapDataPlanes: nil,
                pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0), "test bitmap")
            let pixels = try require(bitmap.bitmapData, "test pixels")
            for y in 0..<4 {
                for x in 0..<4 {
                    let offset = y * bitmap.bytesPerRow + x * 4
                    pixels[offset] = number == 2 ? 255 : 0
                    pixels[offset + 1] = 0
                    pixels[offset + 2] = number == 2 ? 0 : 255
                    pixels[offset + 3] = 255
                }
            }
            let url = root.appendingPathComponent("frame-\(number).png")
            try require(bitmap.representation(using: .png, properties: [:]), "test png").write(to: url)
            return url
        }
    }

    private static func testEditHistory(root: URL) throws {
        let directory = root.appendingPathComponent("history")
        let store = MotionThemeStore(directory: directory)
        let model = MotionStudioModel(store: store)
        let id = try require(model.selectedLayerID, "edit layer")
        let initial = model.settings
        model.setContinuousEditing(true)
        for size in 20...50 {
            model.updateLayer(id: id) { $0.size = Double(size) }
            if size == 35 { require(model.commitPendingSettings(), "autosave during gesture") }
        }
        model.setContinuousEditing(false)
        model.updateLayer(id: id) { $0.path = .rise }
        require(model.undoEdit() && model.selectedLayer?.size == 50, "discrete edit after drag")
        require(model.undoEdit() && model.settings == initial && !model.canUndoEdit,
                "drag including autosave undoes as one")
        require(model.redoEdit() && model.redoEdit() && model.selectedLayer?.path == .rise,
                "two redos")
        require(model.undoEdit(), "undo to branch")
        model.updateLayer(id: id) { $0.size = 50 }
        require(model.canRedoEdit, "no-op leaves redo intact")
        model.updateLayer(id: id) { $0.size = 33 }
        require(!model.canRedoEdit, "new branch invalidates redo")

        let files = try makePNGs(root: root)
        model.replaceImage(for: id, with: files[1])
        let still = try store.themeData()
        require(model.replaceSequence(for: id, with: files.reversed()), "import PNGs")
        let frames = try require(model.selectedLayer?.frames, "sequence frames")
        require(frames.count == 2 && model.imageName(for: frames[0].id) == files[0].lastPathComponent,
                "natural frame order")
        let rawSequence = try store.themeData()
        require(model.updateFrameHold(layerID: id, frameID: frames[0].id, milliseconds: 333),
                "edit hold")
        require(model.moveFrame(layerID: id, frameID: frames[0].id, offset: 1), "move frame")
        require(model.commitPendingSettings(), "commit frames")
        let reordered = try store.themeData()
        require(model.duplicateSelectedLayer(), "duplicate sequence")
        let copy = try require(model.selectedLayer, "selected copy")
        require(copy.id != id && model.selectedLayerIndex == 1 &&
                Set(copy.frames.map(\.id)).isDisjoint(with: frames.map(\.id)) &&
                copy.frames.map(\.holdMilliseconds) == [100, 333], "independent selected copy")
        let doubled = try store.themeData()
        require(model.deleteSelectedLayer() && model.selectedLayerID == id &&
                model.commitPendingSettings(), "delete selects surviving layer")
        for file in files { try FileManager.default.removeItem(at: file) }

        func expectDocument(_ data: Data, _ message: String) throws {
            let saved = try store.themeData()
            require(saved == data && model.settings == store.settings, message)
        }
        require(model.undoEdit() && model.selectedLayerID == copy.id, "restore deleted selection")
        try expectDocument(doubled, "deleted PNGs survive source and stored file removal")
        require(model.undoEdit() && model.selectedLayerID == id, "undo copy")
        try expectDocument(reordered, "copy leaves source intact")
        require(model.undoEdit() && model.undoEdit(), "undo frame order and hold")
        try expectDocument(rawSequence, "frame identities, bytes and timing")
        require(model.undoEdit(), "undo sequence import")
        try expectDocument(still, "restore replaced static image")
        for _ in 0..<5 { require(model.redoEdit(), "redo forward through deletion") }
        try expectDocument(reordered, "redo recovers whole portable sequence")
        let persisted = try MotionThemeStore(directory: directory).themeData()
        require(persisted == reordered && !store.canRestorePreviousTheme,
                "edit history neither consumes nor creates persistent recovery")
        model.restoreImage(for: id)
        require(model.image(for: id) == nil && model.undoEdit(), "restore default artwork is reversible")
        try expectDocument(reordered, "undo restore reinstates every PNG")
        for _ in 1..<8 { require(model.duplicateSelectedLayer(), "duplicate to capacity") }
        require(!model.canAddLayer && !model.duplicateSelectedLayer() && !model.addLayer()
                && model.layers.count == 8, "layer cap applies to new and duplicate")

        var history = MotionStudioHistory()
        let large = Data(repeating: 1, count: 25 * 1024 * 1024)
        let snapshot = MotionStudioHistory.Snapshot(settings: initial, part: .paw,
                                                     selection: [:], document: large)
        for _ in 0..<10 { history.record(snapshot) }
        require(history.byteCount == snapshot.cost * 3 &&
                history.byteCount <= MotionStudioHistory.maximumBytes, "shared undo/redo byte ceiling")
        history.didRestore(redoing: false, inverse: snapshot)
        require(history.byteCount == snapshot.cost * 3 && history.canRedo, "redo shares budget")
        let small = MotionStudioHistory.Snapshot(settings: initial, part: .paw,
                                                selection: [:], document: nil)
        for _ in 0..<90 { history.record(small) }
        require(history.byteCount == small.cost * MotionStudioHistory.maximumSteps &&
                !history.canRedo, "step limit")
        print("studio: drag, branching, full asset history, copy, capacity and budgets PASS")
    }

    private static func testThemeProtection(root: URL) throws {
        let store = MotionThemeStore(directory: root.appendingPathComponent("protected"))
        let studio = MotionStudioWindow(store: store, onTryTyping: {})
        let model = studio.model
        let files = try makePNGs(root: root)
        let id = try require(model.selectedLayerID, "protected layer")
        let fresh = try MotionThemeStore.originalThemeData()
        let file = root.appendingPathComponent("B.cutepower")
        try fresh.write(to: file)
        let bundleRoot = root.appendingPathComponent("Studio.bundle")
        let contents = bundleRoot.appendingPathComponent("Contents")
        let themes = contents.appendingPathComponent("Resources/BuiltInThemes")
        try FileManager.default.createDirectory(at: themes, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: [
            "CFBundleIdentifier": "local.cute-power.studio-test", "CFBundlePackageType": "BNDL"
        ], format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        try fresh.write(to: themes.appendingPathComponent("comboFirework.cutepower"))
        let bundle = try require(Bundle(url: bundleRoot), "test bundle")
        var captured: [Data] = []
        var blocked = true
        model.onBeforeThemeSwitch = { data in
            captured.append(data)
            if blocked { throw NSError(domain: "test", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "保护副本写入失败"]) }
        }
        require(model.replaceSequence(for: id, with: files), "ordinary edits bypass protection")
        model.updateLayer(id: id) { $0.size = 45 }
        require(studio.commitPendingEdits() && studio.window == nil, "headless draft flush")
        let original = try store.themeData()
        require(captured.isEmpty, "no protection for autosave")
        do {
            try model.applyThemeData(fresh)
            require(false, "apply must propagate a protection error")
        } catch {
            require(error.localizedDescription == "保护副本写入失败", "concrete error reaches caller")
        }
        model.importTheme(from: file)
        require(model.feedback?.message.contains("保护副本写入失败") == true, "file error shown")
        require(!model.applyBuiltInTheme(.comboFirework, in: bundle) &&
                model.feedback?.message.contains("保护副本写入失败") == true, "preset error shown")
        let afterFailure = try store.themeData()
        require(captured == [original, original, original] && original == afterFailure &&
                !store.canRestorePreviousTheme && model.selectedPart == .paw,
                "failure before mutation receives complete PNGs and preserves live state")
        require(model.undoEdit() && model.selectedLayer?.size == 19 && model.redoEdit(),
                "failed switches add no history")
        blocked = false
        try model.applyThemeData(fresh)
        require(captured.count == 4 && captured.last == original && store.canRestorePreviousTheme,
                "successful apply protects current theme")
        require(model.undoEdit() && model.redoEdit() && captured.count == 4 &&
                store.canRestorePreviousTheme, "undo and redo bypass protection and retain previous")
        blocked = true
        model.restorePreviousTheme()
        require(captured.last == fresh && model.feedback?.message.contains("保护副本写入失败") == true &&
                store.canRestorePreviousTheme && model.settings == MotionSettings(),
                "failed normal restore keeps single-use snapshot")
        blocked = false
        model.restorePreviousTheme()
        let restored = try store.themeData()
        require(restored == original && captured.count == 6 && !store.canRestorePreviousTheme,
                "successful normal restore protects current and consumes snapshot")
        require(model.undoEdit() && model.redoEdit() && !store.canRestorePreviousTheme &&
                captured.count == 6, "history cannot resurrect a consumed snapshot")
        model.importTheme(from: file)
        require(captured.last == original && model.feedback?.kind == .success, "file import protected")
        model.updateLayer(id: id) { $0.size = 40 }
        require(model.applyBuiltInTheme(.comboFirework, in: bundle) && captured.count == 8 &&
                model.selectedPart == .head, "preset protected after draft")
        let archived = MotionThemeStore(directory: root.appendingPathComponent("archived"))
        try archived.importTheme(data: captured[7])
        require(archived.settings.pawSize == 40 && model.undoEdit() && model.selectedPart == .paw &&
                model.selectedLayer?.size == 40, "archive and undo include last pending value")
        print("studio: all four protection routes, failures and one-shot recovery PASS")
    }

    private static func testWarningRecovery(root: URL) throws {
        let directory = root.appendingPathComponent("warning")
        let state = directory.appendingPathComponent("state.json")
        let seeded = MotionThemeStore(directory: directory)
        try seeded.update(MotionSettings(pawSize: 36))
        let previous = try Data(contentsOf: state)
        let broken = Data("broken state".utf8)
        try broken.write(to: state)
        let store = MotionThemeStore(directory: directory)
        let model = MotionStudioModel(store: store)
        model.onBeforeThemeSwitch = { _ in require(false, "no archiving a broken theme") }
        require(store.loadWarning != nil && !model.addLayer(), "warning blocks editing")
        model.retryLoad()
        let stillBroken = try Data(contentsOf: state)
        require(store.loadWarning != nil && stillBroken == broken, "retry leaves bad files untouched")
        try previous.write(to: state)
        model.retryLoad()
        require(store.loadWarning == nil && model.settings.pawSize == 36,
                "repaired file reloads into studio")
        let id = try require(model.selectedLayerID, "recovered layer")
        model.updateLayer(id: id) { $0.size = 38 }
        try broken.write(to: state)
        require(!model.commitPendingSettings() && store.loadWarning != nil, "failure mid-edit")
        model.recoverAsNew()
        require(model.hasUnsavedChanges && model.settings.pawSize == 38, "pending draft protected")
        try previous.write(to: state)
        model.retryLoad()
        require(model.hasUnsavedChanges && model.settings.pawSize == 38 &&
                model.retryPendingSettings(), "repair preserves retryable draft")

        let files = try makePNGs(root: root)
        let imported = MotionThemeStore(directory: root.appendingPathComponent("damaged-source"))
        try imported.replaceSequence(for: id, with: files)
        try store.importTheme(data: imported.themeData())
        let images = directory.appendingPathComponent("images")
        let image = try require(FileManager.default.contentsOfDirectory(at: images,
            includingPropertiesForKeys: nil).first, "current PNG file")
        try broken.write(to: image)
        let damaged = MotionStudioModel(store: MotionThemeStore(directory: directory))
        damaged.onBeforeThemeSwitch = { _ in require(false, "broken restore skips protection") }
        require(damaged.store.loadWarning != nil && damaged.canRestorePreviousTheme,
                "damaged PNG retains recovery option")
        damaged.restorePreviousTheme()
        require(damaged.store.loadWarning == nil && damaged.settings.pawSize == 38 &&
                !damaged.canRestorePreviousTheme && !damaged.canUndoEdit, "recover previous safely")
        try broken.write(to: state)
        let fresh = MotionStudioModel(store: MotionThemeStore(directory: directory))
        fresh.onBeforeThemeSwitch = { _ in require(false, "backup and new skips protection") }
        fresh.recoverAsNew()
        require(fresh.store.loadWarning == nil && fresh.settings == MotionSettings(),
                "explicit backup and new refreshes model")
        print("studio: damaged file, retry, pending draft, previous and backup/new PASS")
    }

    private static func testConcurrentThemeRecovery(root: URL) throws {
        let directory = root.appendingPathComponent("concurrent")
        let original = MotionThemeStore(directory: directory)
        try original.update(MotionSettings(pawSize: 32))
        let editor = MotionStudioModel(store: original)
        let id = try require(editor.selectedLayerID, "concurrent layer")
        editor.updateLayer(id: id) { $0.size = 48 }

        // Deliberately reuse the layer ID. Settings-only retries must never
        // silently convert another writer's new sequence into a static layer.
        let source = MotionThemeStore(directory: root.appendingPathComponent("new-v4"))
        try source.replaceSequence(for: id, with: makePNGs(root: root))
        let other = MotionThemeStore(directory: directory)
        try other.importTheme(data: source.themeData())
        let expected = try other.themeData()
        let manifest = directory.appendingPathComponent("state.json")
        let state = try Data(contentsOf: manifest)
        require(!editor.commitPendingSettings() && original.loadWarning != nil,
                "foreign theme blocks autosave")
        editor.retryLoad()
        require(original.loadWarning != nil && original.settings.pawSize == 32 &&
                editor.hasUnsavedChanges && editor.settings.pawSize == 48 &&
                !editor.retryPendingSettings() && !editor.undoEdit(),
                "retry cannot attach A's draft to B's theme")
        let persisted = try MotionThemeStore(directory: directory).themeData()
        let unchanged = try Data(contentsOf: manifest)
        require(state == unchanged && expected == persisted, "no manifest or PNG overwritten")
        editor.discardPendingSettings()
        require(!editor.hasUnsavedChanges && original.loadWarning != nil,
                "explicit discard does not write the stale theme")
        editor.retryLoad()
        let current = try original.themeData()
        require(original.loadWarning == nil && current == expected && !editor.canUndoEdit &&
                editor.selectedLayer?.frames.count == 2 &&
                editor.selectedLayer?.frames.allSatisfy { editor.image(for: $0.id) != nil } == true,
                "reload after discard adopts the other instance's full v4 theme")
        print("studio: concurrent writer, protected draft retry and explicit discard PASS")
    }

    private static func testPlaybackTools(root: URL) throws {
        let store = MotionThemeStore(directory: root.appendingPathComponent("inspection"))
        var a = MotionLayer(part: .paw), b = MotionLayer(part: .paw)
        a.appearanceProbability = 0
        a.delay = 0.15
        b.duration = 2
        var settings = MotionSettings()
        settings.setLayers([a, b], for: .paw)
        try store.update(settings)
        try store.replaceSequence(for: a.id, with: makePNGs(root: root))
        let model = MotionStudioModel(store: store)
        model.updateLayer(id: a.id) {
            $0.frames[0].holdMilliseconds = 1
            $0.frames[1].holdMilliseconds = 250
        }
        require(model.commitPendingSettings(), "save inspection fixture")
        let original = try store.themeData()
        let layer = try require(model.selectedLayer, "inspection layer")
        let canvas = MotionStudioCanvasNSView()
        canvas.configure(part: .paw, settings: model.settings, store: store, background: .ink, zoom: 1)
        let clock = MotionStudioPlaybackController(mode: .all)
        defer { clock.stopClock() }
        let bounds = CGRect(x: 0, y: 0, width: 500, height: 300)
        clock.attach(canvas)
        clock.select(duration: 2)
        clock.toggle(duration: 2)
        require(clock.isPlaying && clock.progress == 0, "first group playback begins at zero")
        clock.advance(by: 0.2)
        clock.pause()
        clock.advance(by: 1)
        require(clock.progress == 0.1 && canvas.makeVisualState(in: bounds).renderedLayers(at: 0).count == 2,
                "all bypasses even zero probability and pause freezes")
        clock.mode = .probability
        require(canvas.makeVisualState(in: bounds).renderedLayers(at: 0).map(\.layerID) == [b.id],
                "actual probability uses production filtering")
        clock.toggle(duration: 2)
        clock.advance(by: 0.2)
        require(clock.progress == 0.2, "resume continues")
        clock.loops = false
        clock.advance(by: 2)
        require(!clock.isPlaying && clock.progress == 1 &&
                canvas.makeVisualState(in: bounds).renderedLayers(at: 0).isEmpty,
                "single playback stops at scene end")
        clock.replay(duration: 2)
        require(clock.progress == 0 && clock.isPlaying, "replay resets")
        for index in layer.frames.indices {
            clock.inspectFrame(index, in: layer, duration: 2)
            let visible = canvas.makeVisualState(in: bounds).renderedLayers(at: 0)
            require(!clock.isPlaying && clock.frameIndex(in: layer) == index && visible.count == 1 &&
                    visible[0].layerID == a.id && visible[0].image === model.image(for: layer.frames[index].id),
                    "inspect exact PNG in isolated layer with delay and unequal holds")
        }
        let unchanged = try store.themeData()
        require(original == unchanged && canvas.settings == model.settings, "debug state never persists")
        print("studio: first play, pause, resume, single play, filtering and 1 ms PNG inspection PASS")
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
        require(!model.undoEdit() && model.canUndoEdit && !model.canRedoEdit,
                "failed pending save cannot advance history")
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
        _ = studio.makeWindowIfNeeded()
        defer { studio.window?.orderOut(nil) }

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
