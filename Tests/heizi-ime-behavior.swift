//
//  heizi-ime-behavior.swift
//  cute-power —— 本地 IME 行为验证
//
//  这些用例通过 NSTextView 的 NSTextInputClient 入口发送合成 marked text，
//  验证提交边界，不冒充真实输入法端到端测试。
//

import AppKit
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ description: String) {
    if !condition() {
        fputs("失败：\(description)\n", stderr)
        exit(1)
    }
    print("通过：\(description)")
}

let textStorage = NSTextStorage()
let layoutManager = NSLayoutManager()
textStorage.addLayoutManager(layoutManager)

let textContainer = NSTextContainer(
    containerSize: NSSize(width: 500, height: CGFloat.greatestFiniteMagnitude)
)
textContainer.widthTracksTextView = true
layoutManager.addTextContainer(textContainer)

let editor = HeiziTryTextView(
    frame: NSRect(x: 0, y: 0, width: 500, height: 300),
    textContainer: textContainer
)
editor.isRichText = false
editor.allowsUndo = true
editor.font = NSFont.systemFont(ofSize: 18)

var insertions = 0
var backspaces = 0
var intentionalBreaks = 0

editor.onCommittedInsertion = {
    insertions += 1
}
editor.onCommittedBackspace = {
    backspaces += 1
}
editor.onIntentionalBreak = {
    intentionalBreaks += 1
}

let notFound = NSRange(location: NSNotFound, length: 0)

editor.setMarkedText(
    "zhong",
    selectedRange: NSRange(location: 5, length: 0),
    replacementRange: notFound
)
expect(editor.hasMarkedText(), "拼音 marked text 会进入系统组合态")
expect(insertions == 0, "marked text 更新不触发上屏回调")

editor.setMarkedText(
    "中",
    selectedRange: NSRange(location: 1, length: 0),
    replacementRange: notFound
)
expect(editor.hasMarkedText(), "候选变化仍保持组合态")
expect(insertions == 0, "候选更新不触发上屏回调")

editor.insertText("中文", replacementRange: notFound)
expect(!editor.hasMarkedText(), "最终 insertText 结束组合态")
expect(editor.string == "中文", "原生文本视图保留最终提交内容")
expect(insertions == 1, "一次多字中文提交只计一次")

editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
editor.deleteBackward(nil)
expect(editor.string == "中", "退格确实删除已上屏字符")
expect(backspaces == 1, "真实退格删除触发一次轻反馈")

editor.clearTrialContents()
editor.setSelectedRange(NSRange(location: 0, length: 0))
editor.deleteBackward(nil)
expect(backspaces == 1, "文首空退格不触发反馈")

editor.setMarkedText(
    "nihao",
    selectedRange: NSRange(location: 5, length: 0),
    replacementRange: notFound
)
editor.deleteBackward(nil)
expect(backspaces == 1, "组合态退格不冒充已上屏字符删除")
editor.clearTrialContents()

let insertionsBeforeBulk = insertions
let breaksBeforeBulk = intentionalBreaks
editor.insertText(String(repeating: "猫", count: 33), replacementRange: notFound)
expect(insertions == insertionsBeforeBulk, "超长插入不触发留爪")
expect(intentionalBreaks == breaksBeforeBulk + 1, "超长插入会中断连续节奏")
editor.clearTrialContents()

let insertionsBeforeUndo = insertions
editor.insertText("猫", replacementRange: notFound)
expect(insertions == insertionsBeforeUndo + 1, "单字提交正常计数")
editor.undo(nil)
expect(insertions == insertionsBeforeUndo + 1, "撤销不会制造新的留爪")

// 真实 AppKit 视图层级，只在离屏布局后查询 first rect，不显示窗口。
let application = NSApplication.shared
_ = application

let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
    styleMask: [.titled, .resizable],
    backing: .buffered,
    defer: false
)
window.isReleasedWhenClosed = false
guard let contentView = window.contentView else {
    fputs("失败：测试窗口没有内容视图\n", stderr)
    exit(1)
}

let scrollView = NSScrollView(frame: contentView.bounds)
scrollView.hasVerticalScroller = true
scrollView.autoresizingMask = [.width, .height]

let windowStorage = NSTextStorage()
let windowLayoutManager = NSLayoutManager()
windowStorage.addLayoutManager(windowLayoutManager)
let windowContainer = NSTextContainer(
    containerSize: NSSize(width: 620, height: CGFloat.greatestFiniteMagnitude)
)
windowContainer.widthTracksTextView = true
windowLayoutManager.addTextContainer(windowContainer)

let windowEditor = HeiziTryTextView(
    frame: NSRect(x: 0, y: 0, width: 600, height: 380),
    textContainer: windowContainer
)
windowEditor.isRichText = false
windowEditor.font = NSFont.systemFont(ofSize: 18)
windowEditor.isVerticallyResizable = true
windowEditor.isHorizontallyResizable = false
windowEditor.autoresizingMask = [.width]
windowEditor.textContainerInset = NSSize(width: 12, height: 12)
scrollView.documentView = windowEditor
contentView.addSubview(scrollView)
window.layoutIfNeeded()
windowEditor.layoutSubtreeIfNeeded()
window.makeKey()
let acceptedFirstResponder = window.makeFirstResponder(windowEditor)

expect(windowEditor.frame.width > 0, "真实窗口中的 editor 具有非零宽度")
expect(windowEditor.frame.height > 0, "真实窗口中的 editor 具有非零高度")
expect(acceptedFirstResponder, "真实隐藏窗口中的 editor 成为 first responder")

windowEditor.string = "真实窗口"
windowEditor.setSelectedRange(
    NSRange(location: (windowEditor.string as NSString).length, length: 0)
)
if let layoutManager = windowEditor.layoutManager,
   let textContainer = windowEditor.textContainer {
    layoutManager.ensureLayout(for: textContainer)
}

var actualCaretRange = NSRange(location: 0, length: 0)
let nativeCaretRect = windowEditor.firstRect(
    forCharacterRange: windowEditor.selectedRange(),
    actualRange: &actualCaretRange
)
print("真实窗口 first rect：\(nativeCaretRect)")
expect(nativeCaretRect.height > 0, "真实窗口行末插入点具有可用的行高")

guard let caretPoint = windowEditor.caretScreenPoint() else {
    fputs("失败：真实窗口行末插入点无法转换到屏幕坐标\n", stderr)
    exit(1)
}
expect(caretPoint.x.isFinite && caretPoint.y.isFinite, "真实窗口 caret 屏幕坐标有限")

windowEditor.clearTrialContents()
windowEditor.setSelectedRange(NSRange(location: 0, length: 0))
guard let emptyCaretPoint = windowEditor.caretScreenPoint() else {
    fputs("失败：真实窗口空文本插入点无法转换到屏幕坐标\n", stderr)
    exit(1)
}
expect(
    emptyCaretPoint.x.isFinite && emptyCaretPoint.y.isFinite,
    "真实窗口空文本 caret 屏幕坐标有限"
)

var windowInsertions = 0
var windowBackspaces = 0
windowEditor.onCommittedInsertion = {
    windowInsertions += 1
}
windowEditor.onCommittedBackspace = {
    windowBackspaces += 1
}

guard let normalKeyEvent = NSEvent.keyEvent(
    with: .keyDown,
    location: .zero,
    modifierFlags: [],
    timestamp: ProcessInfo.processInfo.systemUptime,
    windowNumber: window.windowNumber,
    context: nil,
    characters: "猫",
    charactersIgnoringModifiers: "猫",
    isARepeat: false,
    keyCode: 0
) else {
    fputs("失败：无法创建真实窗口普通按键事件\n", stderr)
    exit(1)
}
windowEditor.keyDown(with: normalKeyEvent)
expect(windowEditor.string == "猫", "普通按键保持原生直接输入")
expect(windowInsertions == 1, "普通按键触发一次上屏回调")

guard let repeatedKeyEvent = NSEvent.keyEvent(
    with: .keyDown,
    location: .zero,
    modifierFlags: [],
    timestamp: ProcessInfo.processInfo.systemUptime,
    windowNumber: window.windowNumber,
    context: nil,
    characters: "咪",
    charactersIgnoringModifiers: "咪",
    isARepeat: true,
    keyCode: 0
) else {
    fputs("失败：无法创建真实窗口自动重复事件\n", stderr)
    exit(1)
}
windowEditor.keyDown(with: repeatedKeyEvent)
expect(windowEditor.string == "猫咪", "自动重复按键仍保持原生字符编辑")
expect(windowInsertions == 1, "自动重复按键不触发新的上屏回调")
expect(windowBackspaces == 0, "自动重复按键不制造退格反馈")
window.close()

print("本地 IME 合成行为验证全部通过。")
