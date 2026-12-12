import AppKit
import Combine

/// 只使用临时目录、离屏窗口和合成文本。可选截图仅在正文为空时生成。
func testTrialWindow() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fixtures = root.appendingPathComponent("Trial.bundle")
    let resources = fixtures.appendingPathComponent("Contents/Resources")
    try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for path in ["BuiltInThemes", "BuiltInAssets"] {
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "../Resources/" + path),
                                         to: resources.appendingPathComponent(path))
    }
    let info = ["CFBundleIdentifier": "local.cute-power.trial-tests",
                "CFBundleName": "Trial", "CFBundlePackageType": "BNDL", "CFBundleVersion": "1"]
    try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        .write(to: fixtures.appendingPathComponent("Contents/Info.plist"))
    guard let bundle = Bundle(url: fixtures) else { fatalError("无法打开试打素材") }
    let live = MotionThemeStore(directory: root.appendingPathComponent("live"))
    try testTrialDuplicateTheme(directory: root.appendingPathComponent("duplicate"), bundle: bundle)
    testTrialResize(store: live, bundle: bundle)
    let original = try live.themeData()
    var pulses: [Bool] = []
    var notes: [UInt64] = []
    var demos: [CGPoint] = []
    var resets = 0, studio = 0, library = 0, access = 0
    var paused = false, reject = false
    let trial = HeiziTryWindow(onPulse: { _, deleted, _ in pulses.append(deleted) },
                               onReset: { resets += 1 }, onOpenMotionStudio: { studio += 1 },
                               onPhysicalKeyDown: { notes.append($0) })
    trial.onDemo = { demos.append($0) }
    trial.onOpenLibrary = { library += 1 }
    trial.onRequestAccess = { access += 1 }
    trial.onTogglePause = { [weak trial] in
        paused.toggle()
        trial?.updateAvailability(paused: paused, authorized: false)
    }
    trial.onApplyTheme = { [weak trial] data in
        if reject { throw MotionThemeError.invalidTheme }
        try live.importTheme(data: data)
        trial?.cancelThemePreview()
    }
    trial.onUndoTheme = { try live.restorePreviousTheme() }

    func host() -> HeiziTryWindowHost {
        trial.makeWindowIfNeeded(store: live, bundle: bundle, autosave: false)
    }
    let window = host()
    guard let board = window.contentView as? TrialBoard,
          let editor = window.physicalKeyResponder as? HeiziTryTextView else {
        fatalError("未装配真实试打窗口")
    }
    window.layoutIfNeeded()
    window.makeKey()
    expect(window.makeFirstResponder(editor) && !window.isVisible, "真实试打窗口离屏聚焦")
    guard let manager = editor.undoManager else { fatalError("试打没有撤销管理器") }
    let insertion = NSRange(location: NSNotFound, length: 0)

    func layout(_ name: String, size: NSSize, dark: Bool = false) throws {
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.setContentSize(size)
        window.layoutIfNeeded()
        board.layoutSubtreeIfNeeded()
        let views = board.subviews.filter { !$0.isHidden }
        expect(board.bounds.size == size && editor.visibleRect.height >= 55 &&
               editor.visibleRect.width >= 400, name + " 可编辑区域")
        for (index, view) in views.enumerated() {
            guard board.bounds.contains(view.frame), !view.frame.isEmpty,
                  !views.dropFirst(index + 1).contains(where: { $0.frame.intersects(view.frame) })
            else { fatalError(name + " 控件重叠或越界：\(view)") }
            if let field = view as? NSTextField {
                guard field.intrinsicContentSize.width <= field.frame.width + 1 else {
                    fatalError(name + " 标签截断：\(field.stringValue) \(field.intrinsicContentSize) \(field.frame)")
                }
            }
        }
        expect(board.themes.count == 4 && board.themes.allSatisfy { $0.frame.width >= 100 },
               name + " 四张主题卡片无重叠，文字完整")
        if let dir = ProcessInfo.processInfo.environment["TRIAL_SCREENSHOT_DIR"] {
            precondition(editor.string.isEmpty && !editor.hasMarkedText())
            guard let bitmap = board.bitmapImageRepForCachingDisplay(in: board.bounds) else {
                fatalError("离屏位图创建失败")
            }
            board.cacheDisplay(in: board.bounds, to: bitmap)
            let destination = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
            guard let data = bitmap.representation(using: .png, properties: [:]) else {
                fatalError("PNG 写入失败")
            }
            try data.write(to: destination)
        }
    }

    try layout("trial-light", size: NSSize(width: 620, height: 510))
    trial.updateStreak(5, didPeek: false)
    let priorResets = resets
    board.demo.performClick(nil)
    expect(demos.count == 1 && demos[0].x.isFinite && demos[0].y.isFinite &&
           pulses.isEmpty && notes.isEmpty && resets == priorResets &&
           board.count.stringValue.contains("5 / 8"), "单次演示不计数、不清连击、不弹琴")
    trial.updateStreak(8, didPeek: true)
    try layout("trial-small", size: window.contentMinSize)
    expect(board.hint.stringValue.contains("2 秒") && board.count.stringValue.contains("8 / 8"),
           "连击达成与两秒规则可见")
    board.access.performClick(nil)
    trial.updateAvailability(paused: false, authorized: true)
    expect(access == 1 && !board.access.isEnabled, "未授权可主动进入，已授权不重复申请")
    board.themes[3].performClick(nil)
    trial.updateStreak(4, didPeek: false)
    try layout("trial-dark", size: window.contentMinSize, dark: true)
    board.pause.performClick(nil)
    let beforePause = demos.count
    board.demo.performClick(nil)
    expect(paused && !board.demo.isEnabled && demos.count == beforePause &&
           board.pause.title == "恢复", "暂停显示原地恢复并禁用演示")
    try layout("trial-paused", size: NSSize(width: 620, height: 510), dark: true)
    let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 420.75,
                               windowNumber: window.windowNumber, context: nil, characters: "猫",
                               charactersIgnoringModifiers: "猫", isARepeat: false, keyCode: 0)!
    window.sendEvent(key)
    expect(editor.string == "猫" && pulses.isEmpty && notes.isEmpty, "暂停允许真实编辑，动效和钢琴静音")
    board.pause.performClick(nil)
    window.sendEvent(key)
    expect(editor.string == "猫猫" && pulses == [false] && notes == [key.timestamp.bitPattern] &&
           trial.previewStore != nil, "原地恢复保留预览，按键产生真实上屏和钢琴事件")
    board.cancel.performClick(nil)
    expect(editor.string == "猫猫" && trial.previewStore == nil, "取消预览保留正文")

    func verifyClear(_ operation: String) {
        expect(editor.string.isEmpty && !editor.hasMarkedText() &&
               editor.selectedRange() == NSRange(location: 0, length: 0) &&
               !manager.canUndo && !manager.canRedo, operation + " 清除正文、组合态、选区和双向历史")
        editor.undo(nil)
        editor.redo(nil)
        expect(editor.string.isEmpty, operation + " 撤销重做不恢复旧正文")
        editor.insertText("新🐾", replacementRange: insertion)
        expect(manager.canUndo && editor.string == "新🐾", operation + " 新输入有独立历史")
        let count = pulses.count
        editor.undo(nil)
        expect(editor.string.isEmpty && manager.canRedo && !manager.canUndo, operation + " 新输入可撤销")
        editor.redo(nil)
        expect(editor.string == "新🐾" && pulses.count == count, operation + " 新输入可重做且不产生动效")
    }
    expect(manager.canUndo, "重置前确有可撤销输入")
    board.clear.performClick(nil)
    verifyClear("重新试打")
    editor.selectAll(nil)
    editor.deleteBackward(nil)
    expect(editor.string.isEmpty && manager.canUndo && pulses.last == true, "删空后仍有删除历史")
    board.clear.performClick(nil)
    verifyClear("删除后重新试打")
    editor.undo(nil)
    expect(manager.canRedo, "清空前确有重做记录")
    board.clear.performClick(nil)
    verifyClear("有 redo 时重新试打")
    editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0),
                         replacementRange: insertion)
    board.clear.performClick(nil)
    verifyClear("组合态重新试打")

    let beforeComposition = pulses.count
    editor.setMarkedText("zhong", selectedRange: NSRange(location: 5, length: 0),
                         replacementRange: insertion)
    expect(editor.hasMarkedText() && pulses.count == beforeComposition, "正式窗口组合态不计数")
    editor.insertText("中文", replacementRange: insertion)
    expect(editor.string == "新🐾中文" && pulses.count == beforeComposition + 1,
           "正式窗口中文多字选词计一次")
    for (index, tile) in board.themes.enumerated() {
        let oldDemos = demos.count
        tile.performClick(nil)
        guard let local = trial.previewStore else { fatalError("无预览") }
        let oracle = MotionThemeStore(directory: root.appendingPathComponent("expected-\(index)"))
        if index > 0 { try oracle.importTheme(from: BuiltInMotionTheme.allCases[index - 1].url(in: bundle)) }
        let actual = try local.themeData()
        let expected = try oracle.themeData()
        let persisted = try live.themeData()
        expect(local !== live && actual == expected && persisted == original &&
               !live.canRestorePreviousTheme && demos.count == oldDemos + 1 &&
               board.themes.filter(\.chosen) == [tile], tile.title + " 独立预览，不写当前作品与快照")
    }
    let released = { [weak store = trial.previewStore] in store == nil }
    trial.cancelThemePreview()
    expect(released() && !board.themes[3].chosen, "外部取消释放预览并恢复当前选中项")
    board.themes[2].performClick(nil)
    let applying = try trial.previewStore?.themeData()
    reject = true
    board.apply.performClick(nil)
    expect(trial.previewStore != nil && board.status.stringValue.contains("失败") &&
           !live.canRestorePreviousTheme, "应用失败保留预览，允许重试")
    reject = false
    board.apply.performClick(nil)
    let applied = try live.themeData()
    expect(applied == applying && !board.undo.isHidden && trial.previewStore == nil &&
           editor.string == "新🐾中文", "应用预览的同一份主题且保留正文")
    board.undo.performClick(nil)
    let restored = try live.themeData()
    expect(restored == original && board.undo.isHidden && editor.string == "新🐾中文",
           "撤销换肤只还原作品，不撤销文本")
    board.themes[1].performClick(nil)
    board.apply.performClick(nil)
    let first = try live.themeData()
    board.themes[0].performClick(nil)
    board.apply.performClick(nil)
    let switched = try live.themeData()
    expect(switched == original && board.themes[0].chosen, "原版可以直接应用")
    board.undo.performClick(nil)
    let previous = try live.themeData()
    expect(first == previous && board.themes[1].chosen && board.undo.isHidden,
           "连续换肤撤销恢复上一次作品和选中项")
    board.themes[3].performClick(nil)
    board.apply.performClick(nil)
    var outside = live.settings
    outside.pawSize = 27
    try live.update(outside)
    trial.updateAvailability(paused: false, authorized: false)
    board.undo.performClick(nil)
    expect(board.undo.isHidden && live.settings == outside, "外部编辑后不允许试打撤销覆盖工作台")
    board.themes[1].performClick(nil)
    board.library.performClick(nil)
    expect(library == 1 && trial.previewStore == nil, "我的主题入口取消临时预览")
    board.themes[3].performClick(nil)
    board.studio.performClick(nil)
    expect(studio == 1 && trial.previewStore == nil, "动效工作台入口取消临时预览")

    board.themes[2].performClick(nil)
    window.performClose(nil)
    expect(host() === window && trial.previewStore == nil, "真实关窗后复用同一窗口并释放预览")
    window.makeKey()
    window.makeFirstResponder(editor)
    verifyClear("关窗重用")
    editor.undo(nil)
    expect(manager.canRedo, "关窗前确有重做记录")
    let beforeSecondClose = resets
    window.close()
    expect(resets > beforeSecondClose, "复用后再次关窗仍重置")
    window.makeFirstResponder(editor)
    verifyClear("有 redo 时关窗重用")
    board.clear.performClick(nil)
    board.themes[2].performClick(nil)
    board.apply.performClick(nil)
    board.themes[2].performClick(nil)
    expect(board.apply.title == "使用中" && !board.apply.isEnabled, "重用窗口同样阻止重复应用星屑")
    try layout("trial-in-use", size: window.contentMinSize, dark: true)
    window.close()
}

private func testTrialResize(store: MotionThemeStore, bundle: Bundle) {
    let trial = HeiziTryWindow(onPulse: { _, _, _ in }, onReset: {}, onOpenMotionStudio: {})
    let window = trial.makeWindowIfNeeded(store: store, bundle: bundle, autosave: false)
    defer { window.close() }
    guard let board = window.contentView as? TrialBoard,
          let editor = window.physicalKeyResponder as? HeiziTryTextView,
          let manager = editor.layoutManager, let container = editor.textContainer else {
        fatalError("试打编辑器未装配")
    }
    let normal = NSSize(width: 620, height: 510)
    let insert = NSRange(location: NSNotFound, length: 0)
    func resize(_ size: NSSize) {
        window.setContentSize(size)
        window.layoutIfNeeded()
        board.layoutSubtreeIfNeeded()
        if let bitmap = board.bitmapImageRepForCachingDisplay(in: board.bounds) {
            board.cacheDisplay(in: board.bounds, to: bitmap)
        }
    }
    func checkLine(_ name: String) {
        manager.ensureLayout(for: container)
        let index = min(editor.selectedRange().location, editor.string.utf16.count - 1)
        let glyph = manager.glyphIndexForCharacter(at: index)
        let origin = editor.textContainerOrigin
        let line = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            .offsetBy(dx: origin.x, dy: origin.y)
        let rect = editor.firstRect(forCharacterRange: editor.selectedRange(), actualRange: nil)
        let caret = editor.convert(window.convertFromScreen(rect), from: nil)
        let visible = editor.visibleRect
        print("\(name) visible=\(visible) line=\(line) caret=\(caret) frame=\(editor.frame)")
        expect(visible.contains(line) && line.height > 0 && caret.height > 0 &&
               caret.minY >= visible.minY && caret.maxY <= visible.maxY &&
               caret.minX >= visible.minX && caret.minX <= visible.maxX,
               name + " 整行和插入点均可见")
        expect(editor.caretScreenPoint() == CGPoint(x: rect.minX, y: rect.midY),
               name + " 动效坐标与原生插入点一致")
    }

    resize(normal)
    window.makeFirstResponder(editor)
    let sentence = "每一次敲击，都留下一枚小爪印。"
    for character in sentence {
        editor.insertText(String(character), replacementRange: insert)
    }
    board.themes[2].performClick(nil)
    expect(trial.previewStore != nil && board.themes[2].chosen, "缩放前已试用星屑")
    resize(TrialBoard.minimum)
    checkLine("星屑缩至最小")
    resize(normal)
    trial.updateAvailability(paused: true, authorized: false)
    resize(TrialBoard.minimum)
    checkLine("暂停缩至最小")
    expect(editor.bounds.height <= editor.visibleRect.height + 1, "单行缩放后没有残留的可滚动空白")
    trial.updateAvailability(paused: false, authorized: false)
    resize(normal)
    editor.insertText(String(repeating: sentence, count: 36), replacementRange: insert)
    editor.scrollRangeToVisible(editor.selectedRange())
    checkLine("长文末尾")
    resize(TrialBoard.minimum)
    checkLine("长文缩至最小")
    resize(normal)
    checkLine("长文放大")
    editor.scroll(.zero)
    let scrolled = editor.visibleRect
    board.needsLayout = true
    board.layoutSubtreeIfNeeded()
    expect(scrolled.minY == 0 && editor.visibleRect == scrolled, "同尺寸布局保留手动滚动位置")
    resize(TrialBoard.minimum)
    expect(editor.visibleRect.minY == 0, "阅读开头时缩小不会跳回文末")
    resize(normal)
    let middle = NSRange(location: 247, length: 0)
    editor.setSelectedRange(middle)
    editor.scrollRangeToVisible(middle)
    checkLine("长文中部")
    for size in [NSSize(width: 560, height: 458), TrialBoard.minimum, normal] {
        resize(size)
        expect(editor.selectedRange() == middle, "连续缩放不改变插入位置")
        checkLine("长文中部连续缩放")
    }
}

private func testTrialDuplicateTheme(directory: URL, bundle: Bundle) throws {
    let live = MotionThemeStore(directory: directory)
    let trial = HeiziTryWindow(onPulse: { _, _, _ in }, onReset: {}, onOpenMotionStudio: {})
    var writes = 0, demos = 0
    var previous: Data?
    trial.onDemo = { _ in demos += 1 }
    trial.onApplyTheme = { data in
        writes += 1
        previous = try live.themeData()
        try live.importTheme(data: data)
    }
    trial.onUndoTheme = {
        guard let previous else { fatalError("缺少上一次切换") }
        try live.importTheme(data: previous, recordPrevious: false)
    }
    let window = trial.makeWindowIfNeeded(store: live, bundle: bundle, autosave: false)
    defer { window.close() }
    window.layoutIfNeeded()
    guard let board = window.contentView as? TrialBoard, let action = board.apply.action else {
        fatalError("未装配换肤操作")
    }
    let original = try live.themeData()
    board.themes[2].performClick(nil)
    board.apply.performClick(nil)
    let stardust = try live.themeData()
    expect(writes == 1 && stardust != original && !board.undo.isHidden, "首次应用星屑保留快速撤销")
    let before = demos
    board.themes[2].performClick(nil)
    board.demo.performClick(nil)
    expect(demos == before + 2 && trial.previewStore != nil, "重复选择仍可预览和演示")
    board.apply.performClick(nil)
    expect(writes == 1 && !board.apply.isEnabled && board.apply.title == "使用中",
           "重复应用星屑不调用换肤委托")
    _ = NSApp.sendAction(action, to: trial, from: board.apply)
    expect(writes == 1 && trial.previewStore != nil, "绕过按钮直接发动作也不会重复写入")
    board.cancel.performClick(nil)
    expect(!board.undo.isHidden && board.themes[2].chosen, "取消同款预览仍可撤销上一次有效换肤")
    board.undo.performClick(nil)
    let undone = try live.themeData()
    expect(undone == original, "快速撤销星屑恢复原版")
    let reopened = MotionThemeStore(directory: directory)
    try reopened.restorePreviousTheme()
    let persisted = try reopened.themeData()
    expect(persisted == original, "重开存储后旧快照也能恢复原版")

    let other = HeiziTryWindow(onPulse: { _, _, _ in }, onReset: {}, onOpenMotionStudio: {})
    other.onApplyTheme = { data in try reopened.importTheme(data: data) }
    try reopened.importTheme(data: stardust)
    let reopenedWindow = other.makeWindowIfNeeded(store: reopened, bundle: bundle, autosave: false)
    defer { reopenedWindow.close() }
    guard let cards = reopenedWindow.contentView as? TrialBoard else { fatalError("试打重开失败") }
    expect(cards.themes[2].chosen && cards.undo.isHidden, "新窗口识别实存星屑，不虚构撤销资格")
    for (offset, theme) in BuiltInMotionTheme.allCases.enumerated() {
        try reopened.importTheme(from: theme.url(in: bundle))
        other.updateAvailability(paused: false, authorized: false)
        let tile = cards.themes[offset + 1]
        expect(cards.themes.filter(\.chosen) == [tile], "外部切换后正确选中" + tile.title)
        tile.performClick(nil)
        expect(!cards.apply.isEnabled, tile.title + " 已使用时禁用重复应用")
        cards.cancel.performClick(nil)
    }
    try reopened.importTheme(data: stardust)
    let settings = reopened.settings
    try reopened.replaceImage(for: .paw, with: BuiltInMotionAsset.rosePaw.url(in: bundle))
    other.updateAvailability(paused: false, authorized: false)
    expect(settings == reopened.settings && !cards.themes.contains(where: \.chosen) &&
           cards.status.stringValue.contains("自定义"), "仅替换图片也能识别为自定义作品")
    cards.themes[2].performClick(nil)
    expect(cards.apply.isEnabled && cards.apply.title == "应用主题", "同参数不同素材允许恢复内置主题")
    cards.apply.performClick(nil)
    let recovered = try reopened.themeData()
    expect(recovered == stardust, "恢复内置素材正确写入")
    try reopened.importTheme(data: original)
    cards.themes[0].performClick(nil)
    expect(!cards.apply.isEnabled && cards.apply.title == "使用中", "原版同样避免重复应用")
    cards.cancel.performClick(nil)
    cards.themes[2].performClick(nil)
    cards.apply.performClick(nil)
    other.onUndoTheme = {}
    // AppDelegate 在 store.objectWillChange 内同步撤销资格，此时旧参数还没换成新值。
    let invalidation = reopened.objectWillChange.sink { [weak other] _ in other?.onUndoTheme = nil }
    try reopened.importTheme(data: original)
    invalidation.cancel()
    let afterSwitch = try reopened.themeData()
    expect(afterSwitch == original && cards.undo.isHidden, "同步撤销资格变化不缓存切换中的旧参数")
}
