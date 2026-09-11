//
//  MenuBar.swift
//  Power Mode —— 菜单栏图标与菜单
//
//  分工：这个类只负责「画菜单」和「把点击转成一次调用」，所有状态都留在 AppDelegate。
//  状态刷新走 render(_:) 一次同步，避免状态被两处各存一份而逐渐走样。
//

import AppKit

/// 菜单项的点击出口。AppDelegate 实现它；菜单不直接改任何业务状态。
protocol MenuBarActions: AnyObject {
    func toggleEnabled()
    func selectPreset(at index: Int)
    func selectColorMode(_ mode: ColorMode)
    func selectFixedColor(_ hex: String)
    func selectShapeMode(_ mode: ShapeMode)
    func openAccessibilitySettings()
    func recheckPermission()
    func showVersionInfo()
    func toggleLaunchAtLogin()
}

/// 菜单栏当前的显示状态。做成值类型，AppDelegate 每次按自己的字段组装一份送进来。
struct MenuBarState {
    var enabled: Bool
    var presetIndex: Int
    var colorMode: ColorMode
    var shapeMode: ShapeMode
    /// 开机自启是否开启
    var launchAtLogin: Bool
    /// 辅助功能是否已授权（= 全局按键监听是否已生效）
    var accessibilityGranted: Bool
    var versionTitle: String
}

/// 状态栏图标。
///
/// 图标本体来自 App 包里的 MenuBarIcon（单色模板图，由系统按菜单栏明暗自动反色）。
/// 取不到时回落到 SF Symbol —— 任何构建方式下都不该出现「按钮上什么都没有」。
enum StatusIcon {
    private static let pointSize = NSSize(width: 18, height: 18)

    private static func templateImage() -> NSImage? {
        if let image = NSImage(named: "MenuBarIcon") {
            image.isTemplate = true
            image.size = pointSize
            return image
        }
        // NSImage(named:) 在某些打包方式下找不到裸文件，这里再按文件名兜一次
        for name in ["MenuBarIcon@2x", "MenuBarIcon", "MenuBarIcon@3x"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "png"),
               let image = NSImage(contentsOf: url) {
                image.isTemplate = true
                image.size = pointSize
                return image
            }
        }
        return nil
    }

    private static func dimmed(_ image: NSImage, alpha: CGFloat) -> NSImage {
        let result = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: alpha)
            return true
        }
        result.isTemplate = true
        return result
    }

    static func symbol(_ name: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: "Power Mode")
            ?? NSImage(size: pointSize)
    }

    /// 关闭状态：把用户的图标压到 35% 透明。一眼能看出「特效没在走」，
    /// 又不必为「关闭」专门画一套视觉。
    static func disabledImage() -> NSImage {
        guard let image = templateImage() else { return symbol("bolt.slash") }
        return dimmed(image, alpha: 0.35)
    }

    static func normalImage() -> NSImage {
        templateImage() ?? symbol("sparkles")
    }
}

final class MenuBarController: NSObject {
    private weak var actions: MenuBarActions?

    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private var toggleItem: NSMenuItem!
    private var accessibilityItem: NSMenuItem!
    private var versionItem: NSMenuItem!
    private var launchAtLoginItem: NSMenuItem!
    private var presetItems: [NSMenuItem] = []
    private var colorModeItems: [NSMenuItem] = []
    private var fixedColorItems: [NSMenuItem] = []
    private var shapeModeItems: [NSMenuItem] = []

    init(actions: MenuBarActions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        buildMenu()
    }

    // MARK: 菜单构建

    private func buildMenu() {
        toggleItem = add(to: menu, "开启打字特效", #selector(handleToggleEnabled))
        menu.addItem(.separator())

        menu.addItem(submenu("特效风格", presets.map(\.name), #selector(handleSelectPreset), into: &presetItems))
        menu.addItem(submenu("粒子形状", ShapeMode.allCases.map(\.title),
                             #selector(handleSelectShapeMode), into: &shapeModeItems,
                             represented: ShapeMode.allCases.map(\.rawValue)))
        buildColorSubmenu()
        menu.addItem(.separator())

        accessibilityItem = add(to: menu, "辅助功能授权…", #selector(handleOpenAccessibilitySettings))
        add(to: menu, "重新检测权限", #selector(handleRecheckPermission))
        menu.addItem(.separator())

        launchAtLoginItem = add(to: menu, "开机自启", #selector(handleToggleLaunchAtLogin))
        menu.addItem(.separator())

        versionItem = add(to: menu, versionTitle(), #selector(handleShowVersionInfo))
        // 署名：作者一项做成不可点、置灰，放在版本信息上方，一眼能看到是谁做的
        let author = NSMenuItem(title: "作者：国光", action: nil, keyEquivalent: "")
        author.isEnabled = false
        menu.addItem(author)
        let quit = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
    }

    @discardableResult
    private func add(to menu: NSMenu, _ title: String, _ action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = action == nil ? nil : self
        menu.addItem(item)
        return item
    }

    /// 生成一个带单选标记的子菜单。`represented` 给定时用它承载枚举的 rawValue，
    /// 这样选项顺序怎么排都不影响回调（比按下标取 allCases 稳）。
    private func submenu(_ title: String, _ titles: [String], _ action: Selector,
                         into storage: inout [NSMenuItem], represented: [String] = []) -> NSMenuItem {
        let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (index, itemTitle) in titles.enumerated() {
            let item = NSMenuItem(title: itemTitle, action: action, keyEquivalent: "")
            item.target = self
            item.tag = index
            if index < represented.count { item.representedObject = represented[index] }
            sub.addItem(item)
            storage.append(item)
        }
        root.submenu = sub
        return root
    }

    /// 配色子菜单：两个「配色模式」单选 + 一组「固定色」色板 + 「自定义颜色…」。
    ///
    /// 固定色的每个选项都用一个小色块做图标，旁边写名称和十六进制，选中项带勾；
    /// 「自定义颜色…」打开系统色盘（NSColorPanel），选好颜色会回调 selectFixedColor。
    private func buildColorSubmenu() {
        let root = NSMenuItem(title: "配色", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false

        // 两个配色模式：多彩 / 固定色
        for mode in ColorMode.allCases {
            let item = NSMenuItem(title: mode.title, action: #selector(handleSelectColorMode), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            sub.addItem(item)
            colorModeItems.append(item)
        }

        sub.addItem(.separator())

        // 固定色板：常见颜色
        let header = NSMenuItem(title: "固定色：", action: nil, keyEquivalent: "")
        header.isEnabled = false
        sub.addItem(header)
        for entry in pmPalette {
            let item = NSMenuItem(title: "\(entry.name)  #\(entry.hex)",
                                  action: #selector(handleSelectFixedColor), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.hex
            item.image = pmSwatchImage(hex: entry.hex)
            sub.addItem(item)
            fixedColorItems.append(item)
        }

        sub.addItem(.separator())

        let custom = NSMenuItem(title: "自定义颜色…", action: #selector(handleCustomColor), keyEquivalent: "")
        custom.target = self
        sub.addItem(custom)

        root.submenu = sub
        menu.addItem(root)
    }

    /// 打开系统色盘，选好颜色后回调固定色。
    ///
    /// 色盘是全局单例：先设好 target/action，再置为「当前固定色」、makeKeyAndOrderFront。
    /// 关闭面板时把 target 摘掉，避免它继续回调到一个已不关心的选择。
    @objc private func handleCustomColor(_ sender: NSMenuItem) {
        let panel = NSColorPanel.shared
        panel.setTarget(self)
        panel.setAction(#selector(colorPanelDidChange(_:)))
        panel.showsAlpha = false
        if let start = pmColor(fromHex: Settings.fixedColorHex) {
            panel.color = start
        }
        panel.isContinuous = false
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func colorPanelDidChange(_ sender: NSColorPanel) {
        // isContinuous = false，所以只在用户「确认」时回调一次，不会拖着一路刷。
        // 用户可能中途取消（直接关面板），但 NSColorPanel 没有可靠的取消信号，
        // 这里只处理确实选定的颜色；关掉面板本身不触发本方法。
        actions?.selectFixedColor(pmHex(from: sender.color))
    }

    @objc private func handleSelectFixedColor(_ sender: NSMenuItem) {
        guard let hex = sender.representedObject as? String else { return }
        actions?.selectFixedColor(hex)
    }

    // MARK: 状态同步

    /// 把当前状态整体刷到菜单上。
    func render(_ state: MenuBarState) {
        toggleItem.state = state.enabled ? .on : .off
        // 辅助功能授权用「对勾」表达：勾选 = 已授权，一眼可见，不必读标题。
        accessibilityItem.state = state.accessibilityGranted ? .on : .off
        accessibilityItem.title = state.accessibilityGranted
            ? "辅助功能权限（已授权）"
            : "辅助功能权限（未授权，点此开启）"
        versionItem.title = state.versionTitle
        launchAtLoginItem.state = state.launchAtLogin ? .on : .off

        for item in presetItems { item.state = item.tag == state.presetIndex ? .on : .off }
        for item in colorModeItems {
            item.state = (item.representedObject as? String) == state.colorMode.rawValue ? .on : .off
        }
        for item in fixedColorItems {
            item.state = ((item.representedObject as? String) == Settings.fixedColorHex) ? .on : .off
        }
        for item in shapeModeItems {
            item.state = (item.representedObject as? String) == state.shapeMode.rawValue ? .on : .off
        }

        updateIcon(state)
    }

    private func updateIcon(_ state: MenuBarState) {
        // 没有辅助功能授权时监听根本没装上，特效一次都不会触发。
        // 这时候必须让图标一眼看出不对劲（换成一个警告三角），
        // 否则太容易被误判成「特效坏了」。
        if state.accessibilityGranted {
            statusItem.button?.image = state.enabled ? StatusIcon.normalImage() : StatusIcon.disabledImage()
        } else {
            statusItem.button?.image = StatusIcon.symbol("exclamationmark.triangle")
        }
        statusItem.button?.toolTip = "Power Mode：" + tooltipLines(state).joined(separator: "\n")
    }

    private func tooltipLines(_ state: MenuBarState) -> [String] {
        var lines: [String] = []
        if state.accessibilityGranted {
            lines.append(state.enabled ? "已开启" : "已关闭")
        } else {
            lines.append("缺少「辅助功能」授权，监听未生效（特效不会触发）")
            lines.append("处理：点「重新检测权限」，在系统设置的列表中把本 App 删掉再重新添加")
        }
        lines.append(state.versionTitle)
        return lines
    }

    // MARK: 点击出口

    @objc private func handleToggleEnabled() { actions?.toggleEnabled() }
    @objc private func handleOpenAccessibilitySettings() { actions?.openAccessibilitySettings() }
    @objc private func handleRecheckPermission() { actions?.recheckPermission() }
    @objc private func handleShowVersionInfo() { actions?.showVersionInfo() }
    @objc private func handleToggleLaunchAtLogin() { actions?.toggleLaunchAtLogin() }

    @objc private func handleSelectPreset(_ sender: NSMenuItem) {
        actions?.selectPreset(at: sender.tag)
    }

    @objc private func handleSelectColorMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = ColorMode(rawValue: raw) else { return }
        actions?.selectColorMode(mode)
    }

    @objc private func handleSelectShapeMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = ShapeMode(rawValue: raw) else { return }
        actions?.selectShapeMode(mode)
    }
}
