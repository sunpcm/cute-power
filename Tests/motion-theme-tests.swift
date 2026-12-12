import CoreGraphics
import Combine
import Darwin
import Foundation
import ImageIO

@main
enum MotionThemeTests {
    private struct ThemeImagePayload {
        let name: String
        let data: Data
    }

    private struct ThemeFixture {
        let url: URL
        let settings: MotionSettings
        let layerIDs: [UUID]
        let imageNames: [String]
        let imageSizes: [(width: Int, height: Int)]
    }

    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 4, args[1] == "--store-writer", let size = Double(args[3]) {
            let writer = ConcurrentWriter(URL(fileURLWithPath: args[2]), size: size)
            FileHandle.standardOutput.write(Data([1]))
            guard FileHandle.standardInput.readData(ofLength: 1) == Data([1]) else { exit(2) }
            writer.save()
            exit(writer.saved ? 0 : (writer.rejected ? 1 : 2))
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-theme-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testSynchronousThemeReads(in: root)
        try testConcurrentWriters(in: root)
        try testDirectoryContention(in: root)
        try testLayerSettingsAndCompatibility(in: root)
        try testLayerExtensionCompatibilityAndValidation(in: root)
        try testCurveThemeCompatibilityAndAtomicRejection(in: root)
        try testDefaultsAndSettingsPersistence(in: root)
        try testImagePersistenceAndUpdates(in: root)
        try testMultiLayerImagesAndCleanup(in: root)
        try testPortableExportImport(in: root)
        try testPreviousThemeBackupAndRestore(in: root)
        try testVersionOneMigration(in: root)
        try testImportValidationAndRollback(in: root)
        try testCorruptLocalStateFallsBack(in: root)
        try testPNGImageSequences(in: root)
        try testPortableHistoryAndDuplication(in: root)
        try testIsolatedMigration(in: root)
        try testDamageRecovery(in: root)
        try testStaleDraftIsolation(in: root)
        print("motion-theme-tests: PASS")
    }

    private static func testSynchronousThemeReads(in root: URL) throws {
        let folder = root.appendingPathComponent("will-change")
        let a = root.appendingPathComponent("will-change-a.png")
        let b = root.appendingPathComponent("will-change-b.png")
        try writeImage(width: 15, height: 13, alpha: true, to: a, type: "public.png")
        try writeImage(width: 15, height: 13, alpha: true, to: b, type: "public.png", color: (0, 80, 60))
        let source = MotionThemeStore(directory: root.appendingPathComponent("will-change-source"))
        let paw = source.settings.layers(for: .paw)[0].id
        try source.replaceSequence(for: paw, with: [a, b, a])
        let sequence = try source.themeData()
        let store = MotionThemeStore(directory: folder)
        try store.replaceImage(for: paw, with: a)
        var reads: [Data?] = []
        let observation = store.objectWillChange.sink { reads.append(try? store.themeData()) }
        defer { observation.cancel() }

        func check(_ label: String, _ operation: () throws -> Void) throws {
            // Read the baseline independently: leave the editor's cache cold when possible.
            let before = try? MotionThemeStore(directory: folder).themeData()
            reads.removeAll()
            try operation()
            let after = try MotionThemeStore(directory: folder).themeData()
            require(!reads.isEmpty, "\(label): change observable even with identical settings")
            require(reads.allSatisfy { $0 == nil || $0 == before || $0 == after },
                    "\(label): synchronous reads never expose mixed generations")
            let exported = try store.themeData()
            require(exported == after, "\(label): callback cannot poison the portable cache")
        }

        try check("three-frame import") { try store.importTheme(data: sequence) }
        try check("parameter update") {
            var edit = store.settings
            edit.pawSize = 43
            try store.update(edit)
        }
        try check("previous theme") { try store.restorePreviousTheme() }
        try check("image-only replacement") { try store.replaceImage(for: paw, with: b) }
        try check("image-only restore") { try store.restoreImage(for: paw) }
        try check("history restore") { try store.importTheme(data: sequence, recordPrevious: false) }
        try check("switch to original") { try store.importTheme(data: MotionThemeStore.originalThemeData()) }
        try check("previous three-frame theme") { try store.restorePreviousTheme() }

        try store.importTheme(data: MotionThemeStore.originalThemeData())
        try store.replaceImage(for: paw, with: b)
        let name = try currentThemeImageFileNames(in: folder)[0]
        try Data("broken".utf8).write(to: folder.appendingPathComponent("images").appendingPathComponent(name))
        store.retryLoad()
        require(store.loadWarning != nil, "reentrant recovery fixture is damaged")
        try check("recovery swap") { try store.restorePreviousTheme() }
        let recovered = try store.themeData()
        require(recovered == sequence, "recovered sequence retains all three frame payloads")
        try Data("broken".utf8).write(to: folder.appendingPathComponent("state.json"))
        store.retryLoad()
        try check("rebuild") { try store.recoverAsNew() }
        print("motion-theme-tests: synchronous objectWillChange snapshots PASS")
    }

    // One result per queue, inspected only after both writers finish.
    private final class ConcurrentWriter {
        let store: MotionThemeStore
        let size: Double
        var saved = false
        var rejected = false

        init(_ directory: URL, size: Double) {
            store = MotionThemeStore(directory: directory)
            self.size = size
        }

        func save() {
            var edit = store.settings
            edit.pawSize = size
            do {
                try store.update(edit)
                saved = true
            } catch MotionThemeError.unreadableTheme {
                rejected = true
            } catch MotionThemeError.writeBusy {
                rejected = true
            } catch {}
        }
    }

    private static func testConcurrentWriters(in root: URL) throws {
        let queues = [DispatchQueue(label: "store.writer.a"), DispatchQueue(label: "store.writer.b")]
        for round in 0..<36 {
            let directory = root.appendingPathComponent("writers-\(round)")
            if round % 2 != 0 {
                try MotionThemeStore(directory: directory).update(MotionSettings(pawSize: 27))
            }
            let writers = [33.0, 45.0].map { ConcurrentWriter(directory, size: $0) }
            let ready = DispatchSemaphore(value: 0)
            let start = DispatchSemaphore(value: 0)
            let finished = DispatchGroup()
            for (queue, writer) in zip(queues, writers) {
                queue.async(group: finished) {
                    ready.signal()
                    start.wait()
                    writer.save()
                }
            }
            for _ in writers { ready.wait() }
            for _ in writers { start.signal() }
            require(finished.wait(timeout: .now() + 5) == .success, "writers finish without deadlock")
            let winners = writers.filter(\.saved)
            require(winners.count == 1 && writers.filter(\.rejected).count == 1,
                    "exactly one save succeeds from the same baseline in round \(round)")
            let disk = MotionThemeStore(directory: directory)
            require(disk.settings.pawSize == winners[0].size && disk.loadWarning == nil,
                    "acknowledged save is the durable winner")
        }

        // A process-local mutex alone cannot protect two running app copies.
        for seeded in [false, true] {
            let directory = root.appendingPathComponent("processes-\(seeded)")
            if seeded { try MotionThemeStore(directory: directory).update(MotionSettings(pawSize: 27)) }
            var children: [(Process, Pipe, Pipe)] = []
            for size in [33, 45] {
                let child = Process()
                child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
                child.arguments = ["--store-writer", directory.path, String(size)]
                let start = Pipe(), ready = Pipe()
                child.standardInput = start
                child.standardOutput = ready
                try child.run()
                children.append((child, start, ready))
            }
            for (_, _, ready) in children {
                require(ready.fileHandleForReading.readData(ofLength: 1) == Data([1]), "child read baseline")
            }
            for (_, start, _) in children { start.fileHandleForWriting.write(Data([1])) }
            for (child, _, _) in children { child.waitUntilExit() }
            let results = children.map { $0.0.terminationStatus }
            require(results.sorted() == [0, 1], "one process wins, one is rejected")
            let disk = MotionThemeStore(directory: directory)
            require(disk.settings.pawSize == (results[0] == 0 ? 33 : 45), "winning process owns manifest")
        }
        print("motion-theme-tests: 36 queue races and two process races PASS")
    }

    private static func testDirectoryContention(in root: URL) throws {
        let manager = FileManager.default
        func whileBusy(_ directory: URL, _ test: () throws -> Void) throws {
            let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            require(fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) == 0, "hold a competing directory lock")
            defer { close(fd) }
            try test()
        }
        let work = root.appendingPathComponent("contention")
        let target = work.appendingPathComponent("target")
        let legacy = work.appendingPathComponent("legacy")
        let preview = work.appendingPathComponent("preview")
        let source = MotionThemeStore(directory: legacy)
        try source.update(MotionSettings(pawSize: 29))
        try source.importTheme(data: MotionThemeStore.originalThemeData())
        let oldState = try Data(contentsOf: legacy.appendingPathComponent("state.json"))
        let state = target.appendingPathComponent("state.json")
        try manager.createDirectory(at: target, withIntermediateDirectories: false)
        try whileBusy(target) {
            let waiting = MotionThemeStore(directory: target, legacyDirectory: legacy)
            require(waiting.loadWarning != nil && !manager.fileExists(atPath: state.path),
                    "migration cannot replace a locked destination")
            try MotionThemeStore(directory: preview).update(MotionSettings(pawSize: 41))
            try manager.removeItem(at: preview)
        }
        let children = try manager.contentsOfDirectory(atPath: work.path)
        require(Set(children) == ["target", "legacy"], "no lock files or partial stages left behind")
        let migrated = MotionThemeStore(directory: target, legacyDirectory: legacy)
        require(migrated.canRestorePreviousTheme && migrated.loadWarning == nil, "migration retries after unlock")
        let before = try Data(contentsOf: state)
        try whileBusy(target) {
            expect(.writeBusy, "parameter save fails fast") { try migrated.update(MotionSettings(pawSize: 42)) }
            expect(.writeBusy, "one-shot restore fails fast") { try migrated.restorePreviousTheme() }
        }
        let after = try Data(contentsOf: state)
        require(before == after && migrated.canRestorePreviousTheme && migrated.loadWarning == nil,
                "contention does not consume the snapshot or mark files damaged")
        try migrated.restorePreviousTheme()
        require(migrated.settings.pawSize == 29, "normal restore retries after unlock")
        let broken = Data("{bad".utf8)
        try broken.write(to: state)
        let damaged = MotionThemeStore(directory: target, legacyDirectory: legacy)
        try whileBusy(target) {
            expect(.writeBusy, "recovery cannot bypass a competing writer") { try damaged.recoverAsNew() }
        }
        let retained = try Data(contentsOf: state)
        require(retained == broken && damaged.loadWarning != nil, "failed swap leaves damaged data in place")
        try damaged.recoverAsNew()
        let oldAfter = try Data(contentsOf: legacy.appendingPathComponent("state.json"))
        let oldNames = try manager.contentsOfDirectory(atPath: legacy.path)
        let newNames = try manager.contentsOfDirectory(atPath: target.path)
        require(oldAfter == oldState && Set(oldNames) == ["images", "state.json"] &&
                Set(newNames) == Set(oldNames), "no sidecar lock files in source or recovered theme")
        print("motion-theme-tests: directory contention, migration, restore and independent preview PASS")
    }

    private static func testPortableHistoryAndDuplication(in root: URL) throws {
        let directory = root.appendingPathComponent("history")
        let store = MotionThemeStore(directory: directory)
        let original = try MotionThemeStore.originalThemeData()
        let fresh = try store.themeData()
        require(fresh == original, "original portable theme exactly matches a clean store")
        let a = root.appendingPathComponent("history-a.png")
        let b = root.appendingPathComponent("history-b.png")
        try writeImage(width: 16, height: 19, alpha: true, to: a, type: "public.png")
        try writeImage(width: 16, height: 19, alpha: true, to: b, type: "public.png", color: (0, 90, 60))
        let paw = store.settings.layers(for: .paw)[0].id
        let head = store.settings.layers(for: .head)[0].id
        let last = try store.duplicateLayer(id: paw)
        try store.replaceSequence(for: paw, with: [a, b])
        try store.replaceImage(for: head, with: a)
        var edited = store.settings
        var layers = edited.layers(for: .paw)
        layers[0].frames[1].holdMilliseconds = 456
        layers[0].positionEasing = .easeOut
        layers[0].appearanceProbability = 0.25
        edited.setLayers(layers, for: .paw)
        try store.update(edited)
        let before = try store.themeData()
        let newPaw = try store.duplicateLayer(id: paw)
        let newHead = try store.duplicateLayer(id: head)
        let copied = store.settings.layers(for: .paw)
        require(copied.map(\.id) == [paw, newPaw, last], "duplicate immediately follows original")
        var expected = layers[0]
        expected.id = newPaw
        for index in expected.frames.indices { expected.frames[index].id = copied[1].frames[index].id }
        require(copied[1] == expected, "sequence duplicate preserves timing and all motion fields")
        _ = try store.settings.validated()
        let names = try currentThemeImageFileNames(in: directory)
        require(Set(names).count == 6, "static and sequence copies own distinct files")
        let full = try store.themeData()
        try store.restoreImage(for: paw)
        try store.restoreImage(for: head)
        let reopened = MotionThemeStore(directory: directory)
        require(reopened.imageName(for: newHead) == a.lastPathComponent, "static copy survives original deletion")
        require(reopened.imageName(for: copied[1].frames[1].id) == b.lastPathComponent,
                "sequence copy survives original deletion")
        try reopened.importTheme(data: original)
        try reopened.importTheme(data: before, recordPrevious: false)
        require(reopened.settings == edited, "portable history restores original IDs")
        let restored = try reopened.themeData()
        require(restored == before, "history round-trip retains exact asset bytes")
        try reopened.importTheme(data: full, recordPrevious: false)
        let manifest = directory.appendingPathComponent("state.json")
        let images = directory.appendingPathComponent("images")
        let filesBefore = try storedImageContents(in: images)
        let stateBefore = try Data(contentsOf: manifest)
        expect(.invalidTheme, "invalid history payload") {
            try reopened.importTheme(data: Data("{}".utf8), recordPrevious: false)
        }
        expect(.imageTooLarge, "bounded portable data") {
            try reopened.importTheme(data: Data(count: 32 * 1024 * 1024 + 1))
        }
        expect(.invalidSettings, "unknown duplicate layer") { _ = try reopened.duplicateLayer(id: UUID()) }
        let saved = directory.appendingPathComponent("saved")
        try FileManager.default.moveItem(at: manifest, to: saved)
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        expect(.writeFailed, "duplicate commit failure") { _ = try reopened.duplicateLayer(id: paw) }
        expect(.writeFailed, "history commit failure") {
            try reopened.importTheme(data: before, recordPrevious: false)
        }
        try FileManager.default.removeItem(at: manifest)
        try FileManager.default.moveItem(at: saved, to: manifest)
        let filesAfter = try storedImageContents(in: images)
        let stateAfter = try Data(contentsOf: manifest)
        let fullAfter = try reopened.themeData()
        require(filesBefore == filesAfter && stateBefore == stateAfter && full == fullAfter,
                "failed transactions leave disk and memory unchanged")
        let undo = MotionThemeStore(directory: directory)
        try undo.restorePreviousTheme()
        require(undo.settings.layers(for: .paw)[0].frames.isEmpty && undo.image(for: newHead) != nil &&
                undo.image(for: head) == nil, "history restores retain original one-shot rollback")
        while undo.settings.layers(for: .paw).count < MotionSettings.maximumLayers {
            _ = try undo.duplicateLayer(id: paw)
        }
        expect(.invalidSettings, "ninth layer") { _ = try undo.duplicateLayer(id: paw) }
        let limit = MotionThemeStore(directory: root.appendingPathComponent("duplicate-budget"))
        let square = root.appendingPathComponent("duplicate-budget.png")
        try writeImage(width: 1024, height: 1024, alpha: true, to: square, type: "public.png")
        try limit.replaceSequence(for: paw, with: Array(repeating: square, count: 17))
        let prior = try limit.themeData()
        expect(.sequencePixelBudgetExceeded, "copies count towards global frame pixel budget") {
            _ = try limit.duplicateLayer(id: paw)
        }
        let after = try limit.themeData()
        require(prior == after, "budget failure is atomic")
        // Incompressible RGB data exercises the independent 20 MiB byte limit.
        let byteRoot = root.appendingPathComponent("duplicate-byte-limit")
        let byteStore = MotionThemeStore(directory: byteRoot)
        try writeImage(width: 1024, height: 1024, alpha: false, to: square,
                       type: "public.png", noise: true)
        try byteStore.replaceImage(for: paw, with: square)
        let byteFiles = byteRoot.appendingPathComponent("images")
        let bytesPerLayer = try requireValue(storedImageContents(in: byteFiles).values.first?.count,
                                             "stored byte quota fixture")
        let allowed = (20 * 1024 * 1024) / bytesPerLayer
        require((1..<MotionSettings.maximumLayers).contains(allowed), "byte limit before layer count")
        for _ in 1..<allowed { _ = try byteStore.duplicateLayer(id: paw) }
        expect(.imageTooLarge, "duplicate counts against stored byte limit") {
            _ = try byteStore.duplicateLayer(id: paw)
        }
        let remaining = try FileManager.default.contentsOfDirectory(atPath: byteFiles.path)
        require(remaining.count == allowed && byteStore.settings.layers(for: .paw).count == allowed,
                "over-budget copy does not leak any file or layer")
        print("motion-theme-tests: portable history and duplication PASS")
    }

    private static func testIsolatedMigration(in root: URL) throws {
        let manager = FileManager.default
        let legacy = root.appendingPathComponent("old")
        let directory = root.appendingPathComponent("new")
        let old = MotionThemeStore(directory: legacy)
        let paw = old.settings.layers(for: .paw)[0].id
        let image = root.appendingPathComponent("migration.png")
        try writeImage(width: 19, height: 16, alpha: true, to: image, type: "public.png")
        try old.replaceSequence(for: paw, with: [image, image])
        let sequence = try old.themeData()
        let oldState = legacy.appendingPathComponent("state.json")
        let oldImages = legacy.appendingPathComponent("images")
        let originalJSON = try Data(contentsOf: oldState)
        let originalImages = try storedImageContents(in: oldImages)
        let blocker = root.appendingPathComponent("blocked")
        try Data([1]).write(to: blocker)
        let retry = MotionThemeStore(directory: blocker, legacyDirectory: legacy)
        require(retry.loadWarning != nil, "migration into a regular file must fail visibly")
        try manager.removeItem(at: blocker)
        retry.retryLoad()
        let retried = try retry.themeData()
        require(retry.loadWarning == nil && retried == sequence, "retry transfers the current v4 sequence")
        try retry.restoreImage(for: paw)
        let unchangedJSON = try Data(contentsOf: oldState)
        let unchangedImages = try storedImageContents(in: oldImages)
        require(originalJSON == unchangedJSON && originalImages == unchangedImages,
                "migration and later edits never touch the legacy source")

        try old.importTheme(data: MotionThemeStore.originalThemeData())
        try old.replaceImage(for: .head, with: image)
        let current = try old.themeData()
        try manager.createDirectory(at: directory.appendingPathComponent("images"), withIntermediateDirectories: true)
        let migrated = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        let manifest = directory.appendingPathComponent("state.json")
        let document = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as! [String: Any]
        let newData = try migrated.themeData()
        require(newData == current && document["version"] as? Int == 4 && migrated.canRestorePreviousTheme,
                "stateless destination migrates current static image and v4-only previous theme")
        // Simulate a subsequent 0.4 save and cleanup in its own directory.
        try old.importTheme(data: MotionThemeStore.originalThemeData())
        try old.restoreImage(for: .head)
        let reopened = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        let unchanged = try reopened.themeData()
        require(unchanged == current, "legacy saves cannot overwrite the new current theme")
        try reopened.restorePreviousTheme()
        let restored = try reopened.themeData()
        require(restored == sequence, "previous-only frame assets survive legacy cleanup")
        let protected = MotionThemeStore(directory: legacy, legacyDirectory: legacy)
        require(protected.loadWarning != nil, "overlapping migration roots are rejected")
        expect(.invalidDestination, "cannot export into legacy tree") {
            try reopened.exportTheme(to: legacy.appendingPathComponent("overwrite.cutepower"))
        }
        let badPrior = root.appendingPathComponent("bad-prior")
        try mutateJSON(at: oldState, to: oldState) { $0["previousTheme"] = "bad" }
        let usable = MotionThemeStore(directory: badPrior, legacyDirectory: legacy)
        require(usable.loadWarning == nil && !usable.canRestorePreviousTheme &&
                usable.settings == old.settings, "broken previous manifest leaves current editable")
        print("motion-theme-tests: isolated migration PASS")
    }

    private static func testStaleDraftIsolation(in root: URL) throws {
        let first = root.appendingPathComponent("draft-a.png")
        let second = root.appendingPathComponent("draft-b.png")
        try writeImage(width: 18, height: 13, alpha: true, to: first, type: "public.png")
        try writeImage(width: 18, height: 13, alpha: true, to: second, type: "public.png", color: (0, 90, 40))
        let source = MotionThemeStore(directory: root.appendingPathComponent("draft-sequence"))
        let paw = source.settings.layers(for: .paw)[0].id
        try source.replaceSequence(for: paw, with: [first, second])
        let sequence = try source.themeData()
        let directory = root.appendingPathComponent("draft-conflict")
        let state = directory.appendingPathComponent("state.json")
        let images = directory.appendingPathComponent("images")
        let writer = MotionThemeStore(directory: directory)
        try writer.update(MotionSettings(pawSize: 28))
        try writer.importTheme(data: MotionThemeStore.originalThemeData())
        let editor = MotionThemeStore(directory: directory)
        let staleRestore = MotionThemeStore(directory: directory)
        let original = editor.settings
        var draft = original
        draft.pawSize = 33
        try writer.importTheme(data: sequence)
        let stateBefore = try Data(contentsOf: state)
        let imagesBefore = try storedImageContents(in: images)
        expect(.unreadableTheme, "stale parameter save") { try editor.update(draft) }
        require(editor.loadWarning?.contains("磁盘") == true, "first collision explains disk conflict")
        editor.retryLoad(preservingCurrent: true)
        require(editor.loadWarning?.contains("磁盘") == true && editor.settings == original &&
                editor.image(for: paw) == nil && editor.canRestorePreviousTheme,
                "a draft retry cannot adopt another writer's v4 theme or rollback")
        editor.retryLoad(preservingCurrent: true)
        expect(.unreadableTheme, "repeated stale draft save") { try editor.update(draft) }
        expect(.unreadableTheme, "stale rollback after warning") { try editor.restorePreviousTheme() }
        expect(.unreadableTheme, "stale rollback as first operation") { try staleRestore.restorePreviousTheme() }
        require(staleRestore.loadWarning != nil, "direct restore detects a conflicting writer")
        expect(.unreadableTheme, "healthy concurrent state cannot be reset") { try editor.recoverAsNew() }
        let stateAfter = try Data(contentsOf: state)
        let imagesAfter = try storedImageContents(in: images)
        require(stateAfter == stateBefore && imagesAfter == imagesBefore,
                "stale operations leave both disk generations and frames untouched")
        editor.retryLoad()
        let accepted = try editor.themeData()
        require(editor.loadWarning == nil && accepted == sequence, "explicit discard permits adopting disk state")
        try editor.restorePreviousTheme()
        require(editor.settings == original, "reload adopts the writer's rollback, not the stale one")

        let empty = root.appendingPathComponent("draft-never-saved")
        let pending = MotionThemeStore(directory: empty)
        let creator = MotionThemeStore(directory: empty)
        try creator.importTheme(data: sequence)
        expect(.unreadableTheme, "first save collision") { try pending.update(draft) }
        pending.retryLoad(preservingCurrent: true)
        require(pending.loadWarning != nil && pending.settings == MotionSettings() &&
                !pending.canRestorePreviousTheme, "first-save draft has no disk baseline to replace")
        expect(.unreadableTheme, "first save remains blocked") { try pending.update(draft) }
        let firstSave = try MotionThemeStore(directory: empty).themeData()
        require(firstSave == sequence, "concurrent first save survives retry")

        let recoveredEmpty = root.appendingPathComponent("empty-repaired")
        let emptyDraft = MotionThemeStore(directory: recoveredEmpty)
        try FileManager.default.createDirectory(at: recoveredEmpty, withIntermediateDirectories: true)
        let invalidManifest = recoveredEmpty.appendingPathComponent("state.json")
        try Data("incomplete".utf8).write(to: invalidManifest)
        expect(.unreadableTheme, "interrupted concurrent first save") { try emptyDraft.update(draft) }
        emptyDraft.retryLoad(preservingCurrent: true)
        require(emptyDraft.loadWarning != nil, "an invalid first save is not an empty baseline")
        try FileManager.default.removeItem(at: invalidManifest)
        emptyDraft.retryLoad(preservingCurrent: true)
        try emptyDraft.update(draft)
        require(MotionThemeStore(directory: recoveredEmpty).settings == draft,
                "empty baseline can retry after an interrupted first save is removed")

        let same = root.appendingPathComponent("draft-same-manifest")
        let owner = MotionThemeStore(directory: same)
        try owner.importTheme(data: sequence)
        let held = MotionThemeStore(directory: same)
        var edited = held.settings
        edited.headSize = 101
        let names = try currentThemeImageFileNames(in: same)
        let folder = same.appendingPathComponent("images")
        let frame = folder.appendingPathComponent(names[1])
        let oldBytes = try Data(contentsOf: frame)
        let newBytes = try Data(contentsOf: folder.appendingPathComponent(names[0]))
        require(oldBytes != newBytes, "distinct PNG fixture bytes")
        let originalState = same.appendingPathComponent("state.json")
        let originalBytes = try Data(contentsOf: originalState)
        try Data("incomplete".utf8).write(to: originalState)
        expect(.unreadableTheme, "temporary damage during pending edit") { try held.update(edited) }
        held.retryLoad(preservingCurrent: true)
        require(held.loadWarning != nil && held.canRestorePreviousTheme && held.settings == owner.settings,
                "failed retry retains the original in-memory rollback")
        try originalBytes.write(to: originalState, options: .atomic)
        held.retryLoad(preservingCurrent: true)
        require(held.loadWarning == nil, "byte-identical manifest repair clears warning")
        try newBytes.write(to: frame, options: .atomic)
        expect(.unsupportedImage, "changed frame, unchanged manifest") { try held.update(edited) }
        let changed = try MotionThemeStore(directory: same).themeData()
        require(changed != sequence, "new frame yields a valid, different theme")
        held.retryLoad(preservingCurrent: true)
        require(held.loadWarning != nil && held.settings == owner.settings, "frame bytes are part of identity")
        expect(.unreadableTheme, "frame conflict blocks rollback") { try held.restorePreviousTheme() }
        let untouched = try MotionThemeStore(directory: same).themeData()
        require(untouched == changed, "frame conflict preserves healthy replacement")
        try oldBytes.write(to: frame, options: .atomic)
        held.retryLoad(preservingCurrent: true)
        let repaired = try held.themeData()
        require(held.loadWarning == nil && repaired == sequence, "exact repair permits retry")
        try held.update(edited)
        require(MotionThemeStore(directory: same).settings == edited, "draft saves only after repair")
        print("motion-theme-tests: two writers, draft retry and stale rollback PASS")
    }

    private static func testDamageRecovery(in root: URL) throws {
        let manager = FileManager.default
        let legacy = root.appendingPathComponent("broken-old")
        let directory = root.appendingPathComponent("recovery")
        let old = MotionThemeStore(directory: legacy)
        let paw = old.settings.layers(for: .paw)[0].id
        let image = root.appendingPathComponent("recovery.png")
        try writeImage(width: 11, height: 15, alpha: true, to: image, type: "public.png")
        try old.replaceImage(for: .head, with: image)
        let prior = try old.themeData()
        try old.importTheme(data: MotionThemeStore.originalThemeData())
        try old.replaceSequence(for: paw, with: [image, image])
        let current = try old.themeData()
        let frame = try currentThemeImageFileNames(in: legacy)[1]
        let broken = legacy.appendingPathComponent("images").appendingPathComponent(frame)
        let bytes = try Data(contentsOf: broken)
        let damage = Data("damaged frame".utf8)
        try damage.write(to: broken)
        let store = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        let state = directory.appendingPathComponent("state.json")
        require(store.loadWarning != nil && store.canRestorePreviousTheme &&
                !manager.fileExists(atPath: state.path), "bad frame prevents migration, retaining valid rollback")
        var edit = MotionSettings()
        edit.pawSize = 37
        expect(.unreadableTheme, "update blocked") { try store.update(edit) }
        expect(.unreadableTheme, "import blocked") { try store.importTheme(data: current) }
        expect(.unreadableTheme, "history blocked") { try store.importTheme(data: prior, recordPrevious: false) }
        expect(.unreadableTheme, "duplicate blocked") { _ = try store.duplicateLayer(id: paw) }
        expect(.unreadableTheme, "clear blocked") { try store.restoreImage(for: paw) }
        expect(.unreadableTheme, "replacement blocked") { try store.replaceImage(for: paw, with: image) }
        expect(.unreadableTheme, "sequence blocked") { try store.replaceSequence(for: paw, with: [image, image]) }
        expect(.unreadableTheme, "cannot snapshot fallback defaults") { _ = try store.themeData() }
        require(!manager.fileExists(atPath: state.path), "blocked operations cannot mark migration complete")
        let parent = root.appendingPathComponent("cannot-back-up")
        let target = parent.appendingPathComponent("target")
        let blocked = MotionThemeStore(directory: target, legacyDirectory: legacy)
        try Data([1]).write(to: parent)
        expect(.writeFailed, "backup cannot be created") { try blocked.recoverAsNew() }
        let stillDamaged = try Data(contentsOf: broken)
        require(stillDamaged == damage && blocked.loadWarning != nil && blocked.canRestorePreviousTheme,
                "backup failure keeps warning, source and restore option")
        try manager.removeItem(at: parent)
        try blocked.recoverAsNew()
        let backupNames = try manager.contentsOfDirectory(atPath: parent.path)
        let legacyBackup = try requireValue(backupNames.first(where: { $0.hasPrefix("target.backup-") }),
                                           "legacy recovery backup")
        let preserved = try Data(contentsOf: parent.appendingPathComponent(legacyBackup)
            .appendingPathComponent("images").appendingPathComponent(frame))
        require(preserved == damage && blocked.loadWarning == nil, "recovery retries with intact backup")
        let alternate = root.appendingPathComponent("old-restore")
        let oldRecovery = MotionThemeStore(directory: alternate, legacyDirectory: legacy)
        try oldRecovery.restorePreviousTheme()
        let fromOld = try oldRecovery.themeData()
        let savedDamage = try Data(contentsOf: broken)
        require(fromOld == prior && savedDamage == damage, "restore during migration never edits old files")
        try bytes.write(to: broken)
        store.retryLoad()
        let healthy = try store.themeData()
        require(healthy == current && store.loadWarning == nil, "repair and retry migrate entire current theme")

        let damagedFrame = directory.appendingPathComponent("images").appendingPathComponent(frame)
        try damage.write(to: damagedFrame)
        expect(.unsupportedImage, "running store detects changed asset before saving") { try store.update(edit) }
        require(store.loadWarning != nil, "runtime damage pauses writes")
        let reopened = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        require(reopened.loadWarning != nil && reopened.canRestorePreviousTheme,
                "broken new theme never falls back to healthy old state")
        let original = try Data(contentsOf: state)
        try reopened.restorePreviousTheme()
        let after = try reopened.themeData()
        require(after == prior && reopened.loadWarning == nil && !reopened.canRestorePreviousTheme,
                "explicit restore consumes previous snapshot and clears warning")
        func backups() throws -> [URL] {
            try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent.hasPrefix("recovery.backup-") }
        }
        let backup = try requireValue(backups().first, "recovery preserves damaged directory")
        let savedState = try Data(contentsOf: backup.appendingPathComponent("state.json"))
        let savedImage = try Data(contentsOf: backup.appendingPathComponent("images").appendingPathComponent(frame))
        require(savedState == original && savedImage == damage, "restore keeps exact bad state and frame bytes")
        try reopened.importTheme(data: current)
        try mutateJSON(at: state, to: state) { $0["settings"] = "broken" }
        let malformed = MotionThemeStore(directory: directory)
        require(malformed.loadWarning != nil && malformed.canRestorePreviousTheme,
                "malformed current settings still allow independent recovery")
        try malformed.restorePreviousTheme()
        let recovered = try malformed.themeData()
        require(recovered == prior, "recovered previous image is portable")
        let staticName = try currentThemeImageFileNames(in: directory)[0]
        let staticImage = directory.appendingPathComponent("images").appendingPathComponent(staticName)
        let staticBytes = try Data(contentsOf: staticImage)
        try staticBytes.dropLast(12).write(to: staticImage)
        let missingEnd = MotionThemeStore(directory: directory)
        require(missingEnd.loadWarning != nil, "truncated static PNG cannot silently become built-in artwork")
        try staticBytes.write(to: staticImage)
        missingEnd.retryLoad()
        require(missingEnd.image(for: .head) != nil && missingEnd.loadWarning == nil,
                "repairing static image restores current artwork")
        let badJSON = Data("{truncated".utf8)
        try badJSON.write(to: state)
        let reset = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        require(reset.loadWarning != nil, "bad JSON signals an explicit recovery decision")
        try reset.recoverAsNew()
        let records = try backups().map { try Data(contentsOf: $0.appendingPathComponent("state.json")) }
        require(records.contains(badJSON), "rebuild preserves original malformed JSON")
        let fresh = MotionThemeStore(directory: directory, legacyDirectory: legacy)
        require(fresh.settings == MotionSettings() && fresh.loadWarning == nil && !fresh.canRestorePreviousTheme,
                "new theme persists without unexpectedly re-migrating legacy data")
        try fresh.update(edit)
        expect(.invalidTheme, "healthy state cannot be reset through recovery") { try fresh.recoverAsNew() }
        print("motion-theme-tests: damage recovery PASS")
    }

    private static func testPNGImageSequences(in root: URL) throws {
        let directory = root.appendingPathComponent("sequence-source")
        let store = MotionThemeStore(directory: directory)
        let part = MotionPart.paw
        let id = store.settings.layers(for: part)[0].id
        let headID = store.settings.layers(for: .head)[0].id
        let colors: [(UInt8, UInt8, UInt8)] = [(160, 0, 0), (0, 160, 0), (0, 0, 160)]
        // Names are deliberately not alphabetically sorted.
        let names = ["z-red.png", "a-green.png", "m-blue.png"]
        let urls = names.map { root.appendingPathComponent($0) }
        for index in urls.indices {
            try writeImage(width: 24, height: 16, alpha: true, to: urls[index],
                           type: "public.png", color: colors[index])
        }
        let wrongSize = root.appendingPathComponent("sequence-wrong-size.png")
        try writeImage(width: 25, height: 16, alpha: true, to: wrongSize, type: "public.png")
        // A PNG suffix must not make actual JPEG data a valid sequence frame.
        let jpeg = root.appendingPathComponent("sequence-static.jpg")
        try writeImage(width: 24, height: 16, alpha: false, to: jpeg, type: "public.jpeg")
        let disguised = root.appendingPathComponent("sequence-jpeg.png")
        try FileManager.default.copyItem(at: jpeg, to: disguised)
        let largerA = root.appendingPathComponent("sequence-large-a.png")
        let largerB = root.appendingPathComponent("sequence-large-b.png")
        try writeImage(width: 2048, height: 1024, alpha: true, to: largerA, type: "public.png")
        try writeImage(width: 2050, height: 1025, alpha: true, to: largerB, type: "public.png")
        let missing = root.appendingPathComponent("sequence-missing.png")
        let stateURL = directory.appendingPathComponent("state.json")
        let imagesDirectory = directory.appendingPathComponent("images")
        let package = root.appendingPathComponent("sequence.cutepower")
        let staticPackage = root.appendingPathComponent("sequence-static.cutepower")

        func layer(_ target: MotionThemeStore) -> MotionLayer {
            target.settings.layers(for: part)[0]
        }
        func version(_ url: URL) throws -> Int {
            let document = try requireValue(
                JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                "sequence document")
            return try requireValue(document["version"] as? Int, "sequence document version")
        }
        func colorCheck(_ image: CGImage?, index: Int, label: String) throws {
            let image = try requireImage(image, label)
            require(image.width == 24 && image.height == 16, "\(label): dimensions")
            let context = try requireValue(CGContext(
                data: nil, width: 24, height: 16, bitsPerComponent: 8, bytesPerRow: 96,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                    CGImageAlphaInfo.premultipliedLast.rawValue), "sequence RGBA context")
            context.clear(CGRect(x: 0, y: 0, width: 24, height: 16))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 16))
            let pixels = try requireValue(context.data, "sequence RGBA pixels")
                .assumingMemoryBound(to: UInt8.self)
            let center = (8 * 24 + 12) * 4
            require((170...190).contains(Int(pixels[center + 3])), "\(label): partial alpha")
            require(pixels[3] == 0, "\(label): transparent corner")
            require(pixels[center + index] > 120, "\(label): expected color channel \(index)")
            for channel in 0..<3 where channel != index {
                require(pixels[center + channel] < 20, "\(label): unexpected color channel")
            }
        }
        func reject(_ label: String, _ operation: () throws -> Void) {
            do {
                try operation()
            } catch {
                return
            }
            fail("\(label): unexpectedly succeeded")
        }

        // JPEG remains valid for the old single-image API, and failed first
        // imports may not replace that image or alter the persisted manifest.
        require(layer(store).frames.isEmpty, "legacy layer has no sequence")
        require(layer(store).playbackDuration == layer(store).duration, "static duration fallback")
        try store.replaceImage(for: id, with: jpeg)
        try store.exportTheme(to: staticPackage)
        let oldSettings = store.settings
        let oldState = try Data(contentsOf: stateURL)
        let oldFiles = try storedImageContents(in: imagesDirectory)
        reject("single-frame batch") { try store.replaceSequence(for: id, with: [urls[0]]) }
        reject("mismatched source sizes") { try store.replaceSequence(for: id, with: [urls[0], wrongSize]) }
        reject("JPEG disguised as PNG") { try store.replaceSequence(for: id, with: [urls[0], disguised]) }
        reject("same ratio but mixed source dimensions") {
            try store.replaceSequence(for: id, with: [largerA, largerB])
        }
        reject("unreadable final frame") { try store.replaceSequence(for: id, with: [urls[0], urls[1], missing]) }
        reject("33-frame batch") {
            try store.replaceSequence(for: id, with: Array(repeating: urls[0], count: 33))
        }
        require(store.settings == oldSettings && store.imageName(for: id) == jpeg.lastPathComponent,
                "failed initial sequences preserve old single image")
        require(store.image(for: id) != nil, "failed initial sequences preserve loaded JPEG")
        let initialFiles = try storedImageContents(in: imagesDirectory)
        let initialState = try Data(contentsOf: stateURL)
        require(initialFiles == oldFiles && initialState == oldState, "failed batches leave no persistent changes")

        // Two layers using the same URLs still allocate disjoint asset IDs.
        try store.replaceSequence(for: id, with: urls)
        try store.replaceSequence(for: headID, with: Array(urls.prefix(2)))
        let original = layer(store).frames
        let head = store.settings.layers(for: .head)[0].frames
        require(original.count == 3 && head.count == 2, "sequence counts")
        require(original.map(\.holdMilliseconds) == [100, 100, 100], "default frame holds")
        let allIDs = original.map(\.id) + head.map(\.id) + [id, headID]
        require(Set(allIDs).count == allIDs.count, "asset IDs disjoint across both layers")
        for (index, frame) in original.enumerated() {
            require(store.imageName(for: frame.id) == names[index], "initial supplied frame order")
            try colorCheck(store.image(for: frame.id), index: index, label: names[index])
        }
        require(store.imageName(for: id) == names[0], "layer thumbnail uses first frame")
        try colorCheck(store.image(for: id), index: 0, label: "initial thumbnail")

        var edited = store.settings
        var paws = edited.layers(for: part)
        paws[0].frames = [original[2], original[0], original[1]]
        for (index, milliseconds) in [100, 200, 100].enumerated() {
            paws[0].frames[index].holdMilliseconds = milliseconds
        }
        paws[0].delay = 0.25
        edited.setLayers(paws, for: part)
        try store.update(edited)
        require(abs(layer(store).playbackDuration - 0.4) < 1e-9, "total unequal frame holds")
        require(abs(store.settings.sceneDuration(for: part) - 0.65) < 1e-9,
                "scene duration includes sequence and delay")

        let saved = store.settings
        let savedState = try Data(contentsOf: stateURL)
        let savedFiles = try storedImageContents(in: imagesDirectory)
        func requireSequence(_ target: MotionThemeStore, _ label: String) throws {
            require(target.settings == saved, "\(label): settings and frame order/timing")
            for (index, colorIndex) in [2, 0, 1].enumerated() {
                let asset = layer(target).frames[index]
                require(target.imageName(for: asset.id) == names[colorIndex], "\(label): asset name")
                try colorCheck(target.image(for: asset.id), index: colorIndex, label: label)
            }
            for (index, asset) in target.settings.layers(for: .head)[0].frames.enumerated() {
                require(target.imageName(for: asset.id) == names[index], "\(label): other layer name")
                try colorCheck(target.image(for: asset.id), index: index, label: label)
            }
            require(target.imageName(for: id) == names[2], "\(label): reordered thumbnail name")
            try colorCheck(target.image(for: id), index: 2, label: "\(label): reordered thumbnail")
        }

        // Validate illegal frame IDs/durations through the actual settings API.
        for millis in [0, 5001] {
            var invalid = saved
            var layers = invalid.layers(for: part)
            layers[0].frames[0].holdMilliseconds = millis
            invalid.setLayers(layers, for: part)
            reject("invalid frame hold \(millis)") { try store.update(invalid) }
        }
        for collision in [original[0], head[0]] {
            var invalid = saved
            var layers = invalid.layers(for: part)
            layers[0].frames[0] = collision
            invalid.setLayers(layers, for: part)
            reject("duplicate frame ID") { try store.update(invalid) }
        }
        // Reuse a layer ID in frame data via Codable, without assuming a
        // particular public initializer or mutability of MotionImageFrame.id.
        let frameJSON = try JSONSerialization.data(withJSONObject: ["id": headID.uuidString,
                                                                     "holdMilliseconds": 100])
        let collidingFrame = try JSONDecoder().decode(MotionImageFrame.self, from: frameJSON)
        var collisionSettings = saved
        var collisionLayers = collisionSettings.layers(for: part)
        collisionLayers[0].frames[0] = collidingFrame
        collisionSettings.setLayers(collisionLayers, for: part)
        reject("frame collides with a layer") { try store.update(collisionSettings) }

        reject("incomplete replacement preserves whole sequence") {
            try store.replaceSequence(for: id, with: [urls[1], missing])
        }
        try requireSequence(store, "after failed replacement")
        let afterFiles = try storedImageContents(in: imagesDirectory)
        let afterState = try Data(contentsOf: stateURL)
        require(afterFiles == savedFiles && afterState == savedState, "failed changes are disk-atomic")
        for url in urls { try FileManager.default.removeItem(at: url) }
        let reopened = MotionThemeStore(directory: directory)
        try requireSequence(reopened, "source deleted/reopen")
        try reopened.exportTheme(to: package)
        let sequenceVersion = try version(package)
        require(sequenceVersion == 4, "sequence exports v4")

        let recipientDirectory = root.appendingPathComponent("sequence-recipient")
        let recipient = MotionThemeStore(directory: recipientDirectory)
        try recipient.importTheme(from: package)
        try requireSequence(recipient, "cross-library import")
        let recipientReopened = MotionThemeStore(directory: recipientDirectory)
        try requireSequence(recipientReopened, "cross-library reopen")

        // Remove a named asset from the v4 package but retain frame metadata.
        let brokenPackage = root.appendingPathComponent("sequence-incomplete.cutepower")
        try mutateJSON(at: package, to: brokenPackage) { document in
            var images = document["images"] as! [[String: Any]]
            let index = images.firstIndex { $0["name"] as? String == names[2] }
            require(index != nil, "v4 contains third distinct frame payload")
            images.remove(at: index!)
            document["images"] = images
        }
        let recipientStateURL = recipientDirectory.appendingPathComponent("state.json")
        let recipientImagesDirectory = recipientDirectory.appendingPathComponent("images")
        let beforeImport = try Data(contentsOf: recipientStateURL)
        let beforeAssets = try storedImageContents(in: recipientImagesDirectory)
        reject("incomplete v4 import") { try recipientReopened.importTheme(from: brokenPackage) }
        try requireSequence(recipientReopened, "after incomplete v4 import")
        let afterImport = try Data(contentsOf: recipientStateURL)
        let afterAssets = try storedImageContents(in: recipientImagesDirectory)
        require(beforeImport == afterImport && beforeAssets == afterAssets,
                "incomplete portable batch leaves current and backup unchanged")

        try recipientReopened.importTheme(from: staticPackage)
        require(layer(recipientReopened).frames.isEmpty, "imports clear replaced sequence")
        let backupReopened = MotionThemeStore(directory: recipientDirectory)
        require(backupReopened.canRestorePreviousTheme, "sequence retained as previous theme")
        try backupReopened.restorePreviousTheme()
        try requireSequence(backupReopened, "previous sequence restored without sources")
        try requireSequence(MotionThemeStore(directory: recipientDirectory), "restored sequence reopened")

        // Static replacement and restore both clear frame IDs, not just the
        // thumbnail, and custom motion still determines v2 versus v3.
        try reopened.replaceImage(for: id, with: jpeg)
        require(layer(reopened).frames.isEmpty && reopened.image(for: id) != nil,
                "single JPEG clears sequence")
        for frame in original {
            require(reopened.image(for: frame.id) == nil && reopened.imageName(for: frame.id) == nil,
                    "single replacement drops old frame asset lookup")
        }
        try reopened.restoreImage(for: headID)
        require(reopened.settings.layers(for: .head)[0].frames.isEmpty &&
                reopened.image(for: headID) == nil, "restore built-in clears sequence")
        for frame in head {
            require(reopened.image(for: frame.id) == nil && reopened.imageName(for: frame.id) == nil,
                    "built-in restore drops old frame asset lookup")
        }
        require(layer(reopened).playbackDuration == layer(reopened).duration, "restored static duration")
        let downgraded = root.appendingPathComponent("sequence-downgraded.cutepower")
        try reopened.exportTheme(to: downgraded)
        let v2 = try version(downgraded)
        require(v2 == 2, "no remaining sequence or custom curves exports v2")
        var custom = reopened.settings
        var staticLayers = custom.layers(for: part)
        staticLayers[0].opacityKeyframes = [MotionKeyframe(time: 0, value: 1),
                                            MotionKeyframe(time: 0.25, value: 0.75),
                                            MotionKeyframe(time: 0.75, value: 0.25),
                                            MotionKeyframe(time: 1, value: 0)]
        custom.setLayers(staticLayers, for: part)
        try reopened.update(custom)
        try reopened.exportTheme(to: downgraded)
        let v3 = try version(downgraded)
        require(v3 == 3, "static theme with custom curves exports v3")
        let staticReopened = MotionThemeStore(directory: directory)
        require(staticReopened.settings == custom && staticReopened.image(for: id) != nil &&
                staticReopened.image(for: headID) == nil, "static downgrade survives reopen")
        // Exercise inclusive limits separately from the portability fixture.
        let limitStore = MotionThemeStore(directory: root.appendingPathComponent("sequence-limits"))
        let maximumURLs = try (0..<32).map { index -> URL in
            let url = root.appendingPathComponent("sequence-limit-\(index).png")
            try writeImage(width: 8, height: 8, alpha: true, to: url, type: "public.png")
            return url
        }
        try limitStore.replaceSequence(for: id, with: maximumURLs)
        var maximum = limitStore.settings
        var maximumLayers = maximum.layers(for: part)
        require(maximumLayers[0].frames.count == 32, "32-frame inclusive batch limit")
        require(Set(maximumLayers[0].frames.map(\.id)).count == 32, "32 distinct frame identities")
        maximumLayers[0].frames[0].holdMilliseconds = 1
        maximumLayers[0].frames[31].holdMilliseconds = 5000
        maximum.setLayers(maximumLayers, for: part)
        try limitStore.update(maximum)
        require(abs(layer(limitStore).playbackDuration - 8.001) < 1e-9,
                "1 and 5000 ms inclusive holds and long sequence duration")
        let maximumReopened = MotionThemeStore(directory: root.appendingPathComponent("sequence-limits"))
        require(maximumReopened.settings == maximum, "32-frame settings survive restart")
        require(maximumReopened.image(for: maximumLayers[0].frames[31].id) != nil,
                "last of 32 frame assets survives restart")
        print("motion-theme-tests: PNG sequences PASS")
    }

    private static func testLayerSettingsAndCompatibility(in root: URL) throws {
        var settings = MotionSettings()
        let pawID = try requireValue(settings.layers(for: .paw).first?.id, "default paw layer")
        let headID = try requireValue(settings.layers(for: .head).first?.id, "default head layer")
        require(pawID != headID, "default layer IDs are unique across the theme")
        require(
            settings.layers(for: .head).first?.path == .stationary,
            "default head relies on the peek effect without a second translation"
        )
        require(
            MotionPoint.coordinateRange == -160.0...160.0,
            "coordinate range belongs to MotionPoint"
        )
        require(
            MotionLayer.delayRange == 0.0...2.0,
            "delay range belongs to MotionLayer"
        )
        require(
            MotionSettings().layers(for: .paw).first?.id == pawID,
            "fresh default settings keep a reproducible paw layer ID"
        )

        settings.pawSize = 33
        settings.headDuration = 3.2
        require(settings.layers(for: .paw).first?.size == 33, "legacy paw size maps to first layer")
        require(
            settings.layers(for: .head).first?.duration == 3.2,
            "legacy head duration maps to first layer"
        )
        require(settings.layers(for: .paw).first?.id == pawID, "legacy alias preserves layer ID")

        var pawLayers = settings.layers(for: .paw)
        pawLayers[0].delay = 1.25
        let second = MotionLayer(
            size: 42,
            duration: 1.4,
            delay: 2,
            path: .arc,
            effect: .pop
        )
        pawLayers.append(second)
        settings.setLayers(pawLayers, for: .paw)
        require(settings.sceneDuration(for: .paw) == 3.4, "scene duration includes delay")
        _ = try settings.validated()

        let midpoint = MotionPath(
            start: MotionPoint(x: 0, y: 0),
            control: MotionPoint(x: 100, y: 200),
            end: MotionPoint(x: 200, y: 0)
        ).offset(at: 0.5)
        require(midpoint == MotionPoint(x: 100, y: 100), "quadratic path samples midpoint")
        require(
            MotionPath.arc.offset(at: .nan) == MotionPath.arc.start,
            "non-finite progress uses the path start"
        )

        var empty = settings
        empty.setLayers([], for: .head)
        expect(.invalidSettings, "last layer cannot be removed") {
            _ = try empty.validated()
        }

        var duplicateIDs = settings
        var headLayers = duplicateIDs.layers(for: .head)
        headLayers.append(
            MotionLayer(
                id: pawLayers[0].id,
                size: 96,
                duration: 2,
                delay: 0,
                path: .rise,
                effect: .fade
            )
        )
        duplicateIDs.setLayers(headLayers, for: .head)
        expect(.invalidSettings, "layer IDs are unique across both groups") {
            _ = try duplicateIDs.validated()
        }

        var tooManyLayers = settings
        tooManyLayers.setLayers(
            (0...MotionSettings.maximumLayers).map { _ in
                MotionLayer(part: .head)
            },
            for: .head
        )
        expect(.invalidSettings, "layer count is capped") {
            _ = try tooManyLayers.validated()
        }

        var invalidDelay = settings
        var invalidDelayLayers = invalidDelay.layers(for: .paw)
        invalidDelayLayers[0].delay = 2.01
        invalidDelay.setLayers(invalidDelayLayers, for: .paw)
        expect(.invalidSettings, "delay is bounded") {
            _ = try invalidDelay.validated()
        }

        var invalidCoordinate = settings
        var invalidPathLayers = invalidCoordinate.layers(for: .paw)
        invalidPathLayers[1].path.control.x = 161
        invalidCoordinate.setLayers(invalidPathLayers, for: .paw)
        expect(.invalidSettings, "path coordinates are bounded") {
            _ = try invalidCoordinate.validated()
        }

        let firstRandom = MotionLayer(part: .paw)
        let secondRandom = MotionLayer(part: .paw)
        require(firstRandom.id != secondRandom.id, "new part layers receive independent IDs")
    }

    private static func testLayerExtensionCompatibilityAndValidation(in root: URL) throws {
        let defaults = MotionSettings()
        for part in MotionPart.allCases {
            for layer in defaults.layers(for: part) + [MotionLayer(part: part)] {
                require(layer.appearanceProbability == 1, "default probability")
                require(layer.fadeInFraction == 0.22 && layer.fadeOutFraction == 0.32,
                        "default fade fractions")
            }
        }

        let fixture = try makeThemeFixture(named: "extension-v2", in: root, pawSize: 25)
        let directory = root.appendingPathComponent("extension-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        try store.importTheme(from: fixture.url)
        try requireTheme(store, matches: fixture, "extended v2")
        let oldURL = root.appendingPathComponent("legacy-v2.cutepower")
        let keys = ["appearanceProbability", "fadeInFraction", "fadeOutFraction"]
        func stripExtensions(_ document: inout [String: Any]) {
            var settings = document["settings"] as! [String: Any]
            var groups = settings["layers"] as! [String: [[String: Any]]]
            for part in MotionPart.allCases {
                for index in groups[part.rawValue]!.indices {
                    for key in keys { groups[part.rawValue]![index].removeValue(forKey: key) }
                }
            }
            settings["layers"] = groups
            document["settings"] = settings
        }
        try mutateJSON(at: fixture.url, to: oldURL, mutation: stripExtensions)
        try store.importTheme(from: oldURL)
        var legacyExpected = fixture.settings
        for part in MotionPart.allCases {
            var layers = legacyExpected.layers(for: part)
            for index in layers.indices {
                layers[index].appearanceProbability = 1
                layers[index].fadeInFraction = 0.22
                layers[index].fadeOutFraction = 0.32
                require(store.imageName(for: layers[index].id) != nil, "legacy v2 retains images")
            }
            legacyExpected.setLayers(layers, for: part)
        }
        require(store.settings == legacyExpected, "missing v2 fields default independently")
        let stateURL = directory.appendingPathComponent("state.json")
        let originalManifest = try Data(contentsOf: stateURL)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        let originalImages = try storedImageContents(in: imagesDirectory)

        let invalidCases: [(String, Any, MotionThemeError)] = [
            ("appearanceProbability", -0.001, .invalidSettings),
            ("appearanceProbability", 1.001, .invalidSettings),
            ("fadeInFraction", -0.001, .invalidSettings),
            ("fadeOutFraction", 1.001, .invalidSettings),
            ("fadeInFraction", 0.99, .invalidSettings),
            ("fadeOutFraction", "0.3", .invalidTheme),
            ("appearanceProbability", NSNull(), .invalidTheme),
        ]
        for (index, item) in invalidCases.enumerated() {
            let badURL = root.appendingPathComponent("bad-extension-\(index).cutepower")
            try mutateJSON(at: oldURL, to: badURL) { document in
                var settings = document["settings"] as! [String: Any]
                var groups = settings["layers"] as! [String: [[String: Any]]]
                groups["paw"]![0][item.0] = item.1
                settings["layers"] = groups
                document["settings"] = settings
            }
            expect(item.2, "invalid extension \(index)") { try store.importTheme(from: badURL) }
            require(store.settings == legacyExpected, "invalid import preserves settings")
            let manifest = try Data(contentsOf: stateURL)
            let images = try storedImageContents(in: imagesDirectory)
            require(manifest == originalManifest && images == originalImages,
                    "invalid import preserves both snapshots and image files")
        }

        let restarted = MotionThemeStore(directory: directory)
        try restarted.restorePreviousTheme()
        try requireTheme(restarted, matches: fixture, "restored extended v2")
        let reopened = MotionThemeStore(directory: directory)
        try requireTheme(reopened, matches: fixture, "persisted restored extension")
        try reopened.importTheme(from: oldURL)
        try mutateJSON(at: stateURL, to: stateURL) { document in
            stripExtensions(&document)
            var previous = document["previousTheme"] as! [String: Any]
            stripExtensions(&previous)
            document["previousTheme"] = previous
        }
        let legacyRestart = MotionThemeStore(directory: directory)
        require(legacyRestart.settings == legacyExpected, "legacy v2 persisted settings")
        try legacyRestart.restorePreviousTheme()
        require(legacyRestart.settings == legacyExpected, "legacy v2 previous snapshot defaults")
        for id in fixture.layerIDs {
            require(legacyRestart.imageName(for: id) != nil, "legacy snapshot retains layer image")
        }

        var boundary = defaults
        var paw = boundary.layers(for: .paw)
        paw[0].appearanceProbability = 0
        paw[0].fadeInFraction = 1
        paw[0].fadeOutFraction = 0
        boundary.setLayers(paw, for: .paw)
        _ = try boundary.validated()
        paw[0].fadeInFraction = 0.5
        paw[0].fadeOutFraction = 0.5.nextUp.nextUp
        boundary.setLayers(paw, for: .paw)
        _ = try boundary.validated()
        paw[0].fadeOutFraction = 0.500001
        boundary.setLayers(paw, for: .paw)
        expect(.invalidSettings, "combined fade exceeds tolerance") { _ = try boundary.validated() }
        for key in [\MotionLayer.appearanceProbability, \MotionLayer.fadeInFraction,
                    \MotionLayer.fadeOutFraction] {
            for invalid in [Double.nan, .infinity, -.infinity] {
                paw = defaults.layers(for: .paw)
                paw[0][keyPath: key] = invalid
                boundary.setLayers(paw, for: .paw)
                expect(.invalidSettings, "non-finite extension") { _ = try boundary.validated() }
            }
        }
    }

    private static func testCurveThemeCompatibilityAndAtomicRejection(in root: URL) throws {
        let legacy = try makeThemeFixture(named: "curves-legacy", in: root, pawSize: 25)
        let incoming = try makeThemeFixture(named: "curves-incoming", in: root, pawSize: 31)
        let directory = root.appendingPathComponent("curves-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let keys = ["opacityKeyframes", "scaleKeyframes", "positionEasing"]

        func version(at url: URL) throws -> Int {
            let document = try requireValue(
                JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                "read exported theme document"
            )
            return try requireValue(document["version"] as? Int, "exported theme version")
        }

        func mutateLayers(_ document: inout [String: Any],
                          _ change: (inout [String: [[String: Any]]]) -> Void) {
            var settings = document["settings"] as! [String: Any]
            var groups = settings["layers"] as! [String: [[String: Any]]]
            change(&groups)
            settings["layers"] = groups
            document["settings"] = settings
        }

        func points(_ values: [(Double, Double)]) -> [MotionKeyframe] {
            values.map { MotionKeyframe(time: $0.0, value: $0.1) }
        }
        func jsonPoints(_ values: [(Double, Double)]) -> [[String: Double]] {
            values.map { ["time": $0.0, "value": $0.1] }
        }

        let opacity = points([(0, 0), (0.2, 0.8), (0.65, 0.35), (1, 1)])
        let scale = points([(0, 2), (0.35, 0), (0.8, 1.6), (1, 0.4)])
        let plainVersion = try version(at: legacy.url)
        require(plainVersion == 2, "a theme without curve overrides still exports as v2")
        let missingURL = root.appendingPathComponent("curve-keys-absent.cutepower")
        try mutateJSON(at: legacy.url, to: missingURL) { document in
            mutateLayers(&document) { groups in
                for part in MotionPart.allCases {
                    for index in groups[part.rawValue]!.indices {
                        for key in keys { groups[part.rawValue]![index].removeValue(forKey: key) }
                    }
                }
            }
        }
        try store.importTheme(from: missingURL)
        try requireTheme(store, matches: legacy, "legacy v2 missing curve keys")
        for part in MotionPart.allCases {
            for layer in store.settings.layers(for: part) + [MotionLayer(part: part)] {
                require(layer.opacityKeyframes == nil && layer.scaleKeyframes == nil
                        && layer.positionEasing == .linear, "missing fields preserve legacy behavior")
            }
        }

        // Exercise each feature independently: no extra channel is required to trigger v3.
        let exportURL = root.appendingPathComponent("curves-roundtrip.cutepower")
        for feature in 0..<3 {
            var settings = legacy.settings
            var layers = settings.layers(for: .paw)
            switch feature {
            case 0: layers[0].opacityKeyframes = opacity
            case 1: layers[0].scaleKeyframes = scale
            default: layers[0].positionEasing = .easeOut
            }
            settings.setLayers(layers, for: .paw)
            try store.update(settings)
            try store.exportTheme(to: exportURL)
            let exported = try version(at: exportURL)
            require(exported == 3, "each custom channel independently requires v3: \(feature)")
            let restarted = MotionThemeStore(directory: directory)
            require(restarted.settings == settings, "individual channel survives restart")
        }
        try store.update(legacy.settings)
        try store.exportTheme(to: exportURL)
        let clearedVersion = try version(at: exportURL)
        require(clearedVersion == 2, "disabling all overrides restores ordinary v2 export")

        // Hand-authored v3, not just a round trip through the same encoder.
        let v3URL = root.appendingPathComponent("curves-handwritten-v3.cutepower")
        try mutateJSON(at: incoming.url, to: v3URL) { document in
            document["version"] = 3
            mutateLayers(&document) { groups in
                groups["paw"]![0]["opacityKeyframes"] = jsonPoints([(0, 0), (0.2, 0.8), (0.65, 0.35), (1, 1)])
                groups["paw"]![0]["positionEasing"] = "easeIn"
                groups["paw"]![1]["scaleKeyframes"] = jsonPoints([(0, 2), (0.35, 0), (0.8, 1.6), (1, 0.4)])
                groups["paw"]![1]["positionEasing"] = "easeOut"
                groups["head"]![0]["opacityKeyframes"] = groups["paw"]![0]["opacityKeyframes"]
                groups["head"]![0]["scaleKeyframes"] = groups["paw"]![1]["scaleKeyframes"]
                groups["head"]![0]["positionEasing"] = "easeInOut"
            }
        }
        var expected = incoming.settings
        var paws = expected.layers(for: .paw)
        paws[0].opacityKeyframes = opacity
        paws[0].positionEasing = .easeIn
        paws[1].scaleKeyframes = scale
        paws[1].positionEasing = .easeOut
        expected.setLayers(paws, for: .paw)
        var heads = expected.layers(for: .head)
        heads[0].opacityKeyframes = opacity
        heads[0].scaleKeyframes = scale
        heads[0].positionEasing = .easeInOut
        expected.setLayers(heads, for: .head)
        let custom = ThemeFixture(url: v3URL, settings: expected, layerIDs: incoming.layerIDs,
                                  imageNames: incoming.imageNames, imageSizes: incoming.imageSizes)
        try store.importTheme(from: v3URL)
        try requireTheme(store, matches: custom, "hand-authored v3")
        try store.exportTheme(to: exportURL)
        let v3Version = try version(at: exportURL)
        require(v3Version == 3, "combined custom channels export v3")
        let copy = MotionThemeStore(directory: root.appendingPathComponent("curves-copy"))
        try copy.importTheme(from: exportURL)
        try requireTheme(copy, matches: custom, "round trip through v3 exporter")
        let reopened = MotionThemeStore(directory: directory)
        try requireTheme(reopened, matches: custom, "v3 current theme after restart")
        try reopened.restorePreviousTheme()
        try requireTheme(reopened, matches: legacy, "v2 snapshot under v3 current theme")

        // Reverse direction: current v2, previous v3, also with distinct images.
        try reopened.importTheme(from: v3URL)
        try reopened.importTheme(from: missingURL)
        let mixed = MotionThemeStore(directory: directory)
        try requireTheme(mixed, matches: legacy, "v2 current theme under v3 snapshot")
        require(mixed.canRestorePreviousTheme, "v3 snapshot survives restart")
        let stateURL = directory.appendingPathComponent("state.json")
        let imagesURL = directory.appendingPathComponent("images", isDirectory: true)
        let savedManifest = try Data(contentsOf: stateURL)
        let savedImages = try storedImageContents(in: imagesURL)

        func requireUnchanged(_ label: String) throws {
            try requireTheme(mixed, matches: legacy, label)
            require(mixed.canRestorePreviousTheme, "\(label): preserves previous snapshot")
            let manifest = try Data(contentsOf: stateURL)
            let images = try storedImageContents(in: imagesURL)
            require(manifest == savedManifest && images == savedImages,
                    "\(label): no manifest/image writes or cleanup on rejection")
        }

        // Direct settings validation/update additionally covers non-JSON finite requirements.
        for key in [\MotionLayer.opacityKeyframes, \MotionLayer.scaleKeyframes] {
            let maximum = key == \MotionLayer.opacityKeyframes ? 1.0 : 2.0
            let valid = points([(0, 0), (0.2, maximum), (0.7, 0), (1, maximum)])
            var badCurves: [[MotionKeyframe]] = [
                [], Array(valid.prefix(3)), valid + [MotionKeyframe(time: 1, value: 0)],
                points([(0.01, 0), (0.2, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (0.7, 0), (0.99, maximum)]),
                points([(0, 0), (0.7, maximum), (0.2, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (0.2, 0), (1, maximum)]),
                points([(0, 0), (0, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (1, 0), (1, maximum)]),
                points([(0, 0), (-0.01, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (1.01, 0), (1, maximum)]),
                points([(0, -0.001), (0.2, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum + 0.001), (0.7, 0), (1, maximum)]),
            ]
            for invalid in [Double.nan, .infinity, -.infinity] {
                var badTime = valid; badTime[1].time = invalid
                var badValue = valid; badValue[2].value = invalid
                badCurves.append(contentsOf: [badTime, badValue])
            }
            var boundary = legacy.settings
            var group = boundary.layers(for: .head)
            group[1][keyPath: key] = valid
            boundary.setLayers(group, for: .head)
            _ = try boundary.validated()
            for (index, curve) in badCurves.enumerated() {
                var invalid = boundary
                group[1][keyPath: key] = curve
                invalid.setLayers(group, for: .head)
                expect(.invalidSettings, "invalid direct curve \(index)") { _ = try invalid.validated() }
                expect(.invalidSettings, "invalid update curve \(index)") { try mixed.update(invalid) }
                try requireUnchanged("invalid curve update \(index)")
            }
        }

        // Malformed portable payloads must reject atomically, even in a later head layer.
        for (key, maximum) in [("opacityKeyframes", 1.0), ("scaleKeyframes", 2.0)] {
            let valid = jsonPoints([(0, 0), (0.2, maximum), (0.7, 0), (1, maximum)])
            let cases: [Any] = [
                [], Array(valid.prefix(3)), valid + [["time": 1, "value": 0]],
                jsonPoints([(0.01, 0), (0.2, maximum), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (0.7, 0), (0.99, maximum)]),
                jsonPoints([(0, 0), (0.7, maximum), (0.2, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (0.2, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0, maximum), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (1, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, -0.001), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum + 0.001), (0.7, 0), (1, maximum)]),
                "not an array", [["time": 0], ["time": 0.2, "value": maximum],
                                 ["time": 0.7, "value": 0], ["time": 1, "value": maximum]],
                [["time": 0, "value": 0], ["time": "0.2", "value": maximum],
                 ["time": 0.7, "value": 0], ["time": 1, "value": maximum]]
            ]
            for (index, value) in cases.enumerated() {
                let badURL = root.appendingPathComponent("invalid-curve.cutepower")
                try mutateJSON(at: v3URL, to: badURL) { document in
                    mutateLayers(&document) { $0["head"]![1][key] = value }
                }
                do {
                    try mixed.importTheme(from: badURL)
                    fail("accepted invalid portable \(key) \(index)")
                } catch let error as MotionThemeError {
                    require(error.errorDescription == MotionThemeError.invalidSettings.errorDescription
                            || error.errorDescription == MotionThemeError.invalidTheme.errorDescription,
                            "invalid portable field reports validation/decoding error")
                }
                try requireUnchanged("invalid portable \(key) \(index)")
            }
        }
        for value in ["ease-in", 2, NSNull()] as [Any] {
            let badURL = root.appendingPathComponent("invalid-easing.cutepower")
            try mutateJSON(at: v3URL, to: badURL) { document in
                mutateLayers(&document) { $0["head"]![1]["positionEasing"] = value }
            }
            expect(.invalidTheme, "malformed position easing") { try mixed.importTheme(from: badURL) }
            try requireUnchanged("invalid position easing")
        }

        let final = MotionThemeStore(directory: directory)
        try final.restorePreviousTheme()
        try requireTheme(final, matches: custom, "v3 snapshot restored after all rejections")
        let finalRestart = MotionThemeStore(directory: directory)
        try requireTheme(finalRestart, matches: custom, "restored v3 survives restart")
        require(!finalRestart.canRestorePreviousTheme, "v3 restore remains one-shot")
    }

    private static func testDefaultsAndSettingsPersistence(in root: URL) throws {
        let directory = root.appendingPathComponent("settings-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        require(store.settings == MotionSettings(), "new store uses exact defaults")
        require(store.image(for: .paw) == nil, "new store has no custom paw")
        require(store.imageName(for: .head) == nil, "new store has no custom head")

        var changed = MotionSettings()
        changed.pawSize = 8
        changed.headSize = 160
        changed.pawDuration = 0.2
        changed.headDuration = 5
        try store.update(changed)
        require(store.settings == changed, "valid settings update immediately")

        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == changed, "settings survive restart")

        var belowMinimum = changed
        belowMinimum.pawSize = 7.999
        expect(.invalidSettings, "paw size below range") {
            try store.update(belowMinimum)
        }
        var aboveMaximum = changed
        aboveMaximum.headSize = 160.001
        expect(.invalidSettings, "head size above range") {
            try store.update(aboveMaximum)
        }
        var nonFinite = changed
        nonFinite.pawDuration = .nan
        expect(.invalidSettings, "non-finite duration") {
            try store.update(nonFinite)
        }

        require(store.settings == changed, "invalid settings leave in-memory state unchanged")
        let afterFailures = MotionThemeStore(directory: directory)
        require(afterFailures.settings == changed, "invalid settings never overwrite disk state")
    }

    private static func testImagePersistenceAndUpdates(in root: URL) throws {
        let directory = root.appendingPathComponent("image-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let sourceDirectory = root.appendingPathComponent("image-sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        var imageChanges = 0
        let observation = store.objectWillChange.sink { imageChanges += 1 }
        defer { observation.cancel() }

        let transparentURL = sourceDirectory.appendingPathComponent("transparent.png")
        try writeImage(width: 80, height: 40, alpha: true, to: transparentURL, type: "public.png")
        let changesBeforeReplace = imageChanges
        try store.replaceImage(for: .paw, with: transparentURL)
        require(imageChanges > changesBeforeReplace, "image replacement publishes a change")

        let paw = try requireImage(store.image(for: .paw), "transparent PNG is cached")
        require(paw.width == 80 && paw.height == 40, "small PNG keeps its exact ratio")
        require(paw.alphaInfo != .none, "transparent PNG keeps an alpha channel")
        require(store.imageName(for: .paw) == "transparent.png", "source basename is retained")

        let orientedURL = sourceDirectory.appendingPathComponent("oriented.jpg")
        try writeImage(
            width: 80,
            height: 40,
            alpha: false,
            to: orientedURL,
            type: "public.jpeg",
            orientation: 6
        )
        try store.replaceImage(for: .head, with: orientedURL)
        let head = try requireImage(store.image(for: .head), "JPEG is cached")
        require(head.width == 40 && head.height == 80, "EXIF orientation is applied to the JPEG")

        try FileManager.default.removeItem(at: transparentURL)
        try FileManager.default.removeItem(at: orientedURL)

        let imageDirectory = directory.appendingPathComponent("images", isDirectory: true)
        let before = try storedImageContents(in: imageDirectory)
        var updated = MotionSettings()
        updated.pawSize = 32
        updated.headDuration = 3.1
        try store.update(updated)
        let after = try storedImageContents(in: imageDirectory)
        require(before == after, "settings-only updates do not rewrite image files")

        let beforeRestart = try storedImageContents(in: imageDirectory)
        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == updated, "image store settings survive restart")
        let restartedPaw = try requireImage(restarted.image(for: .paw), "PNG survives restart")
        let restartedHead = try requireImage(restarted.image(for: .head), "JPEG survives restart")
        require(restartedPaw.width == 80 && restartedPaw.height == 40, "restart preserves paw ratio")
        require(restartedHead.width == 40 && restartedHead.height == 80, "restart preserves orientation")
        require(restarted.imageName(for: .head) == "oriented.jpg", "display name survives restart")
        let afterRestart = try storedImageContents(in: imageDirectory)
        require(
            afterRestart == beforeRestart,
            "restart validates stored PNG bytes without rewriting them"
        )

        let oversizedURL = sourceDirectory.appendingPathComponent("wide.png")
        try writeImage(width: 8_193, height: 1, alpha: true, to: oversizedURL, type: "public.png")
        expect(.imageTooLarge, "image beyond maximum dimension") {
            try store.replaceImage(for: .paw, with: oversizedURL)
        }
        require(store.imageName(for: .paw) == "transparent.png", "oversized image is rejected before commit")

        let damagedURL = sourceDirectory.appendingPathComponent("damaged.png")
        var damaged = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        damaged.append(Data(repeating: 0, count: 64))
        try damaged.write(to: damagedURL)
        expect(.unsupportedImage, "damaged PNG content") {
            try store.replaceImage(for: .head, with: damagedURL)
        }
        require(store.imageName(for: .head) == "oriented.jpg", "damaged image leaves old image intact")

        let animatedURL = sourceDirectory.appendingPathComponent("animated.gif")
        try writeAnimatedGIF(to: animatedURL)
        expect(.unsupportedImage, "animated image format") {
            try store.replaceImage(for: .paw, with: animatedURL)
        }

        let changesBeforeRestore = imageChanges
        try store.restoreImage(for: .paw)
        require(imageChanges > changesBeforeRestore, "image restore publishes a change")
        require(store.image(for: .paw) == nil, "restore removes the custom image")
        require(MotionThemeStore(directory: directory).image(for: .paw) == nil,
                "restore is durable")
    }

    private static func testMultiLayerImagesAndCleanup(in root: URL) throws {
        let directory = root.appendingPathComponent("multi-layer-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let importedDirectory = root.appendingPathComponent("multi-imported", isDirectory: true)
        let recipient = MotionThemeStore(directory: importedDirectory)
        let recipientDefaultIDs = Set(
            MotionPart.allCases.flatMap { recipient.settings.layers(for: $0).map(\.id) }
        )

        let sourceIDs = (0..<4).map { _ in UUID() }
        require(Set(sourceIDs).count == 4, "source layers use four unique IDs")
        require(
            recipientDefaultIDs.isDisjoint(with: Set(sourceIDs)),
            "source layer IDs differ completely from recipient defaults"
        )

        let pawFirst = MotionLayer(
            id: sourceIDs[0],
            size: 24,
            duration: 0.7,
            delay: 0,
            path: .stationary,
            effect: .classic
        )
        let pawSecond = MotionLayer(
            id: sourceIDs[1],
            size: 38,
            duration: 1.1,
            delay: 0.45,
            path: .arc,
            effect: .pop
        )
        let headFirst = MotionLayer(
            id: sourceIDs[2],
            size: 80,
            duration: 1.2,
            delay: 0,
            path: .stationary,
            effect: .classic
        )
        let headSecond = MotionLayer(
            id: sourceIDs[3],
            size: 120,
            duration: 1.6,
            delay: 0.8,
            path: .arc,
            effect: .fade
        )
        let settings = MotionSettings(
            layers: [
                .paw: [pawFirst, pawSecond],
                .head: [headFirst, headSecond],
            ]
        )
        try store.update(settings)

        let imageFixtures: [(URL, Int, Int, (UInt8, UInt8, UInt8))] = [
            (root.appendingPathComponent("multi-paw-first.png"), 24, 12, (231, 81, 41)),
            (root.appendingPathComponent("multi-paw-second.png"), 36, 18, (42, 151, 211)),
            (root.appendingPathComponent("multi-head-first.png"), 48, 30, (73, 191, 93)),
            (root.appendingPathComponent("multi-head-second.png"), 64, 40, (181, 65, 211)),
        ]
        for (index, fixture) in imageFixtures.enumerated() {
            try writeImage(
                width: fixture.1,
                height: fixture.2,
                alpha: true,
                to: fixture.0,
                type: "public.png",
                color: fixture.3
            )
            try store.replaceImage(for: sourceIDs[index], with: fixture.0)
        }

        require(store.imageName(for: pawSecond.id) == "multi-paw-second.png",
                "non-first layer image replacement is keyed by layer ID")
        let nonFirstImage = try requireImage(
            store.image(for: pawSecond.id),
            "non-first layer image is cached"
        )
        require(nonFirstImage.width == 36 && nonFirstImage.height == 18,
                "non-first layer image keeps its dimensions")

        let exported = root.appendingPathComponent("multi.cutepower")
        try store.exportTheme(to: exported)
        let sourceImages = try themeImagePayloads(at: exported)
        require(sourceImages.count == 4, "source export contains four distinct layer images")

        let imported = MotionThemeStore(directory: importedDirectory)
        try imported.importTheme(from: exported)
        require(imported.settings == settings, "all layer geometry round-trips")
        for (index, fixture) in imageFixtures.enumerated() {
            require(
                imported.imageName(for: sourceIDs[index]) == fixture.0.lastPathComponent,
                "import exposes image name for layer \(index + 1)"
            )
            let image = try requireImage(
                imported.image(for: sourceIDs[index]),
                "import exposes image for layer \(index + 1)"
            )
            require(
                image.width == fixture.1 && image.height == fixture.2,
                "import preserves pixel dimensions for layer \(index + 1)"
            )
        }

        let recipientImagesDirectory = importedDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let sentinelURL = recipientImagesDirectory.appendingPathComponent(
            "unlisted-sentinel.txt"
        )
        let sentinelDirectory = recipientImagesDirectory.appendingPathComponent(
            "another-instance",
            isDirectory: true
        )
        try Data("keep me".utf8).write(to: sentinelURL, options: .atomic)
        try FileManager.default.createDirectory(
            at: sentinelDirectory,
            withIntermediateDirectories: false
        )

        let restarted = MotionThemeStore(directory: importedDirectory)
        require(restarted.settings == settings, "all imported layers survive restart")
        require(
            FileManager.default.fileExists(atPath: sentinelURL.path),
            "store startup does not delete unlisted image files"
        )
        require(
            FileManager.default.fileExists(atPath: sentinelDirectory.path),
            "store startup does not delete unrelated image subdirectories"
        )
        try FileManager.default.removeItem(at: sentinelURL)
        try FileManager.default.removeItem(at: sentinelDirectory)
        let stateURL = importedDirectory.appendingPathComponent("state.json")
        let stateDocument = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))
                as? [String: Any],
            "read restarted recipient state"
        )
        let stateImages = try requireValue(
            stateDocument["images"] as? [[String: Any]],
            "read restarted recipient images"
        )
        require(stateImages.count == 4, "restarted recipient state references all four images")

        let restartedExport = root.appendingPathComponent("multi-restarted.cutepower")
        try restarted.exportTheme(to: restartedExport)
        let restartedImages = try themeImagePayloads(at: restartedExport)
        require(restartedImages.count == 4, "restarted recipient re-exports four images")
        for layerID in sourceIDs {
            let source = try requireValue(sourceImages[layerID], "source image payload")
            let destination = try requireValue(restartedImages[layerID], "restarted image payload")
            require(destination.name == source.name, "restart preserves image name by layer ID")
            require(destination.data == source.data, "restart preserves exact PNG pixels by layer ID")
        }

        var pruned = restarted.settings
        var prunedLayers = pruned.layers(for: .paw)
        prunedLayers.removeAll { $0.id == pawSecond.id }
        pruned.setLayers(prunedLayers, for: .paw)
        try restarted.update(pruned)
        require(restarted.image(for: pawSecond.id) == nil,
                "removed layer image is evicted from memory")
        require(restarted.imageName(for: pawSecond.id) == nil,
                "removed layer image name is evicted")
        let storedDirectory = importedDirectory.appendingPathComponent("images", isDirectory: true)
        let storedAfterPrune = try storedImageContents(in: storedDirectory)
        require(storedAfterPrune.count == 3,
                "removed layer image file is deleted")

        let prunedRestart = MotionThemeStore(directory: importedDirectory)
        require(prunedRestart.settings.layers(for: .paw).map(\.id) == prunedLayers.map(\.id),
                "pruned layer list survives restart")
        require(prunedRestart.imageName(for: headSecond.id) == "multi-head-second.png",
                "retained later head image survives pruning and restart")

        var invalid = prunedRestart.settings
        invalid.setLayers([], for: .head)
        expect(.invalidSettings, "store rejects removal of final head layer") {
            try prunedRestart.update(invalid)
        }
        require(prunedRestart.settings == pruned, "failed layer deletion leaves settings intact")
        require(prunedRestart.imageName(for: headFirst.id) == "multi-head-first.png",
                "failed layer deletion leaves images intact")
    }

    private static func testPortableExportImport(in root: URL) throws {
        let sourceDirectory = root.appendingPathComponent("portable-source", isDirectory: true)
        let store = MotionThemeStore(directory: sourceDirectory)
        var settings = MotionSettings()
        settings.pawSize = 41
        settings.headSize = 144
        settings.pawDuration = 1.25
        settings.headDuration = 4.5
        try store.update(settings)

        let imageURL = root.appendingPathComponent("portable-paw.png")
        try writeImage(width: 120, height: 60, alpha: true, to: imageURL, type: "public.png")
        try store.replaceImage(for: .paw, with: imageURL)
        try FileManager.default.removeItem(at: imageURL)

        let storedDirectory = sourceDirectory.appendingPathComponent("images", isDirectory: true)
        let storedPNG = try storedImageContents(in: storedDirectory).values.first
        let storedPNGBytes = try requireValue(storedPNG, "stored PNG data")

        let exported = root.appendingPathComponent("portable.cutepower")
        try store.exportTheme(to: exported)
        let packageData = try Data(contentsOf: exported)
        let packageText = String(decoding: packageData, as: UTF8.self)
        require(!packageText.contains(root.path), "export contains no absolute source path")
        require(packageText.contains("portable-paw.png"), "export retains a display basename")
        let packageJSON = try requireValue(
            JSONSerialization.jsonObject(with: packageData) as? [String: Any],
            "parse exported theme"
        )
        let exportedImages = try requireValue(
            packageJSON["images"] as? [[String: Any]],
            "read exported images"
        )
        let exportedBase64 = try requireValue(
            exportedImages.first?["data"] as? String,
            "read exported image data"
        )
        require(
            Data(base64Encoded: exportedBase64) == storedPNGBytes,
            "export reuses canonical PNG bytes without another encode"
        )

        let moved = root.appendingPathComponent("moved-portable.cutepower")
        try FileManager.default.moveItem(at: exported, to: moved)

        let recipientDirectory = root.appendingPathComponent("portable-recipient", isDirectory: true)
        let recipient = MotionThemeStore(directory: recipientDirectory)
        try recipient.importTheme(from: moved)
        require(recipient.settings == settings, "import restores settings")
        let importedPaw = try requireImage(recipient.image(for: .paw), "import restores bundled image")
        require(importedPaw.width == 120 && importedPaw.height == 60, "import preserves image ratio")
        require(recipient.imageName(for: .paw) == "portable-paw.png", "import preserves display name")

        let restarted = MotionThemeStore(directory: recipientDirectory)
        require(restarted.settings == settings, "imported settings survive restart")
        let restartedPaw = try requireImage(restarted.image(for: .paw), "imported image survives restart")
        require(restartedPaw.width == 120 && restartedPaw.height == 60, "restart preserves imported ratio")

        let invalidDestination = root.appendingPathComponent("portable.zip")
        expect(.invalidDestination, "export extension") {
            try store.exportTheme(to: invalidDestination)
        }
        expect(.invalidDestination, "import extension") {
            try store.importTheme(from: invalidDestination)
        }
    }

    private static func testPreviousThemeBackupAndRestore(in root: URL) throws {
        let themeA = try makeThemeFixture(named: "backup-a", in: root, pawSize: 21)
        let themeB = try makeThemeFixture(named: "backup-b", in: root, pawSize: 35)
        let themeC = try makeThemeFixture(named: "backup-c", in: root, pawSize: 49)
        let directory = root.appendingPathComponent("previous-theme-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)

        require(!store.canRestorePreviousTheme, "new store has no previous theme")
        expect(.noPreviousTheme, "restore requires an imported previous theme") {
            try store.restorePreviousTheme()
        }

        try store.importTheme(from: themeA.url)
        require(store.settings == themeA.settings, "first import becomes current")
        require(store.canRestorePreviousTheme,
                "first import retains the complete default theme")
        try store.restorePreviousTheme()
        require(store.settings == MotionSettings(), "first import can restore default settings")
        require(store.image(for: .paw) == nil && store.image(for: .head) == nil,
                "first import can restore the default theme without images")
        require(!store.canRestorePreviousTheme,
                "restoring the first prior theme consumes it")

        try store.importTheme(from: themeA.url)
        try store.importTheme(from: themeB.url)
        require(store.settings == themeB.settings, "second import becomes current")
        require(store.canRestorePreviousTheme, "successful import retains the prior complete theme")
        let imagesAfterSecondImport = try storedImageContents(in: imagesDirectory)
        require(imagesAfterSecondImport.count == 8,
                "current and previous themes retain all eight image files")

        let restartedAfterB = MotionThemeStore(directory: directory)
        require(restartedAfterB.settings == themeB.settings,
                "current imported theme survives restart")
        require(restartedAfterB.canRestorePreviousTheme,
                "previous theme availability survives restart")
        try restartedAfterB.restorePreviousTheme()
        try requireTheme(restartedAfterB, matches: themeA, "restarted previous theme")
        require(!restartedAfterB.canRestorePreviousTheme,
                "restore consumes the previous theme")
        let imagesAfterRestore = try storedImageContents(in: imagesDirectory)
        require(imagesAfterRestore.count == 4,
                "restore removes the displaced current theme images")
        expect(.noPreviousTheme, "previous theme can only be restored once") {
            try restartedAfterB.restorePreviousTheme()
        }
        let restartedAfterRestore = MotionThemeStore(directory: directory)
        try requireTheme(restartedAfterRestore, matches: themeA, "restored theme after restart")
        require(!restartedAfterRestore.canRestorePreviousTheme,
                "consumed backup stays consumed after restart")

        try restartedAfterRestore.importTheme(from: themeB.url)
        try restartedAfterRestore.importTheme(from: themeC.url)
        require(restartedAfterRestore.settings == themeC.settings,
                "last consecutive import becomes current")
        require(restartedAfterRestore.canRestorePreviousTheme,
                "consecutive imports keep one previous theme")
        let imagesAfterConsecutiveImports = try storedImageContents(in: imagesDirectory)
        require(imagesAfterConsecutiveImports.count == 8,
                "consecutive imports recycle images beyond the latest backup")

        let restartedAfterC = MotionThemeStore(directory: directory)
        require(restartedAfterC.settings == themeC.settings,
                "latest consecutive import survives restart")
        require(restartedAfterC.canRestorePreviousTheme,
                "latest previous theme survives restart")
        try restartedAfterC.restorePreviousTheme()
        try requireTheme(restartedAfterC, matches: themeB, "only the latest previous theme is restored")
        require(restartedAfterC.settings != themeA.settings,
                "older backup is not retained after consecutive imports")

        let failureDirectory = root.appendingPathComponent(
            "previous-theme-failures",
            isDirectory: true
        )
        let failureStore = MotionThemeStore(directory: failureDirectory)
        try failureStore.importTheme(from: themeA.url)
        try failureStore.importTheme(from: themeB.url)
        let failureImagesDirectory = failureDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let failureStateURL = failureDirectory.appendingPathComponent("state.json")
        let savedStateURL = failureDirectory.appendingPathComponent("state.saved.json")

        let invalidURL = root.appendingPathComponent("invalid-backup-import.cutepower")
        try Data("{invalid".utf8).write(to: invalidURL, options: .atomic)
        expect(.invalidTheme, "invalid import preserves existing backup") {
            try failureStore.importTheme(from: invalidURL)
        }
        require(failureStore.settings == themeB.settings,
                "invalid import preserves current theme")
        require(failureStore.canRestorePreviousTheme,
                "invalid import preserves existing previous theme")

        let imagesBeforeFailedImport = try storedImageContents(in: failureImagesDirectory)
        try FileManager.default.moveItem(at: failureStateURL, to: savedStateURL)
        try FileManager.default.createDirectory(
            at: failureStateURL,
            withIntermediateDirectories: false
        )
        expect(.writeFailed, "failed import state commit keeps editable state") {
            try failureStore.importTheme(from: themeC.url)
        }
        require(failureStore.settings == themeB.settings,
                "failed import state commit preserves current theme")
        require(failureStore.canRestorePreviousTheme,
                "failed import state commit preserves previous theme")
        let imagesAfterFailedImport = try storedImageContents(in: failureImagesDirectory)
        require(imagesAfterFailedImport == imagesBeforeFailedImport,
                "failed import state commit reclaims newly written images")
        try FileManager.default.removeItem(at: failureStateURL)
        try FileManager.default.moveItem(at: savedStateURL, to: failureStateURL)

        try FileManager.default.moveItem(at: failureStateURL, to: savedStateURL)
        try FileManager.default.createDirectory(
            at: failureStateURL,
            withIntermediateDirectories: false
        )
        expect(.writeFailed, "failed restore keeps backup available") {
            try failureStore.restorePreviousTheme()
        }
        require(failureStore.settings == themeB.settings,
                "failed restore leaves current theme unchanged")
        require(failureStore.canRestorePreviousTheme,
                "failed restore leaves previous theme available for retry")
        try FileManager.default.removeItem(at: failureStateURL)
        try FileManager.default.moveItem(at: savedStateURL, to: failureStateURL)

        try failureStore.restorePreviousTheme()
        try requireTheme(failureStore, matches: themeA, "retried previous theme")
        require(!failureStore.canRestorePreviousTheme,
                "successful retry consumes the previous theme")

        let corruptBackupDirectory = root.appendingPathComponent(
            "previous-theme-corrupt-backup",
            isDirectory: true
        )
        let corruptBackupStore = MotionThemeStore(directory: corruptBackupDirectory)
        try corruptBackupStore.importTheme(from: themeA.url)
        try corruptBackupStore.importTheme(from: themeB.url)
        let corruptStateURL = corruptBackupDirectory.appendingPathComponent("state.json")
        try mutateJSON(at: corruptStateURL, to: corruptStateURL) { document in
            document["previousTheme"] = "damaged"
        }
        let recoveredCurrent = MotionThemeStore(directory: corruptBackupDirectory)
        try requireTheme(
            recoveredCurrent,
            matches: themeB,
            "damaged backup preserves current theme"
        )
        require(!recoveredCurrent.canRestorePreviousTheme,
                "damaged backup is not offered for restore")

        let runtimeDamageDirectory = root.appendingPathComponent(
            "previous-theme-runtime-damage",
            isDirectory: true
        )
        let runtimeDamageStore = MotionThemeStore(directory: runtimeDamageDirectory)
        try runtimeDamageStore.importTheme(from: themeA.url)
        try runtimeDamageStore.importTheme(from: themeB.url)
        let runtimeImagesDirectory = runtimeDamageDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let runtimeBackupFiles = try previousThemeImageFileNames(
            in: runtimeDamageDirectory
        )
        require(runtimeBackupFiles.count == 4,
                "runtime damage fixture has four previous image files")
        let damagedBackupURL = runtimeImagesDirectory.appendingPathComponent(
            runtimeBackupFiles[0]
        )
        let healthyBackupData = try Data(contentsOf: damagedBackupURL)
        try FileManager.default.removeItem(at: damagedBackupURL)
        let imagesAfterRuntimeDeletion = try storedImageContents(
            in: runtimeImagesDirectory
        )

        expect(.unreadableTheme, "runtime backup image deletion blocks restore") {
            try runtimeDamageStore.restorePreviousTheme()
        }
        try requireTheme(
            runtimeDamageStore,
            matches: themeB,
            "runtime backup image deletion preserves current theme"
        )
        require(runtimeDamageStore.canRestorePreviousTheme,
                "runtime missing-image restore remains retryable")
        let imagesAfterMissingRestore = try storedImageContents(
            in: runtimeImagesDirectory
        )
        require(imagesAfterMissingRestore == imagesAfterRuntimeDeletion,
                "failed missing-image restore deletes no current or remaining backup files")

        let restoredWhileMissing = MotionThemeStore(directory: runtimeDamageDirectory)
        try requireTheme(
            restoredWhileMissing,
            matches: themeB,
            "backup manifest and current theme survive restart while image is missing"
        )
        require(restoredWhileMissing.canRestorePreviousTheme,
                "missing backup image stays retryable after restart")

        var corruptImageData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        corruptImageData.append(Data(repeating: 0, count: 64))
        try corruptImageData.write(to: damagedBackupURL, options: .atomic)
        let imagesAfterRuntimeCorruption = try storedImageContents(
            in: runtimeImagesDirectory
        )
        expect(.unsupportedImage, "runtime backup image corruption blocks restore") {
            try restoredWhileMissing.restorePreviousTheme()
        }
        try requireTheme(
            restoredWhileMissing,
            matches: themeB,
            "runtime corrupt-image restore preserves current theme"
        )
        require(restoredWhileMissing.canRestorePreviousTheme,
                "runtime corrupt-image restore remains retryable")
        let imagesAfterCorruptRestore = try storedImageContents(
            in: runtimeImagesDirectory
        )
        require(imagesAfterCorruptRestore == imagesAfterRuntimeCorruption,
                "failed corrupt-image restore deletes no current or backup files")

        try healthyBackupData.write(to: damagedBackupURL, options: .atomic)
        try restoredWhileMissing.restorePreviousTheme()
        try requireTheme(
            restoredWhileMissing,
            matches: themeA,
            "repaired backup image restores successfully"
        )
        require(!restoredWhileMissing.canRestorePreviousTheme,
                "successful repair retry consumes the previous theme")

        let importGuardDirectory = root.appendingPathComponent(
            "previous-theme-import-guard",
            isDirectory: true
        )
        let importGuardStore = MotionThemeStore(directory: importGuardDirectory)
        try importGuardStore.importTheme(from: themeA.url)
        try importGuardStore.importTheme(from: themeB.url)
        let importGuardImagesDirectory = importGuardDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let currentFiles = try currentThemeImageFileNames(in: importGuardDirectory)
        let healthyPreviousFiles = try previousThemeImageFileNames(
            in: importGuardDirectory
        )
        require(currentFiles.count == 4 && healthyPreviousFiles.count == 4,
                "import guard fixture has current and previous image sets")
        let damagedCurrentURL = importGuardImagesDirectory.appendingPathComponent(
            currentFiles[0]
        )
        try corruptImageData.write(to: damagedCurrentURL, options: .atomic)
        let stateURL = importGuardDirectory.appendingPathComponent("state.json")
        let stateBeforeFailedImport = try Data(contentsOf: stateURL)
        let imagesBeforeGuardedImport = try storedImageContents(
            in: importGuardImagesDirectory
        )

        expect(.unsupportedImage, "damaged current image blocks import") {
            try importGuardStore.importTheme(from: themeC.url)
        }
        try requireTheme(
            importGuardStore,
            matches: themeB,
            "failed import preserves current in-memory theme"
        )
        require(importGuardStore.canRestorePreviousTheme,
                "failed import preserves healthy previous manifest")
        let stateAfterFailedImport = try Data(contentsOf: stateURL)
        require(stateAfterFailedImport == stateBeforeFailedImport,
                "failed import leaves current and previous state manifest unchanged")
        let imagesAfterGuardedImport = try storedImageContents(
            in: importGuardImagesDirectory
        )
        require(imagesAfterGuardedImport == imagesBeforeGuardedImport,
                "failed import reclaims new files without deleting current or previous images")
        requireBackupFilesExist(
            healthyPreviousFiles,
            in: importGuardImagesDirectory,
            "failed import"
        )

        try importGuardStore.restorePreviousTheme()
        try requireTheme(
            importGuardStore,
            matches: themeA,
            "healthy previous theme survives failed backup replacement"
        )
        requireBackupFilesExist(
            healthyPreviousFiles,
            in: importGuardImagesDirectory,
            "restore after failed import"
        )

        let cleanupDirectory = root.appendingPathComponent(
            "previous-theme-cleanup",
            isDirectory: true
        )
        let cleanupStore = MotionThemeStore(directory: cleanupDirectory)
        try cleanupStore.importTheme(from: themeA.url)
        try cleanupStore.importTheme(from: themeB.url)
        let cleanupImagesDirectory = cleanupDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let retainedBackupFiles = try previousThemeImageFileNames(in: cleanupDirectory)
        for fileName in retainedBackupFiles {
            require(
                FileManager.default.fileExists(
                    atPath: cleanupImagesDirectory.appendingPathComponent(fileName).path
                ),
                "previous image starts present before cleanup checks"
            )
        }

        let replacementURL = root.appendingPathComponent("cleanup-replacement.png")
        try writeImage(width: 26, height: 13, alpha: true, to: replacementURL, type: "public.png")
        try cleanupStore.replaceImage(
            for: themeB.layerIDs[0],
            with: replacementURL
        )
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "replace image cleanup"
        )

        var prunedCurrent = themeB.settings
        var prunedPawLayers = prunedCurrent.layers(for: .paw)
        prunedPawLayers.removeAll { $0.id == themeB.layerIDs[1] }
        prunedCurrent.setLayers(prunedPawLayers, for: .paw)
        try cleanupStore.update(prunedCurrent)
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "remove layer cleanup"
        )

        try cleanupStore.restoreImage(for: themeB.layerIDs[2])
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "restore image cleanup"
        )
        require(cleanupStore.canRestorePreviousTheme,
                "current cleanup operations keep the previous manifest")

        try cleanupStore.restorePreviousTheme()
        try requireTheme(cleanupStore, matches: themeA, "cleanup paths preserve previous theme")
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "restore previous theme cleanup"
        )
        let remainingImageNames = try storedImageContents(in: cleanupImagesDirectory).keys.sorted()
        require(remainingImageNames == retainedBackupFiles.sorted(),
                "restore removes current-theme files while retaining restored references")
    }

    private static func testVersionOneMigration(in root: URL) throws {
        let directory = root.appendingPathComponent("legacy-state", isDirectory: true)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true
        )
        let legacyPawURL = imagesDirectory.appendingPathComponent("paw-legacy.png")
        try writeImage(width: 120, height: 60, alpha: true, to: legacyPawURL, type: "public.png")

        let legacySettings: [String: Any] = [
            "pawSize": 31,
            "headSize": 128,
            "pawDuration": 1.2,
            "headDuration": 3.8,
        ]
        let legacyState: [String: Any] = [
            "format": "cute-power-motion-theme-state",
            "version": 1,
            "settings": legacySettings,
            "images": [
                [
                    "part": "paw",
                    "fileName": "paw-legacy.png",
                    "displayName": "legacy-paw.png",
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacyState, options: [.sortedKeys])
            .write(to: directory.appendingPathComponent("state.json"), options: .atomic)

        let migrated = MotionThemeStore(directory: directory)
        require(migrated.settings.pawSize == 31, "v1 paw size maps to first paw layer")
        require(migrated.settings.headDuration == 3.8, "v1 head duration maps to first head layer")
        require(migrated.settings.layers(for: .paw).count == 1,
                "v1 paw migrates to one layer")
        require(
            migrated.settings.layers(for: .head).first?.path == .stationary,
            "v1 head migration preserves the fixed peek area"
        )
        require(migrated.imageName(for: .paw) == "legacy-paw.png",
                "v1 custom image keeps its display name")
        let migratedImage = try requireImage(
            migrated.image(for: .paw),
            "v1 custom image is loaded"
        )
        require(migratedImage.width == 120 && migratedImage.height == 60,
                "v1 custom image keeps its dimensions")

        let expectedLegacyIDs = MotionSettings(
            pawSize: 31,
            headSize: 128,
            pawDuration: 1.2,
            headDuration: 3.8
        )
        require(
            migrated.settings.layers(for: .paw).first?.id
                == expectedLegacyIDs.layers(for: .paw).first?.id,
            "v1 mapping uses a reproducible layer ID"
        )

        let migratedTheme = root.appendingPathComponent("migrated-v2.cutepower")
        try migrated.exportTheme(to: migratedTheme)
        let migratedDocument = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: migratedTheme))
                as? [String: Any],
            "read migrated v2 theme"
        )
        require(migratedDocument["version"] as? Int == 2, "migrated export is v2")
        let migratedSettings = try requireValue(
            migratedDocument["settings"] as? [String: Any],
            "migrated v2 settings"
        )
        let migratedLayers = try requireValue(
            migratedSettings["layers"] as? [String: Any],
            "migrated v2 layers"
        )
        require(migratedLayers["paw"] is [[String: Any]], "v2 stores layers by part")
        let migratedImages = try requireValue(
            migratedDocument["images"] as? [[String: Any]],
            "migrated v2 images"
        )
        require(migratedImages.first?["layerID"] as? String != nil,
                "v2 images are keyed by layer ID")

        let legacyThemeURL = root.appendingPathComponent("legacy.cutepower")
        let legacyHeadData = try Data(contentsOf: legacyPawURL)
        let legacyTheme: [String: Any] = [
            "format": "cute-power-motion-theme",
            "version": 1,
            "settings": legacySettings,
            "images": [
                [
                    "part": "head",
                    "name": "legacy-head.png",
                    "data": legacyHeadData.base64EncodedString(),
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacyTheme, options: [.sortedKeys])
            .write(to: legacyThemeURL, options: .atomic)

        let recipientDirectory = root.appendingPathComponent("legacy-imported", isDirectory: true)
        let recipient = MotionThemeStore(directory: recipientDirectory)
        try recipient.importTheme(from: legacyThemeURL)
        require(recipient.settings.headSize == 128, "v1 theme settings migrate")
        require(recipient.imageName(for: .head) == "legacy-head.png",
                "v1 theme image migrates to head first layer")
        let importedHead = try requireImage(
            recipient.image(for: .head),
            "v1 theme image is restored"
        )
        require(importedHead.width == 120 && importedHead.height == 60,
                "v1 theme image keeps its dimensions")
    }

    private static func testImportValidationAndRollback(in root: URL) throws {
        let fixtureDirectory = root.appendingPathComponent("import-fixture", isDirectory: true)
        let fixture = MotionThemeStore(directory: fixtureDirectory)
        var fixtureSettings = MotionSettings()
        fixtureSettings.pawSize = 27
        try fixture.update(fixtureSettings)
        let fixtureImage = root.appendingPathComponent("fixture-head.png")
        try writeImage(width: 32, height: 64, alpha: true, to: fixtureImage, type: "public.png")
        try fixture.replaceImage(for: .head, with: fixtureImage)

        let validURL = root.appendingPathComponent("fixture.cutepower")
        try fixture.exportTheme(to: validURL)

        let targetDirectory = root.appendingPathComponent("rollback-target", isDirectory: true)
        let target = MotionThemeStore(directory: targetDirectory)
        var originalSettings = MotionSettings()
        originalSettings.headDuration = 2.9
        try target.update(originalSettings)
        let originalImageURL = root.appendingPathComponent("original-paw.png")
        try writeImage(width: 24, height: 12, alpha: true, to: originalImageURL, type: "public.png")
        try target.replaceImage(for: .paw, with: originalImageURL)

        let damagedURL = root.appendingPathComponent("damaged.cutepower")
        try Data([0x7B, 0x00, 0x01]).write(to: damagedURL)
        expect(.invalidTheme, "damaged theme archive") {
            try target.importTheme(from: damagedURL)
        }
        require(target.settings == originalSettings, "damaged import leaves settings unchanged")
        require(target.imageName(for: .paw) == "original-paw.png",
                "damaged import leaves images unchanged")

        let unknownVersionURL = root.appendingPathComponent("unknown-version.cutepower")
        try mutateJSON(at: validURL, to: unknownVersionURL) { document in
            document["version"] = 99
        }
        expect(.unsupportedVersion, "unknown theme version") {
            try target.importTheme(from: unknownVersionURL)
        }
        require(target.settings == originalSettings, "unknown version leaves old settings")
        require(target.imageName(for: .paw) == "original-paw.png", "unknown version leaves old image")

        let orphanImageURL = root.appendingPathComponent("orphan-image.cutepower")
        try mutateJSON(at: validURL, to: orphanImageURL) { document in
            var images = document["images"] as? [[String: Any]] ?? []
            images[0]["layerID"] = UUID().uuidString.lowercased()
            document["images"] = images
        }
        expect(.invalidTheme, "orphan layer image is rejected") {
            try target.importTheme(from: orphanImageURL)
        }
        require(target.settings == originalSettings, "orphan image leaves settings intact")
        require(target.imageName(for: .paw) == "original-paw.png",
                "orphan image leaves old image intact")

        let invalidSettingsURL = root.appendingPathComponent("invalid-settings.cutepower")
        try mutateJSON(at: validURL, to: invalidSettingsURL) { document in
            var settings = document["settings"] as? [String: Any] ?? [:]
            var layers = settings["layers"] as? [String: Any] ?? [:]
            var pawLayers = layers["paw"] as? [[String: Any]] ?? []
            pawLayers[0]["size"] = 1
            layers["paw"] = pawLayers
            settings["layers"] = layers
            document["settings"] = settings
        }
        expect(.invalidSettings, "out-of-range imported settings") {
            try target.importTheme(from: invalidSettingsURL)
        }
        require(target.settings == originalSettings, "invalid imported settings preserve old state")

        let imageDirectory = targetDirectory.appendingPathComponent("images", isDirectory: true)
        let filesBeforeFailedCommit = try storedImageContents(in: imageDirectory)
        let stateURL = targetDirectory.appendingPathComponent("state.json")
        try FileManager.default.removeItem(at: stateURL)
        try FileManager.default.createDirectory(at: stateURL, withIntermediateDirectories: false)
        expect(.writeFailed, "failed manifest commit rolls back imported image files") {
            try target.importTheme(from: validURL)
        }
        let filesAfterFailedCommit = try storedImageContents(in: imageDirectory)
        require(filesAfterFailedCommit == filesBeforeFailedCommit,
                "failed import commit removes newly written image files")
        require(target.settings == originalSettings, "failed import commit preserves in-memory settings")
        require(target.imageName(for: .paw) == "original-paw.png",
                "failed import commit preserves in-memory image")
    }

    private static func testCorruptLocalStateFallsBack(in root: URL) throws {
        let directory = root.appendingPathComponent("corrupt-local", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        var settings = MotionSettings()
        settings.pawSize = 37
        try store.update(settings)
        let source = root.appendingPathComponent("local.png")
        try writeImage(width: 48, height: 24, alpha: true, to: source, type: "public.png")
        try store.replaceImage(for: .paw, with: source)

        try Data("{bad json".utf8).write(
            to: directory.appendingPathComponent("state.json"),
            options: .atomic
        )
        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == MotionSettings(), "corrupt local state falls back to defaults")
        require(restarted.image(for: .paw) == nil, "corrupt local state does not expose an image")
    }

    private static func makeThemeFixture(
        named name: String,
        in root: URL,
        pawSize: Double
    ) throws -> ThemeFixture {
        let layerIDs = (0..<4).map { _ in UUID() }
        let settings = MotionSettings(
            layers: [
                .paw: [
                    MotionLayer(
                        id: layerIDs[0],
                        size: pawSize,
                        duration: 0.8,
                        delay: 0,
                        path: .stationary,
                        effect: .classic,
                        appearanceProbability: 0.35,
                        fadeInFraction: 0.1,
                        fadeOutFraction: 0.6
                    ),
                    MotionLayer(
                        id: layerIDs[1],
                        size: pawSize + 7,
                        duration: 1.1,
                        delay: 0.3,
                        path: .arc,
                        effect: .pop,
                        appearanceProbability: 0,
                        fadeInFraction: 0,
                        fadeOutFraction: 1
                    ),
                ],
                .head: [
                    MotionLayer(
                        id: layerIDs[2],
                        size: 72,
                        duration: 1.4,
                        delay: 0.1,
                        path: .stationary,
                        effect: .classic
                    ),
                    MotionLayer(
                        id: layerIDs[3],
                        size: 112,
                        duration: 1.9,
                        delay: 0.55,
                        path: .rise,
                        effect: .fade,
                        appearanceProbability: 0.8,
                        fadeInFraction: 0.55,
                        fadeOutFraction: 0.45
                    ),
                ],
            ]
        )
        let sourceDirectory = root.appendingPathComponent(
            "\(name)-source",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: sourceDirectory,
            withIntermediateDirectories: true
        )
        let source = MotionThemeStore(directory: sourceDirectory)
        try source.update(settings)

        let imageNames = (0..<4).map { "\(name)-image-\($0 + 1).png" }
        let imageSizes = [
            (width: 20, height: 10),
            (width: 28, height: 14),
            (width: 36, height: 24),
            (width: 44, height: 30),
        ]
        for index in layerIDs.indices {
            let url = root.appendingPathComponent(imageNames[index])
            try writeImage(
                width: imageSizes[index].width,
                height: imageSizes[index].height,
                alpha: true,
                to: url,
                type: "public.png",
                color: (UInt8(30 + index * 35), UInt8(80 + index * 20), 170)
            )
            try source.replaceImage(for: layerIDs[index], with: url)
            try FileManager.default.removeItem(at: url)
        }

        let exported = root.appendingPathComponent("\(name).cutepower")
        try source.exportTheme(to: exported)
        return ThemeFixture(
            url: exported,
            settings: settings,
            layerIDs: layerIDs,
            imageNames: imageNames,
            imageSizes: imageSizes
        )
    }

    private static func requireTheme(
        _ store: MotionThemeStore,
        matches fixture: ThemeFixture,
        _ label: String
    ) throws {
        require(store.settings == fixture.settings, "\(label): settings match")
        for index in fixture.layerIDs.indices {
            require(
                store.imageName(for: fixture.layerIDs[index]) == fixture.imageNames[index],
                "\(label): image name \(index + 1) matches"
            )
            let image = try requireImage(
                store.image(for: fixture.layerIDs[index]),
                "\(label): image \(index + 1) exists"
            )
            require(
                image.width == fixture.imageSizes[index].width
                    && image.height == fixture.imageSizes[index].height,
                "\(label): image \(index + 1) dimensions match"
            )
        }
    }

    private static func previousThemeImageFileNames(in directory: URL) throws -> [String] {
        try stateImageFileNames(in: directory, section: "previousTheme")
    }

    private static func currentThemeImageFileNames(in directory: URL) throws -> [String] {
        try stateImageFileNames(in: directory, section: nil)
    }

    private static func stateImageFileNames(
        in directory: URL,
        section: String?
    ) throws -> [String] {
        let stateURL = directory.appendingPathComponent("state.json")
        let document = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))
                as? [String: Any],
            "read state for theme images"
        )
        let themeDocument: [String: Any]
        if let section {
            themeDocument = try requireValue(
                document[section] as? [String: Any],
                "read \(section) theme manifest"
            )
        } else {
            themeDocument = document
        }
        let images = try requireValue(
            themeDocument["images"] as? [[String: Any]],
            "read theme image records"
        )
        return try images.map { image in
            try requireValue(
                image["fileName"] as? String,
                "read theme image file name"
            )
        }
    }

    private static func requireBackupFilesExist(
        _ fileNames: [String],
        in imagesDirectory: URL,
        _ label: String
    ) {
        for fileName in fileNames {
            require(
                FileManager.default.fileExists(
                    atPath: imagesDirectory.appendingPathComponent(fileName).path
                ),
                "\(label) preserves referenced backup file \(fileName)"
            )
        }
    }

    private static func writeImage(
        width: Int,
        height: Int,
        alpha: Bool,
        to url: URL,
        type: String,
        orientation: Int = 1,
        color: (UInt8, UInt8, UInt8) = (230, 120, 40),
        noise: Bool = false
    ) throws {
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let centerX = width / 3
        let centerY = height / 3
        let endX = max(centerX + 1, width * 2 / 3)
        let endY = max(centerY + 1, height * 2 / 3)
        for y in centerY..<endY {
            for x in centerX..<endX {
                let index = (y * width + x) * bytesPerPixel
                pixels[index] = color.0
                pixels[index + 1] = color.1
                pixels[index + 2] = color.2
                pixels[index + 3] = alpha ? 180 : 255
            }
        }

        if noise {
            var seed: UInt32 = 1234
            for offset in stride(from: 0, to: pixels.count, by: bytesPerPixel) {
                seed = seed &* 1664525 &+ 1013904223
                pixels[offset] = UInt8(truncatingIfNeeded: seed >> 24)
                pixels[offset + 1] = UInt8(truncatingIfNeeded: seed >> 16)
                pixels[offset + 2] = UInt8(truncatingIfNeeded: seed >> 8)
                pixels[offset + 3] = 255
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let provider = try requireValue(
            CGDataProvider(data: Data(pixels) as CFData),
            "create image data provider"
        )
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        let image = try requireValue(
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * bytesPerPixel,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            ),
            "create source image"
        )
        let destination = try requireValue(
            CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil),
            "create image destination"
        )
        let properties = [kCGImagePropertyOrientation: orientation] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        require(CGImageDestinationFinalize(destination), "write test image")
    }

    private static func writeAnimatedGIF(to url: URL) throws {
        let imageURL = url.deletingLastPathComponent().appendingPathComponent("gif-frame.png")
        try writeImage(width: 8, height: 8, alpha: false, to: imageURL, type: "public.png")
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                "com.compuserve.gif" as CFString,
                2,
                nil
              ) else {
            throw TestFailure("create animated GIF")
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationAddImage(destination, image, nil)
        require(CGImageDestinationFinalize(destination), "write animated GIF")
    }

    private static func mutateJSON(
        at sourceURL: URL,
        to destinationURL: URL,
        mutation: (inout [String: Any]) -> Void
    ) throws {
        let data = try Data(contentsOf: sourceURL)
        var document = try requireValue(
            JSONSerialization.jsonObject(with: data) as? [String: Any],
            "parse JSON fixture"
        )
        mutation(&document)
        let output = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
        try output.write(to: destinationURL, options: .atomic)
    }

    private static func storedImageContents(in directory: URL) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        var contents: [String: Data] = [:]
        for name in names {
            contents[name] = try Data(contentsOf: directory.appendingPathComponent(name))
        }
        return contents
    }

    private static func themeImagePayloads(at url: URL) throws -> [UUID: ThemeImagePayload] {
        let document = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: url))
                as? [String: Any],
            "parse theme image payloads"
        )
        let images = try requireValue(
            document["images"] as? [[String: Any]],
            "read theme image payload list"
        )
        var payloads: [UUID: ThemeImagePayload] = [:]
        for image in images {
            let idString = try requireValue(
                image["layerID"] as? String,
                "read layer ID from theme image"
            )
            let layerID = try requireValue(
                UUID(uuidString: idString),
                "parse layer ID from theme image"
            )
            let name = try requireValue(
                image["name"] as? String,
                "read name from theme image"
            )
            let base64 = try requireValue(
                image["data"] as? String,
                "read data from theme image"
            )
            let data = try requireValue(
                Data(base64Encoded: base64),
                "decode theme image data"
            )
            payloads[layerID] = ThemeImagePayload(name: name, data: data)
        }
        return payloads
    }

    private static func expect(
        _ expected: MotionThemeError,
        _ label: String,
        operation: () throws -> Void
    ) {
        do {
            try operation()
            fail("\(label): expected \(expected), but operation succeeded")
        } catch let actual as MotionThemeError {
            require(
                actual.errorDescription == expected.errorDescription,
                "\(label): expected \(expected), got \(actual)"
            )
        } catch {
            fail("\(label): unexpected error \(error)")
        }
    }

    private static func requireImage(_ image: CGImage?, _ message: String) throws -> CGImage {
        try requireValue(image, message)
    }

    private static func requireValue<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else {
            throw TestFailure(message)
        }
        return value
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fail(message)
        }
    }

    private static func fail(_ message: String) -> Never {
        fputs("motion-theme-tests: FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
