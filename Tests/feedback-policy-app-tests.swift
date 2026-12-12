import AppKit

@main
enum FeedbackAppTests {
    private final class MemoryDefaults: UserDefaults {
        var values: [String: Any] = [:]
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
        override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    }

    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = MotionThemeStore(directory: root.appendingPathComponent("current"))
        let workbench = MotionStudioWindow(store: store, onTryTyping: {})
        let delegate = AppDelegate(workbenchWindow: workbench)
        let trial = delegate.tryWindow
        precondition(trial.onOpenLibrary != nil && trial.onDemo != nil &&
                     trial.onRequestAccess != nil && trial.onTogglePause != nil)
        guard let apply = trial.onApplyTheme else { fatalError("Missing trial action") }
        precondition(trial.onUndoTheme == nil)
        precondition(workbench.model.onBeforeThemeSwitch == nil)
        var backups: [Data] = []
        let libraryURL = root.appendingPathComponent("library")
        workbench.model.onBeforeThemeSwitch = { data in
            try LocalThemeLibrary(directory: libraryURL).protectBeforeSwitch(data)
            backups.append(data)
        }

        let original = try MotionThemeStore.originalThemeData()
        let model = workbench.model
        let id = model.selectedLayer!.id
        model.updateLayer(id: id) { $0.size = 35 }
        let savedData = try delegate.currentThemeData()
        precondition(!model.hasUnsavedChanges && store.settings.pawSize == 35)
        model.updateLayer(id: id) { $0.size = 38 }
        try apply(original)
        precondition(workbench.window == nil && !model.hasUnsavedChanges && backups.count == 1)
        precondition(backups[0] != savedData && store.settings == MotionSettings())
        let reopened = LocalThemeLibrary(directory: libraryURL)
        let copies = try reopened.catalog().items.filter { $0.automatic }
        precondition(copies.count == 1)
        let backup = try reopened.snapshot(for: copies[0])
        precondition(backup.data == backups[0] && backup.settings.pawSize == 38)
        guard let undo = trial.onUndoTheme else { fatalError("Missing trial undo") }
        try undo()
        precondition(trial.onUndoTheme == nil)
        let restored = try delegate.currentThemeData()
        precondition(restored == backups[0] && store.settings.pawSize == 38)
        reject(undo)
        try apply(savedData)
        model.updateLayer(id: model.selectedLayer!.id) { $0.size = 40 }
        model.updateLayer(id: model.selectedLayer!.id) { $0.size = 35 }
        reject(undo)
        precondition(trial.onUndoTheme == nil && store.settings.pawSize == 35)
        try apply(original)
        model.updateLayer(id: model.selectedLayer!.id) { $0.size = 41 }
        reject(undo)
        precondition(store.settings.pawSize == 41 && !model.hasUnsavedChanges)
        try apply(original)
        try delegate.applyTheme(savedData, fromTrial: false)
        reject(undo)
        precondition(store.settings.pawSize == 35)
        try apply(original)
        precondition(model.undoEdit() && model.redoEdit())
        reject(undo)
        precondition(store.settings == MotionSettings())

        // A failed safety copy or a failed draft save must abort the switch.
        workbench.model.onBeforeThemeSwitch = { _ in throw CocoaError(.fileWriteNoPermission) }
        reject { try apply(savedData) }
        precondition(store.settings == MotionSettings())
        let blocker = root.appendingPathComponent("blocked")
        try Data([1]).write(to: blocker)
        let blocked = MotionStudioWindow(store: MotionThemeStore(directory: blocker), onTryTyping: {})
        let other = AppDelegate(workbenchWindow: blocked)
        blocked.model.updateLayer(id: blocked.model.selectedLayer!.id) { $0.size = 49 }
        reject { _ = try other.currentThemeData() }
        reject { try other.applyTheme(savedData, fromTrial: false) }
        precondition(blocked.model.hasUnsavedChanges && blocked.model.settings.pawSize == 49)

        testPreferencesAndMenu(delegate)
        print("feedback-policy-app-tests: PASS")
    }

    private static func reject(_ action: () throws -> Void) {
        do {
            try action()
            fatalError("The operation should have been rejected")
        } catch {}
    }

    @MainActor
    private static func testPreferencesAndMenu(_ delegate: AppDelegate) {
        let defaults = MemoryDefaults()
        let target = FeedbackTarget(pid: 42, bundleID: "test.editor", ownPID: 1, ownBundleID: nil)!
        Settings.saveExcludedBundleIDs(["test.not-running", target.bundleID], in: defaults)
        let ids = Settings.excludedBundleIDs(in: defaults)
        precondition(ids == ["test.not-running", "test.editor"] && defaults.values.count == 1)
        let menu = NSMenu()
        let controller = MenuBarController(actions: delegate, menu: menu, statusItem: nil)
        controller.render(MenuBarState(enabled: true, pianoMelodyEnabled: false, accessibilityGranted: true,
                                       pauseUntil: nil, target: target, targetName: "Editor",
                                       excludedBundleIDs: ids))
        func item(_ prefix: String) -> NSMenuItem {
            menu.items.first { $0.title.hasPrefix(prefix) }!
        }
        precondition(item("屏蔽当前应用").state == .on)
        precondition(item("屏蔽当前应用").representedObject as? FeedbackTarget == target)
        precondition(item("已屏蔽").submenu?.items.map { $0.representedObject as? String } ==
                     ["test.editor", "test.not-running"])
        precondition(item("授权全局").isHidden && item("重新检测").isHidden)
        precondition(item("启用").state == .on && item("逐键钢琴").state == .off)
        precondition(item("暂停全局").isEnabled && item("我的主题").isEnabled)
        Settings.saveExcludedBundleIDs([], in: defaults)
        controller.render(MenuBarState(enabled: false, pianoMelodyEnabled: true, accessibilityGranted: false,
                                       pauseUntil: Date(), target: nil, targetName: nil,
                                       excludedBundleIDs: Settings.excludedBundleIDs(in: defaults)))
        precondition(!item("屏蔽当前应用").isEnabled && !item("已屏蔽").isEnabled)
        precondition(item("已屏蔽").submenu?.numberOfItems == 0)
        precondition(!item("授权全局").isHidden && !item("重新检测").isHidden)
        precondition(item("启用").state == .off && item("逐键钢琴").state == .on)
        precondition(item("结束全局暂停").isEnabled)
    }
}
