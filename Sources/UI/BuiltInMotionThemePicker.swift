import AppKit
import SwiftUI

/// A sheet that previews disposable theme stores, never the live workbench store.
struct BuiltInMotionThemePicker: View {
    @ObservedObject var model: MotionStudioModel
    let onApply: (BuiltInMotionTheme) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var playback = MotionStudioPlaybackController()
    @State private var selectedTheme: BuiltInMotionTheme?
    @State private var session: MotionPresetPreviewSession?
    @State private var selectedPart: MotionPart = .paw
    @State private var background: MotionStudioCanvasBackground = .paper
    @State private var previewError: String?
    @State private var applyError: String?

    private var chrome: MotionStudioTheme { MotionStudioTheme(colorScheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("内置主题")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .accessibilityAddTraits(.isHeader)
            Text("选择主题立即实播预览。只有点击「应用主题」才会替换当前主题，之后可恢复一次上一个主题。")
                .font(.system(size: 12))
                .foregroundColor(chrome.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .top, spacing: 14) {
                themeList
                    .frame(width: 210)
                previewColumn
                    .frame(maxWidth: .infinity)
            }

            if let applyError {
                Text(applyError)
                    .font(.system(size: 11))
                    .foregroundColor(chrome.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("应用主题失败：\(applyError)")
            }

            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("取消预览")
                Button("应用主题") { applySelection() }
                    .buttonStyle(.borderedProminent)
                    .tint(chrome.amber)
                    .disabled(session == nil || selectedTheme == nil)
                    .accessibilityLabel("应用主题")
            }
        }
        .padding(20)
        .frame(width: 720)
        .foregroundColor(chrome.ink)
        .background(chrome.paper)
        .onAppear {
            if selectedTheme == nil, let first = BuiltInMotionTheme.allCases.first {
                selectTheme(first)
            }
        }
        .onDisappear { playback.stopClock() }
    }

    private var themeList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(BuiltInMotionTheme.allCases) { preset in
                let isSelected = selectedTheme?.id == preset.id
                Button {
                    selectTheme(preset)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(preset.title)
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(chrome.amber)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(preset.summary)
                            .font(.system(size: 11))
                            .foregroundColor(chrome.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? chrome.amber.opacity(0.13) : chrome.card)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10)
                        .stroke(isSelected ? chrome.amber : chrome.border, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(preset.title)
                .accessibilityHint(preset.summary)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Picker("预览分组", selection: Binding(
                    get: { selectedPart },
                    set: { part in
                        selectedPart = part
                        replay()
                    }
                )) {
                    ForEach(MotionPart.allCases, id: \.self) { part in
                        Text(part.studioTitle).tag(part)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("内置主题预览分组")

                Picker("预览背景", selection: $background) {
                    ForEach(MotionStudioCanvasBackground.allCases) { value in
                        Text(value.title).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("内置主题预览背景")
            }

            if let session {
                MotionStudioCanvasRepresentable(
                    selectedPart: selectedPart,
                    settings: session.store.settings,
                    store: session.store,
                    background: background,
                    zoom: 1,
                    playback: playback
                )
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(chrome.border))
            } else {
                Text(previewError ?? "正在加载预览…")
                    .font(.system(size: 12))
                    .foregroundColor(previewError == nil ? chrome.secondaryInk : chrome.warning)
                    .frame(maxWidth: .infinity)
                    .frame(height: 300)
                    .background(chrome.card)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            HStack {
                Button(playback.isPlaying ? "暂停预览" : "播放预览") {
                    guard let session else { return }
                    playback.toggle(duration: session.store.settings.sceneDuration(for: selectedPart))
                }
                Button("重新播放") { replay() }
                    .accessibilityLabel("重新播放内置主题")
                Spacer()
                if let session {
                    Text("\(session.store.settings.layers(for: selectedPart).count) 层 · " +
                         String(format: "%.2f 秒", session.store.settings.sceneDuration(for: selectedPart)))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(chrome.secondaryInk)
                }
            }
            .disabled(session == nil)

            Slider(value: Binding(
                get: { playback.progress },
                set: { playback.scrub(to: $0) }
            ), in: 0...1)
            .accentColor(chrome.amber)
            .disabled(session == nil)
            .accessibilityLabel("内置主题预览进度")
        }
    }

    private func selectTheme(_ preset: BuiltInMotionTheme) {
        playback.stopClock()
        selectedTheme = preset
        selectedPart = preset.previewPart
        session = nil
        previewError = nil
        applyError = nil
        do {
            session = try MotionPresetPreviewSession(theme: preset)
            replay()
        } catch {
            previewError = "无法加载该主题的预览：\(error.localizedDescription)"
        }
    }

    private func replay() {
        guard let session else { return }
        playback.replay(duration: session.store.settings.sceneDuration(for: selectedPart))
    }

    private func applySelection() {
        guard let selectedTheme, session != nil else { return }
        playback.pause()
        if onApply(selectedTheme) {
            dismiss()
        } else {
            applyError = model.feedback?.message ?? "应用主题失败，当前主题未替换。"
        }
    }
}
