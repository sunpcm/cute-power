import AppKit

enum TrialPalette {
    private static func color(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
    }

    static let background = color(0xf6eedc, 0x2c251e)
    static let paper = color(0xfffcf5, 0x201c19)
    static let line = color(0xdccfb8, 0x625344)
    static let ink = color(0x31291e, 0xf9eed9)
    static let soft = color(0x716046, 0xccbda7)
    static let orange = color(0xf3a133, 0xf6ae46)
    static let accent = color(0x994c05, 0xffb760)
    static let tint = color(0xffedce, 0x543d23)
    static let error = color(0xa92f1b, 0xff9984)
}

private func drawTrialCat(in context: CGContext, center: CGPoint) {
    HeiziArtwork.drawPeek(in: context, rect: CGRect(x: center.x - 54, y: center.y - 15,
                                                   width: 68, height: 34),
                          progress: 0.4, opacity: 1)
}

/// 保留 NSButton 的按下、键盘、焦点和辅助功能行为，只绘制按钮外观。
final class TrialButton: NSButton {
    enum Style { case plain, link, primary, theme(BuiltInMotionTheme?) }

    var style: Style = .plain
    private var decoration: CGImage?

    override var isFlipped: Bool { true }

    convenience init(_ title: String, style: Style = .plain, bundle: Bundle = .main) {
        self.init(title: title, target: nil, action: nil)
        self.style = style
        isBordered = false
        setButtonType(.momentaryPushIn)
        if case let .theme(theme) = style {
            toolTip = theme?.summary ?? "经典金色爪印和黑猫探头。"
            if let theme {
                let asset: BuiltInMotionAsset = theme == .doublePaw ? .rosePaw : .goldStar
                if let url = try? asset.url(in: bundle) {
                    decoration = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                }
            }
        }
    }

    var chosen = false {
        didSet {
            setAccessibilityValue(chosen ? "已选中" : "未选中")
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        if !isEnabled, case .plain = style { ctx.setAlpha(0.55) }
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 9, yRadius: 9)
        var ink = TrialPalette.ink
        var textY = bounds.midY
        var weight: NSFont.Weight = .medium
        switch style {
        case .link:
            ink = isEnabled ? TrialPalette.accent : TrialPalette.soft
            if isHighlighted {
                TrialPalette.tint.setFill()
                border.fill()
            }
        case .primary:
            (isEnabled && !isHighlighted ? TrialPalette.orange : TrialPalette.tint).setFill()
            border.fill()
            if !isEnabled {
                ink = TrialPalette.soft
            } else if !isHighlighted {
                ink = NSColor(srgbRed: 0.17, green: 0.10, blue: 0.03, alpha: 1)
            }
            weight = .semibold
        case .plain, .theme:
            let emphasized = chosen || isHighlighted
            (emphasized ? TrialPalette.tint : TrialPalette.paper).setFill()
            border.fill()
            (emphasized ? TrialPalette.accent : TrialPalette.line).setStroke()
            border.lineWidth = emphasized ? 1.7 : 1
            border.stroke()
            if case let .theme(theme) = style {
                drawTheme(theme, in: ctx)
                textY = bounds.maxY - 17
                if chosen {
                    ink = TrialPalette.accent
                    weight = .semibold
                    ("✓" as NSString).draw(at: CGPoint(x: bounds.maxX - 21, y: 5),
                                           withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold),
                                                            .foregroundColor: ink])
                }
            }
        }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: weight), .foregroundColor: ink
        ]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: CGPoint(x: round(bounds.midX - size.width / 2),
                                             y: round(textY - size.height / 2)),
                                 withAttributes: attributes)
    }

    private func drawTheme(_ theme: BuiltInMotionTheme?, in ctx: CGContext) {
        let x = bounds.midX, y = (bounds.height - 26) / 2 + 2
        let center = CGPoint(x: x - (theme == nil ? 0 : 9), y: y)
        if theme == .comboFirework {
            drawTrialCat(in: ctx, center: center)
        } else {
            HeiziArtwork.drawPaw(in: ctx, center: center, size: 28, rotation: -0.24,
                                 opacity: 1, image: theme == .stardust ? decoration : nil)
        }
        if let decoration {
            HeiziArtwork.drawPaw(in: ctx, center: CGPoint(x: x + 13, y: y - 6), size: 19,
                                 rotation: 0.24, opacity: 1, image: decoration)
        }
    }
}

/// 只有试打纸随窗口高度伸缩，操作区和说明始终可见。
final class TrialBoard: NSView {
    override var isFlipped: Bool { true }
    static let minimum = NSSize(width: 490, height: 422)
    private let scroll = NSScrollView()
    let heading = label(18, .semibold, TrialPalette.ink)
    let scope = label(12)
    let count = label(13, .medium)
    let hint = label(12)
    let section = label(15, .semibold, TrialPalette.ink)
    let status = label(12)
    let globalHint = label(12)
    let pause = TrialButton("暂停", style: .link)
    let demo = TrialButton("演示探头")
    let clear = TrialButton("重新试打")
    let library = TrialButton("我的主题")
    let studio: TrialButton
    let cancel = TrialButton("取消")
    let apply = TrialButton("应用主题", style: .primary)
    let undo = TrialButton("撤销换主题")
    let access = TrialButton("授权全局动效…", style: .link)
    let themes: [TrialButton]
    private var paper = NSRect.zero
    private var streak = 0

    private static func label(_ size: CGFloat, _ weight: NSFont.Weight = .regular,
                              _ color: NSColor = TrialPalette.soft) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = .systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    init(frame: NSRect, editor: HeiziTryTextView, studioTitle: String, bundle: Bundle) {
        studio = TrialButton(studioTitle)
        themes = [TrialButton("原版", style: .theme(nil))] + BuiltInMotionTheme.allCases.map {
            TrialButton($0.title, style: .theme($0), bundle: bundle)
        }
        super.init(frame: frame)
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = editor
        section.stringValue = "换个主题"
        status.alignment = .right
        scope.alignment = .right
        count.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        count.setAccessibilityLabel("连续确认次数")
        demo.toolTip = "在光标处演示一次爪印和探头，不计入连击。"
        globalHint.stringValue = "其他 App 需定位光标，拼音每一键都可能计入连击。"
        let controls: [NSView] = [heading, scope, scroll, count, demo, clear, hint, section, status,
                                  library, studio, cancel, apply, undo, globalHint, access, pause]
        for view in controls + themes { addSubview(view) }
        needsLayout = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func renderStreak(_ value: Int, peek: Bool, paused: Bool) {
        streak = paused ? 0 : value
        count.stringValue = paused ? "已暂停" : (peek ? "8 / 8 连击达成" : "\(streak) / 8 次确认")
        count.textColor = peek && !paused ? TrialPalette.accent : TrialPalette.soft
        count.setAccessibilityValue(count.stringValue)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let edge = max(bounds.width < 550 ? 14 : 22, floor((bounds.width - 880) / 2))
        let width = bounds.width - 2 * edge
        let bottom = bounds.height
        paper = NSRect(x: edge, y: 56, width: width, height: bottom - 306)
        func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            view.frame = NSRect(x: edge + x, y: y, width: w, height: h)
        }
        place(heading, 36, 15, 176, 26)
        place(scope, 212, 20, width - 278, 20)
        place(pause, width - 58, 11, 58, 34)
        layoutEditor(in: NSRect(x: edge + 6, y: paper.minY + 5, width: width - 12, height: paper.height - 53))
        place(count, 151, paper.maxY - 33, width - 348, 20)
        place(demo, width - 187, paper.maxY - 41, 84, 34)
        place(clear, width - 97, paper.maxY - 41, 84, 34)
        place(hint, 0, paper.maxY + 8, width, 19)
        place(section, 0, bottom - 211, 92, 22)
        place(status, 95, bottom - 208, width - 95, 20)
        let step = (width + 8) / CGFloat(themes.count)
        for (index, tile) in themes.enumerated() {
            let start = round(CGFloat(index) * step)
            place(tile, start, bottom - 182, round(CGFloat(index + 1) * step) - start - 8, 76)
        }
        place(library, 0, bottom - 94, 84, 34)
        place(studio, 90, bottom - 94, 98, 34)
        place(cancel, width - 156, bottom - 94, 64, 34)
        place(apply, width - 86, bottom - 94, 86, 34)
        place(undo, width - 100, bottom - 94, 100, 34)
        place(globalHint, 0, bottom - 32, width - 144, 20)
        place(access, width - 142, bottom - 40, 142, 34)
        needsDisplay = true
    }

    private func layoutEditor(in frame: NSRect) {
        guard scroll.frame != frame else { return }
        guard scroll.frame.size != frame.size, let editor = scroll.documentView as? NSTextView else {
            scroll.frame = frame
            return
        }
        // 用户可能正滚回去读前文，只跟随缩放前在视野内的插入点。
        let atTop = editor.visibleRect.minY == 0
        let selection = editor.selectedRange()
        let followCaret: Bool
        if selection.length == 0, !scroll.bounds.isEmpty, let window {
            let rect = editor.firstRect(forCharacterRange: selection, actualRange: nil)
            let caret = editor.convert(window.convertFromScreen(rect), from: nil)
            followCaret = caret.height > 0 && editor.visibleRect.contains(caret.origin)
        } else {
            followCaret = false
        }
        scroll.frame = frame
        let height = scroll.contentSize.height
        editor.minSize = NSSize(width: 0, height: height)
        editor.textContainerInset = NSSize(width: 10, height: min(65, floor((height - 24) * 0.42)))
        // 更新内边距后重新排版，否则短文仍可能按旧高度滚动，长文则沿用旧换行。
        editor.sizeToFit()
        if followCaret {
            editor.scrollRangeToVisible(selection)
        } else if atTop && editor.visibleRect.minY != 0 {
            editor.scroll(.zero)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        TrialPalette.background.setFill()
        bounds.fill()
        drawTrialCat(in: ctx, center: CGPoint(x: paper.minX + 15, y: 28))
        TrialPalette.line.setFill()
        NSRect(x: paper.minX, y: bounds.height - 48, width: paper.width, height: 1).fill()
        let sheet = NSBezierPath(roundedRect: paper, xRadius: 13, yRadius: 13)
        TrialPalette.paper.setFill()
        sheet.fill()
        ctx.saveGState()
        sheet.addClip()
        TrialPalette.line.withAlphaComponent(0.22).setFill()
        for x in stride(from: paper.minX, to: paper.maxX, by: 24) {
            NSRect(x: x, y: paper.minY, width: 1, height: paper.height).fill()
        }
        for y in stride(from: paper.minY, to: paper.maxY, by: 24) {
            NSRect(x: paper.minX, y: y, width: paper.width, height: 1).fill()
        }
        ctx.restoreGState()
        let focused = window?.isKeyWindow == true && window?.firstResponder === scroll.documentView
        (focused ? TrialPalette.accent : TrialPalette.line).setStroke()
        sheet.stroke()
        for i in 0..<8 {
            let rect = NSRect(x: paper.minX + 17 + CGFloat(i * 16), y: paper.maxY - 28,
                              width: 12, height: 8)
            (i < streak ? TrialPalette.orange : TrialPalette.line).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4).fill()
        }
    }
}
