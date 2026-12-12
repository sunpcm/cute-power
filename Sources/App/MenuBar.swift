import AppKit

protocol MenuBarActions: AnyObject {
    func toggleEnabled()
    func togglePianoMelody()
    func openTryWindow()
    func openMotionStudio()
    func openLibrary()
    func refreshFeedbackState()
    func setTemporaryPause(_ paused: Bool)
    func toggleExclusion(for target: FeedbackTarget)
    func removeExclusion(bundleID: String)
    func requestAccessibilityPermission()
    func recheckAccessibilityPermission()
}

struct MenuBarState: Equatable {
    let enabled: Bool
    let pianoMelodyEnabled: Bool
    let accessibilityGranted: Bool
    let pauseUntil: Date?
    let target: FeedbackTarget?
    let targetName: String?
    let excludedBundleIDs: Set<String>
}

final class MenuBarController: NSObject, NSMenuDelegate {
    private weak var actions: MenuBarActions?
    private let statusItem: NSStatusItem?
    private let menu: NSMenu
    private var toggleItem: NSMenuItem!
    private var pianoMelodyItem: NSMenuItem!
    private var permissionItems: [NSMenuItem] = []
    private var pauseItem: NSMenuItem!
    private var excludeItem: NSMenuItem!
    private var manageItem: NSMenuItem!
    private var renderedIDs: Set<String>?

    init(actions: MenuBarActions, menu: NSMenu = NSMenu(),
         statusItem: NSStatusItem? = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)) {
        self.actions = actions
        self.menu = menu
        self.statusItem = statusItem
        super.init()
        buildMenu()
    }

    static func installApplicationMenu() {
        let mainMenu = NSMenu(title: "Main Menu")

        let applicationItem = NSMenuItem()
        applicationItem.title = "cute power"
        mainMenu.addItem(applicationItem)
        let applicationMenu = NSMenu(title: "cute power")
        applicationItem.submenu = applicationMenu

        let quit = NSMenuItem(
            title: "退出 cute power",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.target = NSApp
        applicationMenu.addItem(quit)

        let editItem = NSMenuItem()
        editItem.title = "编辑"
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu

        editMenu.addItem(
            NSMenuItem(
                title: "撤销",
                action: Selector(("undo:")),
                keyEquivalent: "z"
            )
        )
        let redo = NSMenuItem(
            title: "重做",
            action: Selector(("redo:")),
            keyEquivalent: "z"
        )
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(
            NSMenuItem(
                title: "剪切",
                action: #selector(NSText.cut(_:)),
                keyEquivalent: "x"
            )
        )
        editMenu.addItem(
            NSMenuItem(
                title: "复制",
                action: #selector(NSText.copy(_:)),
                keyEquivalent: "c"
            )
        )
        editMenu.addItem(
            NSMenuItem(
                title: "粘贴",
                action: #selector(NSText.paste(_:)),
                keyEquivalent: "v"
            )
        )
        editMenu.addItem(
            NSMenuItem(
                title: "删除",
                action: #selector(NSText.delete(_:)),
                keyEquivalent: ""
            )
        )
        editMenu.addItem(.separator())
        editMenu.addItem(
            NSMenuItem(
                title: "全选",
                action: #selector(NSText.selectAll(_:)),
                keyEquivalent: "a"
            )
        )

        NSApp.mainMenu = mainMenu
    }

    private func buildMenu() {
        let title = NSMenuItem(title: "cute power", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        menu.delegate = self
        menu.autoenablesItems = false
        addItem("打开试打窗口", action: #selector(handleOpenTryWindow))
        addItem("动效工作台", action: #selector(handleOpenMotionStudio))
        addItem("我的主题", action: #selector(handleOpenLibrary))
        menu.addItem(.separator())

        toggleItem = addItem("启用 cute power（总开关）", action: #selector(handleToggleEnabled))
        pianoMelodyItem = addItem("逐键钢琴 · 小星星", action: #selector(handleTogglePianoMelody))
        menu.addItem(.separator())

        pauseItem = addItem("", action: #selector(handlePause(_:)))
        excludeItem = addItem("", action: #selector(handleExclude(_:)))
        manageItem = NSMenuItem(title: "已屏蔽的应用", action: nil, keyEquivalent: "")
        menu.addItem(manageItem)
        let divider = NSMenuItem.separator()
        menu.addItem(divider)
        permissionItems = [
            divider,
            addItem("授权全局反馈（辅助功能）…", action: #selector(handleRequestAccessibility)),
            addItem("重新检测辅助功能", action: #selector(handleRecheckAccessibility)),
        ]
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "退出 cute power",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
        statusItem?.menu = menu
    }

    @discardableResult
    private func addItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        actions?.refreshFeedbackState()
    }

    func render(_ state: MenuBarState) {
        toggleItem.state = state.enabled ? .on : .off
        pianoMelodyItem.state = state.pianoMelodyEnabled ? .on : .off
        permissionItems.forEach { $0.isHidden = state.accessibilityGranted }

        if let deadline = state.pauseUntil {
            let time = DateFormatter.localizedString(from: deadline, dateStyle: .none, timeStyle: .short)
            pauseItem.title = "结束全局暂停（原定 " + time + " 恢复）"
        } else {
            pauseItem.title = "暂停全局反馈 30 分钟"
        }
        pauseItem.representedObject = state.pauseUntil == nil
        pauseItem.isEnabled = state.enabled || state.pauseUntil != nil
        excludeItem.representedObject = state.target
        excludeItem.isEnabled = state.target != nil
        if let target = state.target {
            excludeItem.title = "屏蔽当前应用 · " + (state.targetName ?? target.bundleID)
            excludeItem.toolTip = target.bundleID
            excludeItem.state = state.excludedBundleIDs.contains(target.bundleID) ? .on : .off
        } else {
            excludeItem.title = "屏蔽当前应用（请先切换到其他应用）"
            excludeItem.toolTip = nil
            excludeItem.state = .off
        }
        if renderedIDs != state.excludedBundleIDs {
            renderedIDs = state.excludedBundleIDs
            let submenu = NSMenu()
            for id in state.excludedBundleIDs.sorted() {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                let name = url.map { FileManager.default.displayName(atPath: $0.path) }
                let item = NSMenuItem(
                    title: "解除屏蔽 · " + (name.map { "\($0)（\(id)）" } ?? id),
                    action: #selector(handleRemoveExclusion(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = id
                submenu.addItem(item)
            }
            manageItem.title = "已屏蔽的应用（\(submenu.numberOfItems)）"
            manageItem.isEnabled = submenu.numberOfItems > 0
            manageItem.submenu = submenu
        }
        refreshIcon(state)
    }

    private func refreshIcon(_ state: MenuBarState) {
        guard let statusItem else { return }
        statusItem.button?.image = NSImage(
            systemSymbolName: state.enabled ? "pawprint.fill" : "pawprint",
            accessibilityDescription: state.pianoMelodyEnabled
                ? "cute power，逐键钢琴已开启"
                : "cute power，逐键钢琴已关闭"
        )
        statusItem.button?.title = state.pianoMelodyEnabled ? " ♪" : ""

        var lines = [state.enabled ? "cute power 已开启" : "cute power 已暂停"]
        if state.pianoMelodyEnabled {
            lines.append(
                state.enabled
                    ? "逐键钢琴已开启"
                    : "逐键钢琴已开启，总开关暂停时静音"
            )
        } else {
            lines.append("逐键钢琴已关闭")
        }
        if state.pauseUntil != nil {
            lines.append("全局反馈已临时暂停")
        }
        if let target = state.target, state.excludedBundleIDs.contains(target.bundleID) {
            lines.append("当前应用已屏蔽")
        }
        if !state.accessibilityGranted {
            lines.append("全局反馈未授权，可在菜单中主动请求辅助功能")
        }
        statusItem.button?.toolTip = "cute power\n" + lines.joined(separator: "\n")
    }

    @objc private func handleToggleEnabled() {
        actions?.toggleEnabled()
    }

    @objc private func handleTogglePianoMelody() {
        actions?.togglePianoMelody()
    }

    @objc private func handleOpenTryWindow() {
        actions?.openTryWindow()
    }

    @objc private func handleOpenMotionStudio() {
        actions?.openMotionStudio()
    }

    @objc private func handleOpenLibrary() {
        actions?.openLibrary()
    }

    @objc private func handlePause(_ sender: NSMenuItem) {
        guard let pause = sender.representedObject as? Bool else { return }
        actions?.setTemporaryPause(pause)
    }

    @objc private func handleExclude(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? FeedbackTarget else { return }
        actions?.toggleExclusion(for: target)
    }

    @objc private func handleRemoveExclusion(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        actions?.removeExclusion(bundleID: id)
    }

    @objc private func handleRequestAccessibility() {
        actions?.requestAccessibilityPermission()
    }

    @objc private func handleRecheckAccessibility() {
        actions?.recheckAccessibilityPermission()
    }
}
