import AppKit
import Foundation

@main
@MainActor
enum LibraryTests {
    typealias Library = LocalThemeLibrary
    typealias Item = Library.Item
    private static let files = FileManager.default
    private static let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    private static let repo = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ ok: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !ok() { throw Failure(description: message) }
    }

    private static func fails(_ message: String, _ body: () throws -> Void) throws {
        do { try body() } catch { return }
        throw Failure(description: message)
    }

    private static func work(_ size: Int) throws -> Data {
        let store = MotionThemeStore(directory: root.appendingPathComponent(UUID().uuidString))
        try store.update(MotionSettings(pawSize: Double(size)))
        return try store.themeData()
    }

    private static func path(_ item: Item, in folder: URL) throws -> URL {
        guard case .saved(let uuid) = item.id else { throw Failure(description: "not a saved work") }
        return folder.appendingPathComponent(String(uuid.uuidString.prefix(2))).appendingPathComponent(uuid.uuidString)
    }

    static func main() {
        do { try run() }
        catch {
            print("FAIL: \(error)")
            exit(1)
        }
    }

    private static func run() throws {
        let fixture = root.appendingPathComponent("Resources.bundle")
        try files.createDirectory(at: fixture, withIntermediateDirectories: true)
        try files.copyItem(at: repo.appendingPathComponent("Resources/BuiltInThemes"),
                           to: fixture.appendingPathComponent("BuiltInThemes"))
        guard let bundle = Bundle(url: fixture) else { throw Failure(description: "bundle") }
        try portable(bundle)
        try damage(bundle)
        try backups(bundle)
        try window(bundle)
        print("local-theme-library-tests: PASS")
    }

    private static func portable(_ bundle: Bundle) throws {
        let folder = root.appendingPathComponent("portable")
        let library = Library(directory: folder, bundle: bundle)
        let catalog = try library.catalog()
        try check(catalog.items.count == 4, "original plus presets")
        let current = MotionThemeStore(directory: root.appendingPathComponent("live"))
        for item in catalog.items {
            let data = try library.snapshot(for: item).data
            try current.importTheme(data: data)
            try library.protectBeforeSwitch(current.themeData())
            try fails("built-in delete") { try library.delete(item) }
            try fails("built-in rename") { try library.update(item, name: "覆盖") }
        }
        try check(library.catalog().items.count == 4, "normalized built-ins must deduplicate")
        let favorite = try library.update(catalog.items[1], favorite: true, used: Date(timeIntervalSince1970: 100))
        let v1 = root.appendingPathComponent("v1.cutepower")
        let png = try Data(contentsOf: repo.appendingPathComponent("Resources/BuiltInAssets/金色星星.png"))
        let legacy: [String: Any] = [
            "format": "cute-power-motion-theme", "version": 1,
            "settings": ["pawSize": 31, "headSize": 128, "pawDuration": 1.2, "headDuration": 3.8],
            "images": [["part": "head", "name": "legacy.png", "data": png.base64EncodedString()]]
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: v1)
        let inputs = [v1] + ["double-paw", "keyframed-star", "png-sequence"].map {
            repo.appendingPathComponent("docs/\($0).cutepower")
        }
        for (index, url) in inputs.enumerated() {
            let item = try library.importTheme(from: url, name: "  一份主题  ")
            let snapshot = try library.snapshot(for: item)
            try check(item.name == "一份主题" && !snapshot.images.isEmpty, "custom thumbnails v\(index + 1)")
            let output = root.appendingPathComponent("output-\(index).cutepower")
            try library.export(item, to: output)
            let data = try Data(contentsOf: output)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            try check(json?["version"] as? Int == max(2, index + 1), "portable version")
            try current.importTheme(from: output)
            try check(current.settings == snapshot.settings && current.themeData() == snapshot.data, "portable bytes")
            try library.protectBeforeSwitch(current.themeData())
            if index == 3 {
                let paw = current.settings.layers(for: .paw)[0]
                try check(paw.frames.map(\.holdMilliseconds) == [100, 200, 100], "frame order and dwell")
                try check(paw.frames.allSatisfy { current.image(for: $0.id) != nil }, "all frame images")
                try current.restoreImage(for: paw.id)
                var edited = current.settings
                edited.headSize = 86
                try current.update(edited)
                try check(library.snapshot(for: item).data == data, "edits after applying cannot touch the original")
                let copy = try library.save(name: "副本", data: snapshot.data)
                let renamed = try library.update(copy, name: "新名称", favorite: true, used: Date())
                try fails("stale deletion") { try library.delete(copy) }
                try library.delete(item)
                let restarted = Library(directory: folder, bundle: bundle)
                let list = try restarted.catalog()
                try check(list.recent == [renamed, favorite], "favorite and recent order across restart")
                try check(restarted.snapshot(for: renamed).data == data, "copy survives original deletion")
                try check(list.items.filter { $0.id.isSaved }.count == 4, "same names and no duplicate backups")
            }
        }
        print("PASS v1–4, PNG frames, built-ins, CRUD, restart, round trip and independent copies")
    }

    private static func damage(_ bundle: Bundle) throws {
        let folder = root.appendingPathComponent("damage")
        let library = Library(directory: folder, bundle: bundle)
        let bytes = try work(30)
        for name in ["", "  ", "..", "../abc", "a:b", "a\\b", "x\ny", String(repeating: "字", count: 41)] {
            try fails("invalid title \(name)") { _ = try library.save(name: name, data: bytes) }
        }
        try fails("invalid portable data") { _ = try library.save(name: "坏文件", data: Data("{}".utf8)) }
        let broken = try library.save(name: "元数据", data: bytes)
        let neighbor = try library.save(name: "邻项", data: bytes)
        let link = try library.save(name: "链接", data: bytes)
        let target = try path(neighbor, in: folder).appendingPathComponent("theme.cutepower")
        try Data("{}".utf8).write(to: path(broken, in: folder).appendingPathComponent("info.json"))
        try files.removeItem(at: path(link, in: folder))
        try files.createSymbolicLink(at: path(link, in: folder), withDestinationURL: path(neighbor, in: folder))
        try fails("link cannot be a saved theme") { _ = try library.snapshot(for: link) }
        try fails("link delete") { try library.delete(link) }
        try fails("export over another work") { try library.export(neighbor, to: target) }
        try fails("extension") { try library.export(neighbor, to: root.appendingPathComponent("oops.json")) }
        let bad = root.appendingPathComponent("huge.cutepower")
        try Data().write(to: bad)
        let handle = try FileHandle(forWritingTo: bad)
        try handle.truncate(atOffset: 32 * 1024 * 1024 + 1)
        try handle.close()
        try fails("oversized input") { _ = try library.importTheme(from: bad, name: "超大") }
        try check(library.catalog().unreadable == 2, "isolate metadata and directory damage")
        try check(library.snapshot(for: neighbor).data == bytes, "neighbor remains intact")
        let blocked = Library(directory: bad, bundle: bundle)
        try fails("write failure") { _ = try blocked.save(name: "失败", data: bytes) }
        try fails("failed protection blocks switch") { try blocked.protectBeforeSwitch(bytes) }
        try check(library.snapshot(for: neighbor).data == bytes, "failure does not lose other work")
        print("PASS invalid names, extension, bounds, writes, symlinks, damaged metadata and isolation")
    }

    private static func backups(_ bundle: Bundle) throws {
        let folder = root.appendingPathComponent("backups")
        let library = Library(directory: folder, bundle: bundle)
        let manual = try library.save(name: "自动备份 2020-01-01 11-22-33", data: work(20))
        try library.protectBeforeSwitch(work(20))
        for size in 21...25 { try library.protectBeforeSwitch(work(size)) }
        guard let oldest = try library.catalog().items.last(where: { $0.automatic }) else {
            throw Failure(description: "missing first automatic backup")
        }
        let oldestFolder = try path(oldest, in: folder)
        try check(library.snapshot(for: oldest).data == work(21), "identify oldest before rotation")
        try check(files.fileExists(atPath: oldestFolder.path), "oldest directory exists before rotation")
        try library.protectBeforeSwitch(work(26))
        let reopened = Library(directory: folder, bundle: bundle)
        let saved = try reopened.catalog().items.filter { $0.id.isSaved }
        try check(!files.fileExists(atPath: oldestFolder.path), "evicted backup directory still on disk")
        try check(!saved.contains { $0.id == oldest.id }, "evicted backup became a local work")
        try check(saved.count == 6 && saved.filter { !$0.automatic } == [manual],
                  "six backups must leave five backups and exactly one manual work")
        let list = saved.filter(\.automatic)
        try check(list.count == 5, "five automatic backups")
        let sizes = try list.map { try reopened.snapshot(for: $0).settings.pawSize }
        try check(sizes == [26, 25, 24, 23, 22], "newest five survive restart")
        try check(reopened.snapshot(for: manual).data == work(20), "manual automatic-looking title protected")
        let marked = try reopened.update(list[0], favorite: true)
        let permanent = try reopened.update(marked, favorite: false)
        let renamed = try reopened.update(list[1], name: "保留")
        let favorite = try reopened.update(list[2], favorite: true)
        let nextVictim = try path(list[3], in: folder)
        let damaged = try path(list[4], in: folder).appendingPathComponent("theme.cutepower")
        let bad = Data("invalid".utf8)
        try bad.write(to: damaged)
        try reopened.protectBeforeSwitch(work(22))
        try check(reopened.catalog().items.contains { $0.id == list[4].id }, "damaged entry retained")
        for size in 27...34 { try reopened.protectBeforeSwitch(work(size)) }
        let rotated = try Library(directory: folder, bundle: bundle).catalog().items.filter { $0.id.isSaved }
        let retained = Set([manual.id, permanent.id, renamed.id, favorite.id, list[4].id])
        try check(rotated.count == 5 + retained.count &&
                  Set(rotated.filter { !$0.automatic }.map(\.id)) == retained,
                  "rotation leaked expired backups into local works or removed protected works")
        try check(!files.fileExists(atPath: nextVictim.path), "expired healthy backup survived repeated rotation")
        try check(rotated.contains(favorite) && reopened.snapshot(for: favorite).data == work(24),
                  "favorite and its portable content survive repeated rotation")
        try check(reopened.snapshot(for: manual).data == work(20), "manual work survives repeated rotation")
        try check(Data(contentsOf: damaged) == bad, "damaged backup not evicted")
        try check(reopened.snapshot(for: permanent).data == work(26), "unfavorite never re-enables expiration")
        try check(reopened.snapshot(for: renamed).data == work(25), "rename permanent")
        let orphans = rotated.filter(\.automatic)
        try check(orphans.count == 5, "rotation after promotion")
        try check(orphans.map { try reopened.snapshot(for: $0).settings.pawSize } == [34, 33, 32, 31, 30],
                  "only the newest five healthy backups remain")
        try files.moveItem(at: folder.appendingPathComponent("backups.json"),
                           to: root.appendingPathComponent("old-queue.json"))
        for size in 35...41 { try reopened.protectBeforeSwitch(work(size)) }
        for orphan in orphans { _ = try reopened.snapshot(for: orphan) }
        let recovered = try reopened.catalog()
        try check(recovered.items.filter(\.automatic).count == 5, "do not evict unregistered items")
        try check(recovered.items.contains(manual), "manual still present")
        print("PASS backup rotation, promotion, restart, deduplication, corrupt and unregistered entries")
    }

    private static func waitForPreview(_ model: LocalThemeLibraryModel) throws {
        let deadline = Date().addingTimeInterval(4)
        while model.preview == nil && model.previewError == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        try check(model.preview != nil, "preview: \(model.previewError ?? "timeout")")
    }

    private static func window(_ bundle: Bundle) throws {
        _ = NSApplication.shared
        let folder = root.appendingPathComponent("ui")
        let library = Library(directory: folder, bundle: bundle)
        let hook = Library(directory: folder, bundle: bundle)
        let live = MotionThemeStore(directory: root.appendingPathComponent("studio"))
        try live.importTheme(data: work(55))
        var fail = false
        let controller = LocalThemeLibraryWindow(library: library, currentData: { try live.themeData() }) { data in
            if fail { throw Failure(description: "failed apply") }
            try hook.protectBeforeSwitch(live.themeData())
            try live.importTheme(data: data)
        }
        let model = controller.model
        let panel = controller.makeWindowIfNeeded()
        model.refresh()
        try check(!panel.isVisible && controller.makeWindowIfNeeded() === panel, "reusable offscreen window")
        for size in 42...46 { try hook.protectBeforeSwitch(work(size)) }
        controller.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: panel))
        model.setFilter(.backups)
        let autos = model.visibleItems
        try check(autos.count == 5, "re-focus detects external backups")
        let oldest = autos[4]
        model.select(oldest)
        try waitForPreview(model)
        fail = true
        model.applySelected()
        try check(model.isError && model.catalog.recent.isEmpty && live.settings.pawSize == 55, "failed apply")
        fail = false
        model.applySelected()
        try waitForPreview(model)
        try check(model.selection?.id == oldest.id && model.catalog.recent.first?.id == oldest.id,
                  "applying oldest keeps selection and recent entry")
        try check(live.settings.pawSize == 42 && model.preview?.settings.pawSize == 42, "selected content")
        try check(model.catalog.items.filter(\.automatic).count == 5, "oldest switch cap")
        try check(model.catalog.items.contains { $0.automatic && (try? library.snapshot(for: $0).settings.pawSize) == 55 },
                  "departing live work protected")
        try model.saveCurrent(name: "刚才的作品")
        model.toggleFavorite(model.selection!)
        model.setFilter(.favorites)
        try check(model.visibleItems.count == 1, "favorite filter")
        try model.duplicate(model.selection!, name: "副本")
        try model.importFile(repo.appendingPathComponent("docs/png-sequence.cutepower"), name: "流星 · 透明 PNG 序列")
        try waitForPreview(model)
        guard let view = panel.contentView, let hosting = view.subviews.first else {
            throw Failure(description: "missing hosting container")
        }
        let initial = NSSize(width: 808, height: 534)
        let minimum = NSSize(width: 704, height: 458)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        view.layoutSubtreeIfNeeded()
        // Check before calling setContentSize. A root NSHostingView can silently
        // replace both sizes with the ideal height of the growing list.
        try check(view.bounds.size == initial, "loaded library resized the default window")
        try check(panel.contentMinSize == minimum, "hosting view changed the minimum")
        for (index, appearance) in [NSAppearance.Name.aqua, .darkAqua].enumerated() {
            let size = index == 0 ? initial : minimum
            panel.appearance = NSAppearance(named: appearance)
            if index == 1 { panel.setContentSize(panel.contentMinSize) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            view.layoutSubtreeIfNeeded()
            try check(panel.contentMinSize == minimum && hosting.frame == view.bounds,
                      "hosting view must follow the actual content bounds at both sizes")
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                throw Failure(description: "offscreen bitmap")
            }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            guard let png = bitmap.representation(using: .png, properties: [:]), png.count > 5000 else {
                throw Failure(description: "blank preview")
            }
            if let path = ProcessInfo.processInfo.environment["LIBRARY_TEST_ARTIFACTS"] {
                try png.write(to: URL(fileURLWithPath: path).appendingPathComponent("library-\(index).png"))
            }
            try check(view.bounds.size == size && !panel.isVisible, "offscreen panel bounds")
            print("PASS offscreen \(appearance.rawValue) \(size), \(png.count) PNG bytes")
        }
        try model.rename(model.selection!, name: "改名")
        model.deleteConfirmed(model.selection!)
        model.setFilter(.recent)
        try check(model.visibleItems.first?.id == oldest.id, "recent filter")
        model.setFilter(.all)
        model.select(model.catalog.items.first { $0.id == .original })
        try waitForPreview(model)
        model.applySelected()
        try check(live.settings == MotionSettings(), "original restored")
        panel.close()
        try check(model.preview == nil, "close releases preview")
        print("PASS window model, switching from a full queue, focus, selection, actions, recent and original")
    }
}
