//
//  AccessibilityCaret.swift
//  Power Mode —— 用无障碍（AX）通道定位文本插入点
//
//  各 App 暴露插入点的程度差别很大，按命中率从高到低逐层尝试：
//    1. 系统级焦点元素（原生 AppKit 文本框：备忘录 / TextEdit / iTerm2）
//    2. 前台 App 自己的焦点元素（少数 App 系统级查不到、App 级查得到，如微信）
//    3. 鼠标位置的命中测试（AX 焦点与实际输入焦点不一致时的兜底）
//    4. 从焦点窗口往下爬树，找标了 AXFocused 的文本框（焦点上报坏掉的 App）
//    5. 该文本框自身的矩形左端近似（连插入点都拿不到的 Chromium 输入框）
//  全都失败才退回鼠标位置。
//
//  每个文本框内部又按 插入点边界 → 文本标记 → 相邻字符区间 的顺序试。
//  调用入口是 resolveCaret()，返回 CaretResolution（坐标 + 命中层级 + 诊断轨迹）。
//

import AppKit
import ApplicationServices

/// AX 消息超时。全局按键回调跑在主线程，这里卡住会连带特效掉帧，所以给一个短超时。
let axMessagingTimeout: Float = 0.5

/// 爬树时用的超时：节点多，必须更短，否则一个不响应的子节点就能拖垮整次取点
let axCrawlTimeout: Float = 0.1

/// 爬树的节点预算与总耗时上限，双保险防止主线程被拖住
let axCrawlBudget = 120
let axCrawlDeadline: TimeInterval = 0.3

/// 每个进程最多尝试开几次无障碍树。切回该 App 时计数会被重置。
let maxEnhancedUIAttempts = 10

/// 主屏高度，全局坐标换算的基准（AX 以主屏左上角为原点，Cocoa 以主屏左下角为原点）
var primaryScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

/// AX 屏幕坐标（y 向下）→ Cocoa 全局坐标（y 向上）
func cocoaPoint(fromAXScreen point: CGPoint) -> CGPoint {
    CGPoint(x: point.x, y: primaryScreenHeight - point.y)
}

/// Cocoa 全局坐标 → AX 屏幕坐标
func axPoint(fromCocoaScreen point: CGPoint) -> CGPoint {
    CGPoint(x: point.x, y: primaryScreenHeight - point.y)
}

func axRectValue(_ ref: CFTypeRef?) -> CGRect? {
    guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
    let value = ref as! AXValue
    guard AXValueGetType(value) == .cgRect else { return nil }
    var rect = CGRect.zero
    guard AXValueGetValue(value, .cgRect, &rect) else { return nil }
    return rect
}

func axRangeValue(_ ref: CFTypeRef?) -> CFRange? {
    guard let ref, CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
    let value = ref as! AXValue
    guard AXValueGetType(value) == .cfRange else { return nil }
    var range = CFRange()
    guard AXValueGetValue(value, .cfRange, &range) else { return nil }
    return range
}

/// 探测候选区间。零宽区间（插入点）很多 App 取不到边界矩形，退化成相邻字符的区间。
/// 返回 (区间, 是否取该区间右边界当作插入点)。
func caretProbeRanges(_ caret: CFRange) -> [(range: CFRange, useTrailingEdge: Bool)] {
    if caret.length > 0 { return [(caret, true)] }  // 有选区时插入点在选区右端
    var result: [(range: CFRange, useTrailingEdge: Bool)] = [
        (CFRange(location: caret.location, length: 1), false)  // 优先取插入点右侧字符
    ]
    if caret.location > 0 {
        result.append((CFRange(location: caret.location - 1, length: 1), true))  // 行尾退回左侧
    }
    return result
}

/// 读一个 AX 属性，失败返回 nil
func axAttribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name, &ref) == .success else { return nil }
    return ref
}

/// 读一个「元素类型」的 AX 属性（父节点、焦点元素等）
func axChild(_ element: AXUIElement, _ name: CFString) -> AXUIElement? {
    guard let ref = axAttribute(element, name), CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
    return (ref as! AXUIElement)
}

func axRole(_ element: AXUIElement) -> String {
    (axAttribute(element, kAXRoleAttribute as CFString) as? String) ?? "?"
}

/// 插入点边界矩形是否可信（Chromium 常返回 {0,0,0,0} 或异常高的矩形）
func isUsableCaretRect(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite && rect.origin.y.isFinite && rect.width.isFinite
        && rect.height > 0 && rect.height < 200
}

func shortRect(_ rect: CGRect) -> String {
    "(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height)))"
}

func axPointAttribute(_ element: AXUIElement, _ name: CFString) -> CGPoint? {
    guard let ref = axAttribute(element, name), CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
    let value = ref as! AXValue
    guard AXValueGetType(value) == .cgPoint else { return nil }
    var point = CGPoint.zero
    guard AXValueGetValue(value, .cgPoint, &point) else { return nil }
    return point
}

func axSizeAttribute(_ element: AXUIElement, _ name: CFString) -> CGSize? {
    guard let ref = axAttribute(element, name), CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
    let value = ref as! AXValue
    guard AXValueGetType(value) == .cgSize else { return nil }
    var size = CGSize.zero
    guard AXValueGetValue(value, .cgSize, &size) else { return nil }
    return size
}

/// 直接调一次 AXBoundsForRange，把原始矩形（不论可不可信）返回，用于诊断
func rawCaretBounds(_ element: AXUIElement, _ range: CFRange) -> (status: AXError, rect: CGRect?) {
    var probe = range
    guard let value = AXValueCreate(.cfRange, &probe) else { return (.failure, nil) }
    var ref: CFTypeRef?
    let status = AXUIElementCopyParameterizedAttributeValue(
        element, kAXBoundsForRangeParameterizedAttribute as CFString, value, &ref)
    guard status == .success else { return (status, nil) }
    return (status, axRectValue(ref))
}

/// VoiceOver 走的「文本标记」通道：Chromium 系的插入点只有这条能拿到。
/// 读取 AXSelectedTextMarkerRange（零宽标记 = 插入点），再问 AXBoundsForTextMarkerRange 要矩形。
func axTextMarkerBounds(_ element: AXUIElement) -> CGRect? {
    guard let marker = axAttribute(element, "AXSelectedTextMarkerRange" as CFString) else { return nil }
    var ref: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(
        element, "AXBoundsForTextMarkerRange" as CFString, marker, &ref) == .success
    else { return nil }
    return axRectValue(ref)
}

/// 单个元素的取证信息：缺哪个属性、原始矩形长什么样
func elementDetail(_ element: AXUIElement) -> String {
    var parts: [String] = []

    if let ref = axAttribute(element, kAXSelectedTextRangeAttribute as CFString) {
        if let range = axRangeValue(ref) {
            parts.append("range=\(range.location),\(range.length)")
            // 和真实取点走同一组候选区间，逐个报告原始结果
            let probes = caretProbeRanges(range).map { probe -> String in
                let result = rawCaretBounds(element, probe.range)
                let rect = result.rect.map(shortRect) ?? "err\(result.status.rawValue)"
                return "[\(probe.range.location)+\(probe.range.length)=\(rect)]"
            }
            parts.append("bounds=\(probes.joined(separator: " "))")
        } else {
            parts.append("range=非CFRange")
        }
    } else {
        parts.append("range=缺失")
    }

    if let marker = axAttribute(element, "AXSelectedTextMarkerRange" as CFString) {
        var ref: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            element, "AXBoundsForTextMarkerRange" as CFString, marker, &ref)
        let rect = status == .success ? (axRectValue(ref).map(shortRect) ?? "空矩形") : "err\(status.rawValue)"
        parts.append("marker=\(rect)")
    } else {
        parts.append("marker=缺失")
    }

    if let names = axAttribute(element, "AXParameterizedAttributeNames" as CFString) as? [String] {
        let hit = names.filter { $0.contains("Bounds") || $0.contains("Range") }
        parts.append("param=[\(hit.joined(separator: ","))]")
    } else {
        parts.append("param=缺失")
    }

    if let position = axPointAttribute(element, kAXPositionAttribute as CFString),
       let size = axSizeAttribute(element, kAXSizeAttribute as CFString) {
        parts.append("frame=\(shortRect(CGRect(origin: position, size: size)))")
    } else {
        parts.append("frame=缺失")
    }

    return parts.joined(separator: " ")
}

/// 从元素本身开始沿父链上溯，找到第一个能给出插入点边界的节点。返回 AX 屏幕坐标。
/// approximate = true 表示拿不到真实插入点，退而用文本框左端近似。
func caretAXPoint(in start: AXUIElement, maxDepth: Int, trace: inout [String]) -> (point: CGPoint, approximate: Bool)? {
    var current: AXUIElement? = start
    var chain: [String] = []
    var depth = 0
    var frameAnchor: CGPoint?  // 整条父链都拿不到边界时的降级锚点（文本框左侧中线）
    while let element = current, depth <= maxDepth {
        let role = axRole(element)
        chain.append(role)

        // 1) 文本标记通道：Chromium 系只有这条通道认得插入点
        if let rect = axTextMarkerBounds(element), isUsableCaretRect(rect) {
            trace.append("命中标记 \(chain.joined(separator: ">")) rect=\(shortRect(rect))")
            return (CGPoint(x: rect.minX, y: rect.midY), false)
        }

        // 2) 插入点区间 → 边界矩形（零宽区间退化成相邻字符区间）
        var hasTextChannel = false
        if let rangeRef = axAttribute(element, kAXSelectedTextRangeAttribute as CFString),
           let caret = axRangeValue(rangeRef) {
            hasTextChannel = true
            for probe in caretProbeRanges(caret) {
                var range = probe.range
                guard let rangeValue = AXValueCreate(.cfRange, &range) else { continue }
                var boundsRef: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(
                    element, kAXBoundsForRangeParameterizedAttribute as CFString, rangeValue, &boundsRef
                ) == .success,
                      let rect = axRectValue(boundsRef), isUsableCaretRect(rect)
                else { continue }
                trace.append("命中 \(chain.joined(separator: ">")) rect=\(shortRect(rect))")
                return (CGPoint(x: probe.useTrailingEdge ? rect.maxX : rect.minX, y: rect.midY), false)
            }
            // 有插入点区间，但所有候选都取不到可用边界 → 记下取证信息备查
            trace.append("取证 \(role): \(elementDetail(element))")
        }

        // 3) 记住文本控件自身的矩形。微信这类给了区间却给不出边界矩形的 App
        //    只能靠这一级兜底；从起点往上爬，第一个遇到的即最贴近输入焦点的控件。
        if frameAnchor == nil, hasTextChannel, role == "AXTextField" || role == "AXTextArea",
           let position = axPointAttribute(element, kAXPositionAttribute as CFString),
           let size = axSizeAttribute(element, kAXSizeAttribute as CFString),
           size.width > 0, size.height > 0, size.height < 200 {
            frameAnchor = CGPoint(x: position.x + min(8, size.width / 2), y: position.y + size.height / 2)
        }
        current = axChild(element, kAXParentAttribute as CFString)
        depth += 1
    }
    if let anchor = frameAnchor {
        trace.append("降级：文本框左端近似 \(Int(anchor.x)),\(Int(anchor.y))")
        return (anchor, true)
    }
    trace.append("无插入点：\(chain.joined(separator: ">"))")
    return nil
}

/// 从焦点窗口开始广度优先爬树，找标了 AXFocused 且带文本区间的控件。
/// 给焦点上报坏掉的 App 兜底（系统级 / App 级焦点查询都取不到时）。
/// 节点预算 + 截止时间双保险：主线程按键回调不能被慢节点拖住。
func findFocusedTextElement(from root: AXUIElement) -> AXUIElement? {
    var queue: [AXUIElement] = [root]
    var visited = 0
    let deadline = Date().addingTimeInterval(axCrawlDeadline)
    while !queue.isEmpty {
        guard visited < axCrawlBudget, Date() < deadline else { break }
        let element = queue.removeFirst()
        visited += 1
        let hasTextChannel = axAttribute(element, kAXSelectedTextRangeAttribute as CFString) != nil
            || axAttribute(element, "AXSelectedTextMarkerRange" as CFString) != nil
        if hasTextChannel,
           let focused = axAttribute(element, kAXFocusedAttribute as CFString),
           CFGetTypeID(focused) == CFBooleanGetTypeID(),
           CFBooleanGetValue((focused as! CFBoolean)) {
            return element
        }
        if let children = axAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] {
            queue.append(contentsOf: children)
        }
    }
    return nil
}

/// 一次取点的结果：屏幕坐标（失败为 nil）+ 命中的层级 + 诊断轨迹
struct CaretResolution {
    let point: CGPoint?
    let strategy: String
    let trace: [String]
}

/// 分层解析插入点位置（Cocoa 全局坐标）
func resolveCaret() -> CaretResolution {
    var trace: [String] = []
    let app = NSWorkspace.shared.frontmostApplication
    trace.append("app=\(app?.localizedName ?? "?") pid=\(app?.processIdentifier ?? 0) trusted=\(AXIsProcessTrusted()) 主屏高=\(Int(primaryScreenHeight))")

    // 近似结果（文本框左端）只是兜底：先记下，继续往后试，任何一层拿到真插入点就优先用真的
    var fallback: (point: CGPoint, strategy: String)?

    /// 真插入点直接返回；近似值先暂存并继续尝试
    func accept(_ hit: (point: CGPoint, approximate: Bool), _ strategy: String) -> CaretResolution? {
        if hit.approximate {
            if fallback == nil {
                fallback = (hit.point, "\(strategy)·近似")
                trace.append("\(strategy)=仅近似，继续试更精确的层")
            }
            return nil
        }
        return CaretResolution(point: cocoaPoint(fromAXScreen: hit.point), strategy: strategy, trace: trace)
    }

    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, axMessagingTimeout)

    // 1) 系统级焦点元素：原生 AppKit 文本框（备忘录 / TextEdit / iTerm2）
    if let focused = axChild(systemWide, kAXFocusedUIElementAttribute as CFString) {
        if let hit = caretAXPoint(in: focused, maxDepth: 4, trace: &trace),
           let resolved = accept(hit, "焦点元素") { return resolved }
    } else {
        trace.append("焦点元素=取不到")
    }

    // 2) 前台 App 自己的焦点元素：少数 App（如微信）系统级查不到、App 级查得到
    var appElement: AXUIElement?
    if let pid = app?.processIdentifier {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, axMessagingTimeout)
        appElement = element
        if let focused = axChild(element, kAXFocusedUIElementAttribute as CFString) {
            if let hit = caretAXPoint(in: focused, maxDepth: 4, trace: &trace),
               let resolved = accept(hit, "App级焦点") { return resolved }
        } else {
            trace.append("App级焦点=取不到")
        }
    }

    // 3) 鼠标位置的命中测试：AX 焦点与实际输入焦点不一致时的兜底
    var hitElement: AXUIElement?
    let axMouse = axPoint(fromCocoaScreen: NSEvent.mouseLocation)
    if AXUIElementCopyElementAtPosition(systemWide, Float(axMouse.x), Float(axMouse.y), &hitElement) == .success,
       let hitElement {
        if let hit = caretAXPoint(in: hitElement, maxDepth: 4, trace: &trace),
           let resolved = accept(hit, "鼠标命中") { return resolved }
    } else {
        trace.append("鼠标命中=取不到")
    }

    // 4) 从焦点窗口往下爬树，找标了 AXFocused 的文本框（焦点上报坏掉的 App）
    if let window = appElement.flatMap({ axChild($0, kAXFocusedWindowAttribute as CFString) }) {
        AXUIElementSetMessagingTimeout(window, axCrawlTimeout)
        if let found = findFocusedTextElement(from: window) {
            if let hit = caretAXPoint(in: found, maxDepth: 1, trace: &trace),
               let resolved = accept(hit, "爬树") { return resolved }
        } else {
            trace.append("爬树=无 AXFocused 文本框")
        }
    } else {
        trace.append("焦点窗口=取不到")
    }

    if let fallback {
        return CaretResolution(point: cocoaPoint(fromAXScreen: fallback.point), strategy: fallback.strategy, trace: trace)
    }
    return CaretResolution(point: nil, strategy: "无", trace: trace)
}
