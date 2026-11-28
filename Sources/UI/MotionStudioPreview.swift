import AppKit
import Combine
import CoreText
import SwiftUI

enum MotionStudioCanvasBackground: String, CaseIterable, Identifiable {
    case paper
    case ink

    var id: String { rawValue }
    var title: String { self == .paper ? "浅色" : "深色" }
}

struct MotionStudioTheme {
    let colorScheme: ColorScheme

    var paper: Color {
        colorScheme == .dark
            ? Color(red: 0.105, green: 0.088, blue: 0.070)
            : Color(red: 0.953, green: 0.925, blue: 0.855)
    }

    var sidebar: Color {
        colorScheme == .dark
            ? Color(red: 0.135, green: 0.112, blue: 0.086)
            : Color(red: 0.925, green: 0.887, blue: 0.805)
    }

    var card: Color {
        colorScheme == .dark
            ? Color(red: 0.178, green: 0.145, blue: 0.107)
            : Color(red: 0.983, green: 0.965, blue: 0.918)
    }

    var raised: Color {
        colorScheme == .dark
            ? Color(red: 0.218, green: 0.175, blue: 0.124)
            : Color(red: 0.997, green: 0.985, blue: 0.952)
    }

    var ink: Color {
        colorScheme == .dark
            ? Color(red: 0.958, green: 0.922, blue: 0.826)
            : Color(red: 0.145, green: 0.116, blue: 0.086)
    }

    var secondaryInk: Color {
        colorScheme == .dark
            ? Color(red: 0.735, green: 0.675, blue: 0.570)
            : Color(red: 0.415, green: 0.350, blue: 0.270)
    }

    var border: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.12)
            : Color(red: 0.760, green: 0.690, blue: 0.560).opacity(0.55)
    }

    let amber = Color(red: 0.892, green: 0.512, blue: 0.125)
    let warning = Color(red: 0.765, green: 0.235, blue: 0.175)
    let success = Color(red: 0.285, green: 0.540, blue: 0.310)
}

struct MotionStudioFeedback: Equatable {
    enum Kind {
        case info
        case success
        case error
    }

    let kind: Kind
    let message: String
}

final class MotionStudioModel: ObservableObject {
    let store: MotionThemeStore

    @Published private(set) var settings: MotionSettings
    @Published var selectedPart: MotionPart = .paw
    @Published var canvasBackground: MotionStudioCanvasBackground = .paper
    @Published var zoom = 1.0
    @Published private(set) var feedback: MotionStudioFeedback?
    @Published private(set) var assetRevision = 0

    private var pendingSettings: MotionSettings?
    private var pendingSave: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    init(store: MotionThemeStore) {
        self.store = store
        self.settings = store.settings

        store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, self.pendingSettings == nil else { return }
                self.settings = self.store.settings
            }
            .store(in: &cancellables)
    }

    deinit {
        pendingSave?.cancel()
    }

    var selectedDuration: Double {
        selectedPart == .paw ? settings.pawDuration : settings.headDuration
    }

    var sizeValue: Double {
        selectedPart == .paw ? settings.pawSize : settings.headSize
    }

    var durationValue: Double {
        selectedPart == .paw ? settings.pawDuration : settings.headDuration
    }

    var sizeRange: ClosedRange<Double> {
        selectedPart == .paw ? MotionSettings.pawSizeRange : MotionSettings.headSizeRange
    }

    var durationRange: ClosedRange<Double> {
        selectedPart == .paw
            ? MotionSettings.pawDurationRange
            : MotionSettings.headDurationRange
    }

    func setPawSize(_ value: Double) {
        var next = settings
        next.pawSize = clamp(value, to: MotionSettings.pawSizeRange)
        apply(next)
    }

    func setHeadSize(_ value: Double) {
        var next = settings
        next.headSize = clamp(value, to: MotionSettings.headSizeRange)
        apply(next)
    }

    func setPawDuration(_ value: Double) {
        var next = settings
        next.pawDuration = clamp(value, to: MotionSettings.pawDurationRange)
        apply(next)
    }

    func setHeadDuration(_ value: Double) {
        var next = settings
        next.headDuration = clamp(value, to: MotionSettings.headDurationRange)
        apply(next)
    }

    @discardableResult
    func commitPendingSettings(showSuccess: Bool = false) -> Bool {
        pendingSave?.cancel()
        pendingSave = nil

        guard let pendingSettings else { return true }
        self.pendingSettings = nil

        do {
            try store.update(pendingSettings)
            settings = store.settings
            if showSuccess {
                feedback = MotionStudioFeedback(
                    kind: .success,
                    message: "尺寸与时长已保存。"
                )
            }
            return true
        } catch {
            settings = store.settings
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "保存失败，已恢复上次可用设置。\n\(error.localizedDescription)"
            )
            return false
        }
    }

    func dismissFeedback() {
        feedback = nil
    }

    func replaceImage(for part: MotionPart, with url: URL) {
        guard commitPendingSettings() else { return }
        do {
            try store.replaceImage(for: part, with: url)
            assetRevision += 1
            feedback = MotionStudioFeedback(
                kind: .success,
                message: "\(part.studioTitle)图片已替换并自动保存。"
            )
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "无法替换\(part.studioTitle)图片。请选择静态 PNG 或 JPEG。\n\(error.localizedDescription)"
            )
        }
    }

    func restoreImage(for part: MotionPart) {
        guard commitPendingSettings() else { return }
        do {
            try store.restoreImage(for: part)
            assetRevision += 1
            feedback = MotionStudioFeedback(
                kind: .info,
                message: "\(part.studioTitle)已恢复为内置美术。"
            )
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "无法恢复\(part.studioTitle)。\n\(error.localizedDescription)"
            )
        }
    }

    func exportTheme(to url: URL) {
        guard commitPendingSettings(showSuccess: false) else { return }
        do {
            try store.exportTheme(to: url)
            feedback = MotionStudioFeedback(
                kind: .success,
                message: "主题已导出为“\(url.lastPathComponent)”。"
            )
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "导出主题失败。\n\(error.localizedDescription)"
            )
        }
    }

    func importTheme(from url: URL) {
        guard commitPendingSettings() else { return }
        do {
            try store.importTheme(from: url)
            settings = store.settings
            assetRevision += 1
            feedback = MotionStudioFeedback(
                kind: .success,
                message: "已导入“\(url.deletingPathExtension().lastPathComponent)”。"
            )
        } catch {
            settings = store.settings
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "导入失败，当前主题保持不变。\n\(error.localizedDescription)"
            )
        }
    }

    private func apply(_ next: MotionSettings) {
        settings = next
        pendingSettings = next
        pendingSave?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.commitPendingSettings()
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

extension MotionPart {
    var studioTitle: String {
        self == .paw ? "爪印" : "猫头"
    }

    var studioDescription: String {
        self == .paw ? "确认后出现在输入光标附近" : "连续确认后从光标上方探头"
    }
}

final class MotionStudioPlaybackController: ObservableObject {
    @Published private(set) var progress = 0.32
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = MotionSettings().pawDuration

    weak var renderer: MotionStudioCanvasNSView?
    private var timer: Timer?
    private var previousTick: TimeInterval?

    deinit {
        stopClock()
    }

    func attach(_ renderer: MotionStudioCanvasNSView) {
        self.renderer = renderer
        render()
    }

    func detach(_ renderer: MotionStudioCanvasNSView) {
        guard self.renderer === renderer else { return }
        self.renderer = nil
    }

    func select(duration: Double) {
        stopTimer()
        isPlaying = false
        self.duration = max(duration, 0.001)
        progress = 0.32
        render()
    }

    func replay(duration: Double) {
        stopTimer()
        self.duration = max(duration, 0.001)
        progress = 0
        isPlaying = true
        render()
        startTimer()
    }

    func toggle(duration: Double) {
        if isPlaying {
            pause()
            return
        }

        self.duration = max(duration, 0.001)
        if progress >= 1 {
            progress = 0
        }
        isPlaying = true
        render()
        startTimer()
    }

    func pause() {
        stopTimer()
        isPlaying = false
    }

    func scrub(to progress: Double) {
        stopTimer()
        isPlaying = false
        self.progress = min(max(progress, 0), 1)
        render()
    }

    func stopClock() {
        stopTimer()
        isPlaying = false
    }

    private func startTimer() {
        previousTick = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        previousTick = nil
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        guard let previousTick else {
            self.previousTick = now
            return
        }
        self.previousTick = now

        progress = (progress + max(0, now - previousTick) / duration)
            .truncatingRemainder(dividingBy: 1)
        render()
    }

    private func render() {
        renderer?.render(progress: progress)
    }
}

final class MotionStudioCanvasNSView: NSView {
    var selectedPart: MotionPart = .paw
    var settings = MotionSettings()
    var store: MotionThemeStore?
    var zoom = 1.0
    var canvasBackground: MotionStudioCanvasBackground = .paper

    private var progress = 0.32

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityRole(.image)
        setAccessibilityLabel("动效预览")
        setAccessibilityHelp("在同一个输入光标位置预览当前选中的爪印或猫头。")
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        part: MotionPart,
        settings: MotionSettings,
        store: MotionThemeStore,
        background: MotionStudioCanvasBackground,
        zoom: Double
    ) {
        selectedPart = part
        self.settings = settings
        self.store = store
        canvasBackground = background
        self.zoom = zoom
        needsDisplay = true
    }

    func render(progress: Double) {
        self.progress = min(max(progress, 0), 1)
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.saveGState()
        defer { context.restoreGState() }

        drawBackdrop(in: context)
        context.scaleBy(x: zoom, y: zoom)

        let logicalBounds = CGRect(
            x: 0,
            y: 0,
            width: bounds.width / zoom,
            height: bounds.height / zoom
        )
        drawTypingReference(in: context, bounds: logicalBounds)
        makeVisualState(in: logicalBounds).draw(in: context, now: 0, theme: store)
    }

    private func makeVisualState(in canvas: CGRect) -> HeiziVisualState {
        let caret = CGPoint(
            x: canvas.width * 0.53,
            y: canvas.height * 0.62
        )
        let pawPoint = HeiziArtworkGeometry.pawPoint(
            above: caret,
            in: canvas,
            gentle: false,
            settings: settings
        )

        var state = HeiziVisualState()
        switch selectedPart {
        case .paw:
            state.addPaw(
                at: pawPoint,
                gentle: false,
                now: -settings.pawDuration * progress,
                settings: settings
            )
        case .head:
            state.addPeek(
                above: pawPoint,
                in: canvas,
                now: -settings.headDuration * progress,
                settings: settings
            )
        }
        return state
    }

    private func drawBackdrop(in context: CGContext) {
        let base: CGColor
        let grid: CGColor
        switch canvasBackground {
        case .paper:
            base = CGColor(srgbRed: 0.985, green: 0.968, blue: 0.925, alpha: 1)
            grid = CGColor(srgbRed: 0.760, green: 0.690, blue: 0.560, alpha: 0.15)
        case .ink:
            base = CGColor(srgbRed: 0.080, green: 0.068, blue: 0.057, alpha: 1)
            grid = CGColor(srgbRed: 0.990, green: 0.850, blue: 0.580, alpha: 0.09)
        }

        context.setFillColor(base)
        context.fill(bounds)
        context.setStrokeColor(grid)
        context.setLineWidth(1 / max(zoom, 1))

        var x: CGFloat = 0
        while x <= bounds.maxX {
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: bounds.maxY))
            x += 24
        }
        var y: CGFloat = 0
        while y <= bounds.maxY {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: bounds.maxX, y: y))
            y += 24
        }
        context.strokePath()
    }

    private func drawTypingReference(in context: CGContext, bounds: CGRect) {
        let isPaper = canvasBackground == .paper
        let textColor = isPaper
            ? CGColor(srgbRed: 0.175, green: 0.143, blue: 0.105, alpha: 0.92)
            : CGColor(srgbRed: 0.955, green: 0.908, blue: 0.795, alpha: 0.88)
        let secondaryColor = isPaper
            ? CGColor(srgbRed: 0.415, green: 0.350, blue: 0.270, alpha: 0.82)
            : CGColor(srgbRed: 0.735, green: 0.675, blue: 0.570, alpha: 0.82)
        let caretColor = isPaper
            ? CGColor(srgbRed: 0.855, green: 0.450, blue: 0.105, alpha: 1)
            : CGColor(srgbRed: 0.975, green: 0.755, blue: 0.320, alpha: 1)

        let fontSize = min(22, max(15, bounds.height * 0.050))
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: "今天也要好好工作",
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor(cgColor: textColor) ?? .labelColor,
                ]
            )
        )
        let textWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let caret = CGPoint(x: bounds.width * 0.53, y: bounds.height * 0.62)
        drawTextLine(
            line,
            in: context,
            at: CGPoint(x: caret.x - textWidth - 14, y: caret.y + font.ascender * 0.28)
        )

        context.setFillColor(caretColor)
        let caretHeight = min(24, max(16, bounds.height * 0.055))
        context.fill(CGRect(
            x: caret.x,
            y: caret.y - caretHeight / 2,
            width: 1.5,
            height: caretHeight
        ))

        let caption = CTLineCreateWithAttributedString(
            NSAttributedString(
                string: "输入光标位置参考",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                    .foregroundColor: NSColor(cgColor: secondaryColor) ?? .secondaryLabelColor,
                ]
            )
        )
        drawTextLine(caption, in: context, at: CGPoint(x: 18, y: 23))
    }

    private func drawTextLine(_ line: CTLine, in context: CGContext, at point: CGPoint) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}

struct MotionStudioCanvasRepresentable: NSViewRepresentable {
    let selectedPart: MotionPart
    let settings: MotionSettings
    let store: MotionThemeStore
    let background: MotionStudioCanvasBackground
    let zoom: Double
    let playback: MotionStudioPlaybackController

    final class Coordinator {
        let playback: MotionStudioPlaybackController

        init(playback: MotionStudioPlaybackController) {
            self.playback = playback
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(playback: playback)
    }

    func makeNSView(context: Context) -> MotionStudioCanvasNSView {
        let view = MotionStudioCanvasNSView()
        view.configure(
            part: selectedPart,
            settings: settings,
            store: store,
            background: background,
            zoom: zoom
        )
        playback.attach(view)
        return view
    }

    func updateNSView(_ view: MotionStudioCanvasNSView, context: Context) {
        view.configure(
            part: selectedPart,
            settings: settings,
            store: store,
            background: background,
            zoom: zoom
        )
        playback.attach(view)
        view.render(progress: playback.progress)
    }

    static func dismantleNSView(
        _ view: MotionStudioCanvasNSView,
        coordinator: Coordinator
    ) {
        coordinator.playback.detach(view)
        view.store = nil
    }
}

final class MotionStudioThumbnailNSView: NSView {
    var part: MotionPart = .paw
    var image: CGImage?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if let image {
            drawImage(image, in: bounds.insetBy(dx: 8, dy: 8))
            return
        }

        switch part {
        case .paw:
            HeiziArtwork.drawPaw(
                in: context,
                center: CGPoint(x: bounds.midX, y: bounds.midY),
                size: min(bounds.width, bounds.height) * 0.68,
                rotation: 0,
                opacity: 1
            )
        case .head:
            let thumbnailSize = CGFloat(64)
            let faceRadius = thumbnailSize * 0.46 / 2
            HeiziArtwork.drawPeek(
                in: context,
                rect: CGRect(
                    x: bounds.midX + faceRadius * 0.88 - thumbnailSize,
                    y: bounds.midY - faceRadius * 0.84,
                    width: thumbnailSize,
                    height: thumbnailSize
                ),
                progress: 0.42,
                opacity: 1
            )
        }
    }

    private func drawImage(_ image: CGImage, in destination: CGRect) {
        let imageSize = CGSize(width: image.width, height: image.height)
        let scale = min(
            destination.width / max(1, imageSize.width),
            destination.height / max(1, imageSize.height)
        )
        let fitted = CGRect(
            x: destination.midX - imageSize.width * scale / 2,
            y: destination.midY - imageSize.height * scale / 2,
            width: imageSize.width * scale,
            height: imageSize.height * scale
        )
        NSImage(cgImage: image, size: imageSize).draw(
            in: fitted,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }
}

struct MotionStudioThumbnail: NSViewRepresentable {
    let part: MotionPart
    let image: CGImage?

    func makeNSView(context: Context) -> MotionStudioThumbnailNSView {
        let view = MotionStudioThumbnailNSView()
        view.part = part
        view.image = image
        return view
    }

    func updateNSView(_ view: MotionStudioThumbnailNSView, context: Context) {
        view.part = part
        view.image = image
        view.needsDisplay = true
    }
}
