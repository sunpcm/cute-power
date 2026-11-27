import AppKit
import ApplicationServices

let axMessagingTimeout: Float = 0.35
let axCrawlTimeout: Float = 0.1
let axCrawlBudget = 120
let axCrawlDeadline: TimeInterval = 0.3

var primaryScreenHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

func cocoaPoint(fromAXScreen point: CGPoint) -> CGPoint {
    CGPoint(x: point.x, y: primaryScreenHeight - point.y)
}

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

func caretProbeRanges(_ caret: CFRange) -> [(range: CFRange, useTrailingEdge: Bool)] {
    if caret.length > 0 {
        return [(caret, true)]
    }
    var result: [(range: CFRange, useTrailingEdge: Bool)] = [
        (CFRange(location: caret.location, length: 1), false)
    ]
    if caret.location > 0 {
        result.append((CFRange(location: caret.location - 1, length: 1), true))
    }
    return result
}

func axAttribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
    var ref: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name, &ref) == .success else { return nil }
    return ref
}

func axChild(_ element: AXUIElement, _ name: CFString) -> AXUIElement? {
    guard let ref = axAttribute(element, name), CFGetTypeID(ref) == AXUIElementGetTypeID() else {
        return nil
    }
    return (ref as! AXUIElement)
}

func axRole(_ element: AXUIElement) -> String {
    (axAttribute(element, kAXRoleAttribute as CFString) as? String) ?? "?"
}

func axSubrole(_ element: AXUIElement) -> String? {
    axAttribute(element, kAXSubroleAttribute as CFString) as? String
}

func isUsableCaretRect(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite && rect.origin.y.isFinite
        && rect.width.isFinite && rect.height.isFinite
        && rect.width < 400 && rect.height > 0 && rect.height < 200
}

func axTextMarkerBounds(_ element: AXUIElement) -> CGRect? {
    guard let marker = axAttribute(element, "AXSelectedTextMarkerRange" as CFString) else {
        return nil
    }
    var ref: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(
        element,
        "AXBoundsForTextMarkerRange" as CFString,
        marker,
        &ref
    ) == .success else {
        return nil
    }
    return axRectValue(ref)
}

func findFocusedTextElement(from root: AXUIElement) -> AXUIElement? {
    var queue: [AXUIElement] = [root]
    var visited = 0
    let deadline = Date().addingTimeInterval(axCrawlDeadline)

    while !queue.isEmpty {
        guard visited < axCrawlBudget, Date() < deadline else { break }
        let element = queue.removeFirst()
        visited += 1

        switch secureSubtreeTraversal(
            isSecure: isSecureTextElement(element),
            isFocused: isElementFocused(element)
        ) {
        case .match:
            return element
        case .skipSubtree:
            // A secure sibling must not hide ordinary fields elsewhere in the
            // same form. Skip its subtree and continue with the remaining queue.
            continue
        case .inspect:
            break
        }

        let hasTextChannel = axAttribute(element, kAXSelectedTextRangeAttribute as CFString) != nil
            || axAttribute(element, "AXSelectedTextMarkerRange" as CFString) != nil
        if hasTextChannel, isElementFocused(element), !isExplicitlyNonTextRole(axRole(element)) {
            return element
        }

        if let children = axAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] {
            queue.append(contentsOf: children)
        }
    }
    return nil
}

enum SecureSubtreeTraversal: Equatable {
    case inspect
    case match
    case skipSubtree
}

func secureSubtreeTraversal(
    isSecure: Bool,
    isFocused: Bool
) -> SecureSubtreeTraversal {
    guard isSecure else { return .inspect }
    return isFocused ? .match : .skipSubtree
}

struct CaretFocusToken: Equatable {
    let processIdentifier: pid_t
    let elementHash: CFHashCode
}

private struct CaretProbeHit {
    let point: CGPoint
    let element: AXUIElement
}

private enum CaretProbeResult {
    case hit(CaretProbeHit)
    case blocked(AXUIElement)
    case none
}

struct CaretResolution {
    let point: CGPoint?
    let focusToken: CaretFocusToken?
    let strategy: String
    let trace: [String]
}

/// Resolves an exact, y-up Cocoa screen point only when the focused element
/// exposes a real text insertion boundary.
///
/// Mouse hit testing and text-field-left-edge fallbacks are intentionally absent:
/// when the focused role is unknown or the point is uncertain, callers receive nil
/// and must remain visually silent.
func resolveCaret() -> CaretResolution {
    var trace: [String] = []
    let app = NSWorkspace.shared.frontmostApplication
    let pid = app?.processIdentifier ?? 0
    trace.append("app=\(app?.localizedName ?? "?") pid=\(pid) trusted=\(AXIsProcessTrusted())")

    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, axMessagingTimeout)

    if let focused = axChild(systemWide, kAXFocusedUIElementAttribute as CFString) {
        switch caretAXPoint(in: focused, maxDepth: 4, trace: &trace) {
        case let .hit(hit):
            return resolution(for: hit, pid: pid, strategy: "焦点元素", trace: trace)
        case let .blocked(element):
            return blockedResolution(element: element, pid: pid, trace: trace)
        case .none:
            break
        }
    } else {
        trace.append("焦点元素=取不到")
    }

    var appElement: AXUIElement?
    if pid != 0 {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, axMessagingTimeout)
        appElement = element

        if let focused = axChild(element, kAXFocusedUIElementAttribute as CFString) {
            switch caretAXPoint(in: focused, maxDepth: 4, trace: &trace) {
            case let .hit(hit):
                return resolution(for: hit, pid: pid, strategy: "App级焦点", trace: trace)
            case let .blocked(element):
                return blockedResolution(element: element, pid: pid, trace: trace)
            case .none:
                break
            }
        } else {
            trace.append("App级焦点=取不到")
        }
    }

    if let window = appElement.flatMap({
        axChild($0, kAXFocusedWindowAttribute as CFString)
    }) {
        AXUIElementSetMessagingTimeout(window, axCrawlTimeout)
        if let found = findFocusedTextElement(from: window) {
            switch caretAXPoint(in: found, maxDepth: 1, trace: &trace) {
            case let .hit(hit):
                return resolution(for: hit, pid: pid, strategy: "爬树", trace: trace)
            case let .blocked(element):
                return blockedResolution(element: element, pid: pid, trace: trace)
            case .none:
                break
            }
        } else {
            trace.append("爬树=无精确文本框")
        }
    }

    return CaretResolution(
        point: nil,
        focusToken: nil,
        strategy: "无精确插入点",
        trace: trace
    )
}

private func caretAXPoint(
    in start: AXUIElement,
    maxDepth: Int,
    trace: inout [String]
) -> CaretProbeResult {
    var current: AXUIElement? = start
    var depth = 0

    while let element = current, depth <= maxDepth {
        let role = axRole(element)

        if isSecureTextElement(element) {
            trace.append("安全文本控件")
            return .blocked(element)
        }

        let hasTextChannel = axAttribute(element, kAXSelectedTextRangeAttribute as CFString) != nil
            || axAttribute(element, "AXSelectedTextMarkerRange" as CFString) != nil
        if isExplicitlyNonTextRole(role), !hasTextChannel {
            trace.append("明确非文本控件")
            return .blocked(element)
        }

        if let rect = axTextMarkerBounds(element), isUsableCaretRect(rect) {
            trace.append("命中文本标记")
            return .hit(CaretProbeHit(
                point: CGPoint(x: rect.minX, y: rect.midY),
                element: element
            ))
        }

        if let rangeRef = axAttribute(element, kAXSelectedTextRangeAttribute as CFString),
           let caret = axRangeValue(rangeRef) {
            for probe in caretProbeRanges(caret) {
                var range = probe.range
                guard let rangeValue = AXValueCreate(.cfRange, &range) else { continue }
                var boundsRef: CFTypeRef?
                guard AXUIElementCopyParameterizedAttributeValue(
                    element,
                    kAXBoundsForRangeParameterizedAttribute as CFString,
                    rangeValue,
                    &boundsRef
                ) == .success,
                    let rect = axRectValue(boundsRef),
                    isUsableCaretRect(rect)
                else {
                    continue
                }

                trace.append("命中插入点边界")
                return .hit(CaretProbeHit(
                    point: CGPoint(
                        x: probe.useTrailingEdge ? rect.maxX : rect.minX,
                        y: rect.midY
                    ),
                    element: element
                ))
            }
        }

        current = axChild(element, kAXParentAttribute as CFString)
        depth += 1
    }

    trace.append("无非猜测插入点")
    return .none
}

private func isSecureTextElement(_ element: AXUIElement) -> Bool {
    let role = axRole(element)
    let subrole = axSubrole(element)
    return role == "AXSecureTextField"
        || subrole == "AXSecureTextField"
        || subrole == "AXSecureTextArea"
}

private func isElementFocused(_ element: AXUIElement) -> Bool {
    guard let focused = axAttribute(element, kAXFocusedAttribute as CFString),
          CFGetTypeID(focused) == CFBooleanGetTypeID()
    else {
        return false
    }
    return CFBooleanGetValue((focused as! CFBoolean))
}

private func isExplicitlyNonTextRole(_ role: String) -> Bool {
    switch role {
    case "AXButton", "AXCheckBox", "AXRadioButton", "AXSwitch", "AXSlider",
         "AXPopUpButton", "AXMenu", "AXMenuItem", "AXMenuBar", "AXMenuBarItem",
         "AXTabGroup", "AXTab", "AXToolbar", "AXTable", "AXOutline",
         "AXImage", "AXStaticText", "AXLink", "AXProgressIndicator",
         "AXColorWell", "AXDateField", "AXTimeField":
        return true
    default:
        return false
    }
}

private func token(for element: AXUIElement, pid: pid_t) -> CaretFocusToken {
    CaretFocusToken(processIdentifier: pid, elementHash: CFHash(element))
}

private func resolution(
    for hit: CaretProbeHit,
    pid: pid_t,
    strategy: String,
    trace: [String]
) -> CaretResolution {
    CaretResolution(
        point: cocoaPoint(fromAXScreen: hit.point),
        focusToken: token(for: hit.element, pid: pid),
        strategy: strategy,
        trace: trace
    )
}

private func blockedResolution(
    element: AXUIElement,
    pid: pid_t,
    trace: [String]
) -> CaretResolution {
    CaretResolution(
        point: nil,
        focusToken: token(for: element, pid: pid),
        strategy: "安全或非文本控件",
        trace: trace
    )
}
