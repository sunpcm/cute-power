// Power Mode for macOS —— 最小可用骨架
//
// 只做三件事：
//   1. 全局监听按键（NSEvent 全局监视器，需要「辅助功能」授权）
//   2. 在文本插入点迸发粒子（AX 取不到时退回鼠标位置）
//   3. 用鼠标穿透的透明置顶窗口渲染
//
// 构建：./build.sh      运行：open build/PowerMode.app
// 测试目标：备忘录 / TextEdit / VS Code，随便敲字即可。

import AppKit
import ApplicationServices
import Darwin

// MARK: - 预设参数（数值取自扩展的 src/particles.ts，单位：px / 帧@60fps）

struct Preset {
    let name: String
    /// 每次输入的粒子数区间
    let count: ClosedRange<Int>
    /// 粒子直径区间
    let size: ClosedRange<Double>
    /// 水平初速度，正值向右
    let vx: ClosedRange<Double>
    /// 垂直初速度，负值向上（视图 isFlipped = true，y 向下为正）
    let vy: ClosedRange<Double>
    /// 重力加速度，正值向下
    let gravity: Double
    /// 每帧透明度衰减系数
    let decay: Double
    /// 随机彩虹色概率
    let rainbow: Double
    /// 原地爆闪粒子数量
    let flash: Int
}

let presets: [Preset] = [
    Preset(name: "经典粒子", count: 5...15, size: 2...3, vx: -1...1, vy: -3.5...(-1.5),
           gravity: 0.075, decay: 0.96, rainbow: 0, flash: 0),
    Preset(name: "烟花", count: 30...60, size: 2...4, vx: -3.5...3.5, vy: -4.5...1,
           gravity: 0.1, decay: 0.945, rainbow: 0, flash: 4),
    Preset(name: "火焰", count: 10...22, size: 2...5, vx: -1...1, vy: -4.5...(-1.5),
           gravity: -0.02, decay: 0.95, rainbow: 0.15, flash: 0),
    Preset(name: "魔法星尘", count: 8...16, size: 1...3, vx: -1.5...1.5, vy: -2.5...(-0.5),
           gravity: 0.02, decay: 0.93, rainbow: 0.35, flash: 0),
    Preset(name: "爆裂", count: 45...90, size: 2...5, vx: -5...5, vy: -5...4,
           gravity: 0.13, decay: 0.94, rainbow: 0, flash: 8),
]

/// 固定的基础色，对应原版的 FALLBACK_COLOR (#ffcc00)
let baseColor = NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)

/// 随机彩虹色，对应原版的 `hsla(hue, 100%, 55%~75%, 1)`
func randomRainbowColor() -> NSColor {
    NSColor(hue: CGFloat.random(in: 0...1), saturation: 1,
            brightness: CGFloat.random(in: 0.55...0.75), alpha: 1)
}

// MARK: - 粒子

struct Particle {
    var x: Double
    var y: Double
    var vx: Double
    var vy: Double
    var gravity: Double
    var decay: Double
    var alpha: Double
    var size: Double
    var color: NSColor
    /// 原地爆闪粒子：不参与位移
    var fixed = false
}

func makeParticle(_ preset: Preset, at origin: CGPoint) -> Particle {
    let rainbow = preset.rainbow > 0 && Double.random(in: 0...1) < preset.rainbow
    return Particle(
        x: Double(origin.x) + Double.random(in: -2...2),
        // 原版是 top: calc(-0.35em + y)，即从光标稍上方迸发
        y: Double(origin.y) - 6,
        vx: Double.random(in: preset.vx),
        vy: Double.random(in: preset.vy),
        gravity: preset.gravity,
        decay: min(0.995, preset.decay + Double.random(in: -0.005...0.005)),
        alpha: 1,
        size: Double.random(in: preset.size),
        color: rainbow ? randomRainbowColor() : baseColor
    )
}

func spawnBurst(_ preset: Preset, at origin: CGPoint) -> [Particle] {
    var result = (0..<Int.random(in: preset.count)).map { _ in makeParticle(preset, at: origin) }
    for _ in 0..<preset.flash {
        var p = makeParticle(preset, at: origin)
        p.fixed = true
        p.x = Double(origin.x) + Double.random(in: -4...4)
        p.y = Double(origin.y) + Double.random(in: -4...2)
        p.size = Double.random(in: preset.size.lowerBound...(preset.size.upperBound + 2))
        p.alpha = 0.55
        p.decay = min(p.decay, 0.88)
        result.append(p)
    }
    return result
}

// MARK: - 文本插入点定位（Accessibility）
//
// 各 App 暴露插入点的程度差别很大，按命中率从高到低逐层尝试：
//   1. 系统级焦点元素（原生 AppKit 文本框：备忘录 / TextEdit / iTerm2）
//   2. 前台 App 自己的焦点元素（少数 App 系统级查不到、App 级查得到，如微信）
//   3. 鼠标位置的命中测试（AX 焦点与实际输入焦点不一致时的兜底）
//   4. 从焦点窗口往下爬树，找标了 AXFocused 的文本框（焦点上报坏掉的 App）
//   5. 该文本框自身的矩形左端近似（连插入点都拿不到的 Chromium 输入框）
// 全都失败才退回鼠标位置。
//
// 每个文本框内部又按 插入点边界 → 文本标记 → 相邻字符区间 的顺序试。

/// AX 消息超时。全局按键回调跑在主线程，这里卡住会连带特效掉帧，所以给一个短超时。
let axMessagingTimeout: Float = 0.5

/// 爬树时用的超时：节点多，必须更短，否则一个不响应的子节点就能拖垮整次取点
let axCrawlTimeout: Float = 0.1

/// 爬树的节点预算与总耗时上限，双保险防止主线程被拖住
let axCrawlBudget = 120
let axCrawlDeadline: TimeInterval = 0.3

/// 每个进程最多尝试开几次无障碍树。切回该 App 时计数会被重置。
let maxEnhancedUIAttempts = 10

/// 明确需要走「像素取点」的 App。
///
/// 这些 App 的 AX 要么完全不出文字通道，要么只出空壳节点，注定拿不到插入点：
///   · 微信 4.x：主窗口内容由自绘框架渲染，整棵树里没有一个带文本区间的元素，
///     AXEnhancedUserInterface 返回「未实现」、AXManualAccessibility 返回「不支持」，
///     连开树的开关都不存在。
///   · 企业微信 / QQ / 钉钉 / 飞书：同一类问题（自绘 UI 或 Chromium 空壳树）。
///
/// 不在这里的 App 也会自动兜底：AX 连续两次取不到精确插入点就自动纳入像素回落，
/// 所以不必穷举。
let pixelFallbackBundles: Set<String> = [
    "com.tencent.xinWeChat",
    "com.tencent.WeWorkMac",
    "com.tencent.qq",
    "com.alibaba.DingTalkMac",
    "com.bytedance.lark",
    "com.electron.lark",
]

/// AX 连续取不到精确插入点多少次后，自动把该 App 纳入像素回落
let axMissStreakThreshold = 2

/// 像素插入点的有效期。按键当帧用它，超过这个时间就不再信任（避免把过期位置画出来）。
let pixelCaretMaxAge: TimeInterval = 2.5

/// 点击锚点的有效期。像素通道还没就绪时（刚点进输入框、还没敲下第一个键），
/// 用它顶着：点击处必然在输入框里、离插入符只差一个字，比鼠标当前在哪靠谱得多。
let clickAnchorMaxAge: TimeInterval = 12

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

// MARK: - 诊断：Dump 无障碍树
//
// 取点失败时只靠一行日志很难判断「这个 App 到底把插入点藏在哪」。
// 这里把前台 App 及其同 bundle 的所有子进程（微信的 UI 由 WeChatAppEx 渲染）
// 的无障碍树整体倒出来，用于确定该走哪条通道取插入点。
// 结果写到 ~/Library/Logs/PowerModeDump.log，每次覆盖。

/// 进程可执行文件路径，用于把同一个 App 的子进程（渲染进程 / Helper）认出来
func processExecutablePath(_ pid: pid_t) -> String? {
    var buffer = [UInt8](repeating: 0, count: 4096)
    let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
    guard length > 0 else { return nil }
    return String(cString: buffer)
}

func allProcessIdentifiers() -> [pid_t] {
    let count = proc_listallpids(nil, 0)
    guard count > 0 else { return [] }
    var pids = [pid_t](repeating: 0, count: Int(count) + 32)
    let bytes = proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count))
    guard bytes > 0 else { return [] }
    return pids.prefix(Int(bytes) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
}

/// 节点摘要：角色/子角色、标题、值、矩形、焦点、文本区间与边界
func describeNode(_ element: AXUIElement) -> String {
    var parts: [String] = []
    let role = axRole(element)
    if let sub = axAttribute(element, kAXSubroleAttribute as CFString) as? String, !sub.isEmpty {
        parts.append("\(role)/\(sub)")
    } else {
        parts.append(role)
    }
    if let title = axAttribute(element, kAXTitleAttribute as CFString) as? String, !title.isEmpty {
        parts.append("title=\"\(title.prefix(24))\"")
    }
    if let desc = axAttribute(element, kAXDescriptionAttribute as CFString) as? String, !desc.isEmpty {
        parts.append("desc=\"\(desc.prefix(24))\"")
    }
    if let value = axAttribute(element, kAXValueAttribute as CFString) as? String, !value.isEmpty {
        parts.append("value=\"\(value.prefix(24))\"")
    }
    if let position = axPointAttribute(element, kAXPositionAttribute as CFString),
       let size = axSizeAttribute(element, kAXSizeAttribute as CFString) {
        parts.append("frame=\(shortRect(CGRect(origin: position, size: size)))")
    }
    if let flags = axAttribute(element, kAXEnabledAttribute as CFString),
       CFGetTypeID(flags) == CFBooleanGetTypeID(), !CFBooleanGetValue((flags as! CFBoolean)) {
        parts.append("disabled")
    }
    if let focused = axAttribute(element, kAXFocusedAttribute as CFString),
       CFGetTypeID(focused) == CFBooleanGetTypeID(), CFBooleanGetValue((focused as! CFBoolean)) {
        parts.append("FOCUSED")
    }
    if let rangeRef = axAttribute(element, kAXSelectedTextRangeAttribute as CFString),
       let range = axRangeValue(rangeRef) {
        parts.append("range=\(range.location),\(range.length)")
        let probe = rawCaretBounds(element, CFRange(location: range.location, length: 1))
        parts.append("bounds+1=\(probe.rect.map(shortRect) ?? "err\(probe.status.rawValue)")")
        if range.location > 0 {
            let back = rawCaretBounds(element, CFRange(location: range.location - 1, length: 1))
            parts.append("bounds-1=\(back.rect.map(shortRect) ?? "err\(back.status.rawValue)")")
        }
    }
    if axAttribute(element, "AXSelectedTextMarkerRange" as CFString) != nil {
        parts.append("marker=\(axTextMarkerBounds(element).map(shortRect) ?? "无矩形")")
    }
    return parts.joined(separator: " ")
}

/// 把焦点窗口的子树按缩进打出来，超过行数预算就停
func dumpSubtree(_ element: AXUIElement, depth: Int, maxDepth: Int, indent: String,
                 lines: inout [String], lineBudget: inout Int) {
    guard lineBudget > 0 else { return }
    lineBudget -= 1
    lines.append("\(indent)\(describeNode(element))")
    guard depth < maxDepth else { return }
    var kids = (axAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement]) ?? []
    if kids.isEmpty {
        kids = (axAttribute(element, "AXVisibleChildren" as CFString) as? [AXUIElement]) ?? []
    }
    for child in kids.prefix(60) {
        dumpSubtree(child, depth: depth + 1, maxDepth: maxDepth, indent: indent + "  ",
                    lines: &lines, lineBudget: &lineBudget)
    }
    if kids.count > 60 {
        lines.append("\(indent)  …另有 \(kids.count - 60) 个子节点")
    }
}

/// 广度优先扫描：列出所有带文本通道的元素，这是取插入点的关键候选
func scanTextElements(_ root: AXUIElement, budget: Int) -> [String] {
    var queue: [AXUIElement] = [root]
    var lines: [String] = []
    var visited = 0
    let deadline = Date().addingTimeInterval(4)
    while !queue.isEmpty, visited < budget, Date() < deadline {
        let element = queue.removeFirst()
        visited += 1
        let hasRange = axAttribute(element, kAXSelectedTextRangeAttribute as CFString) != nil
        let hasMarker = axAttribute(element, "AXSelectedTextMarkerRange" as CFString) != nil
        if hasRange || hasMarker {
            lines.append("    [\(visited)] \(describeNode(element))\(hasMarker ? " (标记通道)" : "")")
        }
        queue.append(contentsOf: (axAttribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement]) ?? [])
    }
    lines.append("    扫描节点数=\(visited) 队列剩余=\(queue.count)")
    return lines
}

/// Dump 一个进程的无障碍树
func dumpProcess(_ pid: pid_t, path: String?) -> [String] {
    var lines: [String] = []
    let appElement = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(appElement, 0.25)

    let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "?"
    lines.append("=== pid \(pid) \(name)")
    lines.append("    path=\(path ?? "-")")

    let enhanced = AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    let manual = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    lines.append("    开树 AXEnhancedUserInterface=\(enhanced.rawValue) AXManualAccessibility=\(manual.rawValue)")

    lines.append("    role=\(axRole(appElement)) title=\(axAttribute(appElement, kAXTitleAttribute as CFString) as? String ?? "-")")

    var attributeNames: CFArray?
    if AXUIElementCopyAttributeNames(appElement, &attributeNames) == .success, let list = attributeNames as? [String] {
        lines.append("    attributes=\(list.sorted().joined(separator: ","))")
    } else {
        lines.append("    attributes=取不到")
    }
    var parameterNames: CFArray?
    if AXUIElementCopyParameterizedAttributeNames(appElement, &parameterNames) == .success,
       let list = parameterNames as? [String] {
        lines.append("    paramAttributes=\(list.sorted().joined(separator: ","))")
    } else {
        lines.append("    paramAttributes=取不到")
    }

    var focusedRef: CFTypeRef?
    let focusedStatus = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focusedRef)
    if focusedStatus == .success, let focusedRef, CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
        lines.append("    AXFocusedUIElement=\(describeNode(focusedRef as! AXUIElement))")
    } else {
        lines.append("    AXFocusedUIElement=err\(focusedStatus.rawValue)")
    }

    var windowRef: CFTypeRef?
    let windowStatus = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef)
    var focusedWindow: AXUIElement?
    if windowStatus == .success, let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() {
        focusedWindow = (windowRef as! AXUIElement)
        lines.append("    AXFocusedWindow=\(describeNode(focusedWindow!))")
    } else {
        lines.append("    AXFocusedWindow=err\(windowStatus.rawValue)")
    }

    lines.append("    AXWindows:")
    var windows: [AXUIElement] = []
    if let list = axAttribute(appElement, kAXWindowsAttribute as CFString) as? [AXUIElement] {
        windows = list
        for (index, window) in list.enumerated() {
            lines.append("      [\(index)] \(describeNode(window))")
        }
    } else {
        lines.append("      取不到")
    }
    if windows.isEmpty, let focusedWindow { windows = [focusedWindow] }

    // 逐窗口扫描带文本通道的元素：聊天框、搜索框往往在不同窗口里
    var foundText = false
    for (index, window) in windows.prefix(6).enumerated() {
        AXUIElementSetMessagingTimeout(window, 0.12)
        lines.append("    窗口[\(index)] 带文本通道的元素：")
        let scanned = scanTextElements(window, budget: 600)
        if scanned.count > 1 { foundText = true }
        lines.append(contentsOf: scanned)
    }
    // 窗口里一个都没有：退一步在整个 App 层扫
    if !foundText {
        AXUIElementSetMessagingTimeout(appElement, 0.12)
        lines.append("    App 层带文本通道的元素：")
        lines.append(contentsOf: scanTextElements(appElement, budget: 900))
    }

    for (index, window) in windows.prefix(3).enumerated() {
        lines.append("    窗口[\(index)] 子树（深度 3）：")
        var budget = 120
        var treeLines: [String] = []
        dumpSubtree(window, depth: 0, maxDepth: 3, indent: "      ", lines: &treeLines, lineBudget: &budget)
        lines.append(contentsOf: treeLines)
        if budget <= 0 { lines.append("      …行数超限，已截断") }
    }
    return lines
}

/// Dump 前台 App 及其所有同 bundle 子进程。追加写入，便于一次测试里收集多种场景。
func dumpFrontmostAppAccessibility() {
    guard let app = NSWorkspace.shared.frontmostApplication else { return }
    var targets: [(pid: pid_t, path: String?)] = []

    // 同一个 .app 包内的所有进程（微信聊天 UI 由 WeChatAppEx 渲染，不在主进程里）
    var bundleRoot: String?
    if let bundleURL = app.bundleURL { bundleRoot = bundleURL.path + "/" }
    if let root = bundleRoot {
        for pid in allProcessIdentifiers() {
            guard let path = processExecutablePath(pid), path.hasPrefix(root) else { continue }
            targets.append((pid, path))
        }
    }
    if !targets.contains(where: { $0.pid == app.processIdentifier }) {
        targets.insert((app.processIdentifier, processExecutablePath(app.processIdentifier)), at: 0)
    }

    var lines: [String] = [
        "",
        "########## 无障碍树诊断  \(ISO8601DateFormatter().string(from: Date()))",
        "前台 App=\(app.localizedName ?? "?") pid=\(app.processIdentifier) bundle=\(bundleRoot ?? "-")",
        "候选进程数=\(targets.count)",
        ""
    ]
    for target in targets {
        lines.append(contentsOf: dumpProcess(target.pid, path: target.path))
        lines.append("")
    }

    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/PowerModeDump.log")
    guard let data = lines.joined(separator: "\n").appending("\n").data(using: .utf8) else { return }
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        if size > 2 * 1024 * 1024 { try? handle.truncate(atOffset: 0) }
        handle.write(data)
    } else {
        try? data.write(to: url)
    }
}

// MARK: - 渲染层

/// 全屏透明画布。isFlipped = true 让 y 轴向下，和原版物理模型保持一致。
final class ParticleView: NSView {
    var particles: [Particle] = []

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for p in particles {
            ctx.setFillColor(p.color.withAlphaComponent(CGFloat(p.alpha)).cgColor)
            // 原版用 box-shadow 扩散半径画圆：半径 = size / 2，即直径为 size
            ctx.fillEllipse(in: CGRect(x: p.x - p.size / 2, y: p.y - p.size / 2,
                                       width: p.size, height: p.size))
        }
    }
}

/// 鼠标穿透、不抢焦点的置顶窗口
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - 主控制器

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var toggleItem: NSMenuItem!
    private var caretItem: NSMenuItem!
    private var sourceItem: NSMenuItem!
    private var presetItems: [NSMenuItem] = []

    /// 每块屏幕一个叠加窗口：单窗口跨屏在缩放不同的显示器上会有坐标问题
    private var overlays: [(screen: NSScreen, window: OverlayWindow, view: ParticleView)] = []

    private var monitor: Any?
    private var mouseMonitor: Any?
    private var trustTimer: Timer?
    /// 启动那一刻是否已拿到辅助功能授权。用来判断「监听装上了」是启动即有，
    /// 还是用户启动后才去系统设置里打开的——后者值得单独记一行日志。
    private var launchTrusted = false
    private var frameTimer: Timer?
    private var lastTick = Date()

    private var enabled = true
    private var presetIndex = 0
    private var followCaret = true

    /// 已请求开启完整无障碍树的进程，避免每次按键都触发昂贵的树重建
    private var enhancedUIApps: [pid_t: Int] = [:]

    /// 确认「没有开树开关」的进程（微信等自绘 UI 的 App），不再重试开树
    private var axEnablementUnsupported: Set<pid_t> = []

    /// 正在后台 dump 无障碍树；期间暂停取点
    private var isDumping = false

    /// 已经 dump 过的进程，每个 App 只诊断一次
    private var dumpedPids: Set<pid_t> = []

    /// 最近一次迸发的取点来源，显示在菜单里方便诊断
    private var lastSource = "—"

    /// 像素取点（给完全没有文字无障碍通道的 App 兜底，例如微信 4.x）
    private let pixelTracker = PMPixelCaretTracker()
    private var pixelCaretEnabled = true
    private var pixelCaretItem: NSMenuItem!
    private var screenRecordingItem: NSMenuItem!
    private var versionItem: NSMenuItem!

    /// 最近一次点击的落点（AX 屏幕坐标）及其归属进程。像素通道尚未产出样本时
    /// 用它兜底，避免特效落在「鼠标现在所在的地方」而不是输入框里。
    private var lastClickAnchor: (point: CGPoint, pid: pid_t, stamp: Date)?

    /// AX 连续取不到「精确」插入点的次数（按 pid）。达到阈值即自动启用像素回落，
    /// 于是任何 AX 走不通的 App 都不必手工登记。
    private var axMissStreak: [pid_t: Int] = [:]

    /// 取点失败日志的节流时间：微信这类全程走像素回落的 App 每次按键都会失败，
    /// 不限流的话日志会被刷爆。
    private var lastFailureLogAt = Date.distantPast

    /// 纯修饰键的 keyCode，按下去不该迸发粒子
    private let modifierKeyCodes: Set<UInt16> = [55, 56, 57, 58, 59, 60, 61, 62, 63]

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        rebuildOverlays()
        pixelTracker.logSink = { [weak self] line in self?.appendLog(line) }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in self?.rebuildOverlays() }
        // 切到某个 App 的瞬间就把它的无障碍树打开（重建是异步的，提前开好，
        // 等用户真正开始敲字时树已就绪，Chromium 系就能吐出真实插入点）
        NotificationCenter.default.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let self,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            else { return }
            self.enhancedUIApps.removeValue(forKey: app.processIdentifier)
            // 换了 App，上一家的插入点缓存必须作废，否则会把粒子画到别的窗口上
            self.pixelTracker.reset()
            self.lastClickAnchor = nil
            if self.followCaret { self.enableEnhancedAccessibility(for: app.processIdentifier) }
            // 微信这类 App 的插入符只在控件获得焦点后出现，切过去的瞬间先拍一张基准帧，
            // 等用户真的开始敲字时差分就已经有参照物了
            self.primePixelCaret(for: app)
        }
        // 鼠标点进输入框也是一次「插入符出现」，顺手打一次基准
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            guard let self, self.followCaret else { return }
            let app = NSWorkspace.shared.frontmostApplication
            // 只有确实需要像素回落的 App 才值得为一次点击去截屏
            guard self.needsPixelFallback(app), let pid = app?.processIdentifier else { return }
            let click = axPoint(fromCocoaScreen: NSEvent.mouseLocation)
            self.lastClickAnchor = (click, pid, Date())
            // 基准帧给后续探测做差分参照；seed 则更进一步，趁点击后主动把插入符找出来，
            // 这样「点进去之后敲的第一个键」就已经有插入点可用，不会先落在鼠标上。
            self.pixelTracker.prime(pid: pid, delay: 0.30)
            self.pixelTracker.seed(pid: pid, click: click)
        }
        // 先记下「启动这一刻」的授权状态，再去装监听。顺序反了的话，本来就已经授权、
        // 一开始就把监听装上的正常启动，也会被当成「用户刚在系统设置里打开的」误报一条。
        launchTrusted = AXIsProcessTrusted()
        startKeyMonitoring()
        // 每次启动记一行状态，方便确认授权是否随重新编译失效
        appendLog("启动 trusted=\(launchTrusted) 监听已装=\(monitor != nil) "
            + "屏幕录制=\(pmScreenRecordingGranted())")
        if !launchTrusted || !pmScreenRecordingGranted() {
            appendLog("权限不足：特效不会生效。辅助功能=\(launchTrusted ? "已授权" : "未授权")"
                + " 屏幕录制=\(pmScreenRecordingGranted() ? "已授权" : "未授权")"
                + "（菜单栏图标会显示感叹号，点「重新检测权限」可再次检查）")
        }
    }

    // MARK: 像素回落判定

    /// 这个 App 是否需要走像素取点
    private func needsPixelFallback(_ app: NSRunningApplication?) -> Bool {
        guard followCaret, pixelCaretEnabled, let app else { return false }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
        guard pmScreenRecordingGranted() else { return false }
        let identity = app.bundleIdentifier ?? app.localizedName ?? ""
        if pixelFallbackBundles.contains(identity) { return true }
        // 没登记过的 App：AX 连续取不到精确插入点，就自动纳入
        return (axMissStreak[app.processIdentifier] ?? 0) >= axMissStreakThreshold
    }

    private func primePixelCaret(for app: NSRunningApplication?) {
        guard followCaret, pixelCaretEnabled, let app else { return }
        guard needsPixelFallback(app) else { return }
        pixelTracker.prime(pid: app.processIdentifier, delay: 0.35)
    }

    // MARK: 辅助功能授权 + 全局按键监听

    private func startKeyMonitoring() {
        if installMonitorIfTrusted() { return }
        // 未授权：弹一次系统引导（会把本 App 加进「辅助功能」列表），然后轮询等待用户打开开关
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self else { return }
            if self.installMonitorIfTrusted() {
                timer.invalidate()
                self.trustTimer = nil
            }
        }
    }

    @discardableResult
    private func installMonitorIfTrusted() -> Bool {
        if monitor != nil { return true }
        guard AXIsProcessTrusted() else { return false }
        // 注意：全局监视器收不到本 App 自己的事件，且监听键盘事件需要「辅助功能」授权
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, self.enabled else { return }
            if self.modifierKeyCodes.contains(event.keyCode) { return }
            self.burst()
        }
        if monitor != nil {
            // 启动时没授权、这里是用户后来在系统设置里打开开关才走到的：
            // 补一行日志，否则日志里只剩启动那行 trusted=false，看不出后来其实已经好了
            if !launchTrusted {
                launchTrusted = true
                appendLog("授权就绪：监听已装上，屏幕录制=\(pmScreenRecordingGranted())")
            }
            updateStatusIcon()
        }
        return monitor != nil
    }

    // MARK: 迸发

    /// Chromium / Electron（VS Code、Cursor、Chrome…）默认不构建完整无障碍树，
    /// 需要按进程显式开启，之后 AX 才能给出文本插入点。
    /// 两个属性分别是旧版和新版 Chromium 的开关，一起设上保险；
    /// 首次还额外在焦点窗口上设一遍——部分 Chromium 版本只认窗口上的开关。
    /// 开启是异步的：树重建完成前取点仍会失败，所以每次失败都重试，切回该 App 时计数重置。
    ///
    /// 微信这类自绘 UI 的 App 两个属性都返回「未实现 / 不支持」，也就是根本没有开树开关。
    /// 这种情况记进 axEnablementUnsupported，不再无谓重试（否则每次按键都要白跑两趟 AX）。
    @discardableResult
    private func enableEnhancedAccessibility(for pid: pid_t) -> [String] {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return [] }
        guard !axEnablementUnsupported.contains(pid) else { return [] }
        let attempts = enhancedUIApps[pid] ?? 0
        guard attempts < maxEnhancedUIAttempts else { return [] }
        enhancedUIApps[pid] = attempts + 1

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axMessagingTimeout)

        var requests = ["AXEnhancedUserInterface", "AXManualAccessibility"]
        if attempts == 0 { requests.append("window:AXEnhancedUserInterface") }

        var report: [String] = []
        var blockedEverywhere = true
        for request in requests {
            let onWindow = request.hasPrefix("window:")
            let attribute = (onWindow ? String(request.dropFirst(7)) : request) as CFString
            guard let target = onWindow
                    ? axChild(appElement, kAXFocusedWindowAttribute as CFString)
                    : appElement
            else {
                report.append("开\(request)=取不到焦点窗口")
                blockedEverywhere = false
                continue
            }
            if onWindow { AXUIElementSetMessagingTimeout(target, axMessagingTimeout) }
            let error = AXUIElementSetAttributeValue(target, attribute, kCFBooleanTrue)
            report.append("开\(request)=\(error.rawValue)")
            // -25205 = 属性不支持，-25208 = 未实现：这类错误重试多少次都一样
            if error.rawValue != -25205 && error.rawValue != -25208 { blockedEverywhere = false }
        }
        if blockedEverywhere {
            axEnablementUnsupported.insert(pid)
            report.append("该 App 没有开树开关，停止重试")
        }
        return report
    }

    private func enableEnhancedAccessibilityForFrontmost() -> [String] {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return [] }
        return enableEnhancedAccessibility(for: pid)
    }

    /// 诊断用：取不到插入点、或只拿到「文本框左端」近似值时，自动 dump 一次该 App 的无障碍树。
    /// 每个进程只 dump 一次，避免同一个 App 反复刷同样的内容。
    private func scheduleDiagnosticDump(for resolution: CaretResolution?) {
        guard followCaret, !isDumping, let resolution else { return }
        guard resolution.point == nil || resolution.strategy.contains("近似") else { return }
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != 0,
              !dumpedPids.contains(pid) else { return }
        dumpedPids.insert(pid)
        isDumping = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            dumpFrontmostAppAccessibility()
            DispatchQueue.main.async { self?.isDumping = false }
        }
    }

    /// 取点失败时把诊断轨迹写进日志，方便定位是哪一层断掉的。
    /// 全程走像素回落的 App（微信）每次按键都会走到这里，所以要节流，
    /// 否则几秒钟就能把日志刷成几万行、把有用的信息埋掉。
    private func writeFailureLog(_ trace: [String]) {
        let now = Date()
        guard now.timeIntervalSince(lastFailureLogAt) > 3 else { return }
        lastFailureLogAt = now
        appendLog("取点失败（AX 层未命中，已交由像素回落）\n  " + trace.joined(separator: "\n  "))
    }

    private func appendLog(_ body: String) {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/PowerMode.log")
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = "[\(stamp)] \(body)\n"
        guard let data = text.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            let size = (try? handle.seekToEnd()) ?? 0
            if size > 256 * 1024 { try? handle.truncate(atOffset: 0) }  // 别让日志无限长大
            handle.write(data)
        } else {
            try? data.write(to: url)
        }
    }

    private func burst() {
        let app = NSWorkspace.shared.frontmostApplication
        // 插入点优先，取不到退回鼠标位置
        let enableReport = followCaret ? enableEnhancedAccessibilityForFrontmost() : []
        // Dump 期间跳过取点，避免两处 AX 调用互相干扰、也避免按键被拖住
        let resolution = (followCaret && !isDumping) ? resolveCaret() : nil

        // 取点优先级：AX 精确插入点 > 像素插入点 > 点击锚点 > AX 近似值 > 鼠标。
        // 像素结果排在 AX 近似值前面，因为「文本框左端近似」只能保证落在框里，
        // 而像素结果是真正跟踪到插入符的；点击锚点同理，它至少落在输入框内。
        var screenPoint: CGPoint?
        var source: String?
        if let point = resolution?.point, resolution?.strategy.contains("近似") == false {
            screenPoint = point
            source = "文本插入点（\(resolution?.strategy ?? "")）"
        }

        let pixelAvailable = needsPixelFallback(app)
        if screenPoint == nil, pixelAvailable,
           let sample = pixelTracker.cached(maxAge: pixelCaretMaxAge) {
            screenPoint = cocoaPoint(fromAXScreen: sample.point)
            source = "像素插入点"
        }

        // 像素通道已纳入、但还没产出样本（刚点进输入框，点击播种还没落地）：
        // 先用点击锚点顶着。点击处就在输入框里、离插入符只差一个字，
        // 比「鼠标现在在哪」靠谱——鼠标很可能早就挪开了。
        if screenPoint == nil, pixelAvailable,
           let anchor = lastClickAnchor, anchor.pid == app?.processIdentifier,
           Date().timeIntervalSince(anchor.stamp) <= clickAnchorMaxAge {
            screenPoint = cocoaPoint(fromAXScreen: anchor.point)
            source = "点击锚点（像素待就绪）"
        }

        if screenPoint == nil, let point = resolution?.point {
            screenPoint = point
            source = "文本插入点（\(resolution?.strategy ?? "")）"
        }

        // AX 连续拿不到精确插入点就自动纳入像素回落；拿到精确值则清零
        if let pid = app?.processIdentifier {
            if resolution?.point != nil, resolution?.strategy.contains("近似") == false {
                axMissStreak[pid] = 0
            } else {
                axMissStreak[pid, default: 0] += 1
            }
        }

        if screenPoint == nil {
            screenPoint = NSEvent.mouseLocation
            source = "鼠标（插入点不可用）"
            if followCaret, let trace = resolution?.trace {
                writeFailureLog(enableReport + trace)
            }
        }
        scheduleDiagnosticDump(for: resolution)

        // 像素通道：本次先用手上这份结果（0 延迟），同时在后台拍一帧更新缓存，
        // 供下一次按键使用。树重建 / 差分都是异步的，下一键就会更准。
        if pixelAvailable, let pid = app?.processIdentifier, !isDumping {
            pixelTracker.probe(pid: pid, delay: 0.09)
        }

        guard let screenPoint else { return }
        let resolvedSource = source ?? "—"

        // 取点来源变了就记一行，便于事后从日志确认每个 App 实际走的是哪条通道
        if resolvedSource != lastSource { appendLog("取点来源：\(resolvedSource)") }
        lastSource = resolvedSource
        sourceItem.title = "当前取点：\(resolvedSource)"

        guard let entry = overlays.first(where: { $0.screen.frame.contains(screenPoint) }) ?? overlays.first
        else { return }
        let inWindow = entry.window.convertPoint(fromScreen: screenPoint)
        let origin = entry.view.convert(inWindow, from: nil)  // isFlipped 已生效，y 向下
        entry.view.particles.append(contentsOf: spawnBurst(presets[presetIndex], at: origin))
        entry.view.setNeedsDisplay(entry.view.bounds)
        startFrameLoop()
    }

    // MARK: 帧循环

    private func startFrameLoop() {
        guard frameTimer == nil else { return }
        lastTick = Date()
        // .common 模式：打开菜单 / 滚动时特效不会卡住
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func tick() {
        let now = Date()
        // 按真实间隔推进物理并截断超长帧（合盖唤醒后不要一次性补一大段位移）
        let step = min(now.timeIntervalSince(lastTick) * 60, 6)
        lastTick = now

        var alive = false
        for entry in overlays {
            var list = entry.view.particles
            guard !list.isEmpty else { continue }
            let bounds = entry.view.bounds.insetBy(dx: -60, dy: -60)
            for i in list.indices.reversed() {
                if !list[i].fixed {
                    list[i].x += list[i].vx * step
                    list[i].y += list[i].vy * step
                    list[i].vy += list[i].gravity * step
                }
                list[i].alpha *= pow(list[i].decay, step)  // 按 dt 归一化，帧率无关
                if list[i].alpha < 0.05 || !bounds.contains(NSPoint(x: list[i].x, y: list[i].y)) {
                    list.remove(at: i)
                }
            }
            entry.view.particles = list
            entry.view.setNeedsDisplay(entry.view.bounds)
            if !list.isEmpty { alive = true }
        }

        if !alive {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    // MARK: 叠加层

    private func rebuildOverlays() {
        for entry in overlays { entry.window.orderOut(nil) }
        overlays = NSScreen.screens.map { screen in
            let window = OverlayWindow(contentRect: screen.frame, styleMask: .borderless,
                                       backing: .buffered, defer: false)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true          // 鼠标事件穿透到下层 App
            window.level = .screenSaver               // 盖在普通窗口和菜单栏之上
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            let view = ParticleView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            window.contentView = view
            window.orderFrontRegardless()
            return (screen, window, view)
        }
    }

    // MARK: 菜单栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let menu = NSMenu()

        toggleItem = NSMenuItem(title: "开启打字特效", action: #selector(toggleEnabled), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.state = .on
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        caretItem = NSMenuItem(title: "跟随文本插入点", action: #selector(toggleFollowCaret), keyEquivalent: "")
        caretItem.target = self
        caretItem.state = followCaret ? .on : .off
        menu.addItem(caretItem)

        sourceItem = NSMenuItem(title: "当前取点：\(lastSource)", action: nil, keyEquivalent: "")
        sourceItem.isEnabled = false
        menu.addItem(sourceItem)

        pixelCaretItem = NSMenuItem(title: "像素取点（适配微信等无文字无障碍通道的 App）",
                                    action: #selector(togglePixelCaret), keyEquivalent: "")
        pixelCaretItem.target = self
        pixelCaretItem.state = pixelCaretEnabled ? .on : .off
        menu.addItem(pixelCaretItem)

        screenRecordingItem = NSMenuItem(title: screenRecordingTitle(),
                                         action: #selector(requestScreenRecording), keyEquivalent: "")
        screenRecordingItem.target = self
        menu.addItem(screenRecordingItem)

        let dump = NSMenuItem(title: "诊断：Dump 前台 App 无障碍树（3 秒后）",
                              action: #selector(dumpAccessibilityTree), keyEquivalent: "")
        dump.target = self
        menu.addItem(dump)

        menu.addItem(.separator())

        let presetRoot = NSMenuItem(title: "特效风格", action: nil, keyEquivalent: "")
        let presetMenu = NSMenu()
        for (index, preset) in presets.enumerated() {
            let item = NSMenuItem(title: preset.name, action: #selector(selectPreset(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == presetIndex ? .on : .off
            presetMenu.addItem(item)
            presetItems.append(item)
        }
        presetRoot.submenu = presetMenu
        menu.addItem(presetRoot)

        menu.addItem(.separator())

        let auth = NSMenuItem(title: "辅助功能授权…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        auth.target = self
        menu.addItem(auth)

        let restart = NSMenuItem(title: "重新检测权限", action: #selector(recheckPermission), keyEquivalent: "")
        restart.target = self
        menu.addItem(restart)

        menu.addItem(.separator())

        versionItem = NSMenuItem(title: versionTitle(), action: #selector(showVersionInfo), keyEquivalent: "")
        versionItem.target = self
        menu.addItem(versionItem)

        let quit = NSMenuItem(title: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        // 没有辅助功能授权时监听根本没装上，特效一次都不会触发。
        // 这时候必须让图标一眼看出不对劲，否则太容易被误判成「特效坏了」。
        let symbol: String
        if monitor == nil {
            symbol = "exclamationmark.triangle"
        } else {
            symbol = enabled ? "sparkles" : "bolt.slash"
        }
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Power Mode")
        var lines: [String] = []
        if monitor == nil {
            lines.append("缺少「辅助功能」授权，监听未生效（特效不会触发）")
            lines.append("处理：点「重新检测权限」，在系统设置的列表中把本 App 删掉再重新添加")
        } else {
            lines.append(enabled ? "已开启" : "已关闭")
        }
        if followCaret {
            if !pixelCaretEnabled {
                lines.append("取点：仅 AX（像素取点已关）")
            } else if !pmScreenRecordingGranted() {
                lines.append("取点：AX；微信等 App 需「屏幕录制」授权")
            } else {
                lines.append("取点：AX + 像素回落")
            }
        }
        lines.append(versionTitle())
        statusItem.button?.toolTip = "Power Mode：" + lines.joined(separator: "\n")
        screenRecordingItem?.title = screenRecordingTitle()
    }

    // MARK: 版本信息

    /// 版本号直接读 bundle，不在源码里另抄一份——抄一份迟早会和 Info.plist 写歪。
    /// 直接运行 Contents/MacOS 下的二进制时 Bundle.main 仍解析到 .app 包，所以照样读得到。
    private func appVersion() -> (short: String, build: String) {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "未知",
                info?["CFBundleVersion"] as? String ?? "未知")
    }

    private func versionTitle() -> String {
        let v = appVersion()
        return "版本 \(v.short)（构建 \(v.build)）"
    }

    /// 点一下版本号，给出「这一版是什么、权限齐不齐」的一览。
    /// 这两件事反复造成误判——跑的是旧版、或者授权已被重新编译推翻——放在一处随时能查，
    /// 比让人去翻日志文件强。
    @objc private func showVersionInfo() {
        let v = appVersion()
        var lines = ["版本：\(v.short)（构建 \(v.build)）"]

        if let exe = Bundle.main.executableURL {
            lines.append("位置：\(exe.path)")
            let modified = try? exe.resourceValues(forKeys: [.contentModificationDateKey])
                .contentModificationDate
            if let modified {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                lines.append("构建于：\(formatter.string(from: modified))")
            }
        }

        lines.append("")
        lines.append(AXIsProcessTrusted()
            ? "辅助功能：已授权"
            : "辅助功能：未授权 —— 特效不会触发")
        lines.append(pmScreenRecordingGranted()
            ? "屏幕录制：已授权"
            : "屏幕录制：未授权 —— 微信等 App 无特效")
        lines.append(pixelCaretEnabled ? "像素取点：已开启" : "像素取点：已关闭")
        if lastSource != "—" { lines.append("最近取点：\(lastSource)") }

        let alert = NSAlert()
        alert.messageText = "Power Mode \(v.short)"
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "好")
        // 菜单栏 App 是 accessory（LSUIElement），不主动到前台的话弹窗可能被压在别的窗口后面
        alert.window.level = .floating
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        alert.runModal()
    }

    @objc private func toggleEnabled() {
        enabled.toggle()
        toggleItem.state = enabled ? .on : .off
        if !enabled {
            for entry in overlays {
                entry.view.particles.removeAll()
                entry.view.setNeedsDisplay(entry.view.bounds)
            }
        }
        updateStatusIcon()
    }

    @objc private func toggleFollowCaret() {
        followCaret.toggle()
        caretItem.state = followCaret ? .on : .off
    }

    @objc private func togglePixelCaret() {
        pixelCaretEnabled.toggle()
        pixelCaretItem.state = pixelCaretEnabled ? .on : .off
        if !pixelCaretEnabled { pixelTracker.reset() }
        updateStatusIcon()
    }

    private func screenRecordingTitle() -> String {
        pmScreenRecordingGranted()
            ? "屏幕录制：已授权（像素取点可用）"
            : "屏幕录制：未授权 → 点此授权（微信等 App 需要它）"
    }

    @objc private func requestScreenRecording() {
        if !pmScreenRecordingGranted() {
            // 首次调用会弹系统授权窗；用户没点也没关系，菜单里可以随时再来
            _ = pmRequestScreenRecording()
        }
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
        screenRecordingItem.title = screenRecordingTitle()
    }

    /// 延迟 3 秒再抓：菜单一关，用户来得及点进目标输入框
    @objc private func dumpAccessibilityTree() {
        sourceItem.title = "当前取点：3 秒后 Dump，请点进要诊断的输入框"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            dumpFrontmostAppAccessibility()
            self?.sourceItem.title = "已写入 ~/Library/Logs/PowerModeDump.log"
        }
    }

    @objc private func selectPreset(_ sender: NSMenuItem) {
        presetIndex = sender.tag
        for item in presetItems { item.state = item.tag == presetIndex ? .on : .off }
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc private func recheckPermission() {
        if installMonitorIfTrusted() {
            if let timer = trustTimer { timer.invalidate(); trustTimer = nil }
        } else {
            startKeyMonitoring()
        }
        updateStatusIcon()
    }
}

// MARK: - 入口

let app = NSApplication.shared
app.setActivationPolicy(.accessory)  // 只驻留菜单栏，不占 Dock
let delegate = AppDelegate()
app.delegate = delegate
app.run()
