import AppKit
import SwiftUI

final class LocalThemeLibraryWindow: NSObject, NSWindowDelegate {
    let model: LocalThemeLibraryModel
    private(set) var window: NSWindow?

    convenience init(currentData: @escaping () throws -> Data, apply: @escaping (Data) throws -> Void) {
        self.init(library: LocalThemeLibrary(), currentData: currentData, apply: apply)
    }

    init(library: LocalThemeLibrary, currentData: @escaping () throws -> Data, apply: @escaping (Data) throws -> Void) {
        model = LocalThemeLibraryModel(library: library, currentData: currentData, apply: apply)
        super.init()
    }

    func show() {
        let panel = makeWindowIfNeeded()
        if panel.isKeyWindow { model.refresh() }
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func makeWindowIfNeeded() -> NSWindow {
        if let window { return window }
        let panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 808, height: 534),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false
        )
        panel.title = "我的主题"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        // Keep the window size independent of the scroll view's ideal height
        // when a backup is added or the selection changes.
        if let content = panel.contentView {
            let hosting = NSHostingView(rootView: LocalThemeLibraryView(model: model))
            hosting.frame = content.bounds
            hosting.autoresizingMask = [.width, .height]
            content.addSubview(hosting)
        }
        panel.contentMinSize = NSSize(width: 704, height: 458)
        panel.center()
        window = panel
        return panel
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refresh()
    }

    func windowWillClose(_ notification: Notification) {
        model.releasePreview()
    }
}

final class LocalThemeLibraryModel: ObservableObject {
    typealias Item = LocalThemeLibrary.Item
    enum Filter: String, CaseIterable {
        case all = "全部", favorites = "收藏", recent = "最近使用", backups = "备份"
    }

    @Published private(set) var catalog = LocalThemeLibrary.Catalog()
    @Published private(set) var selection: Item?
    @Published private(set) var filter = Filter.all
    @Published private(set) var preview: LocalThemeLibrary.Snapshot?
    @Published private(set) var previewError: String?
    @Published private(set) var message: String?
    @Published private(set) var isError = false

    private let library: LocalThemeLibrary
    private let currentData: () throws -> Data
    private let apply: (Data) throws -> Void
    private let decoding = DispatchQueue(label: "cute-power.library.preview", qos: .userInitiated)
    private var work: DispatchWorkItem?
    private var generation = UUID()

    init(library: LocalThemeLibrary, currentData: @escaping () throws -> Data, apply: @escaping (Data) throws -> Void) {
        self.library = library
        self.currentData = currentData
        self.apply = apply
    }

    var visibleItems: [Item] {
        switch filter {
        case .all: return catalog.items
        case .favorites: return catalog.items.filter(\.favorite)
        case .recent: return catalog.recent
        case .backups: return catalog.items.filter(\.automatic)
        }
    }

    func notify(_ text: String? = nil, error: Bool = false) {
        message = text
        isError = error
    }

    func refresh(selecting id: LocalThemeLibrary.ID? = nil, message: String? = nil) {
        do {
            catalog = try library.catalog()
            let items = visibleItems
            let preferred = id ?? selection?.id
            let next = items.first { $0.id == preferred } ?? items.first
            if let id, next?.id == id, selection?.id == id, preview != nil {
                // Renaming, marking as used or favoriting never changes the portable bytes.
                selection = next
            } else {
                select(next)
            }
            notify(message)
        } catch {
            notify("无法读取主题库。\(error.localizedDescription)", error: true)
        }
    }

    func setFilter(_ value: Filter) {
        filter = value
        select(visibleItems.first)
    }

    func releasePreview() {
        work?.cancel()
        work = nil
        generation = UUID()
        preview = nil
        previewError = nil
    }

    func select(_ item: Item?) {
        releasePreview()
        selection = item
        notify()
        guard let item else { return }
        let token = generation
        let task = DispatchWorkItem { [weak self, library] in
            let result = Result { try library.snapshot(for: item) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                switch result {
                case .success(let snapshot): self.preview = snapshot
                case .failure(let error): self.previewError = error.localizedDescription
                }
            }
        }
        work = task
        decoding.async(execute: task)
    }

    func saveCurrent(name: String) throws {
        let item = try library.save(name: name, data: currentData())
        added(item, message: "已另存当前作品，之后的编辑互不影响。")
    }

    func importFile(_ url: URL, name: String) throws {
        let item = try library.importTheme(from: url, name: name)
        added(item, message: "已导入主题库，当前作品保持不变。")
    }

    func duplicate(_ item: Item, name: String) throws {
        let copy = try library.duplicate(item, name: name)
        added(copy, message: "已创建独立副本。")
    }

    private func added(_ item: Item, message: String) {
        filter = .all
        refresh(selecting: item.id, message: message)
    }

    func rename(_ item: Item, name: String) throws {
        try library.update(item, name: name)
        refresh(selecting: item.id, message: "已更新名称。")
    }

    func toggleFavorite(_ item: Item) {
        do {
            try library.update(item, favorite: !item.favorite)
            refresh(selecting: item.id, message: item.favorite ? "已取消收藏。" : "已收藏。")
        } catch { notify(error.localizedDescription, error: true) }
    }

    func deleteConfirmed(_ item: Item) {
        do {
            try library.delete(item)
            refresh(message: "已删除，当前作品不受影响。")
        } catch { notify(error.localizedDescription, error: true) }
    }

    func export(_ item: Item, to url: URL) {
        do {
            try library.export(item, to: url)
            notify("已导出到「\(url.lastPathComponent)」。")
        } catch { notify(error.localizedDescription, error: true) }
    }

    func applySelected() {
        guard let item = selection, let preview else { return }
        do {
            // Use precisely the snapshot that was previewed, including all PNGs.
            try library.whileApplying(item) { try apply(preview.data) }
        } catch {
            notify("应用失败。\(error.localizedDescription)", error: true)
            return
        }
        do {
            try library.update(item, used: Date())
            refresh(selecting: item.id, message: "已应用「\(item.name)」，可在动效工作台继续编辑。")
        } catch {
            notify("主题已应用，但最近使用记录未保存。\(error.localizedDescription)", error: true)
        }
    }
}
