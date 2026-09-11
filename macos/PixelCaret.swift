//
//  PixelCaret.swift —— 像素级插入点定位
//
//  有些 App 完全没实现「文字无障碍」通道，AX 再怎么问也问不到插入点：
//
//    · 微信 4.x（xwechat 架构）：主窗口内容由一个自绘框架渲染，
//      AXFocusedUIElement / AXFocusedWindow 都返回空值，整棵无障碍树里
//      连一个带文本区间的元素都没有。AXEnhancedUserInterface 返回
//      「未实现」(-25208)、AXManualAccessibility 返回「不支持」(-25205)，
//      说明它根本不是 Chromium 系，没有可以打开的开关。
//
//    · Electron / Chromium 系（VS Code、Cursor、Trae、企业微信…）：
//      开关能设上（AXManualAccessibility = 0），但整棵树只有一个空壳：
//      每个节点都报 range=0,0，AXBoundsForRange 一律返回哨兵矩形
//      (0, 屏高) 0x0。取不到真实文本几何。
//
//  这两类 App 只剩一条路：别问 App，直接看屏幕。
//
//  做法是「按键锚定的闪烁差分」：
//    按键后 ~90ms 截一帧，跟上一帧逐像素比。差分里同时包含
//      (a) 刚打进去的那个字
//      (b) 插入符移动前 / 移动后的样子
//    插入符是一根细长竖线，形状特征极强（宽 1~3pt、高 16~18pt），
//    因此能从「变化块」里被稳定地分离出来。
//
//  为什么按键当帧还能 0 延迟：用户按下第 N 个键时，插入符正好停在第
//  N 个字的插入点上——这正是上一轮探测（第 N-1 个键之后）算出来的位置。
//  于是「按键先用缓存 → 后台探测更新缓存」这个循环天然自洽。
//
//  截取用 CGWindowListCreateImage 并指定窗口号：只拿目标窗口自己的内容，
//  盖在上面的粒子叠加层不会被拍进去，也就不会自己干扰自己。
//
//  需要「屏幕录制」授权（TCC）。未授权时所有接口返回 nil，调用方会
//  自动退回其他取点策略。
//

import AppKit
import CoreGraphics
import Foundation

// MARK: - 屏幕录制授权

/// 是否已获得「屏幕录制」授权
func pmScreenRecordingGranted() -> Bool {
    CGPreflightScreenCaptureAccess()
}

/// 申请「屏幕录制」授权；首次调用会弹出系统授权窗
@discardableResult
func pmRequestScreenRecording() -> Bool {
    CGRequestScreenCaptureAccess()
}

// MARK: - 目标窗口

/// 一个可供截取的窗口。bounds 用 CG 全局显示坐标（原点在主屏左上角、y 向下），
/// 与 AX 屏幕坐标是同一套，两边可以直接换算。
struct PMWindow {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
}

/// 取某个进程最靠前的「普通窗口」：窗口层为 0、面积最大。
/// 微信的状态栏图标、悬浮工具条这类小窗口会被尺寸门槛挡掉。
func pmFrontWindow(pid: pid_t) -> PMWindow? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                kCGNullWindowID) as? [[String: Any]] else { return nil }
    var best: PMWindow?
    var bestArea: CGFloat = 0
    for entry in list {
        guard let owner = entry[kCGWindowOwnerPID as String] as? pid_t, owner == pid,
              let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
              let number = entry[kCGWindowNumber as String] as? CGWindowID,
              let box = entry[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
        let rect = CGRect(x: box["X"] ?? 0, y: box["Y"] ?? 0,
                          width: box["Width"] ?? 0, height: box["Height"] ?? 0)
        guard rect.width >= 160, rect.height >= 120 else { continue }
        let area = rect.width * rect.height
        if area > bestArea {
            bestArea = area
            best = PMWindow(id: number, pid: pid, bounds: rect)
        }
    }
    return best
}

// MARK: - 灰度帧

/// 一帧灰度图。origin 是这一帧左上角在 CG 全局坐标里的位置（pt），
/// scale 是「图像像素 / 屏幕 pt」（Retina 上通常是 2）。
struct PMFrame {
    let width: Int
    let height: Int
    let origin: CGPoint
    let scale: CGFloat
    let gray: [UInt8]
}

// CGWindowListCreateImage 自 macOS 15 起在 SDK 里被标为废弃，编译器直接报错。
// 它仍是唯一能「只截指定窗口、不含遮挡物」的接口（ScreenCaptureKit 更现代但要
// 求更高的系统版本），所以用符号直连绕开废弃标记。线上行为不受影响。
@_silgen_name("CGWindowListCreateImage")
private func pmWindowListCreateImage(_ screenBounds: CGRect, _ listOption: CGWindowListOption,
                                     _ windowID: CGWindowID,
                                     _ imageOption: CGWindowImageOption) -> Unmanaged<CGImage>?

/// 截取目标窗口的内容。region 传 nil 截整窗，否则只截窗口内的相对区域（pt）。
/// 只截目标窗口自身，盖在它上面的其他窗口（包括本 App 的粒子层）不会被拍进来。
/// 偶发返回 nil（窗口正在重绘 / 切换前台），内部重试几次。
func pmCapture(_ window: PMWindow, region: CGRect? = nil, retries: Int = 5) -> PMFrame? {
    guard pmScreenRecordingGranted() else { return nil }

    let local = (region ?? CGRect(origin: .zero, size: window.bounds.size))
        .intersection(CGRect(origin: .zero, size: window.bounds.size))
    guard local.width >= 8, local.height >= 8 else { return nil }
    let target = CGRect(x: window.bounds.minX + local.minX,
                        y: window.bounds.minY + local.minY,
                        width: local.width, height: local.height)

    for _ in 0..<max(1, retries) {
        if let unmanaged = pmWindowListCreateImage(target, .optionIncludingWindow, window.id,
                                                   [.boundsIgnoreFraming, .bestResolution]) {
            let image = unmanaged.takeRetainedValue()
            let width = image.width, height = image.height
            if width > 0, height > 0 {
                var buffer = [UInt8](repeating: 0, count: width * height)
                let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
                    guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue)
                    else { return false }
                    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                    return true
                }
                if drawn {
                    let scale = CGFloat(width) / target.width
                    return PMFrame(width: width, height: height,
                                   origin: target.origin, scale: scale, gray: buffer)
                }
            }
        }
        usleep(30_000)
    }
    return nil
}

// MARK: - 差分求插入点

struct PMCaretHit {
    /// AX 屏幕坐标（原点主屏左上、y 向下）
    let point: CGPoint
    /// 这一帧里变化的像素总数。越少说明画面越干净：纯插入符闪烁约 200 上下，
    /// 掺了字形重绘就会明显变大——连拍选优就是按这个值排序的。
    let changed: Int
    /// 选中竖条的宽度（px）。真插入符很窄（2x 下 3~6px），
    /// 明显更宽的多半是两根挨在一起的东西被连成了块。
    let width: Int
    /// 这一帧的结果够不够可信，可以拿去覆盖缓存。
    ///
    /// 画面脏的时候（聊天区在放动画、视频、表情）容易混进假阳性，而假阳性一旦写进缓存，
    /// 后续每一帧都会以它为锚继续「靠近上次位置」，于是一路错下去、再也回不来
    /// ——实测就是这样从输入框漂到消息区的。所以脏帧只用来**显示**，不拿来**记忆**：
    /// 缓存里保留上一个干净结果，等下一帧干净信号再更新。
    let trusted: Bool
    /// 判定过程摘要，写日志 / 诊断用
    let detail: String
}

/// 插入符的物理尺度（px）。Retina 下插入符约 1~3pt 宽、16~18pt 高，
/// 也就是 2~6px 宽、32~36px 高；这里的阈值对 1x / 2x 都留了余量。
private let pmCaretMinRunPx = 12
private let pmCaretMaxWidthPx = 12
/// 插入符高度的绝对上限（px）。滚动条、气泡描边这类长竖线远超字体高度，
/// 必须用硬上限兜住：一旦画面里「只有一根竖线」，它的高度就会成为字体高度的
/// 基准，从而把自己洗白成合法插入符。播种用的区域很窄，正好容易撞上这种情况。
private let pmCaretMaxHeightPx = 96
/// 「这一帧可信」对高度的要求：选中竖条的高度必须落在
/// `[pmCaretTrustLowRatio, pmCaretTrustHighRatio] × 字体高度` 里。
/// 取 0.75 是因为实测真插入符的高度几乎正好等于字体高度（比值 1.00），
/// 而混进来的假阳性都是 0.39 / 0.48 / 0.63 这类明显偏矮的碎片，分得很开。
/// 上界放到 1.45 是为了容忍抗锯齿把插入符画粗一两像素。
private let pmCaretTrustLowRatio = 0.75
private let pmCaretTrustHighRatio = 1.45
/// 「这一帧可信」对候选数量的要求。真插入符出现时画面通常只有 1~3 个候选；
/// 冒出十几个候选基本就是大块内容在动。
private let pmCaretTrustMaxCandidates = 8
/// 上一次落点的纵向吸附半径，按**字体高度**取（而不是绝对值），这样 1x / 2x、
/// 大字号小字号都自适应。插入符换行时 y 会跳一行，所以容差取一行多一点。
private let pmCaretLineGateRatio = 1.35
/// 从「变化块右缘」往左回退的上限：纯插入符块退到左缘（真正的插入点），
/// 万一插入符和左边的字形粘成一块，也只退这么多，不会退到字形上去。
private let pmCaretBackoffPx = 8
/// 灰度差阈值。低于这个值视为抗锯齿噪声。
private let pmChangeThreshold = 14

/// 点击后连拍的时间点（秒，相对 mouseUp）。
/// 插入符半个闪烁周期约 0.53s，所以 0.70s 的窗口必定跨过一次翻转；
/// 0.07s 的采样间隔保证翻转那一刻一定被夹在相邻两帧之间。
let PMSeedDelays: [TimeInterval] =
    [0.10, 0.17, 0.24, 0.31, 0.38, 0.45, 0.52, 0.59, 0.66, 0.73, 0.80]

/// 变化像素少到这个量级，基本可以断定画面里只有插入符在动，可以立即收工
let pmCaretCleanChangePx = 420

/// 播种能接受的「变化量」上限。真插入符闪一下约 100~250px（大字号翻倍也就 400 上下），
/// 超过这个量说明这一对里还掺着别的东西在重绘，形状判据就不可信了。
/// 宁可判定为「没找到」——退到点击锚点的落点也基本是对的，
/// 而认错一根竖线会把粒子甩到无关的位置上。
let pmSeedAcceptChangePx = 1200

/// 播种时能接受的竖条宽度上限（px）。比打字路径的 12 更紧：
/// 播种场景下插入符是单独在闪的，没有任何理由变宽，收紧了才能挡掉
/// 「两根相邻细线被连成一块」这种假阳性。实测真插入符在 2x 下是 3~6px。
let pmSeedMaxCaretWidthPx = 8

/// 播种时插入符被认为仍「落在点击点附近」的横向宽容度（pt）。
/// 点击处到插入符最多隔一个字宽；留得宽一点是为了容忍「点在文本末尾右边的空白处、
/// 插入符跳回行尾」这种情况。
let pmSeedClickSlack: CGFloat = 260

/// 播种的两级取景范围（半宽 / 半高，pt）。0 级紧贴点击处，1 级放宽兜底。
/// 两级同时开拍，谁先拿到干净的插入符信号谁赢。
let pmSeedPhases: [(halfWidth: CGFloat, halfHeight: CGFloat)] = [(78, 30), (190, 48)]

/// 前后两帧差分，定位文本插入点。返回 nil 表示这一次没有可信信号。
///
/// hintX / hintY 是上一次算出的插入点在图像像素下的坐标，用来把候选收敛到「上次那一带」。
/// - hintX 解决「插入符刚移走、但被删掉的字还留在右边」：退格时被删字的残影也是窄高的，
///   插入符在它左边，单看「最右边」会选错。
/// - hintY 解决「落点漂到别的区域后回不来」：只比横向的话，一旦上次落点被噪声带走，
///   「靠近上次位置」的候选集就是空的，于是退化成「全屏取最右」，而最右那个很可能
///   正是别处动画留下的碎片。加上纵向（同一行）约束后，远处碎片直接出局。
///
/// maxWidthPx 是竖条宽度的上限。打字时取默认值（宽容一些，插入符有时会和
/// 紧邻的字形粘成一块）；点击播种时收得更紧，因为那里插入符是单独闪的，
/// 不该有理由变宽——收紧能挡掉「两根相邻的细线被连成一块」这类假阳性。
func pmLocateCaret(previous: PMFrame, current: PMFrame,
                   hintX: CGFloat? = nil, hintY: CGFloat? = nil,
                   changedCap: Int = 140_000,
                   maxWidthPx: Int = pmCaretMaxWidthPx) -> PMCaretHit? {
    guard previous.width == current.width, previous.height == current.height,
          previous.origin == current.origin else { return nil }

    let width = current.width, height = current.height
    let old = previous.gray, new = current.gray

    // 1) 变化掩码 + 行直方图
    var mask = [Bool](repeating: false, count: width * height)
    var rowHistogram = [Int](repeating: 0, count: height)
    var changed = 0
    for index in 0..<(width * height) {
        if abs(Int(old[index]) - Int(new[index])) > pmChangeThreshold {
            mask[index] = true
            changed += 1
            rowHistogram[index / width] += 1
        }
    }
    guard changed >= 6, changed <= changedCap else { return nil }

    // 2) 逐列找最长竖直连续段。插入符就是一根细长竖线，这是它最强的形状特征：
    //    一整列几乎全是连续的变化像素。字形笔画虽然也可能竖着，但通常更短更碎。
    struct Band {
        var minX: Int
        var maxX: Int
        var runStart: Int
        var runEnd: Int
        var width: Int { maxX - minX + 1 }
    }
    var bands: [Band] = []
    for x in 0..<width {
        var bestRun = 0, bestStart = 0
        var run = 0, start = 0
        for y in 0..<height {
            if mask[y * width + x] {
                if run == 0 { start = y }
                run += 1
                if run > bestRun { bestRun = run; bestStart = start }
            } else {
                run = 0
            }
        }
        guard bestRun >= pmCaretMinRunPx else { continue }
        if var last = bands.last, x - last.maxX <= 1 {
            last.maxX = x
            last.runStart = min(last.runStart, bestStart)
            last.runEnd = max(last.runEnd, bestStart + bestRun - 1)
            bands[bands.count - 1] = last
        } else {
            bands.append(Band(minX: x, maxX: x,
                              runStart: bestStart, runEnd: bestStart + bestRun - 1))
        }
    }
    guard !bands.isEmpty else { return nil }

    // 2b) 笔画高度中位数 ≈ 这一屏文字的字体高度。插入符必然和字体高度相当；
    //     滚动条、气泡描边这类长竖线明显偏高，字形碎片明显偏矮，用这个基准一次滤掉。
    //     取中位数而不是平均值，是为了不让少数极长的竖线把基准带偏；
    //     取中位数之前先剔掉「高得不像字」的竖线——否则在只有一根滚动条在动的
    //     小区域里，滚动条自己就是唯一样本，会顺理成章地成为基准。
    let allHeights = bands.map { $0.runEnd - $0.runStart + 1 }
    let textHeights = allHeights.filter { $0 <= pmCaretMaxHeightPx }.sorted()
    let baseline = textHeights.isEmpty ? allHeights.sorted() : textHeights
    let fontHeight = Double(baseline[baseline.count / 2])

    func meanGray(_ band: Band, _ buffer: [UInt8]) -> Double {
        var sum = 0, count = 0
        for y in band.runStart...band.runEnd {
            for x in band.minX...band.maxX {
                sum += Int(buffer[y * width + x])
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) : 0
    }

    // 2c) 只保留「新出现」的竖条。这一步是必须的：退格时插入符左移，
    //     它原来待的位置也整块变亮，同样是一根细高竖条——单看形状分不出来。
    //     但两者的明暗方向正好相反：真正的新插入符是「由亮变暗」，
    //     旧位置的残影是「由暗变亮」。用两帧的均值一比就分开了。
    let narrow = bands.filter { $0.width <= maxWidthPx }
    var pool = narrow.filter { meanGray($0, new) + 4 < meanGray($0, old) }
    if pool.isEmpty {
        // 兜底（插入符与文字同色重叠、插入符本来就亮着）：放宽到「该处确实是暗色块」
        pool = narrow.filter { meanGray($0, new) < 128 }
    }
    guard !pool.isEmpty else { return nil }

    // 3) 尺寸收敛到「插入符的样子」：够窄，且高度接近字体高度，
    //    同时不超过绝对上限（长竖线在 2b 里可能已经把基准带偏，这里再兜一道）
    let shapeLimit = min(fontHeight * 1.6, Double(pmCaretMaxHeightPx))
    let shaped = pool.filter { band in
        let height = Double(band.runEnd - band.runStart + 1)
        return height >= fontHeight * 0.55 && height <= shapeLimit
    }
    if !shaped.isEmpty { pool = shaped }

    // 4) 刚敲字的那一行。只有在这一行确实是「单行高」时才拿它做偏好过滤；
    //    如果峰值行跨了几十上百像素，说明这一帧有好几处内容在变
    //    （聊天列表、时间戳、未读角标…），此时行信息没有参考价值，直接跳过。
    let peakRow = rowHistogram.indices.max { rowHistogram[$0] < rowHistogram[$1] } ?? 0
    var lineTop = peakRow, lineBottom = peakRow
    while lineTop > 0, rowHistogram[lineTop - 1] > 0 { lineTop -= 1 }
    while lineBottom < height - 1, rowHistogram[lineBottom + 1] > 0 { lineBottom += 1 }
    if lineBottom - lineTop + 1 <= 60 {
        let slack = 4
        let onLine = pool.filter { $0.runStart <= lineBottom + slack && $0.runEnd >= lineTop - slack }
        if !onLine.isEmpty { pool = onLine }
    }

    // 5) 纵向闸门：先把候选收敛到「上次落点所在的那一行」。
    //    只比横向是不够的——一旦上次落点被噪声带偏，横向谁也挨不上，就会退化成
    //    「全屏取最右」，而最右那个往往正是别处动画留下的碎片。实测落点就是这么
    //    从微信输入框（y≈782）跑到消息区（y≈650）去的。
    //    容差按字体高度取，这样 1x/2x、大小字号都自适应；取一行多一点是为了
    //    让插入符换行时仍然跟得住。
    let centerY: (Band) -> CGFloat = { CGFloat($0.runStart + $0.runEnd) / 2 }
    if let hintY {
        let tolerance = max(fontHeight * pmCaretLineGateRatio, Double(pmCaretMinRunPx))
        let onLine = pool.filter { abs(centerY($0) - hintY) <= CGFloat(tolerance) }
        if !onLine.isEmpty { pool = onLine }
    }

    // 6) 挑一个：打字时插入符就在上次位置附近（横向两三个字之内），
    //    优先在这一小段里取最右边；实在没有才放宽到整行取最右。
    let near = hintX.map { hint in pool.filter { abs(CGFloat($0.maxX) - hint) <= 60 } } ?? []
    let chosen = (near.isEmpty ? pool : near).max { $0.maxX < $1.maxX }!

    // 7) 这一帧够不够可信，也就是「能不能拿去覆盖缓存」。
    //    判据是选中竖条的高度要接近字体高度（真插入符几乎正好等于字体高度），
    //    且候选别太多（十几个候选基本就是大块内容在动）。
    let chosenHeight = Double(chosen.runEnd - chosen.runStart + 1)
    let heightRatio = fontHeight > 0 ? chosenHeight / fontHeight : 0
    let trusted = heightRatio >= pmCaretTrustLowRatio
        && heightRatio <= pmCaretTrustHighRatio
        && pool.count <= pmCaretTrustMaxCandidates

    // 8) 空块右缘往左回退，落到插入点上
    let backoff = min(chosen.width, pmCaretBackoffPx)
    let xPx = chosen.maxX + 1 - backoff
    let yPx = (chosen.runStart + chosen.runEnd) / 2
    let point = CGPoint(x: current.origin.x + (CGFloat(xPx) + 0.5) / current.scale,
                        y: current.origin.y + (CGFloat(yPx) + 0.5) / current.scale)
    let detail = "块 px(\(chosen.minX)…\(chosen.maxX))x(\(chosen.runStart)…\(chosen.runEnd))"
        + " 宽\(chosen.width) 高\(chosen.runEnd - chosen.runStart + 1)"
        + " 字体高\(Int(fontHeight)) 高比\(Int(heightRatio * 100))%"
        + " 候选\(pool.count)/\(narrow.count)/\(bands.count)"
        + " 变化\(changed)px 缩放\(current.scale)"
    return PMCaretHit(point: point, changed: changed, width: chosen.width,
                      trusted: trusted, detail: detail)
}

/// 只数两帧之间有多少像素变了，不做任何判定。诊断用：
/// 用来区分「这一带画面根本没动（没有插入符 / 插入符不闪）」和
/// 「画面在动、但动的不是插入符的形状」——这两种情况的处置完全不同。
func pmCountChanged(_ a: PMFrame, _ b: PMFrame) -> Int {
    guard a.width == b.width, a.height == b.height else { return -1 }
    var count = 0
    for index in 0..<(a.width * a.height)
    where abs(Int(a.gray[index]) - Int(b.gray[index])) > pmChangeThreshold {
        count += 1
    }
    return count
}

/// 从「点击后的连拍」里恢复插入符。相邻两帧相减，插入符闪烁翻转的那一对
/// 只会留下一根细高竖条——是最干净的一类信号；另外也拿首帧去比每一帧，
/// 覆盖「点击那一刻插入符还没画出来、后面才出现」的情况。
/// 多个候选同时成立时取变化像素最少的那一个（最纯的插入符信号）。
///
/// 纯函数：帧从哪来不管，方便用合成帧在 macos/tests 里确定性验证。
func pmLocateCaretFromBlink(_ frames: [PMFrame], hintX: CGFloat? = nil,
                            maxWidthPx: Int = pmCaretMaxWidthPx) -> PMCaretHit? {
    guard frames.count >= 2 else { return nil }
    var best: PMCaretHit?
    func consider(_ previous: PMFrame, _ current: PMFrame) {
        guard let hit = pmLocateCaret(previous: previous, current: current,
                                      hintX: hintX, maxWidthPx: maxWidthPx) else { return }
        if best == nil || hit.changed < best!.changed { best = hit }
    }
    for index in 1..<frames.count {
        consider(frames[index - 1], frames[index])   // 相邻对：抓闪烁翻转
        if index > 1 { consider(frames[0], frames[index]) }  // 首帧对：抓「点击后才出现」
    }
    return best
}

// MARK: - 取点器

/// 像素取点器。对调用方只暴露两件事：读缓存、发探测。
///
/// 探测跑在串行后台队列上，绝不占用主线程——主线程要留给帧循环，
/// 以及全局按键回调（卡住会连带特效掉帧）。
final class PMPixelCaretTracker {
    struct Sample {
        /// AX 屏幕坐标（原点主屏左上、y 向下）
        let point: CGPoint
        let windowID: CGWindowID
        let stamp: Date
        let detail: String
    }

    private struct State {
        var windowID: CGWindowID
        var frame: PMFrame
    }

    private let queue = DispatchQueue(label: "com.sqlsec.powermode.pixelcaret", qos: .userInitiated)
    private let lock = NSLock()

    private var sample: Sample?
    private var state: State?
    private var inFlight = false
    private var repeatRequested = false
    private var lastProbeAt = Date.distantPast

    /// 点击播种任务。用 UUID 做代次标记：换 App / 重置 / 已经命中之后，
    /// 尚未执行完的连拍步骤会因为代次对不上而自动作废。
    private var seedJob: UUID?
    private var seedWindowID: CGWindowID = 0
    private var seedClick: CGPoint?
    private var seedFrames: [[PMFrame]] = []
    private var seedPhaseClosed: [Bool] = []
    private var seedBest: PMCaretHit?
    private var seedMissLoggedAt = Date.distantPast

    /// 两次探测之间的最小间隔，避免长按时把 CPU 打满
    private let minProbeInterval: TimeInterval = 0.055

    /// 日志出口，交给主控制器写文件
    var logSink: ((String) -> Void)?

    /// 读缓存。超过 maxAge 视为过期，返回 nil。
    func cached(maxAge: TimeInterval) -> Sample? {
        lock.lock()
        defer { lock.unlock() }
        guard let sample, Date().timeIntervalSince(sample.stamp) <= maxAge else { return nil }
        return sample
    }

    /// 换 App / 关特效时清空，避免把上一个窗口的插入点用到新窗口上
    func reset() {
        lock.lock()
        sample = nil
        state = nil
        seedJob = nil
        seedFrames = []
        seedPhaseClosed = []
        seedBest = nil
        seedClick = nil
        lock.unlock()
    }

    /// 预热：只抓一帧存起来做基准，不做差分。
    /// 用在「刚切到这个 App」「鼠标刚点进输入框」之后——插入符出现/移动本身
    /// 就是一次变化，下一帧就能差分出它的位置。
    func prime(window: PMWindow?, delay: TimeInterval = 0.22) {
        guard let window else { return }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.run(window: window, prime: true)
        }
    }

    /// 按进程预热：窗口在后台队列上现查，调用方（主线程）不用等
    func prime(pid: pid_t, delay: TimeInterval = 0.22) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let window = pmFrontWindow(pid: pid) else { return }
            self.run(window: window, prime: true)
        }
    }

    /// 按键之后调用：抓一帧，跟上一帧差分，更新插入点缓存。
    func probe(window: PMWindow?, delay: TimeInterval = 0.09) {
        guard let window else { return }
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.run(window: window, prime: false)
        }
    }

    /// 按进程探测。查窗口要遍历一次窗口列表，所以放在后台队列里做，
    /// 不占用主线程（主线程上还有帧循环和全局按键回调）。
    func probe(pid: pid_t, delay: TimeInterval = 0.09) {
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, let window = pmFrontWindow(pid: pid) else { return }
            self.run(window: window, prime: false)
        }
    }

    // MARK: 点击播种
    //
    //  prime 只留下一张基准帧，缓存里并没有插入点。于是「点进输入框之后敲的第一个键」
    //  必然读不到样本，只能退回鼠标位置——特效就先落在鼠标上，等按键触发的探测慢慢
    //  把缓存填上，才回到插入符那里。这就是「刚点进去有偏移、打一会儿才正常」的来源。
    //
    //  seed 把这一步补上：点击之后不等按键，直接利用插入符的闪烁把它找出来。
    //  在点击点周围取一小片区域连拍若干帧，相邻两帧相减——插入符正好翻转的那一对
    //  会留下一根细高竖条，是纯度最高的信号。找到就写进缓存，第一个键就是准的。
    //
    //  只截点击点附近而不是整窗，一是快，二是区域里通常只有一行文字，干扰少。

    /// 点击后在点击点附近播种插入符。click 用 AX 屏幕坐标（原点主屏左上、y 向下）。
    func seed(pid: pid_t, click: CGPoint) {
        queue.async { [weak self] in
            guard let self, let window = pmFrontWindow(pid: pid) else { return }
            self.beginSeed(window: window, click: click)
        }
    }

    private func beginSeed(window: PMWindow, click: CGPoint) {
        lock.lock()
        // 这个窗口已经有插入点了，没必要再花二十几次截屏
        if let sample, sample.windowID == window.id {
            lock.unlock()
            return
        }
        let job = UUID()
        seedJob = job
        seedWindowID = window.id
        seedClick = click
        seedFrames = pmSeedPhases.map { _ in [] }
        seedPhaseClosed = pmSeedPhases.map { _ in false }
        seedBest = nil
        lock.unlock()

        // 两级区域同时开拍：小区域更干净、大区域更宽容，谁先拿到干净信号谁赢。
        // 串行排队就不会互相拖时间，代价只是每级各十来张小图。
        for phase in pmSeedPhases.indices {
            for (index, delay) in PMSeedDelays.enumerated() {
                queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.seedStep(job: job, phase: phase, index: index, window: window)
                }
            }
        }
    }

    private func seedStep(job: UUID, phase: Int, index: Int, window: PMWindow) {
        lock.lock()
        guard seedJob == job, seedWindowID == window.id, let click = seedClick,
              phase < seedFrames.count, !seedPhaseClosed[phase] else {
            lock.unlock()
            return
        }
        let previous = seedFrames[phase].last
        let first = seedFrames[phase].first
        lock.unlock()

        let region = pmSeedRegion(window: window, click: click, phase: phase)
        // 播种允许失败：这几帧拿不到，还有按键触发的常规探测兜着
        guard let frame = pmCapture(window, region: region, retries: 2) else { return }

        lock.lock()
        guard seedJob == job, !seedPhaseClosed[phase] else { lock.unlock(); return }
        seedFrames[phase].append(frame)
        var best = seedBest
        // 插入符必然落在点击点附近，拿它当 hint 把候选压到那一段
        let hint = (click.x - frame.origin.x) * frame.scale
        lock.unlock()

        var hits: [PMCaretHit] = []
        if let previous, let hit = pmLocateCaret(previous: previous, current: frame,
                                                 hintX: hint, maxWidthPx: pmSeedMaxCaretWidthPx) {
            hits.append(hit)
        }
        if index > 1, let first, let hit = pmLocateCaret(previous: first, current: frame,
                                                         hintX: hint, maxWidthPx: pmSeedMaxCaretWidthPx) {
            hits.append(hit)
        }
        for hit in hits
        where hit.changed <= pmSeedAcceptChangePx && abs(hit.point.x - click.x) <= pmSeedClickSlack {
            if best == nil || hit.changed < best!.changed { best = hit }
        }

        // 变化像素少到只剩一根插入符，说明这一对是干净的闪烁信号，立刻收工
        if let best, best.changed <= pmCaretCleanChangePx {
            commitSeed(best, window: window, job: job)
            return
        }

        lock.lock()
        guard seedJob == job else { lock.unlock(); return }
        if let best, seedBest == nil || best.changed < seedBest!.changed { seedBest = best }
        let isLast = index >= PMSeedDelays.count - 1
        if isLast { seedPhaseClosed[phase] = true }
        let allClosed = seedPhaseClosed.allSatisfy { $0 }
        let finalChoice = seedBest
        let widest = seedFrames.last ?? []
        lock.unlock()

        guard isLast, allClosed else { return }
        // 两级都采完了：有候选就用变化最小的那个，一个都没有才认定失败
        if let finalChoice {
            commitSeed(finalChoice, window: window, job: job)
        } else {
            logSeedMiss(frames: widest, click: click, window: window)
            lock.lock()
            if seedJob == job { seedJob = nil }
            lock.unlock()
        }
    }

    /// 把播种结果写进缓存并收工。已经有同窗口样本时不覆盖——那说明用户
    /// 已经开始打字了，按键触发的常规探测比点击时的位置更新。
    private func commitSeed(_ hit: PMCaretHit, window: PMWindow, job: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard seedJob == job else { return }
        seedJob = nil
        if let existing = sample, existing.windowID == window.id { return }
        sample = Sample(point: hit.point, windowID: window.id, stamp: Date(), detail: hit.detail)
        logSink?("像素取点：点击播种命中 (\(Int(hit.point.x)),\(Int(hit.point.y))) \(hit.detail)")
    }

    /// 点击点周围的一小片区域（窗口局部 pt）。两级：
    ///   0 级紧贴点击处——插入符就在那儿，区域越小越不容易把旁边的动画
    ///     （表情、进度条、正在滚动的消息）框进来；
    ///   1 级放宽——万一插入符没落在点击处（点在文本末尾右边的空白、插入符跳回行尾），
    ///     小区域会整个错过它，这时靠大区域兜住。
    private func pmSeedRegion(window: PMWindow, click: CGPoint, phase: Int) -> CGRect {
        let local = CGPoint(x: click.x - window.bounds.minX, y: click.y - window.bounds.minY)
        let size = pmSeedPhases[min(phase, pmSeedPhases.count - 1)]
        return CGRect(x: local.x - size.halfWidth, y: local.y - size.halfHeight,
                      width: size.halfWidth * 2, height: size.halfHeight * 2)
    }

    /// 播种没找到插入符。在微信里点聊天列表、点按钮都会走到这里，所以限流，
    /// 免得日志被「没找到」刷满。日志带上点击位置和这一带的实际变化量：
    ///   变化量几乎为 0  → 这一带没有会闪的插入符（点的不是输入框）
    ///   变化量不小却没有插入符形状 → 这一带在放别的东西，要再收窄区域
    private func logSeedMiss(frames: [PMFrame], click: CGPoint, window: PMWindow) {
        lock.lock()
        guard Date().timeIntervalSince(seedMissLoggedAt) > 10 else { lock.unlock(); return }
        seedMissLoggedAt = Date()
        lock.unlock()

        var maxChanged = 0
        for index in 1..<max(1, frames.count) {
            maxChanged = max(maxChanged, pmCountChanged(frames[index - 1], frames[index]))
        }
        logSink?("像素取点：点击播种未找到插入符（窗口 #\(window.id)）"
            + " 点击(\(Int(click.x)),\(Int(click.y)))"
            + " 取到\(frames.count)帧 相邻帧最大变化\(maxChanged)px")
    }

    // MARK: 内部

    private func run(window: PMWindow, prime: Bool) {
        lock.lock()
        if inFlight {
            // 正在探测：记一笔，等这次结束后马上补一次，用最新的画面
            repeatRequested = true
            lock.unlock()
            return
        }
        inFlight = true
        lock.unlock()

        defer {
            lock.lock()
            inFlight = false
            let again = repeatRequested
            repeatRequested = false
            lock.unlock()
            if again { run(window: window, prime: false) }
        }

        guard pmScreenRecordingGranted() else { return }

        lock.lock()
        // 换窗口就丢弃基准帧和缓存
        if let state, state.windowID != window.id {
            self.state = nil
            sample = nil
        }
        let previous = state
        let samplePoint = (sample?.windowID == window.id) ? sample?.point : nil
        let now = Date()
        let tooSoon = now.timeIntervalSince(lastProbeAt) < minProbeInterval && !prime
        if !tooSoon { lastProbeAt = now }
        lock.unlock()

        guard !tooSoon else { return }
        guard let current = pmCapture(window) else { return }

        // 第一帧（或预热）：只当基准
        guard !prime, let previous, previous.windowID == window.id else {
            lock.lock()
            state = State(windowID: window.id, frame: current)
            lock.unlock()
            return
        }

        // 上次的插入点换算成图像像素，作为这次挑选候选的提示
        // （横向用于「挨着上次那一根」，纵向用于「还在同一行」）
        let hintX = samplePoint.map { ($0.x - previous.frame.origin.x) * previous.frame.scale }
        let hintY = samplePoint.map { ($0.y - previous.frame.origin.y) * previous.frame.scale }
        guard let hit = pmLocateCaret(previous: previous.frame, current: current,
                                      hintX: hintX, hintY: hintY) else {
            lock.lock()
            state = State(windowID: window.id, frame: current)
            logSink?("像素取点：本次无信号（窗口 #\(window.id)）")
            lock.unlock()
            return
        }

        lock.lock()
        state = State(windowID: window.id, frame: current)
        // 脏帧的结果只用来显示，不写进缓存：假阳性一旦被记住，后面每一帧都会
        // 「靠近上次位置」，于是一路错下去再也回不来。缓存里留着上一个干净结果，
        // 等下一帧干净信号再更新（缓存本身有 2.5s 有效期，不会被无限期沿用）。
        // 例外：这个窗口还没有任何样本时，再脏的结果也比没有强。
        let adopted = hit.trusted || sample?.windowID != window.id
        if adopted {
            sample = Sample(point: hit.point, windowID: window.id, stamp: Date(), detail: hit.detail)
        }
        let detail = hit.detail
        let point = hit.point
        logSink?("像素取点：命中 (\(Int(point.x)),\(Int(point.y))) \(detail)"
            + (adopted ? "" : "（画面脏，仅显示不写缓存）"))
        lock.unlock()
    }
}
