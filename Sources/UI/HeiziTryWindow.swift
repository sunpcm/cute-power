//
//  HeiziTryWindow.swift
//  cute power —— 原生中文试打窗口
//
//  这个窗口不读取全局按键，也不依赖辅助功能授权。它让系统输入法直接写入
//  NSTextView，因此拼音、候选和最终选字都保留 macOS 原本的行为。
//
//  计数只发生在 NSTextInputClient 的 insertText 提交路径。marked text 只是
//  输入过程中的临时状态，不触发反馈；一次多字中文提交也只对应一次回调。
//

import AppKit
import Combine

protocol HeiziTryPhysicalEventTracking: AnyObject {
    func beginPhysicalKeyEvent(_ id: UInt64)
    func endPhysicalKeyEvent(_ id: UInt64)
}

/// 音效回调与输入事件分属不同队列。每次焦点、会话或暂停变化都推进代号，
/// 让已经排队但尚未开始绘制的乐句探头失效。
final class PhraseHeadDisplayGate {
    private var generation: UInt64 = 0

    func capture() -> UInt64 {
        generation
    }

    func invalidate() {
        generation &+= 1
    }

    func isCurrent(_ token: UInt64) -> Bool {
        generation == token
    }
}

/// NSWindow 比 NSTextView 更早看到硬件 keyDown。中文输入法即使先吞掉
/// editor.keyDown，这里仍能基于物理键码判断一次试打按键。
final class HeiziTryWindowHost: NSWindow {
    weak var physicalKeyResponder: NSResponder?
    var onQualifiedPhysicalKeyDown: ((UInt64) -> Void)?

    var onClose: (() -> Void)?

    override func close() {
        // 未再次 orderFront 的复用窗口不一定再收到 willClose 通知。
        onClose?()
        super.close()
    }

    override func sendEvent(_ event: NSEvent) {
        var physicalEvent: (
            id: UInt64,
            responder: NSResponder,
            tracker: HeiziTryPhysicalEventTracking?
        )?
        if event.type == .keyDown,
           !event.isARepeat,
           let responder = physicalKeyResponder,
           firstResponder === responder,
           PhysicalKeyClassifier.classify(event) == .text {
            let eventID = event.timestamp.bitPattern
            let tracker = responder as? HeiziTryPhysicalEventTracking
            tracker?.beginPhysicalKeyEvent(eventID)
            physicalEvent = (eventID, responder, tracker)
        }

        super.sendEvent(event)

        if let physicalEvent {
            physicalEvent.tracker?.endPhysicalKeyEvent(physicalEvent.id)

            // 普通空格会遵循既有 committed 规则请求 reset。音效必须在
            // super.sendEvent 完成、且原 editor 仍聚焦后才登记，才能使用
            // reset 之后的显示代号，而不是被同一次按键的重置丢弃。
            if firstResponder === physicalEvent.responder {
                onQualifiedPhysicalKeyDown?(physicalEvent.id)
            }
        }
    }
}

final class HeiziTryWindow: NSObject, NSWindowDelegate, NSTextViewDelegate {

    typealias PulseHandler = (CGPoint, Bool, UInt64?) -> Void
    typealias ResetHandler = () -> Void

    private let onPulse: PulseHandler
    private let onReset: ResetHandler
    private let onOpenMotionStudio: () -> Void
    private let onPhysicalKeyDown: (UInt64) -> Void

    private var window: HeiziTryWindowHost?
    private var editor: HeiziTryTextView?
    var onOpenLibrary: (() -> Void)?
    var onApplyTheme: ((Data) throws -> Void)? {
        didSet { renderTheme() }
    }
    var onUndoTheme: (() throws -> Void)? {
        // 回调可能在 store.objectWillChange 中被清除，不能同步读取尚未提交的主题。
        didSet { updateUndoButton() }
    }
    var onDemo: ((CGPoint) -> Void)?
    var onTogglePause: (() -> Void)?
    var onRequestAccess: (() -> Void)?

    private var board: TrialBoard?
    private var currentStore: MotionThemeStore?
    private var currentChanges: AnyCancellable?
    private var resources = Bundle.main
    private var preview: (index: Int, session: MotionPresetPreviewSession)?
    var previewStore: MotionThemeStore? { preview?.session.store }
    private var canUndoSwitch = false
    private struct PresetHeader: Decodable { let settings: MotionSettings }
    private lazy var presetSettings: [MotionSettings?] = BuiltInMotionTheme.allCases.map { theme in
        guard let data = try? Data(contentsOf: theme.url(in: resources)) else { return nil }
        return try? JSONDecoder().decode(PresetHeader.self, from: data).settings
    }
    private var normalizedPresets: [Int: Data] = [:]
    private var paused = false
    private var authorized = false
    private var displayedStreak = 0
    private var displayedPeek = false
    private var isClearingEditor = false
    private var lastResetUptime: TimeInterval = -.greatestFiniteMagnitude

    init(onPulse: @escaping PulseHandler,
         onReset: @escaping ResetHandler,
         onOpenMotionStudio: @escaping () -> Void,
         onPhysicalKeyDown: @escaping (UInt64) -> Void = { _ in }) {
        self.onPulse = onPulse
        self.onReset = onReset
        self.onOpenMotionStudio = onOpenMotionStudio
        self.onPhysicalKeyDown = onPhysicalKeyDown
        super.init()
    }

    /// 打开或重新聚焦试打窗口。窗口关闭后不会释放，下一次 show() 可以安全复用。
    func show() {
        let window = makeWindowIfNeeded()
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        focusEditor()
    }

    /// 由 AppDelegate 的连续确认模型驱动显示。窗口不自行累计，也不判断何时探头；
    /// “相邻确认不超过 2 秒”的停顿是否归零由同一套模型决定，避免界面与全局节奏各用一套时间。
    func updateStreak(_ count: Int, didPeek: Bool) {
        displayedStreak = paused ? 0 : max(0, min(count, 8))
        displayedPeek = didPeek
        renderStreakLabel()
    }

    /// 异步乐句头只接受当前可见、当前 key window 中且第一响应者正好是
    /// 试打 editor 的位置。此处不经过辅助功能，也不会把旧窗口坐标带到新焦点。
    func currentPhraseHeadCaretScreenPoint() -> CGPoint? {
        guard let window, let editor,
              window.isVisible,
              window.isKeyWindow,
              NSApp.keyWindow === window,
              window.firstResponder === editor,
              editor.window === window
        else {
            return nil
        }
        return editor.caretScreenPoint()
    }

    // 离屏测试与 show() 共用相同的视图、动作和窗口委托，可注入隔离的作品目录。
    func makeWindowIfNeeded(store: MotionThemeStore = .shared, bundle: Bundle = .main,
                            autosave: Bool = true) -> HeiziTryWindowHost {
        if let window { return window }
        let window = HeiziTryWindowHost(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 510),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "cute power"
        window.contentMinSize = TrialBoard.minimum
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.center()
        if autosave { window.setFrameAutosaveName("HeiziTryWindowFrame") }

        let editor = makeEditor()
        self.editor = editor
        self.window = window
        resources = bundle
        currentStore = store
        // 只显示本窗口刚确认的换肤记录，其他来源的编辑会让它失效。
        currentChanges = store.objectWillChange.sink { [weak self] _ in
            self?.canUndoSwitch = false
            DispatchQueue.main.async { [weak self] in self?.renderTheme() }
        }
        window.onClose = { [weak self] in self?.endTrial() }
        window.physicalKeyResponder = editor
        window.onQualifiedPhysicalKeyDown = { [weak self] eventID in
            guard let self, !self.paused else { return }
            self.onPhysicalKeyDown(eventID)
        }
        let board = TrialBoard(frame: window.contentLayoutRect, editor: editor,
                               studioTitle: "动效工作台", bundle: bundle)
        self.board = board
        window.contentView = board
        let actions: [(NSButton, Selector)] = [
            (board.clear, #selector(clearTrial)), (board.studio, #selector(openMotionStudio)),
            (board.library, #selector(openLibrary)), (board.pause, #selector(togglePause)),
            (board.demo, #selector(demo)), (board.access, #selector(requestAccess)),
            (board.apply, #selector(applyPreview)), (board.cancel, #selector(cancelPreview)),
            (board.undo, #selector(undoTheme))
        ]
        for (button, action) in actions {
            button.target = self
            button.action = action
        }
        for (index, button) in board.themes.enumerated() {
            button.tag = index
            button.target = self
            button.action = #selector(selectTheme(_:))
        }
        renderTheme()
        updateAvailability(paused: paused, authorized: authorized)

        editor.onCommittedInsertion = { [weak self] eventID in
            self?.handleCommittedInsertion(eventID: eventID)
        }
        editor.onCommittedBackspace = { [weak self] in
            self?.handleCommittedBackspace()
        }
        editor.onIntentionalBreak = { [weak self] in
            self?.requestReset()
        }
        editor.delegate = self

        window.initialFirstResponder = editor
        return window
    }

    private func makeEditor() -> HeiziTryTextView {
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let editor = HeiziTryTextView(
            frame: NSRect(x: 0, y: 0, width: 560, height: 320),
            textContainer: textContainer
        )
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.isEditable = true
        editor.isSelectable = true
        editor.drawsBackground = false
        editor.textColor = TrialPalette.ink
        editor.insertionPointColor = TrialPalette.accent
        editor.font = NSFont.systemFont(ofSize: 18)
        editor.textContainerInset = NSSize(width: 12, height: 12)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.minSize = NSSize(width: 0, height: 0)
        editor.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )

        // 自动替换和检查会改变用户的实际输入节奏，试打窗口保留系统输入法原貌即可。
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false

        editor.setAccessibilityLabel("中文试打区域")
        editor.setAccessibilityHelp("使用系统输入法输入，确认上屏后才会留下一次爪印。")
        return editor
    }

    private func focusEditor() {
        guard let window, let editor else { return }
        window.makeFirstResponder(editor)

        // 菜单栏 App 的窗口刚显示时，AppKit 偶尔会在本轮事件结束后才确定第一响应者。
        DispatchQueue.main.async { [weak window, weak editor] in
            guard let window, let editor,
                  window.isVisible,
                  window.firstResponder !== editor
            else { return }
            window.makeFirstResponder(editor)
        }
    }

    private func handleCommittedInsertion(eventID: UInt64?) {
        guard !isClearingEditor, !paused else { return }
        guard let editor, let point = editor.caretScreenPoint() else {
            requestReset()
            return
        }

        onPulse(point, false, eventID)
    }

    private func handleCommittedBackspace() {
        guard !isClearingEditor, !paused else { return }
        guard let editor, let point = editor.caretScreenPoint() else {
            requestReset()
            return
        }

        onPulse(point, true, nil)
    }

    /// 插入、删除和输入法自身引起的 selection 变化不经过这里。只有明确的
    /// 焦点、窗口、快捷键或光标导航变化才通知业务层重置。
    private func requestReset() {
        guard !isClearingEditor else { return }

        // 一次 Cmd-V 可能同时经过 keyDown 与 paste 两条路径，合并同一次事件里的重置。
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastResetUptime > 0.05 else { return }
        lastResetUptime = now

        updateStreak(0, didPeek: false)
        onReset()
    }

    private func renderStreakLabel() {
        board?.renderStreak(displayedStreak, peek: displayedPeek, paused: paused)
    }

    func updateAvailability(paused: Bool, authorized: Bool) {
        let changed = self.paused != paused
        self.paused = paused
        self.authorized = authorized
        if changed { updateStreak(0, didPeek: false) }
        guard let board else { return }
        board.pause.title = paused ? "恢复" : "暂停"
        board.demo.isEnabled = !paused
        board.scope.stringValue = paused ? "仍可编辑 · 正文不保存" : "试打无需授权 · 正文不保存"
        board.hint.stringValue = paused
            ? "动效已暂停，点右上角「恢复」即可继续试打。"
            : "一次选词算一次确认。间隔不超过 2 秒，连续确认 8 次，小猫就会探头。"
        board.access.title = authorized ? "辅助功能已授权" : "授权全局动效…"
        board.access.isEnabled = !authorized
        board.access.toolTip = "全局动效需要辅助功能权限，定位到光标后才会响应。"
        renderStreakLabel()
        renderTheme()
    }

    // 资源可能使用旧版编码。仅对参数匹配的候选走一次正式导入，缓存规范化后的内置数据。
    private func currentCard(in store: MotionThemeStore) -> Int? {
        guard store.loadWarning == nil else { return nil }
        if store.settings == MotionSettings(), store.image(for: .paw) == nil,
           store.image(for: .head) == nil { return 0 }
        for (offset, settings) in presetSettings.enumerated() where settings == store.settings {
            let index = offset + 1
            if normalizedPresets[index] == nil {
                let theme = BuiltInMotionTheme.allCases[offset]
                normalizedPresets[index] = try? MotionPresetPreviewSession(theme: theme, in: resources)
                    .store.themeData()
            }
            if let data = normalizedPresets[index], (try? store.themeData()) == data { return index }
        }
        return nil
    }

    // 图片可单独替换；设置一致时还要比较含图片的完整作品。应用瞬间再次核对实存。
    private func matchesCurrent(_ candidate: MotionThemeStore, in store: MotionThemeStore) throws -> Bool {
        guard candidate.settings == store.settings else { return false }
        return try candidate.themeData() == store.themeData()
    }

    private func updateUndoButton() {
        board?.undo.isHidden = preview != nil || !canUndoSwitch || onUndoTheme == nil
    }

    private func renderTheme() {
        guard let board, let currentStore else { return }
        let live = currentCard(in: currentStore)
        let inUse = preview.map { (try? matchesCurrent($0.session.store, in: currentStore)) == true } ?? false
        let selected = preview?.index ?? live
        for tile in board.themes { tile.chosen = tile.tag == selected }
        board.heading.stringValue = paused ? "动效已暂停" :
            (preview.map { "试用 · " + board.themes[$0.index].title } ?? "试试手感")
        board.cancel.isHidden = preview == nil
        board.apply.isHidden = preview == nil
        board.apply.title = inUse ? "使用中" : "应用主题"
        board.apply.isEnabled = !inUse && currentStore.loadWarning == nil && onApplyTheme != nil
        updateUndoButton()
        board.status.textColor = preview == nil ? TrialPalette.soft : TrialPalette.accent
        let status = live.map { "正在使用" + board.themes[$0].title } ?? "自定义主题"
        board.status.stringValue = (preview == nil || inUse ? "" : "仅在此预览 · ") + status
        board.status.toolTip = nil
        if currentStore.loadWarning != nil {
            showError("作品未能加载，请到动效工作台恢复", detail: currentStore.loadWarning)
        }
    }

    private func showError(_ message: String, detail: String?) {
        board?.status.textColor = TrialPalette.error
        board?.status.stringValue = message
        board?.status.toolTip = detail
    }

    private func resetSession() {
        lastResetUptime = -.greatestFiniteMagnitude
        requestReset()
    }

    @objc private func selectTheme(_ sender: TrialButton) {
        do {
            let session: MotionPresetPreviewSession
            if sender.tag == 0 {
                session = try MotionPresetPreviewSession(data: MotionThemeStore.originalThemeData())
            } else {
                session = try MotionPresetPreviewSession(
                    theme: BuiltInMotionTheme.allCases[sender.tag - 1], in: resources
                )
            }
            preview = (sender.tag, session)
            resetSession()
            renderTheme()
            demo()
        } catch {
            showError("无法预览「" + sender.title + "」，请检查内置资源", detail: error.localizedDescription)
        }
    }

    func cancelThemePreview() {
        guard preview != nil else { return }
        preview = nil
        resetSession()
        renderTheme()
    }

    @objc private func cancelPreview() {
        cancelThemePreview()
        focusEditor()
    }

    @objc private func applyPreview() {
        guard let preview, let currentStore, let onApplyTheme else { return }
        do {
            guard currentStore.loadWarning == nil,
                  try !matchesCurrent(preview.session.store, in: currentStore) else {
                renderTheme()
                return
            }
            let data = try preview.session.store.themeData()
            if preview.index != 0 { normalizedPresets[preview.index] = data }
            try onApplyTheme(data)
            canUndoSwitch = true
            self.preview = nil
            resetSession()
            renderTheme()
            demo()
        } catch {
            showError("应用失败，请到动效工作台检查当前作品", detail: error.localizedDescription)
        }
    }

    @objc private func undoTheme() {
        guard preview == nil, canUndoSwitch, let onUndoTheme else { return }
        do {
            try onUndoTheme()
            canUndoSwitch = false
            resetSession()
            renderTheme()
            demo()
        } catch {
            showError("未能撤销换主题，请在工作台查看历史", detail: error.localizedDescription)
        }
    }

    @objc private func demo() {
        focusEditor()
        guard !paused, let editor, let window else { return }
        let visible = window.convertToScreen(editor.convert(editor.visibleRect, to: nil))
        if let caret = editor.caretScreenPoint(), visible.contains(caret) {
            onDemo?(caret)
        } else {
            onDemo?(CGPoint(x: visible.midX, y: visible.midY))
        }
    }

    @objc private func togglePause() {
        onTogglePause?()
        focusEditor()
    }

    @objc private func requestAccess() {
        guard !authorized else { return }
        onRequestAccess?()
    }

    @objc private func openMotionStudio() {
        cancelThemePreview()
        onOpenMotionStudio()
    }

    @objc private func openLibrary() {
        cancelThemePreview()
        onOpenLibrary?()
    }

    @objc private func clearTrial() {
        isClearingEditor = true
        editor?.clearTrialContents()
        isClearingEditor = false
        resetSession()
        focusEditor()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        board?.needsDisplay = true
        renderTheme()
    }

    func windowDidResignKey(_ notification: Notification) {
        board?.needsDisplay = true
        editor?.discardMarkedText()
        requestReset()
    }

    func windowDidMiniaturize(_ notification: Notification) {
        requestReset()
    }

    private func endTrial() {
        isClearingEditor = true
        editor?.clearTrialContents()
        isClearingEditor = false
        preview = nil
        renderTheme()
        resetSession()
    }

    func textDidEndEditing(_ notification: Notification) {
        guard !isClearingEditor, editor?.hasMarkedText() == false else { return }
        requestReset()
    }
}

/// 直接接收系统输入法的文本视图。
///
/// `setMarkedText` 是候选中的临时组合，不触发回调。`insertText` 才代表最终确认；
/// 即使一次提交了多个汉字，这里也只触发一次。
final class HeiziTryTextView: NSTextView, HeiziTryPhysicalEventTracking {

    var onCommittedInsertion: ((UInt64?) -> Void)?
    var onCommittedBackspace: (() -> Void)?
    var onIntentionalBreak: (() -> Void)?

    private var suppressionDepth = 0
    private var physicalEventID: UInt64?
    private let maximumAutomaticInsertionLength = 32

    func beginPhysicalKeyEvent(_ id: UInt64) {
        physicalEventID = id
    }

    func endPhysicalKeyEvent(_ id: UInt64) {
        guard physicalEventID == id else { return }
        physicalEventID = nil
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let isSuppressed = suppressionDepth > 0
        let committedPhysicalEventID = physicalEventID
        physicalEventID = nil
        super.insertText(string, replacementRange: replacementRange)
        guard !isSuppressed else { return }

        let text = Self.plainText(from: string)
        guard Self.isMeaningfulInsertion(
            text,
            maximumLength: maximumAutomaticInsertionLength
        ) else {
            if !text.isEmpty {
                onIntentionalBreak?()
            }
            return
        }
        onCommittedInsertion?(committedPhysicalEventID)
    }

    override func setMarkedText(
        _ string: Any,
        selectedRange: NSRange,
        replacementRange: NSRange
    ) {
        // 这里刻意不发送反馈。委托给原生 NSTextView 后，拼音、候选、重选与
        // 光标位置都由系统输入法自行维护。
        super.setMarkedText(
            string,
            selectedRange: selectedRange,
            replacementRange: replacementRange
        )
    }

    override func deleteBackward(_ sender: Any?) {
        performDeletion(isBackspace: true) {
            super.deleteBackward(sender)
        }
    }

    override func deleteWordBackward(_ sender: Any?) {
        performDeletion(isBackspace: true) {
            super.deleteWordBackward(sender)
        }
    }

    override func deleteForward(_ sender: Any?) {
        performDeletion(isBackspace: false) {
            super.deleteForward(sender)
        }
    }

    override func paste(_ sender: Any?) {
        performSuppressedCommand {
            super.paste(sender)
        }
    }

    override func pasteAsPlainText(_ sender: Any?) {
        performSuppressedCommand {
            super.pasteAsPlainText(sender)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.isARepeat {
            // 长按仍由原生文本系统插入字符，但自动重复不能形成连续留爪或触发 reset。
            suppressionDepth += 1
            super.keyDown(with: event)
            suppressionDepth -= 1
            return
        }

        let wasComposing = hasMarkedText()
        let oldSelection = selectedRange()
        let oldLength = (string as NSString).length
        let commandModifiers = event.modifierFlags.intersection([.command, .control])
        let isUndoOrRedo = event.modifierFlags.contains(.command)
            && event.charactersIgnoringModifiers?.lowercased() == "z"

        if !wasComposing && !commandModifiers.isEmpty {
            onIntentionalBreak?()
        }

        if isUndoOrRedo {
            suppressionDepth += 1
            super.keyDown(with: event)
            suppressionDepth -= 1
            return
        }

        super.keyDown(with: event)

        guard !wasComposing, !hasMarkedText() else { return }
        let movedCaret = selectedRange() != oldSelection
        let changedText = (string as NSString).length != oldLength
        if Self.navigationKeyCodes.contains(event.keyCode) && (movedCaret || changedText) {
            onIntentionalBreak?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let wasComposing = hasMarkedText()
        let oldSelection = selectedRange()
        super.mouseDown(with: event)

        guard !wasComposing, !hasMarkedText(), selectedRange() != oldSelection else {
            return
        }
        onIntentionalBreak?()
    }

    @objc func undo(_ sender: Any?) {
        suppressionDepth += 1
        undoManager?.undo()
        suppressionDepth -= 1
        onIntentionalBreak?()
    }

    @objc func redo(_ sender: Any?) {
        suppressionDepth += 1
        undoManager?.redo()
        suppressionDepth -= 1
        onIntentionalBreak?()
    }

    /// Cocoa 全局屏幕坐标，原点在主屏左下角。位置拿不到时不返回猜测坐标；
    /// 调用方因而不会把一个错误位置交给动画层。
    func caretScreenPoint() -> CGPoint? {
        guard let window else { return nil }
        if let layoutManager, let textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }

        let selection = selectedRange()
        let textLength = (string as NSString).length
        let caret = min(max(selection.location, 0), textLength)
        if let rect = textInputCaretRect(at: caret),
           Self.isUsableCaretRect(rect) {
            return CGPoint(x: rect.minX, y: rect.midY)
        }

        guard let rect = layoutFallbackCaretRect(at: caret, in: window),
              Self.isUsableCaretRect(rect)
        else { return nil }
        return CGPoint(x: rect.minX, y: rect.midY)
    }

    func discardMarkedText() {
        guard hasMarkedText() else { return }
        suppressionDepth += 1
        inputContext?.discardMarkedText()
        suppressionDepth -= 1
    }

    func clearTrialContents() {
        suppressionDepth += 1
        defer { suppressionDepth -= 1 }
        physicalEventID = nil
        inputContext?.discardMarkedText()
        if hasMarkedText() { unmarkText() }
        // 先结束连续输入合并，再清除正文和试打窗口专属的 undo/redo 栈。
        // 即使用户已经删空正文，也可能仍有引用旧文本范围的删除记录。
        breakUndoCoalescing()
        string = ""
        setSelectedRange(NSRange(location: 0, length: 0))
        undoManager?.removeAllActions()
        scrollRangeToVisible(selectedRange())
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard textStorage?.length == 0, !hasMarkedText() else { return }
        let origin = textContainerOrigin
        let hint = "输入 nihao，按空格选出「你好」" as NSString
        hint.draw(at: CGPoint(x: origin.x + 9, y: origin.y + 2),
                  withAttributes: [.font: NSFont.systemFont(ofSize: 15),
                                   .foregroundColor: TrialPalette.soft])
    }

    private func textInputCaretRect(at characterIndex: Int) -> NSRect? {
        var actualRange = NSRange(location: 0, length: 0)
        return firstRect(
            forCharacterRange: NSRange(location: characterIndex, length: 0),
            actualRange: &actualRange
        )
    }

    /// `firstRect` 在行末或空文本中可能给出零高矩形。布局管理器回退既覆盖
    /// 普通行内插入点，也覆盖结尾换行后的 extra line fragment。
    private func layoutFallbackCaretRect(at characterIndex: Int, in window: NSWindow) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        layoutManager.ensureLayout(for: textContainer)

        let textLength = (string as NSString).length
        let lineRect: NSRect
        let caretX: CGFloat
        let needsExtraLine = textLength == 0
            || (characterIndex == textLength
                && (string.hasSuffix("\n") || string.hasSuffix("\r")))

        if needsExtraLine {
            let extraLineRect = layoutManager.extraLineFragmentUsedRect
            guard extraLineRect.height > 0 else { return nil }
            lineRect = extraLineRect
            caretX = extraLineRect.minX
        } else {
            let glyphCount = layoutManager.numberOfGlyphs
            guard glyphCount > 0 else { return nil }

            let glyphIndex: Int
            let glyphRect: NSRect
            if characterIndex < textLength {
                glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
                glyphRect = layoutManager.boundingRect(
                    forGlyphRange: NSRange(location: glyphIndex, length: 1),
                    in: textContainer
                )
                caretX = glyphRect.minX
            } else {
                glyphIndex = glyphCount - 1
                glyphRect = layoutManager.boundingRect(
                    forGlyphRange: NSRange(location: glyphIndex, length: 1),
                    in: textContainer
                )
                caretX = glyphRect.maxX
            }
            guard glyphRect.height > 0 else { return nil }
            lineRect = glyphRect
        }

        let origin = textContainerOrigin
        let viewRect = NSRect(
            x: origin.x + caretX,
            y: origin.y + lineRect.minY,
            width: 0,
            height: lineRect.height
        )
        return window.convertToScreen(convert(viewRect, to: nil))
    }

    private static func isUsableCaretRect(_ rect: NSRect) -> Bool {
        rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.width.isFinite
            && rect.height.isFinite
            && rect.width >= 0
            && rect.height > 0
    }

    private func performDeletion(isBackspace: Bool, _ deletion: () -> Void) {
        let wasSuppressed = suppressionDepth > 0
        let wasComposing = hasMarkedText()
        let oldLength = (string as NSString).length
        deletion()
        guard !wasSuppressed, !wasComposing, !hasMarkedText() else { return }

        let newLength = (string as NSString).length
        guard newLength < oldLength else { return }
        if isBackspace {
            onCommittedBackspace?()
        } else {
            onIntentionalBreak?()
        }
    }

    private func performSuppressedCommand(_ command: () -> Void) {
        suppressionDepth += 1
        command()
        suppressionDepth -= 1
        onIntentionalBreak?()
    }

    private static func plainText(from value: Any) -> String {
        if let string = value as? String {
            return string
        }
        if let attributed = value as? NSAttributedString {
            return attributed.string
        }
        return ""
    }

    private static func isMeaningfulInsertion(_ text: String, maximumLength: Int) -> Bool {
        guard !text.isEmpty, text.count <= maximumLength else { return false }
        guard text.rangeOfCharacter(from: .newlines) == nil else { return false }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static let navigationKeyCodes: Set<UInt16> = [
        48,   // Tab
        53,   // Esc
        115,  // Home
        116,  // Page Up
        119,  // End
        121,  // Page Down
        123,  // ←
        124,  // →
        125,  // ↓
        126,  // ↑
    ]
}
