//
//  AuthorizationPrompt.swift
//  cute power —— 辅助功能授权引导面板
//
//  首次启动未授权时弹出的引导窗。它不是一次性的 NSAlert，而是一个会「跟着授权进度走」
//  的小面板，有三个阶段：
//
//   1. 说明态：讲清楚「为什么需要辅助功能授权」（全局监听按键是 macOS 的硬性要求，
//      并非要读输入内容），提供「打开系统设置」与「稍后再说」。
//   2. 等待态：点「打开系统设置」后，面板不关，转而显示「等待授权…」，并在后台轮询
//      授权状态——这样用户开完开关切回来，看到的是「成了」而不是「刚才那窗去哪了」。
//   3. 成功态：检测到授权已开启，先把面板重新带回前台，再打出一个勾、做一个缩放弹入 +
//      淡入的动效，停留约 2 秒后自动收起。
//
//  之所以不直接 runModal 阻塞等待，是因为授权是在「系统设置」里完成的，本 App 无法
//  在模态循环里继续感知；而且阻塞会让全局按键回调卡死。改成轮询 + 状态机最干净。
//
//  观感：用 NSVisualEffectView 做毛玻璃背景、系统标题栏透明，跟 macOS 原生窗口一致，
//  而不是一块死板的灰底。
//

import AppKit

final class AuthorizationPrompt: NSObject {

    private var panel: NSPanel?
    private var pollTimer: Timer?
    private var closeTimer: Timer?
    private var checkmarkView: CheckmarkView?

    /// 面板是否正在展示（避免重复弹）。
    var isPresenting: Bool { panel != nil }

    private var grantedCallback: (() -> Void)?

    /// 弹一次「为什么需要辅助功能授权」。
    ///
    /// `onGranted` 在检测到授权成功、播放完成功动效后回调，供 AppDelegate 补装监听。
    func present(onGranted: @escaping () -> Void) {
        guard panel == nil else { return }
        grantedCallback = onGranted

        // 菜单栏 App 是 .accessory 策略，NSApp.activate 不会真正把它带到前台。
        // 临时切到 .regular（会短暂出现 Dock 图标），这样窗口能可靠浮到最上层，
        // 用户一眼看得到；等面板关闭再切回 .accessory，恢复正常「只驻留菜单栏」。
        NSApp.setActivationPolicy(.regular)

        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true   // 标题栏透明，让毛玻璃一路铺满整窗
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false          // 关键：切到系统设置时不消失，否则回来就找不到了
        p.center()

        // 毛玻璃背景：让窗口有 macOS 原生的透明质感，且适配系统深浅色外观
        let blur = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        blur.material = .hudWindow           // 悬浮感最强的材质，最像系统权限提示
        blur.blendingMode = .behindWindow
        blur.state = .active
        p.contentView = blur

        let content = NSView(frame: blur.bounds)
        blur.addSubview(content)

        buildExplanation(in: content)

        self.panel = p
        p.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: 阶段切换

    @objc private func handleOpenSettings() {
        // 打开系统设置，同时把面板切到「等待授权」态
        if let url = URL(string:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        transitionToWaiting()
    }

    @objc private func handleLater() {
        close()
    }

    /// 说明态：讲清楚为什么需要授权 + 两个按钮。
    private func buildExplanation(in view: NSView) {
        let title = NSTextField(labelWithString: "cute power 需要「辅助功能」权限")
        title.font = .boldSystemFont(ofSize: 15)
        title.textColor = .labelColor
        title.frame = NSRect(x: 24, y: 264, width: 432, height: 22)

        let body = NSTextField(wrappingLabelWithString: """
            cute power 通过「全局监听键盘按键」来感知你正在打字，
            从而在其他 App 的插入点显示爪印和探头。

            macOS 出于隐私保护，规定任何程序要监听全局按键，都必须获得「辅助功能」授权
            ——这是系统层面的硬性要求，并非 cute power 想读取你的输入内容。

            cute power 不记录、不上传任何按键内容，只看「有没有按下按键」。
            不授权时仍可正常使用试打和动效工作台，只是全局爪印与探头不会生效。
            """)
        body.font = .systemFont(ofSize: 12)
        body.textColor = .secondaryLabelColor
        body.frame = NSRect(x: 24, y: 108, width: 432, height: 152)

        let openButton = ModernButton(title: "打开系统设置", style: .primary,
                                      target: self, action: #selector(handleOpenSettings))
        let laterButton = ModernButton(title: "稍后再说", style: .secondary,
                                       target: self, action: #selector(handleLater))
        openButton.translatesAutoresizingMaskIntoConstraints = false
        laterButton.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(title)
        view.addSubview(body)
        view.addSubview(openButton)
        view.addSubview(laterButton)

        // 用 Auto Layout 把两个按钮绑死：
        //   · 同高、等宽（按内容自适应，但前面 `intrinsicContentSize` 已给了一致的下界）
        //   · 底部对齐（同一个 yBaseline，确保视觉上完全水平）
        //   · 主按钮固定宽度 140，左侧贴 24
        //   · 次按钮在主按钮右侧，间距 12
        NSLayoutConstraint.activate([
            openButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            openButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -36),
            openButton.widthAnchor.constraint(equalToConstant: 140),
            openButton.heightAnchor.constraint(equalToConstant: 34),

            laterButton.leadingAnchor.constraint(equalTo: openButton.trailingAnchor, constant: 12),
            laterButton.bottomAnchor.constraint(equalTo: openButton.bottomAnchor),
            laterButton.heightAnchor.constraint(equalTo: openButton.heightAnchor),
        ])
    }

    /// 点「打开系统设置」后：清空说明与按钮，换成「等待授权…」并开始轮询。
    private func transitionToWaiting() {
        guard let panel, let blur = panel.contentView else { return }
        let view = blur.subviews.first ?? blur
        for sub in view.subviews { sub.removeFromSuperview() }

        let title = NSTextField(labelWithString: "请在系统设置里打开开关")
        title.font = .boldSystemFont(ofSize: 15)
        title.textColor = .labelColor
        title.frame = NSRect(x: 24, y: 264, width: 432, height: 22)

        let hint = NSTextField(wrappingLabelWithString: """
            在「隐私与安全性 → 辅助功能」里，找到 cute power，打开开关。

            开好后切回这里——本面板会自动检测到授权，并显示成功提示。
            """)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 24, y: 140, width: 432, height: 100)

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        spinner.controlSize = .small
        spinner.frame = NSRect(x: 24, y: 96, width: 20, height: 20)
        spinner.startAnimation(nil)

        view.addSubview(title)
        view.addSubview(hint)
        view.addSubview(spinner)

        // 开始轮询授权（0.5s 一次）
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollForGrant()
        }
    }

    private func pollForGrant() {
        guard AXIsProcessTrusted() else { return }
        pollTimer?.invalidate()
        pollTimer = nil
        transitionToSuccess()
    }

    /// 授权成功：先把面板带回前台（否则用户还盯着系统设置，看不到动效），
    /// 再打出勾、缩放弹入 + 淡入，停留约 2 秒后自动收起。
    private func transitionToSuccess() {
        guard let panel, let blur = panel.contentView else { return }
        let view = blur.subviews.first ?? blur
        for sub in view.subviews { sub.removeFromSuperview() }

        // 关键：授权是在「系统设置」里完成的，此刻本 App 大概率在后台被盖住。
        // 不主动拉回前台，成功动效就播给了空气。
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        let title = NSTextField(labelWithString: "授权成功")
        title.font = .boldSystemFont(ofSize: 17)
        title.textColor = .labelColor
        title.alignment = .center
        title.frame = NSRect(x: 0, y: 44, width: 480, height: 22)

        let check = CheckmarkView(frame: NSRect(x: 200, y: 100, width: 80, height: 80))
        check.wantsLayer = true
        self.checkmarkView = check

        view.addSubview(title)
        view.addSubview(check)

        // 缩放弹入动效：从 0.4 倍放大到 1.0，配合淡入，约 0.35 秒
        check.layer?.setAffineTransform(CGAffineTransform(scaleX: 0.4, y: 0.4))
        check.layer?.opacity = 0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            check.layer?.setAffineTransform(.identity)
            check.layer?.opacity = 1
        }

        // 停留 2 秒再收起，给用户看清「成了」的时间，并通知 AppDelegate 补装监听
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.close()
            self.grantedCallback?()
        }
    }

    func close() {
        pollTimer?.invalidate()
        pollTimer = nil
        closeTimer?.invalidate()
        closeTimer = nil
        panel?.orderOut(nil)
        panel = nil
        grantedCallback = nil
        // 恢复成纯菜单栏 App（去掉临时出现的 Dock 图标）
        NSApp.setActivationPolicy(.accessory)
    }
}

/// 画一个打勾的视图：绿色圆底 + 白色勾。
/// 勾本身用两条粗线段拼出来（短的那笔 + 长的那笔），比依赖 SF Symbol 更可控、也更好做动效。
final class CheckmarkView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let bounds = self.bounds
        let circleRect = bounds.insetBy(dx: 4, dy: 4)
        let circle = NSBezierPath(ovalIn: circleRect)
        NSColor.systemGreen.setFill()
        circle.fill()

        // 打勾：两条线，起点在圆偏左下，拐到中上，再甩到右下
        let path = NSBezierPath()
        let a = CGPoint(x: bounds.midX - 18, y: bounds.midY + 2)
        let b = CGPoint(x: bounds.midX - 3, y: bounds.midY - 14)
        let c = CGPoint(x: bounds.midX + 20, y: bounds.midY + 12)
        path.move(to: a)
        path.line(to: b)
        path.line(to: c)
        path.lineWidth = 5
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        NSColor.white.setStroke()
        path.stroke()
    }
}

// MARK: - 现代化按钮

/// 一个自绘的现代化按钮，替代默认 NSButton 那套生硬外观。
///
/// 两种风格：
///   · `.primary`：胶囊圆角 + 系统强调色（蓝）填充 + 白色文字，按下时颜色加深。
///   · `.secondary`：透明底 + 副文字色，hover 时浮现一层浅色圆角底。
///
/// 文字用 `CATextLayer` 渲染（不是 `NSTextField`），避免 NSTextField 默认 cell 边框
/// 把次按钮「框」出来，造成「画了个灰色矩形」的违和感。背景与圆角走 layer，圆角 =
/// 高度的一半（胶囊形），与主按钮保持完全一致的形状重心——这样两个按钮排在一起视觉
/// 重量才平衡，不会一个看起来高、一个看起来矮。
final class ModernButton: NSView {

    enum Style {
        case primary
        case secondary
    }

    private let style: Style
    private let textLayer = CATextLayer()
    private weak var target: AnyObject?
    private let action: Selector

    init(title: String, style: Style, target: AnyObject, action: Selector) {
        self.style = style
        self.target = target
        self.action = action
        super.init(frame: .zero)

        wantsLayer = true
        layer?.masksToBounds = true

        // CATextLayer 默认的字体大小计算会把像素当点，开了 contentsScale 才会跟
        // Retina 屏幕一致；igoresAntialiasing 关闭以保证字形边缘平滑。
        textLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        textLayer.alignmentMode = .center
        textLayer.foregroundColor = NSColor.white.cgColor
        textLayer.font = CTFontCreateWithName(style == .primary ? "PingFangSC-Medium" as CFString
                                              : "PingFangSC-Regular" as CFString,
                                              13, nil)
        textLayer.fontSize = 13
        textLayer.string = title
        textLayer.truncationMode = .end
        layer?.addSublayer(textLayer)

        applyAppearance(hovering: false, pressed: false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        // 宽 = 文字宽 + 左右 24 边距；高固定 34
        let textWidth = (textLayer.string as? String)
            .map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width }
            ?? 80
        return NSSize(width: max(80, textWidth + 24), height: 34)
    }

    override func layout() {
        super.layout()
        // 胶囊圆角：高度的一半，保证无论多宽都是完整的「药丸」形
        layer?.cornerRadius = bounds.height / 2
        // 文字居中（CATextLayer 用的是 layer 坐标系，左下原点）
        textLayer.frame = CGRect(x: 0, y: (bounds.height - 18) / 2,
                                 width: bounds.width, height: 18)
    }

    /// 根据风格 + 交互状态刷新背景与文字颜色。
    private func applyAppearance(hovering: Bool, pressed: Bool) {
        switch style {
        case .primary:
            layer?.backgroundColor = pressed
                ? NSColor.controlAccentColor.blended(withFraction: 0.25, of: .black)!.cgColor
                : NSColor.controlAccentColor.cgColor
            textLayer.foregroundColor = NSColor.white.cgColor
        case .secondary:
            layer?.backgroundColor = (hovering || pressed)
                ? NSColor.quaternaryLabelColor.cgColor
                : NSColor.clear.cgColor
            textLayer.foregroundColor = NSColor.secondaryLabelColor.cgColor
        }
    }

    // MARK: 交互

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) {
        applyAppearance(hovering: true, pressed: false)
    }

    override func mouseExited(with event: NSEvent) {
        applyAppearance(hovering: false, pressed: false)
    }

    override func mouseDown(with event: NSEvent) {
        applyAppearance(hovering: true, pressed: true)
    }

    override func mouseUp(with event: NSEvent) {
        applyAppearance(hovering: true, pressed: false)
        // 只有松开时还在按钮内才算点击（拖出再松不算）
        let local = convert(event.locationInWindow, from: nil)
        if bounds.contains(local) {
            _ = target?.perform(action, with: self)
        }
    }
}
