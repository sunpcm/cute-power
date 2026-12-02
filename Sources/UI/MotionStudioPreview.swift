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

enum MotionStudioSaveState: Equatable {
    case saved
    case pending
    case failed(String)
}

final class MotionStudioModel: ObservableObject {
    let store: MotionThemeStore

    @Published private(set) var settings: MotionSettings
    @Published private(set) var selectedPart: MotionPart = .paw
    @Published private(set) var selectedLayerID: UUID?
    @Published var canvasBackground: MotionStudioCanvasBackground = .paper
    @Published var zoom = 1.0
    @Published private(set) var feedback: MotionStudioFeedback?
    @Published private(set) var assetRevision = 0
    @Published private(set) var saveState: MotionStudioSaveState = .saved

    private var selectedLayerIDs: [MotionPart: UUID] = [:]
    private var pendingSettings: MotionSettings?
    private var pendingSave: DispatchWorkItem?
    private var cancellables: Set<AnyCancellable> = []

    init(store: MotionThemeStore) {
        self.store = store
        self.settings = store.settings
        synchronizeSelection()

        store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                self.assetRevision += 1
                guard self.pendingSettings == nil else { return }
                self.settings = self.store.settings
                self.synchronizeSelection()
            }
            .store(in: &cancellables)
    }

    deinit {
        pendingSave?.cancel()
    }

    var layers: [MotionLayer] {
        settings.layers(for: selectedPart)
    }

    var selectedLayer: MotionLayer? {
        guard let selectedLayerID else { return layers.first }
        return layers.first { $0.id == selectedLayerID } ?? layers.first
    }

    var selectedLayerIndex: Int? {
        guard let id = selectedLayer?.id else { return nil }
        return layers.firstIndex { $0.id == id }
    }

    var selectedDuration: Double {
        settings.sceneDuration(for: selectedPart)
    }

    var sizeRange: ClosedRange<Double> {
        selectedPart == .paw
            ? MotionSettings.pawSizeRange
            : MotionSettings.headSizeRange
    }

    var durationRange: ClosedRange<Double> {
        selectedPart == .paw
            ? MotionSettings.pawDurationRange
            : MotionSettings.headDurationRange
    }

    var canAddLayer: Bool {
        layers.count < MotionSettings.maximumLayers
    }

    var canDeleteLayer: Bool {
        layers.count > 1 && selectedLayer != nil
    }

    var hasUnsavedChanges: Bool {
        pendingSettings != nil
    }

    var canRestorePreviousTheme: Bool {
        store.canRestorePreviousTheme
    }

    var saveFailureMessage: String? {
        guard case .failed(let message) = saveState else { return nil }
        return message
    }

    @discardableResult
    func select(part: MotionPart) -> Bool {
        if part == selectedPart {
            return true
        }
        guard commitPendingSettings() else { return false }
        selectedPart = part
        synchronizeSelection()
        return true
    }

    func select(layerID: UUID) {
        guard layers.contains(where: { $0.id == layerID }) else { return }
        selectedLayerIDs[selectedPart] = layerID
        selectedLayerID = layerID
    }

    @discardableResult
    func addLayer() -> Bool {
        guard canAddLayer, commitPendingSettings() else { return false }
        var group = layers
        var layer = MotionLayer(part: selectedPart)
        let sequence = group.count
        let horizontalInset = sequence.isMultiple(of: 2) ? -8.0 : 8.0
        let upwardInset = 16.0 + Double(sequence) * 6.0
        layer.path = shifted(
            layer.path,
            by: MotionPoint(
                x: horizontalInset,
                y: -min(upwardInset, 58)
            )
        )
        group.append(layer)
        var next = settings
        next.setLayers(group, for: selectedPart)
        selectedLayerIDs[selectedPart] = layer.id
        selectedLayerID = layer.id
        apply(next)
        return true
    }

    @discardableResult
    func deleteSelectedLayer() -> Bool {
        guard canDeleteLayer, commitPendingSettings() else { return false }
        var group = layers
        guard let index = group.firstIndex(where: { $0.id == selectedLayer?.id }) else {
            synchronizeSelection()
            return false
        }
        group.remove(at: index)
        var next = settings
        next.setLayers(group, for: selectedPart)
        let replacementIndex = min(index, group.count - 1)
        let replacementID = group[replacementIndex].id
        selectedLayerIDs[selectedPart] = replacementID
        selectedLayerID = replacementID
        apply(next)
        return true
    }

    func updateLayer(id: UUID, _ change: (inout MotionLayer) -> Void) {
        var group = layers
        guard let index = group.firstIndex(where: { $0.id == id }) else {
            synchronizeSelection()
            return
        }
        change(&group[index])
        clamp(&group[index])
        var next = settings
        next.setLayers(group, for: selectedPart)
        apply(next)
    }

    func updateAppearanceProbability(id: UUID, probability: Double) {
        updateLayer(id: id) {
            $0.appearanceProbability = (clamped(probability, to: 0...1) * 100).rounded() / 100
        }
    }

    func updateFadeDuration(id: UUID, segment: MotionStudioFadeSegment, seconds: Double) {
        updateLayer(id: id) { layer in
            let maximum = segment.maximumSeconds(for: layer)
            let bounded = clamped(seconds, to: 0...maximum)
            layer[keyPath: segment.fraction] = min(
                max(0, 1 - layer[keyPath: segment.otherFraction]),
                bounded / layer.duration
            )
        }
    }

    @discardableResult
    func commitPendingSettings(showSuccess: Bool = false) -> Bool {
        pendingSave?.cancel()
        pendingSave = nil

        guard let pendingSettings else { return true }
        let wasFailed: Bool
        if case .failed = saveState {
            wasFailed = true
        } else {
            wasFailed = false
        }

        do {
            try store.update(pendingSettings)
            self.pendingSettings = nil
            settings = store.settings
            synchronizeSelection()
            saveState = .saved
            if showSuccess || wasFailed {
                feedback = MotionStudioFeedback(
                    kind: .success,
                    message: "草稿已重新保存，当前主题与预览均已更新。"
                )
            }
            return true
        } catch {
            let message = error.localizedDescription
            saveState = .failed(message)
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "保存失败，草稿仍保留在当前工作台。请检查磁盘空间或访问权限后重试。\n\(message)"
            )
            return false
        }
    }

    @discardableResult
    func retryPendingSettings() -> Bool {
        guard hasUnsavedChanges else { return true }
        return commitPendingSettings(showSuccess: true)
    }

    func discardPendingSettings() {
        pendingSave?.cancel()
        pendingSave = nil
        pendingSettings = nil
        settings = store.settings
        synchronizeSelection()
        saveState = .saved
        feedback = MotionStudioFeedback(
            kind: .info,
            message: "已放弃未保存的草稿，主题保持上次成功保存的状态。"
        )
    }

    func dismissFeedback() {
        feedback = nil
    }

    func replaceImage(for layerID: UUID, with url: URL) {
        replaceLayerImage(for: layerID) { url }
    }

    @discardableResult
    func useBuiltInAsset(
        _ asset: BuiltInMotionAsset,
        for layerID: UUID,
        in bundle: Bundle = .main
    ) -> Bool {
        replaceLayerImage(for: layerID, assetTitle: asset.title) {
            try asset.url(in: bundle)
        }
    }

    @discardableResult
    private func replaceLayerImage(
        for layerID: UUID,
        assetTitle: String? = nil,
        resolveURL: () throws -> URL
    ) -> Bool {
        guard commitPendingSettings() else { return false }
        let layerLabel = layerTitle(for: layerID)
        do {
            try store.replaceImage(for: layerID, with: resolveURL())
            assetRevision += 1
            feedback = MotionStudioFeedback(
                kind: .success,
                message: assetTitle.map { "\(layerLabel)已使用内置素材“\($0)”并自动保存。" }
                    ?? "\(layerLabel)的图片已替换并自动保存。"
            )
            return true
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: (assetTitle.map { "无法为\(layerLabel)使用内置素材“\($0)”。" }
                    ?? "无法替换\(layerLabel)图片。请选择静态 PNG 或 JPEG。")
                    + "\n\(error.localizedDescription)"
            )
            return false
        }
    }

    func restoreImage(for layerID: UUID) {
        guard commitPendingSettings() else { return }
        let layerLabel = layerTitle(for: layerID)
        do {
            try store.restoreImage(for: layerID)
            assetRevision += 1
            feedback = MotionStudioFeedback(
                kind: .info,
                message: "\(layerLabel)已恢复为内置美术。"
            )
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "无法恢复\(layerLabel)。\n\(error.localizedDescription)"
            )
        }
    }

    func exportTheme(to url: URL) {
        guard commitPendingSettings() else { return }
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
        importThemeDocument { url }
    }

    @discardableResult
    func applyBuiltInTheme(
        _ theme: BuiltInMotionTheme,
        in bundle: Bundle = .main
    ) -> Bool {
        importThemeDocument(title: theme.title, previewPart: theme.previewPart) {
            try theme.url(in: bundle)
        }
    }

    @discardableResult
    private func importThemeDocument(
        title: String? = nil,
        previewPart: MotionPart? = nil,
        resolveURL: () throws -> URL
    ) -> Bool {
        // Save the draft first so the store's one-shot snapshot includes it.
        guard commitPendingSettings() else { return false }
        do {
            let url = try resolveURL()
            try store.importTheme(from: url)
            settings = store.settings
            if let previewPart { selectedPart = previewPart }
            synchronizeSelection()
            assetRevision += 1
            saveState = .saved
            feedback = MotionStudioFeedback(
                kind: .success,
                message: title.map { "已应用内置主题“\($0)”。可恢复上一个主题一次。" }
                    ?? "已导入“\(url.deletingPathExtension().lastPathComponent)”。"
            )
            return true
        } catch {
            settings = store.settings
            synchronizeSelection()
            feedback = MotionStudioFeedback(
                kind: .error,
                message: (title.map { "无法应用内置主题“\($0)”，当前主题保持不变。" }
                    ?? "导入失败，当前主题保持不变。")
                    + "\n\(error.localizedDescription)"
            )
            return false
        }
    }

    func restorePreviousTheme() {
        guard commitPendingSettings() else { return }
        do {
            try store.restorePreviousTheme()
            settings = store.settings
            synchronizeSelection()
            assetRevision += 1
            saveState = .saved
            feedback = MotionStudioFeedback(
                kind: .success,
                message: "已恢复上一个主题。上一主题快照已用完，如需再次切换请重新导入。"
            )
        } catch {
            feedback = MotionStudioFeedback(
                kind: .error,
                message: "恢复上一个主题失败，当前主题和草稿保持不变。\n\(error.localizedDescription)"
            )
        }
    }

    func image(for layerID: UUID) -> CGImage? {
        store.image(for: layerID)
    }

    func imageName(for layerID: UUID) -> String? {
        store.imageName(for: layerID)
    }

    private func apply(_ next: MotionSettings) {
        settings = next
        pendingSettings = next
        saveState = .pending
        pendingSave?.cancel()

        let work = DispatchWorkItem { [weak self] in
            self?.commitPendingSettings()
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private func synchronizeSelection() {
        for part in MotionPart.allCases {
            let group = settings.layers(for: part)
            if let selected = selectedLayerIDs[part],
               group.contains(where: { $0.id == selected }) {
                continue
            }
            if let selected = group.first?.id {
                selectedLayerIDs[part] = selected
            } else {
                selectedLayerIDs.removeValue(forKey: part)
            }
        }
        selectedLayerID = selectedLayerIDs[selectedPart]
    }

    private func layerTitle(for id: UUID) -> String {
        for part in MotionPart.allCases {
            if let index = settings.layers(for: part).firstIndex(where: { $0.id == id }) {
                return "\(part.studioTitle)第 \(index + 1) 层"
            }
        }
        return "该图层"
    }

    private func clamp(_ layer: inout MotionLayer) {
        let sizeRange = selectedPart == .paw
            ? MotionSettings.pawSizeRange
            : MotionSettings.headSizeRange
        let durationRange = selectedPart == .paw
            ? MotionSettings.pawDurationRange
            : MotionSettings.headDurationRange
        layer.size = clamped(layer.size, to: sizeRange)
        layer.duration = clamped(layer.duration, to: durationRange)
        layer.delay = clamped(layer.delay, to: MotionLayer.delayRange)
        layer.appearanceProbability = clamped(layer.appearanceProbability, to: 0...1)
        layer.fadeInFraction = clamped(layer.fadeInFraction, to: 0...1)
        layer.fadeOutFraction = clamped(layer.fadeOutFraction, to: 0...(1 - layer.fadeInFraction))
        layer.path = MotionPath(
            start: clamped(layer.path.start),
            control: clamped(layer.path.control),
            end: clamped(layer.path.end)
        )
    }

    private func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
        guard value.isFinite else { return range.lowerBound }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private func clamped(_ point: MotionPoint) -> MotionPoint {
        let range = MotionPoint.coordinateRange
        return MotionPoint(
            x: clamped(point.x, to: range),
            y: clamped(point.y, to: range)
        )
    }

    private func shifted(_ path: MotionPath, by offset: MotionPoint) -> MotionPath {
        func shift(_ point: MotionPoint) -> MotionPoint {
            let range = MotionPoint.coordinateRange
            return MotionPoint(
                x: clamped(point.x + offset.x, to: range),
                y: clamped(point.y + offset.y, to: range)
            )
        }
        return MotionPath(
            start: shift(path.start),
            control: shift(path.control),
            end: shift(path.end)
        )
    }
}

extension MotionPart {
    var studioTitle: String {
        self == .paw ? "爪印" : "猫头"
    }

    var studioDescription: String {
        self == .paw
            ? "按键确认时在插入点附近出现，可叠放多枚爪印"
            : "连击触发时从插入点上方探头，可叠放多个猫头"
    }

    var studioSymbol: String {
        self == .paw ? "pawprint.fill" : "cat.fill"
    }
}

extension MotionEffect {
    var studioTitle: String {
        switch self {
        case .classic: return "经典"
        case .pop: return "快进快出"
        case .fade: return "淡入淡出"
        }
    }

    var studioDescription: String {
        switch self {
        case .classic: return "保留原有时序与入场节奏。"
        case .pop: return "缩短入场与退场阶段，让动作更利落。"
        case .fade: return "柔和显现，并在结束前淡出。"
        }
    }

    var studioSymbol: String {
        switch self {
        case .classic: return "circle.dashed"
        case .pop: return "sparkles"
        case .fade: return "circle.lefthalf.filled"
        }
    }
}

func motionStudioProbabilityText(_ probability: Double) -> String {
    if probability > 0 && probability < 0.01 { return "<1%" }
    if probability < 1 && probability > 0.99 { return ">99%" }
    let percentage = probability * 100
    if abs(percentage - percentage.rounded()) < 1e-9 {
        return String(format: "%.0f%%", percentage)
    }
    return String(format: "%.1f%%", percentage)
}

enum MotionStudioFadeSegment {
    case fadeIn
    case fadeOut

    var fraction: WritableKeyPath<MotionLayer, Double> {
        switch self {
        case .fadeIn: return \.fadeInFraction
        case .fadeOut: return \.fadeOutFraction
        }
    }

    var otherFraction: WritableKeyPath<MotionLayer, Double> {
        switch self {
        case .fadeIn: return \.fadeOutFraction
        case .fadeOut: return \.fadeInFraction
        }
    }

    func seconds(for layer: MotionLayer) -> Double {
        layer[keyPath: fraction] * layer.duration
    }

    func maximumSeconds(for layer: MotionLayer) -> Double {
        max(0, 1 - layer[keyPath: otherFraction]) * layer.duration
    }
}

final class MotionStudioPlaybackController: ObservableObject {
    @Published private(set) var progress = 0.22
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0.62

    weak var renderer: MotionStudioCanvasNSView?
    private var timer: Timer?
    private var previousTick: TimeInterval?
    private var probabilitySamples: [UUID: Double] = [:]
    private let sampleProbability: () -> Double

    init(sampleProbability: @escaping () -> Double = { Double.random(in: 0..<1) }) {
        self.sampleProbability = sampleProbability
    }

    func probabilityRoll(for layerID: UUID) -> Double {
        if let sample = probabilitySamples[layerID] { return sample }
        let sample = sampleProbability()
        probabilitySamples[layerID] = sample
        return sample
    }

    private func beginCycle() {
        probabilitySamples.removeAll(keepingCapacity: true)
    }

    deinit {
        stopClock()
    }

    func attach(_ renderer: MotionStudioCanvasNSView) {
        self.renderer = renderer
        renderer.probabilityRoll = { [weak self] id in
            self?.probabilityRoll(for: id) ?? 0
        }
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
        progress = 0.22
        render()
    }

    func retime(duration: Double) {
        self.duration = max(duration, 0.001)
        progress = min(max(progress, 0), 1)
        render()
    }

    func replay(duration: Double) {
        stopTimer()
        self.duration = max(duration, 0.001)
        beginCycle()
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
            beginCycle()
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

        advance(by: max(0, now - previousTick))
    }

    func advance(by elapsed: TimeInterval) {
        guard isPlaying else { return }
        let next = progress + max(0, elapsed) / duration
        if next >= 1 { beginCycle() }
        progress = next.truncatingRemainder(dividingBy: 1)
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

    private var progress = 0.22
    var probabilityRoll: (UUID) -> Double = { _ in 0 }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityRole(.image)
        setAccessibilityLabel("多图层动效预览")
        setAccessibilityHelp("预览当前分组全部图层的路径、延迟与动效。")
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

    func makeVisualState(in canvas: CGRect) -> HeiziVisualState {
        let caret = CGPoint(
            x: canvas.width * 0.53,
            y: canvas.height * 0.62
        )
        let sceneDuration = max(settings.sceneDuration(for: selectedPart), 0.001)
        // Sample even currently guaranteed or excluded layers so changing a
        // threshold during the cycle uses the original roll.
        for layer in settings.layers(for: selectedPart) {
            _ = probabilityRoll(layer.id)
        }
        var state = HeiziVisualState()
        state.addComposition(
            for: selectedPart,
            at: caret,
            in: canvas,
            gentle: false,
            now: -sceneDuration * progress,
            settings: settings,
            theme: store,
            probabilityRoll: probabilityRoll
        )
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
        context.fill(
            CGRect(
                x: caret.x,
                y: caret.y - caretHeight / 2,
                width: 1.5,
                height: caretHeight
            )
        )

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
            drawImage(image, in: bounds.insetBy(dx: 6, dy: 6))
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
            let thumbnailSize = CGFloat(58)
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
