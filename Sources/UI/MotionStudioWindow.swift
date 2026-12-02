import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum MotionStudioUnsavedChangesChoice {
    case retry
    case discard
    case keepEditing
}

final class MotionStudioWindow: NSObject, NSWindowDelegate {
    let model: MotionStudioModel
    private let playback = MotionStudioPlaybackController()
    private(set) var window: NSWindow?
    private let unsavedChangesPrompt: (String) -> MotionStudioUnsavedChangesChoice

    init(
        store: MotionThemeStore,
        onTryTyping: @escaping () -> Void,
        unsavedChangesPrompt: @escaping (String) -> MotionStudioUnsavedChangesChoice =
            MotionStudioWindow.presentUnsavedChangesPrompt
    ) {
        self.model = MotionStudioModel(store: store)
        self.unsavedChangesPrompt = unsavedChangesPrompt
        super.init()
        self.tryTypingAction = onTryTyping
    }

    private var tryTypingAction: () -> Void = {}

    func show() {
        let window = makeWindowIfNeeded()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    @discardableResult
    func commitPendingEdits() -> Bool {
        guard let window,
              let editor = window.firstResponder as? NSTextView,
              editor.isFieldEditor else {
            return model.commitPendingSettings()
        }
        if !window.makeFirstResponder(nil) {
            window.endEditing(for: nil)
        }
        return model.commitPendingSettings()
    }

    @discardableResult
    func prepareForClosing() -> Bool {
        commitPendingEdits()
        guard model.hasUnsavedChanges else { return true }

        while true {
            let details = model.saveFailureMessage
                ?? "主题保存尚未完成，当前草稿仍保留在工作台。"
            switch unsavedChangesPrompt(details) {
            case .retry:
                if model.retryPendingSettings() {
                    return true
                }
            case .discard:
                model.discardPendingSettings()
                return true
            case .keepEditing:
                return false
            }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        prepareForClosing()
    }

    func windowWillClose(_ notification: Notification) {
        playback.stopClock()
    }

    private static func presentUnsavedChangesPrompt(
        _ details: String
    ) -> MotionStudioUnsavedChangesChoice {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "主题草稿尚未保存"
        alert.informativeText = """
        \(details)

        可以修复磁盘或权限问题后重试。选择“放弃未保存编辑”会明确丢弃当前草稿；选择“返回编辑”则保留草稿并继续工作。
        """
        alert.addButton(withTitle: "重试保存")
        alert.addButton(withTitle: "放弃未保存编辑")
        alert.addButton(withTitle: "返回编辑")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .retry
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .keepEditing
        }
    }

    private func makeWindowIfNeeded() -> NSWindow {
        if let window {
            return window
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "cute power 动效工作台"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 960, height: 640)
        window.contentMinSize = NSSize(width: 960, height: 640)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let root = MotionStudioRootView(
            model: model,
            playback: playback,
            store: model.store,
            onTryTyping: tryTypingAction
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
    @ObservedObject var playback: MotionStudioPlaybackController
    @ObservedObject var store: MotionThemeStore
    let onTryTyping: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showsBuiltInThemes = false
    @State private var activeEditorSection: LayerEditorSection = .path
    @State private var timeUnit: MotionStudioTimeUnit = .seconds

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
                .frame(width: 434)
        }
        .background(theme.paper)
        .frame(minWidth: 960, minHeight: 640)
        .sheet(isPresented: $showsBuiltInThemes) {
            BuiltInMotionThemePicker(model: model) { selectedTheme in
                guard model.applyBuiltInTheme(selectedTheme) else { return false }
                playback.select(duration: model.selectedDuration)
                return true
            }
        }
        .onAppear {
            playback.select(duration: model.selectedDuration)
        }
        .onDisappear {
            playback.stopClock()
        }
        .onChange(of: model.selectedPart) { _ in
            playback.select(duration: model.selectedDuration)
        }
        .onChange(of: model.selectedDuration) { duration in
            playback.retime(duration: duration)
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
                    Text("多图层动效工作台")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(theme.secondaryInk)
                }
                Spacer()
                Button {
                    finishMotionStudioFieldEditing()
                    playback.pause()
                    showsBuiltInThemes = true
                } label: {
                    Label("内置主题", systemImage: "square.grid.2x2")
                }
                .buttonStyle(StudioButtonStyle(
                    fill: theme.amber,
                    foreground: theme.ink,
                    border: theme.amber,
                    prominent: true
                ))
                .accessibilityLabel("内置主题")
                .help("独立浏览和实播预览，应用前不会替换当前主题")
                saveStatusIndicator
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

                HStack(spacing: 7) {
                    Label(
                        "\(model.layers.count) 层",
                        systemImage: model.selectedPart.studioSymbol
                    )
                    Text("·")
                    Text(timeUnit.summary(model.selectedDuration))
                }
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
            .frame(minHeight: 250)

            PlaybackBar(
                playback: playback,
                part: model.selectedPart,
                duration: model.selectedDuration,
                layerCount: model.layers.count,
                timeUnit: timeUnit,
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
        .frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    partCard
                    layerListCard

                    if let layer = model.selectedLayer,
                       let index = model.selectedLayerIndex {
                        LayerEditorCard(
                            layer: layer,
                            number: index + 1,
                            part: model.selectedPart,
                            model: model,
                            store: store,
                            revision: model.assetRevision,
                            playback: playback,
                            theme: theme,
                            activeSection: $activeEditorSection,
                            timeUnit: $timeUnit
                        )
                        .id("\(model.selectedPart)-\(layer.id)")
                    }

                    themeCard

                    if let feedback = model.feedback {
                        feedbackCard(feedback)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 28)
                .padding(.bottom, 16)
            }

            Rectangle()
                .fill(theme.border)
                .frame(height: 1)

            actionBar
        }
        .background(theme.sidebar)
    }

    private var partCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("动效分组")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.ink)
                Spacer()
                Text("每组最多 \(MotionSettings.maximumLayers) 层")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            Picker("当前分组", selection: partSelection) {
                ForEach(MotionPart.allCases, id: \.self) { part in
                    Label(part.studioTitle, systemImage: part.studioSymbol)
                        .tag(part)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("选择要编辑的动效分组")

            Text(model.selectedPart.studioDescription)
                .font(.system(size: 10))
                .foregroundColor(theme.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                sceneMetric(
                    title: "图层",
                    value: "\(model.layers.count) / \(MotionSettings.maximumLayers)"
                )
                sceneMetric(
                    title: "整组时长",
                    value: timeUnit.summary(model.selectedDuration)
                )
            }
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private func sceneMetric(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 8, weight: .medium))
                .foregroundColor(theme.secondaryInk)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(theme.raised)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var layerListCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("图层 · \(model.selectedPart.studioTitle)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.ink)
                Spacer()

                Button {
                    finishMotionStudioFieldEditing()
                    playback.pause()
                    if model.addLayer() {
                        playback.select(duration: model.selectedDuration)
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(IconButtonStyle(theme: theme, emphasized: true))
                .disabled(!model.canAddLayer)
                .help("添加独立图层")
                .accessibilityLabel("添加图层")

                Button {
                    finishMotionStudioFieldEditing()
                    playback.pause()
                    if model.deleteSelectedLayer() {
                        playback.select(duration: model.selectedDuration)
                    }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(IconButtonStyle(theme: theme, emphasized: false))
                .disabled(!model.canDeleteLayer)
                .help("删除当前图层，每组至少保留一层")
                .accessibilityLabel("删除当前图层")
            }

            VStack(spacing: 5) {
                ForEach(Array(model.layers.enumerated()), id: \.element.id) { index, layer in
                    LayerRow(
                        layer: layer,
                        number: index + 1,
                        part: model.selectedPart,
                        image: model.image(for: layer.id),
                        imageName: model.imageName(for: layer.id),
                        isSelected: model.selectedLayer?.id == layer.id,
                        theme: theme,
                        timeUnit: timeUnit,
                        onSelect: {
                            finishMotionStudioFieldEditing()
                            model.select(layerID: layer.id)
                        }
                    )
                }
            }

            Text("选择图层后，在下方调整图片、动效和运动路径。")
                .font(.system(size: 9))
                .foregroundColor(theme.secondaryInk)
        }
        .padding(11)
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

            Text("图层顺序、路径、动效和每层独立图片会随主题一起分享。")
                .font(.system(size: 9))
                .foregroundColor(theme.secondaryInk)

            Text(
                model.canRestorePreviousTheme
                    ? "可恢复导入或应用内置主题前的上一个主题，恢复一次后该快照即用完。"
                    : "导入或应用内置主题后，可在这里恢复一次上一个主题。"
            )
            .font(.system(size: 9))
            .foregroundColor(
                model.canRestorePreviousTheme ? theme.amber : theme.secondaryInk
            )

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
                .accessibilityLabel("导入主题")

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
                .accessibilityLabel("导出主题")
            }

            Button(action: restorePreviousTheme) {
                Label("恢复上一个主题", systemImage: "arrow.uturn.backward")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CompactButtonStyle(theme: theme))
            .disabled(!model.canRestorePreviousTheme)
            .help(
                model.canRestorePreviousTheme
                    ? "恢复切换主题前的设置与图片，此快照只能使用一次"
                    : "导入或应用内置主题后才能恢复上一个主题"
            )
            .accessibilityLabel("恢复上一个主题")
            .accessibilityHint("恢复切换主题前保存的主题和图片，操作成功后不能再次撤销")
        }
        .padding(11)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedPart.studioTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(theme.ink)
                Text(actionStatusText)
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

    @ViewBuilder
    private var saveStatusIndicator: some View {
        switch model.saveState {
        case .saved:
            Label("已保存", systemImage: "checkmark.circle.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.secondaryInk)
                .accessibilityLabel("主题已保存")
        case .pending:
            Label("等待保存", systemImage: "clock")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.amber)
                .accessibilityLabel("主题草稿等待自动保存")
        case .failed:
            Button(action: retryPendingSave) {
                Label("保存失败，重试", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.warning)
            }
            .buttonStyle(.plain)
            .help("草稿仍在工作台中，点击重试保存")
            .accessibilityHint("保留当前草稿并再次写入本机主题")
        }
    }

    private var actionStatusText: String {
        switch model.saveState {
        case .saved:
            return "所有更改已写入本机主题"
        case .pending:
            return "更改等待自动保存"
        case .failed:
            return "草稿未保存，仍在工作台中"
        }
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

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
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

            if feedback.kind == .error, model.hasUnsavedChanges {
                Button(action: retryPendingSave) {
                    Label("重试保存草稿", systemImage: "arrow.clockwise")
                }
                .buttonStyle(CompactButtonStyle(theme: theme, emphasized: true))
                .accessibilityHint("保留当前草稿并再次尝试写入本机主题")
            }
        }
        .padding(10)
        .background(color.opacity(colorScheme == .dark ? 0.14 : 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(color.opacity(0.34), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    private var partSelection: Binding<MotionPart> {
        Binding(
            get: { model.selectedPart },
            set: { part in
                finishMotionStudioFieldEditing()
                playback.pause()
                if model.select(part: part) {
                    playback.select(duration: model.selectedDuration)
                }
            }
        )
    }

    private func openTryTyping() {
        finishMotionStudioFieldEditing()
        playback.pause()
        guard model.commitPendingSettings() else { return }
        onTryTyping()
    }

    private func retryPendingSave() {
        finishMotionStudioFieldEditing()
        playback.pause()
        if model.retryPendingSettings() {
            playback.select(duration: model.selectedDuration)
        }
    }

    private func restorePreviousTheme() {
        finishMotionStudioFieldEditing()
        playback.pause()
        model.restorePreviousTheme()
        playback.select(duration: model.selectedDuration)
    }

    private func importTheme() {
        finishMotionStudioFieldEditing()
        playback.pause()
        let panel = NSOpenPanel()
        panel.title = "导入 cute power 主题"
        panel.message = "导入会替换当前主题，并为导入前的主题保留一次恢复机会。"
        panel.prompt = "导入"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]

        present(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            model.importTheme(from: url)
            playback.select(duration: model.selectedDuration)
        }
    }

    private func exportTheme() {
        finishMotionStudioFieldEditing()
        playback.pause()
        guard model.commitPendingSettings() else { return }

        let panel = NSSavePanel()
        panel.title = "导出 cute power 主题"
        panel.message = "全部图层的自定义图片会随主题一起导出。"
        panel.prompt = "导出"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [UTType(filenameExtension: "cutepower") ?? .data]
        panel.nameFieldStringValue = "cute-power"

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

private struct LayerRow: View {
    let layer: MotionLayer
    let number: Int
    let part: MotionPart
    let image: CGImage?
    let imageName: String?
    let isSelected: Bool
    let theme: MotionStudioTheme
    let timeUnit: MotionStudioTimeUnit
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.raised)
                    MotionStudioThumbnail(part: part, image: image)
                }
                .frame(width: 31, height: 31)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(theme.border, lineWidth: 0.7)
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(String(format: "%02d", number))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(isSelected ? theme.amber : theme.secondaryInk)
                        Text(layer.effect.studioTitle)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(theme.ink)
                        if image != nil {
                            Text("自定义")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundColor(theme.amber)
                        }
                    }
                    Text(
                        imageName ?? "\(String(format: "%.0f", layer.size)) pt · "
                            + "\(timeUnit.summary(layer.duration)) · 延迟 \(timeUnit.summary(layer.delay))"
                    )
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }

                Spacer(minLength: 3)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(isSelected ? theme.amber : theme.secondaryInk.opacity(0.55))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(isSelected ? theme.amber.opacity(0.11) : theme.raised.opacity(0.50))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        isSelected ? theme.amber.opacity(0.58) : theme.border.opacity(0.70),
                        lineWidth: isSelected ? 1.2 : 0.7
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(number) 层")
        .accessibilityValue("\(layer.effect.studioTitle)，\(image == nil ? "内置图片" : "自定义图片")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private enum LayerEditorSection: String, CaseIterable {
    case motion
    case path

    var title: String {
        switch self {
        case .motion: return "素材与动效"
        case .path: return "运动路径"
        }
    }

    var symbol: String {
        switch self {
        case .motion: return "slider.horizontal.3"
        case .path: return "scribble"
        }
    }
}

private struct LayerEditorCard: View {
    let layer: MotionLayer
    let number: Int
    let part: MotionPart
    @ObservedObject var model: MotionStudioModel
    @ObservedObject var store: MotionThemeStore
    let revision: Int
    @ObservedObject var playback: MotionStudioPlaybackController
    let theme: MotionStudioTheme

    @State private var isDropTarget = false
    @Binding var activeSection: LayerEditorSection
    @Binding var timeUnit: MotionStudioTimeUnit

    // Bindings from a disappearing field must not target a newly selected group/layer.
    private var currentLayer: MotionLayer? {
        guard model.selectedPart == part, model.selectedLayer?.id == layer.id else { return nil }
        return model.selectedLayer
    }

    private var image: CGImage? {
        _ = revision
        return model.image(for: layer.id)
    }

    private var imageName: String? {
        _ = revision
        return model.imageName(for: layer.id)
    }

    private var sizeRange: ClosedRange<Double> {
        part == .paw ? MotionSettings.pawSizeRange : MotionSettings.headSizeRange
    }

    private var durationRange: ClosedRange<Double> {
        part == .paw
            ? MotionSettings.pawDurationRange
            : MotionSettings.headDurationRange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text("当前层 · 第 \(number) 层")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(theme.ink)
                Text(layer.effect.studioTitle)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(theme.amber)
                Spacer()
                Text("延迟 \(timeUnit.summary(layer.delay))")
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            Picker("当前层编辑", selection: Binding(
                get: { activeSection },
                set: { section in
                    finishMotionStudioFieldEditing()
                    activeSection = section
                }
            )) {
                ForEach(LayerEditorSection.allCases, id: \.self) { section in
                    Label(section.title, systemImage: section.symbol)
                        .tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("当前层编辑区域")

            if activeSection == .motion {
                motionEditor
            } else {
                MotionStudioPathEditor(
                    path: pathBinding,
                    positionEasing: positionEasingBinding,
                    theme: theme,
                    onEditingChanged: { editing in
                        if editing {
                            playback.pause()
                        }
                    }
                )
            }

            HStack {
                Text("整组结束于最晚图层的延迟 + 时长")
                    .font(.system(size: 8))
                    .foregroundColor(theme.secondaryInk)
                Spacer()
                Text(timeUnit.summary(model.selectedDuration))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.amber)
            }
        }
        .padding(11)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(
                    isDropTarget ? theme.amber : theme.border,
                    lineWidth: isDropTarget ? 2 : 1
                )
            )
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTarget, perform: handleDrop)
    }

    private var motionEditor: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.raised)
                    MotionStudioThumbnail(part: part, image: image)
                }
                .frame(width: 50, height: 50)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(
                            isDropTarget ? theme.amber : theme.border,
                            style: StrokeStyle(
                                lineWidth: isDropTarget ? 2 : 1,
                                dash: isDropTarget ? [4, 3] : []
                            )
                        )
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(imageName ?? "内置\(part.studioTitle)美术")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(isDropTarget ? "松开即可替换当前层" : "支持直接拖入 PNG / JPEG")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundColor(isDropTarget ? theme.amber : theme.secondaryInk)
                }
                Spacer(minLength: 2)
            }

            HStack(spacing: 6) {
                Button {
                    chooseReplacementImage(for: layer.id)
                } label: {
                    Label("替换当前层", systemImage: "photo")
                }
                .buttonStyle(CompactButtonStyle(theme: theme, emphasized: true))
                .accessibilityLabel("替换当前层图片")

                Button {
                    finishMotionStudioFieldEditing()
                    playback.pause()
                    model.restoreImage(for: layer.id)
                } label: {
                    Label("恢复", systemImage: "arrow.uturn.backward")
                }
                .buttonStyle(CompactButtonStyle(theme: theme))
                .disabled(image == nil)
                .accessibilityLabel("恢复默认素材")

                Menu {
                    ForEach(BuiltInMotionAsset.allCases) { asset in
                        Button(asset.title) {
                            finishMotionStudioFieldEditing()
                            playback.pause()
                            _ = model.useBuiltInAsset(asset, for: layer.id)
                        }
                        .accessibilityLabel(asset.title)
                    }
                } label: {
                    Label("选择素材", systemImage: "photo.on.rectangle")
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("选择素材")
                .help("将内置素材应用于当前图层，可独立导出")
            }

            Divider()
                .background(theme.border)

            VStack(alignment: .leading, spacing: 5) {
                Text("动效")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(theme.ink)
                Picker(
                    "动效",
                    selection: effectBinding
                ) {
                    ForEach(MotionEffect.allCases, id: \.self) { effect in
                        Label(effect.studioTitle, systemImage: effect.studioSymbol)
                            .tag(effect)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("第 \(number) 层动效")

                Text(layer.effect.studioDescription)
                    .font(.system(size: 9))
                    .foregroundColor(theme.secondaryInk)
            }

            LayerMetricRow(
                title: part == .paw ? "爪印尺寸" : "探头宽度",
                valueText: String(format: "%.0f pt", layer.size),
                rangeText: part == .paw ? "8–64 pt" : "40–160 pt",
                value: metricBinding(\.size),
                range: sizeRange,
                theme: theme,
                unit: "pt"
            )

            HStack {
                Text("时间单位")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.ink)
                Spacer()
                Picker("时间单位", selection: Binding(
                    get: { timeUnit },
                    set: { unit in
                        finishMotionStudioFieldEditing()
                        timeUnit = unit
                    }
                )) {
                    Text("秒 (s)").tag(MotionStudioTimeUnit.seconds)
                    Text("毫秒 (ms)").tag(MotionStudioTimeUnit.milliseconds)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 164)
                .accessibilityLabel("时长与延迟单位")
            }

            timeMetricRow(
                "单层时长", seconds: layer.duration,
                value: metricBinding(\.duration), range: durationRange
            )

            LayerMetricRow(
                title: "出现概率",
                valueText: motionStudioProbabilityText(layer.appearanceProbability),
                rangeText: "0–100%",
                value: Binding(
                    get: {
                        currentLayer?.appearanceProbability ?? layer.appearanceProbability
                    },
                    set: { probability in
                        guard currentLayer != nil else { return }
                        playback.pause()
                        model.updateAppearanceProbability(id: layer.id, probability: probability)
                    }
                ),
                range: 0...1,
                theme: theme,
                unit: "%",
                displayScale: 100,
                step: 0.01
            )

            if layer.effect == .fade {
                if layer.opacityKeyframes != nil {
                    Text("自定义透明度生效时，原淡入淡出设置保留但不生效。")
                        .font(.system(size: 9))
                        .foregroundColor(theme.secondaryInk)
                }
                fadeRow("淡入时长", segment: .fadeIn)
                    .disabled(layer.opacityKeyframes != nil)
                fadeRow("淡出时长", segment: .fadeOut)
                    .disabled(layer.opacityKeyframes != nil)
            }

            timeMetricRow(
                "延迟出现", seconds: layer.delay,
                value: metricBinding(\.delay), range: MotionLayer.delayRange
            )

            Divider().background(theme.border)

            if layer.opacityKeyframes != nil || layer.scaleKeyframes != nil {
                Text("相邻帧的数值均匀变化。时间须从小到大；越界或重合时不修改时间。")
                    .font(.system(size: 9))
                    .foregroundColor(theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            MotionStudioKeyframeEditor(
                title: "透明度", maximumValue: 1,
                initialFrames: MotionStudioKeyframeEditor.defaultOpacity,
                frames: keyframeBinding(\.opacityKeyframes), theme: theme
            )
            MotionStudioKeyframeEditor(
                title: "缩放", maximumValue: 2,
                initialFrames: MotionStudioKeyframeEditor.defaultScale,
                frames: keyframeBinding(\.scaleKeyframes), theme: theme
            )
        }
    }

    private func timeMetricRow(
        _ title: String, seconds: Double,
        value: Binding<Double>, range: ClosedRange<Double>
    ) -> some View {
        let unit = timeUnit
        return LayerMetricRow(
            title: title,
            valueText: unit.display(seconds),
            rangeText: "\(unit.number(range.lowerBound))–\(unit.display(range.upperBound))",
            value: value,
            range: range,
            theme: theme,
            unit: unit.symbol,
            displayScale: unit.scale,
            timeUnit: unit
        )
    }

    private func fadeRow(_ title: String, segment: MotionStudioFadeSegment) -> some View {
        timeMetricRow(
            title, seconds: segment.seconds(for: layer),
            value: Binding(
                get: { segment.seconds(for: currentLayer ?? layer) },
                set: { seconds in
                    guard let currentLayer, currentLayer.opacityKeyframes == nil else { return }
                    playback.pause()
                    model.updateFadeDuration(id: layer.id, segment: segment, seconds: seconds)
                }
            ),
            range: 0...segment.maximumSeconds(for: layer)
        )
    }

    private var effectBinding: Binding<MotionEffect> {
        Binding(
            get: { currentLayer?.effect ?? layer.effect },
            set: { value in
                finishMotionStudioFieldEditing()
                guard currentLayer != nil else { return }
                playback.pause()
                model.updateLayer(id: layer.id) { $0.effect = value }
            }
        )
    }

    private func layerBinding<Value>(_ keyPath: WritableKeyPath<MotionLayer, Value>) -> Binding<Value> {
        Binding(
            get: { (currentLayer ?? layer)[keyPath: keyPath] },
            set: { value in
                guard currentLayer != nil else { return }
                playback.pause()
                model.updateLayer(id: layer.id) { $0[keyPath: keyPath] = value }
            }
        )
    }

    private func metricBinding(_ keyPath: WritableKeyPath<MotionLayer, Double>) -> Binding<Double> {
        layerBinding(keyPath)
    }

    private func keyframeBinding(
        _ keyPath: WritableKeyPath<MotionLayer, [MotionKeyframe]?>
    ) -> Binding<[MotionKeyframe]?> {
        layerBinding(keyPath)
    }

    private var pathBinding: Binding<MotionPath> {
        layerBinding(\.path)
    }

    private var positionEasingBinding: Binding<MotionPositionEasing> {
        layerBinding(\.positionEasing)
    }

    private func chooseReplacementImage(for layerID: UUID) {
        finishMotionStudioFieldEditing()
        playback.pause()
        let panel = NSOpenPanel()
        panel.title = "替换第 \(number) 层图片"
        panel.message = "只支持静态 PNG 或 JPEG，透明 PNG 会保留透明、方向和比例。"
        panel.prompt = "替换"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg]

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            model.replaceImage(for: layerID, with: url)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        let targetLayerID = layer.id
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
                finishMotionStudioFieldEditing()
                playback.pause()
                model.replaceImage(for: targetLayerID, with: url)
            }
        }
        return true
    }
}

private struct PlaybackBar: View {
    @ObservedObject var playback: MotionStudioPlaybackController
    let part: MotionPart
    let duration: Double
    let layerCount: Int
    let timeUnit: MotionStudioTimeUnit
    let onToggle: () -> Void
    let theme: MotionStudioTheme

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Button(action: onToggle) {
                    Label(
                        playback.isPlaying ? "暂停" : "整组播放",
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
                        ? "正在播放 · \(part.studioTitle) \(layerCount) 层"
                        : "拖动时间轴逐帧检查"
                )
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(theme.secondaryInk)

                Spacer()

                Text(
                    "\(timeUnit.summaryNumber(playback.progress * duration)) / \(timeUnit.summary(duration))"
                )
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(theme.secondaryInk)
            }

            Slider(
                value: Binding(
                    get: { playback.progress },
                    set: { playback.scrub(to: $0) }
                ),
                in: 0...1
            )
            .accentColor(theme.amber)
            .accessibilityLabel("\(part.studioTitle)整组动画进度")
            .accessibilityValue(String(format: "%.0f%%", playback.progress * 100))
            .accessibilityHint("按整组最大延迟加时长拖动并暂停。")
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

private struct LayerMetricRow: View {
    let title: String
    let valueText: String
    let rangeText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let theme: MotionStudioTheme
    let unit: String
    var displayScale: Double = 1
    var step: Double? = nil
    var timeUnit: MotionStudioTimeUnit? = nil

    var body: some View {
        let scale = displayScale
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(theme.ink)
                Spacer()
                MotionStudioNumericField(
                    value: Binding(
                        get: { value * scale },
                        set: { value = $0 / scale }
                    ),
                    range: (range.lowerBound * scale)...(range.upperBound * scale),
                    accessibilityName: "\(title)数值",
                    unit: unit,
                    timeUnit: timeUnit
                )
                .frame(width: 84, height: 22)
                .disabled(range.lowerBound == range.upperBound)
                Text(unit)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.secondaryInk)
            }

            // SwiftUI Slider requires a non-empty numeric span. Only the
            // blocked segment is disabled; the full segment remains editable.
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step, onEditingChanged: { editing in
                        if editing { finishMotionStudioFieldEditing() }
                    })
                } else {
                    Slider(
                        value: range.lowerBound < range.upperBound ? $value : .constant(0),
                        in: range.lowerBound < range.upperBound ? range : 0...1,
                        onEditingChanged: { editing in
                            if editing { finishMotionStudioFieldEditing() }
                        }
                    )
                }
            }
            .disabled(range.lowerBound == range.upperBound)
            .accentColor(theme.amber)
            .accessibilityLabel("\(title)滑块")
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
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(isEnabled ? theme.ink : theme.secondaryInk.opacity(0.48))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(minHeight: 25)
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

private struct IconButtonStyle: ButtonStyle {
    let theme: MotionStudioTheme
    let emphasized: Bool

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(isEnabled ? theme.ink : theme.secondaryInk.opacity(0.42))
            .frame(width: 25, height: 25)
            .background(
                (emphasized ? theme.amber.opacity(0.22) : theme.raised)
                    .opacity(configuration.isPressed ? 0.66 : 1)
            )
            .clipShape(Circle())
            .overlay(
                Circle().stroke(
                    emphasized ? theme.amber.opacity(0.50) : theme.border,
                    lineWidth: 0.8
                )
            )
            .opacity(isEnabled ? 1 : 0.42)
    }
}

/// Commit the focused AppKit editor before switching the model's group/layer or replacing a theme.
func finishMotionStudioFieldEditing() {
    guard let window = NSApp.keyWindow,
          let editor = window.firstResponder as? NSTextView,
          editor.isFieldEditor else { return }
    if !window.makeFirstResponder(nil) {
        window.endEditing(for: nil)
    }
}

/// A precise input alongside sliders. Invalid/empty input reverts, out-of-range input clamps.
/// Bare numbers use the visible unit; time fields also accept explicit s/ms suffixes.
struct MotionStudioNumericField: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let accessibilityName: String
    let unit: String
    var timeUnit: MotionStudioTimeUnit? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        field.alignment = .right
        field.bezelStyle = .roundedBezel
        field.isEditable = true
        field.isSelectable = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.submit(_:))
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.setAccessibilityLabel(accessibilityName)
        field.setAccessibilityIdentifier(accessibilityName)
        field.setAccessibilityHelp("单位：\(unit)；按回车或离开输入框提交" + (timeUnit == nil ? "" : "；也可输入 s 或 ms 后缀"))
        field.isEnabled = isEnabled
        if field.currentEditor() == nil {
            context.coordinator.renderValue(in: field)
        }
    }

    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) {
        field.delegate = nil
        field.target = nil
        coordinator.cancelEditing()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: MotionStudioNumericField
        private var editParent: MotionStudioNumericField?
        private var initialText: String?
        private var renderedText: String?

        init(_ parent: MotionStudioNumericField) {
            self.parent = parent
        }

        static func display(_ value: Double) -> String {
            // Keep narrow fields readable; an unchanged formatted value is never written back.
            var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
            while text.last == "0" { text.removeLast() }
            if text.last == "." { text.removeLast() }
            return text == "-0" ? "0" : text
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            guard notification.object is NSTextField else { return }
            editParent = parent
            initialText = renderedText ?? Self.display(parent.value)
        }

        func cancelEditing() {
            editParent = nil
            initialText = nil
        }

        func renderValue(in field: NSTextField) {
            let text = Self.display(parent.value)
            field.stringValue = text
            renderedText = text
        }

        private func commit(_ field: NSTextField) {
            // SwiftUI can refresh the representable during editing. The original
            // binding, scale and unit still own this text, never the refreshed ones.
            let target = editParent ?? parent
            let original = initialText ?? renderedText ?? Self.display(target.value)
            cancelEditing()
            let current = target.value
            let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if text != original, let entered = Self.parse(text, timeUnit: target.timeUnit) {
                let bounded = min(max(entered, target.range.lowerBound), target.range.upperBound)
                if bounded != current { target.value = bounded }
            }
            renderValue(in: field)
        }

        static func parse(_ text: String, timeUnit: MotionStudioTimeUnit?) -> Double? {
            var number = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var multiplier = 1.0
            if let timeUnit {
                if number.hasSuffix("ms") {
                    number.removeLast(2)
                    multiplier = timeUnit.scale / MotionStudioTimeUnit.milliseconds.scale
                } else if number.hasSuffix("s") {
                    number.removeLast()
                    multiplier = timeUnit.scale
                }
            }
            number = number.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
            guard let value = Double(number), value.isFinite else { return nil }
            let converted = value * multiplier
            return converted.isFinite ? converted : nil
        }

        @objc func submit(_ field: NSTextField) {
            // Ending the field editor synchronously invokes controlTextDidEndEditing.
            if field.currentEditor() != nil {
                if field.window?.makeFirstResponder(nil) == false {
                    field.window?.endEditing(for: field)
                }
            } else {
                commit(field)
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            commit(field)
        }
    }
}

enum MotionStudioTimeUnit: Hashable {
    case seconds
    case milliseconds

    var scale: Double { self == .seconds ? 1 : 1000 }
    var symbol: String { self == .seconds ? "s" : "ms" }

    func number(_ seconds: Double) -> String {
        MotionStudioNumericField.Coordinator.display(seconds * scale)
    }

    func display(_ seconds: Double) -> String {
        "\(number(seconds)) \(symbol)"
    }

    func summaryNumber(_ seconds: Double) -> String {
        String(format: "%.2f", seconds * scale)
    }

    func summary(_ seconds: Double) -> String {
        "\(summaryNumber(seconds)) \(symbol)"
    }
}
