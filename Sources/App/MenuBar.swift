import AppKit

protocol MenuBarActions: AnyObject {
    func toggleEnabled()
    func openTryWindow()
    func requestAccessibilityPermission()
    func recheckAccessibilityPermission()
}

struct MenuBarState {
    let enabled: Bool
    let accessibilityGranted: Bool
}

final class MenuBarController: NSObject {
    private weak var actions: MenuBarActions?
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var toggleItem: NSMenuItem!
    private var accessibilityItem: NSMenuItem!

    init(actions: MenuBarActions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        buildMenu()
    }

    private func buildMenu() {
        let title = NSMenuItem(title: "Cute Power · 小黑子", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        toggleItem = addItem("暂停小黑子", action: #selector(handleToggleEnabled))
        addItem("打开试打窗口", action: #selector(handleOpenTryWindow))
        menu.addItem(.separator())

        accessibilityItem = addItem(
            "请求辅助功能权限…",
            action: #selector(handleRequestAccessibility)
        )
        addItem("重新检测辅助功能", action: #selector(handleRecheckAccessibility))
        menu.addItem(.separator())

        let quit = NSMenuItem(
            title: "退出",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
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
        toggleItem.title = state.enabled ? "暂停小黑子" : "开启小黑子"
        toggleItem.state = state.enabled ? .on : .off
        accessibilityItem.state = state.accessibilityGranted ? .on : .off
        refreshIcon(state)
    }

    private func refreshIcon(_ state: MenuBarState) {
        statusItem.button?.image = NSImage(
            systemSymbolName: state.enabled ? "pawprint.fill" : "pawprint",
            accessibilityDescription: "Cute Power 小黑子"
        )

        var lines = [state.enabled ? "小黑子已开启" : "小黑子已暂停"]
        if !state.accessibilityGranted {
            lines.append("全局反馈未授权，可在菜单中主动请求辅助功能")
        }
        statusItem.button?.toolTip = "Cute Power · 小黑子\n" + lines.joined(separator: "\n")
    }

    @objc private func handleToggleEnabled() {
        actions?.toggleEnabled()
    }

    @objc private func handleOpenTryWindow() {
        actions?.openTryWindow()
    }

    @objc private func handleRequestAccessibility() {
        actions?.requestAccessibilityPermission()
    }

    @objc private func handleRecheckAccessibility() {
        actions?.recheckAccessibilityPermission()
    }
}
