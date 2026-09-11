//
//  AppDelegate.swift
//  Power Mode —— 主控制器
//
//  职责：全局按键监听 → 取插入点 → 迸发粒子 → 推进帧循环 → 叠加层渲染。
//  菜单的外观与点击全部交给 MenuBarController，这里只暴露状态与动作。
//
//  取点：纯 AX 方案。只有能通过辅助功能拿到「文本插入点」的 App 才有特效，
//  拿不到的 App（微信这类自绘 UI）什么都不显示——不再退回鼠标位置，因为
//  落在鼠标上的特效是错位的，宁可不显示也不给一个错误位置。
//
//  说明：曾经有过一条「像素取点」链路（读屏幕找插入符），用来适配微信这类
//  完全没有文字无障碍通道的自绘 UI App。实测体验很差——输入法候选框上屏、选字、
//  以及自绘光标闪烁灰度差太小，都会让「读屏找光标」既不稳又需要屏幕录制授权，
//  得不偿失。已整体移除，本 App 只保留纯 AX 方案。
//

import AppKit
import ApplicationServices
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, MenuBarActions {

    private var menuBar: MenuBarController!

    /// 每块屏幕一个叠加窗口：单窗口跨屏在缩放不同的显示器上会有坐标问题
    private var overlays: [(screen: NSScreen, window: OverlayWindow, view: ParticleView)] = []

    private var monitor: Any?
    /// 方向键 / 翻页键监听（移动光标时刷新连击，不迸发粒子）
    private var cursorMonitor: Any?
    /// 鼠标点击监听（在插入点处迸发小簇粒子）
    private var clickMonitor: Any?
    private var trustTimer: Timer?
    /// 启动那一刻是否已拿到辅助功能授权。用来判断「监听装上了」是启动即有，
    /// 还是用户启动后才去系统设置里打开的——后者值得单独记一行日志。
    private var launchTrusted = false
    private var frameTimer: Timer?
    private var lastTick = Date()

    // MARK: 连击加成（combo）

    /// 连续输入的连击数。连续快速打字时粒子越来越多、越猛，是 POWERMODE 的灵魂爽点。
    private var combo = 0
    /// 连击空闲判定：超过这个间隔没再按键就清零（回到基础粒子数）。
    private let comboTimout: TimeInterval = 1.0
    /// 连击封顶：超过这个连击数倍率不再增长，避免无限放大把画面糊满。
    private let comboCap = 10
    /// 每 1 连击增加的倍率步长。连击 N 时倍率 = 1 + N × step（封顶 cap×step）。
    private let comboStep = 0.15
    /// 记录上一次按键时刻，用于判断连击是否中断。
    private var lastKeyAt = Date.distantPast

    /// 是否已经向用户弹出过「为什么需要辅助功能授权」的说明窗。
    /// 只在首次（未授权）时弹一次，之后靠菜单里的授权项与图标提示。
    private var permissionExplained = false

    /// 授权引导面板（说明态 → 等待态 → 成功态打钩动效）。
    private lazy var authorizationPrompt = AuthorizationPrompt()

    // MARK: - 用户偏好（改动即刻落盘，见 Settings）
    //
    // 这里的属性是本次运行的「活」副本，菜单一改就同时写回 Settings，
    // 避免每次按键都去读 UserDefaults。

    private var enabled = Settings.enabled
    private var presetIndex = Settings.presetIndex
    private var colorMode = Settings.colorMode
    private var shapeMode = Settings.shapeMode

    // MARK: - 取点状态

    /// 已请求开启完整无障碍树的进程，避免每次按键都触发昂贵的树重建
    private var enhancedUIApps: [pid_t: Int] = [:]

    /// 确认「没有开树开关」的进程（微信等自绘 UI 的 App），不再重试开树
    private var axEnablementUnsupported: Set<pid_t> = []

    /// 最近一次迸发的取点来源，方便诊断
    private var lastSource = "—"

    /// 纯修饰键的 keyCode，按下去不该迸发粒子
    private let modifierKeyCodes: Set<UInt16> = [55, 56, 57, 58, 59, 60, 61, 62, 63]

    /// 移动光标但不输入字符的键（方向键 / Home / End / 翻页）。它们不该迸发粒子，
    /// 但要刷新连击状态——移动光标意味着输入位置变了，连击不该继续累积。
    private static let cursorKeyCodes: Set<UInt16> = [
        123, 124, 125, 126,  // ← → ↓ ↑
        115, 119,            // Home / End
        116, 121,            // PageUp / PageDown
    ]

    /// 当前风格。下标越界时夹到有效范围，避免手改偏好文件后崩溃。
    private var currentPreset: Preset {
        presets[min(max(presetIndex, 0), presets.count - 1)]
    }

    // MARK: - 启动

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(actions: self)
        rebuildOverlays()

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in self?.rebuildOverlays() }

        // 切到某个 App 的瞬间就把它的无障碍树打开（重建是异步的，提前开好，
        // 等用户真正开始敲字时树已就绪，Chromium 系就能吐出真实插入点）
        NotificationCenter.default.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self.enhancedUIApps.removeValue(forKey: app.processIdentifier)
            self.enableEnhancedAccessibility(for: app.processIdentifier)
        }

        // 先记下「启动这一刻」的授权状态，再去装监听。顺序反了的话，本来就已经授权、
        // 一开始就把监听装上的正常启动，也会被当成「用户刚在系统设置里打开的」误报一条。
        launchTrusted = AXIsProcessTrusted()
        startKeyMonitoring()
        refreshMenuBar()

        // 每次启动记一行状态，方便确认授权是否随重新编译失效
        appendLog("启动 trusted=\(launchTrusted) 监听已装=\(monitor != nil) "
            + "风格=\(currentPreset.name) 配色=\(colorMode.rawValue) 形状=\(shapeMode.rawValue)")
        if !launchTrusted {
            appendLog("权限不足：特效不会生效（辅助功能未授权）")
            // 首次启动就未授权：主动弹一次说明窗，讲清楚为什么需要这个权限
            explainAccessibilityPermission()
        }
    }

    // MARK: - 菜单状态

    private var menuBarState: MenuBarState {
        MenuBarState(
            enabled: enabled,
            presetIndex: presetIndex,
            colorMode: colorMode,
            shapeMode: shapeMode,
            launchAtLogin: launchAtLoginEnabled,
            accessibilityGranted: AXIsProcessTrusted(),
            versionTitle: versionTitle()
        )
    }

    private func refreshMenuBar() {
        menuBar.render(menuBarState)
    }

    // MARK: - 辅助功能授权 + 全局按键监听

    private func startKeyMonitoring() {
        if installMonitorIfTrusted() { return }
        // 未授权：不再调 AXIsProcessTrustedWithOptions(prompt:true)（那是触发系统
        // 「PowerMode 想使用辅助功能…」那个 macOS 原生弹窗的开关，体验上跟我们自己的
        // AuthorizationPrompt 重复引导，更糟）。改成静默 AXIsProcessTrusted() 轮询，
        // 引导完全交给 AuthorizationPrompt。
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self else { return }
            if self.installMonitorIfTrusted() {
                timer.invalidate()
                self.trustTimer = nil
            }
        }
    }

    @discardableResult
    private func installMonitorIfTrusted() -> Bool {
        if monitor != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        // 注意：全局监视器收不到本 App 自己的事件，且监听键盘事件需要「辅助功能」授权
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.enabled else { return }
            if self.modifierKeyCodes.contains(event.keyCode) { return }
            self.burst(keyCode: event.keyCode)
        }
        // 方向键 / 翻页键移动光标：不迸发粒子，但要刷新连击——移动光标不算「连续输入」，
        // 但也不该让连击继续累积（见 burst 里的说明）。
        cursorMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.enabled else { return }
            if Self.cursorKeyCodes.contains(event.keyCode) {
                self.burstOnCursorMove()
            }
        }
        // 鼠标点击：在插入点处迸发一小簇粒子，让「点一下光标挪位置」也有反馈。
        // 用 .leftMouseDown / .rightMouseDown（全局监视器收不到本 App 自己，无妨）。
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.enabled else { return }
            self.burstOnClick()
        }
        if monitor != nil {
            // 启动时没授权、这里是用户后来在系统设置里打开开关才走到的：
            // 补一行日志，否则日志里只剩启动那行 trusted=false，看不出后来其实已经好了
            if !launchTrusted {
                launchTrusted = true
                appendLog("授权就绪：监听已装上")
            }
            refreshMenuBar()
        }
        return monitor != nil
    }

    /// 首次启动未授权时，弹窗解释「为什么需要辅助功能授权」。
    ///
    /// 说明的要点是让用户理解这不是要偷窥，而是 macOS 上「全局监听按键」这一件事
    /// 本身就必须经过辅助功能授权，没有替代方案。
    ///
    /// 授权引导走 `AuthorizationPrompt`：说明态 → 等待态 → 成功态（面板内打勾动效）。
    /// 授权成功、动效播完后会回调这里补装监听。
    private func explainAccessibilityPermission() {
        guard !permissionExplained else { return }
        permissionExplained = true

        authorizationPrompt.present { [weak self] in
            guard let self else { return }
            // 授权成功、引导面板里的打勾动效播完：补装监听并刷新菜单栏
            if self.installMonitorIfTrusted() {
                if let timer = self.trustTimer { timer.invalidate(); self.trustTimer = nil }
            }
            self.refreshMenuBar()
        }
    }

    // MARK: - 无障碍开树

    /// Chromium / Electron（VS Code、Cursor、Chrome…）默认不构建完整无障碍树，
    /// 需要按进程显式开启，之后 AX 才能给出文本插入点。
    /// 两个属性分别是旧版和新版 Chromium 的开关，一起设上保险；
    /// 首次还额外在焦点窗口上设一遍——部分 Chromium 版本只认窗口上的开关。
    /// 开启是异步的：树重建完成前取点仍会失败，所以每次失败都重试，切回该 App 时计数重置。
    ///
    /// 微信这类自绘 UI 的 App 两个属性都返回「未实现 / 不支持」，也就是根本没有开树开关。
    /// 这种情况记进 axEnablementUnsupported，不再无谓重试（否则每次按键都要白跑两趟 AX）。
    @discardableResult
    private func enableEnhancedAccessibility(for pid: pid_t) -> [String] {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return [] }
        guard !axEnablementUnsupported.contains(pid) else { return [] }
        let attempts = enhancedUIApps[pid] ?? 0
        guard attempts < maxEnhancedUIAttempts else { return [] }
        enhancedUIApps[pid] = attempts + 1

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axMessagingTimeout)

        var requests = ["AXEnhancedUserInterface", "AXManualAccessibility"]
        if attempts == 0 { requests.append("window:AXEnhancedUserInterface") }

        var report: [String] = []
        var blockedEverywhere = true
        for request in requests {
            let onWindow = request.hasPrefix("window:")
            let attribute = (onWindow ? String(request.dropFirst(7)) : request) as CFString
            guard let target = onWindow
                    ? axChild(appElement, kAXFocusedWindowAttribute as CFString)
                    : appElement
            else {
                report.append("开\(request)=取不到焦点窗口")
                blockedEverywhere = false
                continue
            }
            if onWindow { AXUIElementSetMessagingTimeout(target, axMessagingTimeout) }
            let error = AXUIElementSetAttributeValue(target, attribute, kCFBooleanTrue)
            report.append("开\(request)=\(error.rawValue)")
            // -25205 = 属性不支持，-25208 = 未实现：这类错误重试多少次都一样
            if error.rawValue != -25205 && error.rawValue != -25208 { blockedEverywhere = false }
        }
        if blockedEverywhere {
            axEnablementUnsupported.insert(pid)
            report.append("该 App 没有开树开关，停止重试")
        }
        return report
    }

    private func enableEnhancedAccessibilityForFrontmost() -> [String] {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return [] }
        return enableEnhancedAccessibility(for: pid)
    }

    /// 取点失败时把诊断轨迹写进日志，方便定位是哪一层断掉的。
    /// 全程拿不到插入点的 App 每次按键都会走到这里，所以要节流，
    /// 否则几秒钟就能把日志刷成几万行、把有用的信息埋掉。
    private var lastFailureLogAt = Date.distantPast
    private func writeFailureLog(_ trace: [String]) {
        let now = Date()
        guard now.timeIntervalSince(lastFailureLogAt) > 3 else { return }
        lastFailureLogAt = now
        appendLog("取点失败（AX 层未命中）\n  " + trace.joined(separator: "\n  "))
    }

    // MARK: - 迸发

    private func burst(keyCode: UInt16 = 0) {
        // 连击：距上次按键超过阈值就清零，否则 +1（封顶）。
        let now = Date()
        combo = (now.timeIntervalSince(lastKeyAt) > comboTimout) ? 1 : min(combo + 1, comboCap)
        lastKeyAt = now

        // 纯 AX 取点：先给前台 App 开无障碍树，再解析插入点
        let enableReport = enableEnhancedAccessibilityForFrontmost()
        let resolution = resolveCaret()

        // 只有拿到 AX 插入点才显示特效。取不到（微信这类自绘 UI）就什么都不做——
        // 宁可没有特效，也不把特效画到鼠标位置这种错位的地方。
        guard let screenPoint = resolution.point else {
            writeFailureLog(enableReport + resolution.trace)
            return
        }

        let resolvedSource = "文本插入点（\(resolution.strategy)）"

        // 取点来源变了就记一行，便于事后从日志确认每个 App 实际走的是哪条通道
        if resolvedSource != lastSource { appendLog("取点来源：\(resolvedSource)") }
        lastSource = resolvedSource

        guard let entry = overlays.first(where: { $0.screen.frame.contains(screenPoint) }) ?? overlays.first
        else { return }
        let inWindow = entry.window.convertPoint(fromScreen: screenPoint)
        let origin = entry.view.convert(inWindow, from: nil)  // isFlipped 已生效，y 向下

        // 取色函数每次迸发只调一次：多彩模式的基础色相就在这一步定下，
        // 之后由闭包共享给整簇粒子，于是一簇是一个色系而不是一把散色。
        let preset = currentPreset

        let resolved = resolveShape(preset, shapeMode)
        let context = BurstContext(nextColor: colorProvider(for: colorMode,
                                                            fixedColor: currentFixedColor),
                                   shape: resolved.shape,
                                   solidRatio: resolved.solidRatio)
        // 连击倍率：连击越高粒子越多越猛，封顶 cap×step。连击 1 时倍率 1，等于原手感。
        let multiplier = 1 + Double(combo - 1) * comboStep
        entry.view.particles.append(contentsOf: spawnBurst(preset, at: origin, context,
                                                           multiplier: multiplier))
        entry.view.setNeedsDisplay(entry.view.bounds)
        startFrameLoop()
    }

    /// 方向键 / 翻页移动光标：不迸发粒子，只把连击归零。
    /// 移动光标意味着「输入位置变了」，连击继续累积会让下一键突然爆发一大片，观感突兀。
    private func burstOnCursorMove() {
        combo = 0
        lastKeyAt = Date.distantPast
    }

    /// 鼠标点击：在插入点处迸发一小簇粒子（连击不参与——点击不是连续输入）。
    private func burstOnClick() {
        let enableReport = enableEnhancedAccessibilityForFrontmost()
        let resolution = resolveCaret()
        guard let screenPoint = resolution.point else {
            writeFailureLog(enableReport + resolution.trace)
            return
        }
        guard let entry = overlays.first(where: { $0.screen.frame.contains(screenPoint) }) ?? overlays.first
        else { return }
        let inWindow = entry.window.convertPoint(fromScreen: screenPoint)
        let origin = entry.view.convert(inWindow, from: nil)

        let preset = currentPreset
        let resolved = resolveShape(preset, shapeMode)
        let context = BurstContext(nextColor: colorProvider(for: colorMode,
                                                            fixedColor: currentFixedColor),
                                   shape: resolved.shape,
                                   solidRatio: resolved.solidRatio)
        entry.view.particles.append(contentsOf: spawnBurst(preset, at: origin, context, multiplier: 0.6))
        entry.view.setNeedsDisplay(entry.view.bounds)
        startFrameLoop()
    }

    /// 当前生效的固定色。存的是十六进制、用到时才解析，避免每次按键都跑一遍转换。
    private var currentFixedColor: NSColor {
        pmColor(fromHex: Settings.fixedColorHex) ?? baseColor
    }

    // MARK: - 帧循环

    private func startFrameLoop() {
        guard frameTimer == nil else { return }
        lastTick = Date()
        // .common 模式：打开菜单 / 滚动时特效不会卡住
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func tick() {
        let now = Date()
        // 按真实间隔推进物理并截断超长帧（合盖唤醒后不要一次性补一大段位移）
        let step = min(now.timeIntervalSince(lastTick) * 60, 6)
        lastTick = now

        var alive = false
        for entry in overlays {
            var list = entry.view.particles
            guard !list.isEmpty else { continue }
            let bounds = entry.view.bounds.insetBy(dx: -60, dy: -60)
            for i in list.indices.reversed() {
                if !list[i].fixed {
                    list[i].x += list[i].vx * step
                    list[i].y += list[i].vy * step
                    list[i].vy += list[i].gravity * step
                }
                list[i].alpha *= pow(list[i].decay, step)  // 按 dt 归一化，帧率无关
                if list[i].alpha < 0.05 || !bounds.contains(NSPoint(x: list[i].x, y: list[i].y)) {
                    list.remove(at: i)
                }
            }
            entry.view.particles = list
            entry.view.setNeedsDisplay(entry.view.bounds)
            if !list.isEmpty { alive = true }
        }

        if !alive {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    // MARK: - 叠加层

    private func rebuildOverlays() {
        for entry in overlays { entry.window.orderOut(nil) }
        overlays = NSScreen.screens.map { screen in
            let window = OverlayWindow(contentRect: screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true          // 鼠标事件穿透到下层 App
            // 盖在普通窗口之上，但低于菜单栏和系统浮层：
            //  .screenSaver 会盖住菜单栏/通知中心/别的 App 的浮层，粒子飞到屏幕顶部时
            //  会糊住菜单栏图标。用 .statusBar 一层，既在普通窗口之上，又不抢菜单栏。
            window.level = .statusBar
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = ParticleView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            window.contentView = view
            window.orderFrontRegardless()
            return (screen, window, view)
        }
    }

    // MARK: - MenuBarActions

    func toggleEnabled() {
        enabled.toggle()
        Settings.enabled = enabled
        if !enabled {
            for entry in overlays {
                entry.view.particles.removeAll()
                entry.view.setNeedsDisplay(entry.view.bounds)
            }
        }
        refreshMenuBar()
    }

    func selectPreset(at index: Int) {
        guard presets.indices.contains(index) else { return }
        presetIndex = index
        Settings.presetName = presets[index].name
        refreshMenuBar()
    }

    func selectColorMode(_ mode: ColorMode) {
        colorMode = mode
        Settings.colorMode = mode
        refreshMenuBar()
    }

    func selectFixedColor(_ hex: String) {
        guard pmColor(fromHex: hex) != nil else { return }
        Settings.fixedColorHex = hex
        // 固定色变了，菜单里的色块要跟着刷新；同时也切到固定色模式，
        // 否则用户选完颜色却看不到任何变化，会以为没选上。
        colorMode = .fixed
        Settings.colorMode = .fixed
        refreshMenuBar()
    }

    func selectShapeMode(_ mode: ShapeMode) {
        shapeMode = mode
        Settings.shapeMode = mode
        refreshMenuBar()
    }

    /// 开机自启当前状态。用 SMAppService（macOS 13+）读主 App 的登录项状态；
    /// 低版本系统（macOS 12）回落到 false，菜单里仍显示开关但切不动时提示。
    private var launchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    func toggleLaunchAtLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                appendLog("开机自启切换失败：\(error.localizedDescription)")
                // 失败时弹个轻提示，让用户知道没切成功
                let alert = NSAlert()
                alert.messageText = "无法切换开机自启"
                alert.informativeText = "\(error.localizedDescription)"
                alert.addButton(withTitle: "好")
                alert.window.level = .floating
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        } else {
            // macOS 12 没有 SMAppService，引导用户去系统设置手动添加
            let alert = NSAlert()
            alert.messageText = "请手动设置开机自启"
            alert.informativeText = "当前系统版本较低，请到「系统设置 → 通用 → 登录项」里手动添加 Power Mode。"
            alert.addButton(withTitle: "好")
            alert.window.level = .floating
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        refreshMenuBar()
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    func recheckPermission() {
        if installMonitorIfTrusted() {
            if let timer = trustTimer { timer.invalidate(); trustTimer = nil }
        } else {
            startKeyMonitoring()
        }
        refreshMenuBar()
    }

    /// 点一下版本号，给出「这一版是什么、权限齐不齐」的一览。
    /// 这两件事反复造成误判——跑的是旧版、或者授权已被重新编译推翻——放在一处随时能查，
    /// 比让人去翻日志文件强。
    func showVersionInfo() {
        let v = appVersion()
        var lines = ["版本：\(v.short)（构建 \(v.build)）"]

        if let exe = Bundle.main.executableURL {
            lines.append("位置：\(exe.path)")
            let modified = try? exe.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            if let modified {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                lines.append("构建于：\(formatter.string(from: modified))")
            }
        }

        lines.append("")
        lines.append(AXIsProcessTrusted()
            ? "辅助功能：已授权"
            : "辅助功能：未授权 —— 特效不会触发")
        lines.append("风格：\(currentPreset.name)")
        lines.append("形状：\(shapeMode.title)")
        lines.append("配色：\(colorMode == .fixed ? "固定色 #\(Settings.fixedColorHex)" : colorMode.title)")
        if lastSource != "—" { lines.append("最近取点：\(lastSource)") }

        let alert = NSAlert()
        alert.messageText = "Power Mode \(v.short)"
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "好")
        // 菜单栏 App 是 accessory（LSUIElement），不主动到前台的话弹窗可能被压在别的窗口后面
        alert.window.level = .floating
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        alert.runModal()
    }
}
