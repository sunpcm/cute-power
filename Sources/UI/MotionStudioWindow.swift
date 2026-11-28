import AppKit
import SwiftUI
import UniformTypeIdentifiers

final class MotionStudioWindow: NSObject, NSWindowDelegate {
    private let store: MotionThemeStore
    private let onTryTyping: () -> Void
    private let model: MotionStudioModel
    private let playback = MotionStudioPlaybackController()
    private var window: NSWindow?

    init(store: MotionThemeStore, onTryTyping: @escaping () -> Void) {
        self.store = store
        self.onTryTyping = onTryTyping
        self.model = MotionStudioModel(store: store)
        super.init()
    }

    func show() {
        let window = makeWindowIfNeeded()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        playback.stopClock()
        model.commitPendingSettings()
    }

    private func makeWindowIfNeeded() -> NSWindow {
        if let window {
            return window
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "动效工作台"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 820, height: 560)
        window.contentMinSize = NSSize(width: 820, height: 560)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let root = MotionStudioRootView(
            model: model,
            playback: playback,
            store: store,
            onTryTyping: onTryTyping
        )
        let hostingView = NSHostingView(rootView: root)
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView
        window.center()

        self.window = window
        return window
    }
}

private struct MotionStudioRootView: View {
    @ObservedObject var model: MotionStudioModel
    let playback: MotionStudioPlaybackController
    @ObservedObject var store: MotionThemeStore
    let onTryTyping: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var theme: MotionStudioTheme {
        MotionStudioTheme(colorScheme: colorScheme)
    }

    var body: some View {
        HStack(spacing: 0) {
            previewColumn
            Rectangle()
                .fill(theme.border)
                .frame(width: 1)
            sidebar
                .frame(width: 304)
        }
        .background(theme.paper)
        .frame(minWidth: 820, minHeight: 560)
        .onAppear {
            playback.select(duration: model.selectedDuration)
        }
        .onDisappear {
            playback.stopClock()
        }
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("cute power")
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .foregroundColor(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("动效工作台")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.secondaryInk)
                }
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle")
                        .accessibilityHidden(true)
                    Text("自动保存")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundColor(theme.secondaryInk)
            }

            HStack(spacing: 10) {
                Picker("背景", selection: $model.canvasBackground) {
                    ForEach(MotionStudioCanvasBackground.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 116)
                .accessibilityLabel("预览背景")

                Picker("缩放", selection: $model.zoom) {
                    Text("1×").tag(1.0)
                    Text("2×").tag(2.0)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 96)
                .accessibilityLabel("预览缩放")

                Spacer()

                Text(model.zoom == 1 ? "1× 实际尺寸" : "2× 放大查看")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            MotionStudioCanvasRepresentable(
                selectedPart: model.selectedPart,
                settings: model.settings,
                store: store,
                background: model.canvasBackground,
                zoom: model.zoom,
                playback: playback
            )
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            )
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.16 : 0.07),
                radius: 18,
                x: 0,
                y: 8
            )
            .frame(minHeight: 240)

            PlaybackBar(
                playback: playback,
                part: model.selectedPart,
                duration: model.selectedDuration,
                onToggle: {
                    playback.toggle(duration: model.selectedDuration)
                },
                theme: theme
            )
        }
        .padding(.leading, 22)
        .padding(.trailing, 20)
        .padding(.top, 29)
        .padding(.bottom, 18)
        .frame(minWidth: 500, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    parameterCard
                    themeCard

                    Text("美术素材")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(theme.ink)
                        .accessibilityAddTraits(.isHeader)

                    ForEach(MotionPart.allCases, id: \.self) { part in
                        ArtworkCard(
                            part: part,
                            store: store,
                            revision: model.assetRevision,
                            theme: theme,
                            isSelected: model.selectedPart == part,
                            onPreview: {
                                model.selectedPart = part
                                playback.replay(duration: duration(for: part))
                            },
                            onReplace: { url in
                                model.replaceImage(for: part, with: url)
                            },
                            onRestore: {
                                model.restoreImage(for: part)
                            }
                        )
                    }

                    if let feedback = model.feedback {
                        feedbackCard(feedback)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 28)
                .padding(.bottom, 14)
            }

            Rectangle()
                .fill(theme.border)
                .frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.selectedPart.studioTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.ink)
                    Text("更改会写入本机主题")
                        .font(.system(size: 9))
                        .foregroundColor(theme.secondaryInk)
                }
                Spacer()
                Button(action: openTryTyping) {
                    Label("进入试打", systemImage: "keyboard")
                }
                .buttonStyle(
                    StudioButtonStyle(
                        fill: theme.amber,
                        foreground: theme.ink,
                        border: theme.amber,
                        prominent: true
                    )
                )
                .keyboardShortcut(.return, modifiers: [.command])
                .accessibilityHint("保存当前设置并打开输入区域。")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(theme.sidebar)
    }

    private var parameterCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("当前效果", selection: partSelection) {
                ForEach(MotionPart.allCases, id: \.self) { part in
                    Text(part.studioTitle).tag(part)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("选择要调整的动效")

            Text(model.selectedPart.studioDescription)
                .font(.system(size: 10))
                .foregroundColor(theme.secondaryInk)

            MetricRow(
                title: model.selectedPart == .paw ? "爪印尺寸" : "探头宽度",
                valueText: String(format: "%.0f pt", model.sizeValue),
                rangeText: model.selectedPart == .paw ? "8–64 pt" : "40–160 pt",
                value: sizeBinding,
                range: model.sizeRange,
                theme: theme
            )

            MetricRow(
                title: model.selectedPart == .paw ? "爪印时长" : "探头时长",
                valueText: String(format: "%.2f s", model.durationValue),
                rangeText: model.selectedPart == .paw ? "0.2–2.0 s" : "0.6–5.0 s",
                value: durationBinding,
                range: model.durationRange,
                theme: theme
            )
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private var themeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("主题文件")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.ink)
                Spacer()
                Text(".cutepower")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            HStack(spacing: 7) {
                Button {
                    importTheme()
                } label: {
                    Label("导入…", systemImage: "square.and.arrow.down")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(
                    StudioButtonStyle(
                        fill: theme.raised,
                        foreground: theme.ink,
                        border: theme.border
                    )
                )

                Button {
                    exportTheme()
                } label: {
                    Label("导出…", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(
                    StudioButtonStyle(
                        fill: theme.amber.opacity(0.18),
                        foreground: theme.ink,
                        border: theme.amber.opacity(0.45)
                    )
                )
            }
        }
        .padding(11)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private func feedbackCard(_ feedback: MotionStudioFeedback) -> some View {
        let color: Color
        let symbol: String
        switch feedback.kind {
        case .info:
            color = theme.amber
            symbol = "info.circle.fill"
        case .success:
            color = theme.success
            symbol = "checkmark.circle.fill"
        case .error:
            color = theme.warning
            symbol = "exclamationmark.triangle.fill"
        }

        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol)
                .foregroundColor(color)
                .accessibilityHidden(true)
            Text(feedback.message)
                .font(.system(size: 10))
                .foregroundColor(theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 2)
            Button(action: model.dismissFeedback) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(10)
        .background(color.opacity(colorScheme == .dark ? 0.14 : 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(color.opacity(0.34), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var partSelection: Binding<MotionPart> {
        Binding(
            get: { model.selectedPart },
            set: { part in
                model.selectedPart = part
                playback.select(duration: duration(for: part))
            }
        )
    }

    private var sizeBinding: Binding<Double> {
        Binding(
            get: { model.sizeValue },
            set: { value in
                playback.pause()
                if model.selectedPart == .paw {
                    model.setPawSize(value)
                } else {
                    model.setHeadSize(value)
                }
            }
        )
    }

    private var durationBinding: Binding<Double> {
        Binding(
            get: { model.durationValue },
            set: { value in
                playback.pause()
                if model.selectedPart == .paw {
                    model.setPawDuration(value)
                } else {
                    model.setHeadDuration(value)
                }
            }
        )
    }

    private func duration(for part: MotionPart) -> Double {
        part == .paw ? model.settings.pawDuration : model.settings.headDuration
    }

    private func openTryTyping() {
        playback.pause()
        guard model.commitPendingSettings() else { return }
        onTryTyping()
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.title = "导入 cute power 主题"
        panel.message = "导入会替换当前尺寸、时长和自定义图片。"
        panel.prompt = "导入"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]

        present(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            model.importTheme(from: url)
        }
    }

    private func exportTheme() {
        playback.pause()
        guard model.commitPendingSettings() else { return }

        let panel = NSSavePanel()
        panel.title = "导出 cute power 主题"
        panel.message = "自定义图片会随主题一起导出。"
        panel.prompt = "导出"
        panel.nameFieldStringValue = "cute-power.cutepower"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]

        present(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            model.exportTheme(to: url)
        }
    }

    private func present(
        _ panel: NSOpenPanel,
        completion: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func present(
        _ panel: NSSavePanel,
        completion: @escaping (NSApplication.ModalResponse) -> Void
    ) {
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}

private struct PlaybackBar: View {
    @ObservedObject var playback: MotionStudioPlaybackController
    let part: MotionPart
    let duration: Double
    let onToggle: () -> Void
    let theme: MotionStudioTheme

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Button(action: onToggle) {
                    Label(
                        playback.isPlaying ? "暂停" : "播放",
                        systemImage: playback.isPlaying ? "pause.fill" : "play.fill"
                    )
                }
                .buttonStyle(
                    StudioButtonStyle(
                        fill: theme.amber,
                        foreground: theme.ink,
                        border: theme.amber,
                        prominent: true
                    )
                )
                .keyboardShortcut(.space, modifiers: [])

                Text(
                    playback.isPlaying
                        ? "正在播放 · \(part.studioTitle)"
                        : "暂停看帧 · \(part.studioTitle)"
                )
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.secondaryInk)

                Spacer()

                Text(
                    String(
                        format: "%.2f / %.2f s",
                        playback.progress * duration,
                        duration
                    )
                )
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(theme.secondaryInk)
                .accessibilityLabel(
                    String(
                        format: "当前 %.2f 秒，全长 %.2f 秒",
                        playback.progress * duration,
                        duration
                    )
                )
            }

            Slider(
                value: Binding(
                    get: { playback.progress },
                    set: { playback.scrub(to: $0) }
                ),
                in: 0...1
            )
            .accentColor(theme.amber)
            .accessibilityLabel("\(part.studioTitle)动画进度")
            .accessibilityValue(String(format: "%.0f%%", playback.progress * 100))
            .accessibilityHint("拖动后暂停计时，便于逐帧检查。")
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }
}

private struct ArtworkCard: View {
    let part: MotionPart
    @ObservedObject var store: MotionThemeStore
    let revision: Int
    let theme: MotionStudioTheme
    let isSelected: Bool
    let onPreview: () -> Void
    let onReplace: (URL) -> Void
    let onRestore: () -> Void

    @State private var isDropTarget = false

    private var image: CGImage? {
        _ = revision
        return store.image(for: part)
    }

    private var imageName: String? {
        _ = revision
        return store.imageName(for: part)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.raised)
                    MotionStudioThumbnail(part: part, image: image)
                }
                .frame(width: 46, height: 46)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(theme.border, lineWidth: 1)
                )
                .accessibilityLabel(
                    "\(part.studioTitle)缩略图，\(image == nil ? "内置" : "自定义")"
                )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(part.studioTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(theme.ink)
                        Text(image == nil ? "内置" : "自定义")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(image == nil ? theme.secondaryInk : theme.amber)
                    }
                    Text(image == nil ? part.studioDescription : (imageName ?? "自定义图片"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(theme.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 2)
            }

            HStack(spacing: 6) {
                Button(action: onPreview) {
                    Label("预览", systemImage: "play.fill")
                }
                .buttonStyle(CompactButtonStyle(theme: theme, emphasized: true))
                .accessibilityLabel("预览\(part.studioTitle)")

                Button(action: chooseReplacementImage) {
                    Label("替换", systemImage: "photo")
                }
                .buttonStyle(CompactButtonStyle(theme: theme))
                .accessibilityLabel("替换\(part.studioTitle)图片")

                Button(action: onRestore) {
                    Label("恢复", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(CompactButtonStyle(theme: theme))
                .disabled(image == nil)
                .accessibilityLabel("恢复\(part.studioTitle)默认图片")
            }

            Text(isDropTarget ? "松开即可替换" : "也可拖入 PNG / JPEG")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(isDropTarget ? theme.amber : theme.secondaryInk)
        }
        .padding(10)
        .background(isSelected ? theme.amber.opacity(0.10) : theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isDropTarget
                        ? theme.amber
                        : (isSelected ? theme.amber.opacity(0.45) : theme.border),
                    style: StrokeStyle(
                        lineWidth: isDropTarget ? 2 : 1,
                        dash: isDropTarget ? [5, 4] : []
                    )
                )
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTarget, perform: handleDrop)
    }

    private func chooseReplacementImage() {
        let panel = NSOpenPanel()
        panel.title = "替换\(part.studioTitle)图片"
        panel.message = "只支持静态 PNG 或 JPEG，透明 PNG 会保留透明、方向和比例。"
        panel.prompt = "替换"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            onReplace(url)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(
            forTypeIdentifier: UTType.fileURL.identifier,
            options: nil
        ) { item, _ in
            let url: URL?
            if let itemURL = item as? URL {
                url = itemURL
            } else if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = nil
            }
            guard let url else { return }
            DispatchQueue.main.async {
                onReplace(url)
            }
        }
        return true
    }
}

private struct MetricRow: View {
    let title: String
    let valueText: String
    let rangeText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let theme: MotionStudioTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.ink)
                Spacer()
                Text(valueText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.amber)
            }

            Slider(value: $value, in: range)
                .accentColor(theme.amber)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)

            Text(rangeText)
                .font(.system(size: 8, design: .monospaced))
                .foregroundColor(theme.secondaryInk)
                .accessibilityHidden(true)
        }
    }
}

private struct StudioButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color
    let border: Color
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: prominent ? .semibold : .medium))
            .foregroundColor(foreground)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(minHeight: 28)
            .background(fill.opacity(configuration.isPressed ? 0.76 : 1))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(border.opacity(0.65), lineWidth: 1))
            .contentShape(Capsule())
    }
}

private struct CompactButtonStyle: ButtonStyle {
    let theme: MotionStudioTheme
    var emphasized = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(isEnabled ? theme.ink : theme.secondaryInk.opacity(0.48))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minHeight: 26)
            .background(
                (emphasized ? theme.amber.opacity(0.22) : theme.raised)
                    .opacity(configuration.isPressed ? 0.70 : 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(
                        emphasized ? theme.amber.opacity(0.45) : theme.border,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(isEnabled ? 1 : 0.48)
    }
}
