import AppKit

protocol MenuBarActions: AnyObject {
    func toggleEnabled()
    func togglePianoMelody()
    func openTryWindow()
    func openMotionStudio()
    func requestAccessibilityPermission()
    func recheckAccessibilityPermission()
}

struct MenuBarState {
    let enabled: Bool
    let pianoMelodyEnabled: Bool
    let accessibilityGranted: Bool
}

final class MenuBarController: NSObject {
    private weak var actions: MenuBarActions?
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var toggleItem: NSMenuItem!
    private var pianoMelodyItem: NSMenuItem!
    private var accessibilityItem: NSMenuItem!

    init(actions: MenuBarActions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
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

        toggleItem = addItem("暂停 cute power", action: #selector(handleToggleEnabled))
        pianoMelodyItem = addItem(
            "开启逐键钢琴 · 小星星",
            action: #selector(handleTogglePianoMelody)
        )
        addItem("打开试打窗口", action: #selector(handleOpenTryWindow))
        addItem("动效工作台", action: #selector(handleOpenMotionStudio))
        menu.addItem(.separator())

        accessibilityItem = addItem(
            "请求辅助功能权限…",
            action: #selector(handleRequestAccessibility)
        )
        addItem("重新检测辅助功能", action: #selector(handleRecheckAccessibility))
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "退出 cute power",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.target = NSApp
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @discardableResult
    private func addItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    func render(_ state: MenuBarState) {
        toggleItem.title = state.enabled ? "暂停 cute power" : "开启 cute power"
        toggleItem.state = state.enabled ? .on : .off
        pianoMelodyItem.title = state.pianoMelodyEnabled
            ? "关闭逐键钢琴 · 小星星"
            : "开启逐键钢琴 · 小星星"
        pianoMelodyItem.state = state.pianoMelodyEnabled ? .on : .off
        accessibilityItem.state = state.accessibilityGranted ? .on : .off
        refreshIcon(state)
    }

    private func refreshIcon(_ state: MenuBarState) {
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

    @objc private func handleRequestAccessibility() {
        actions?.requestAccessibilityPermission()
    }

    @objc private func handleRecheckAccessibility() {
        actions?.recheckAccessibilityPermission()
    }
}
