// 取点性能基准（开发工具，不参与日常回归）
//
// 回答一个问题：像素取点通道到底有多贵？它不依赖 PowerMode.app，
// 独立编译运行，因此**不会改变 App 的签名、也就不会推翻已授予的权限**。
//
// 用法：
//     macos/tests/bench-caret.sh
//
// 需要屏幕录制授权（否则截取一律返回 nil，测不出东西）。
// 目标是「微信窗口 → 前台 App → 任一可见窗口」依次兜底。

import AppKit
import CoreGraphics
import Foundation

// CGWindowListCreateImage 在 macOS 15 SDK 里已废弃，用符号直连绕开（同 PixelCaret.swift）
@_silgen_name("CGWindowListCreateImage")
func rawCap(_ screenBounds: CGRect, _ listOption: CGWindowListOption,
            _ windowID: CGWindowID,
            _ imageOption: CGWindowImageOption) -> Unmanaged<CGImage>?

/// 截取 + 转灰度。extra 用来对比 bestResolution（2x）与 nominalResolution（1x）。
func cap(_ w: PMWindow, region: CGRect? = nil, extra: CGWindowImageOption = [],
         retries: Int = 1) -> PMFrame? {
    let local = (region ?? CGRect(origin: .zero, size: w.bounds.size))
        .intersection(CGRect(origin: .zero, size: w.bounds.size))
    guard local.width >= 8, local.height >= 8 else { return nil }
    let target = CGRect(x: w.bounds.minX + local.minX, y: w.bounds.minY + local.minY,
                        width: local.width, height: local.height)
    for _ in 0..<max(1, retries) {
        var opts: CGWindowImageOption = [.boundsIgnoreFraming]
        opts.formUnion(extra)
        if let u = rawCap(target, .optionIncludingWindow, w.id, opts) {
            let img = u.takeRetainedValue()
            let width = img.width, height = img.height
            if width > 0, height > 0 {
                var buf = [UInt8](repeating: 0, count: width * height)
                let ok = buf.withUnsafeMutableBytes { raw -> Bool in
                    guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height,
                                              bitsPerComponent: 8, bytesPerRow: width,
                                              space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue)
                    else { return false }
                    ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
                    return true
                }
                if ok {
                    return PMFrame(width: width, height: height, origin: target.origin,
                                   scale: CGFloat(width) / target.width, gray: buf)
                }
            }
        }
        if retries > 1 { usleep(30_000) }
    }
    return nil
}

/// 统计中位 / 最小 / 最大，并返回中位数
@discardableResult
func stats(_ label: String, rounds: Int, _ block: () -> Void) -> Double {
    var samples: [Double] = []
    for _ in 0..<rounds {
        let t0 = Date()
        block()
        samples.append(Date().timeIntervalSince(t0) * 1000)
    }
    samples.sort()
    let mid = samples[samples.count / 2]
    let pad = label.padding(toLength: 22, withPad: " ", startingAt: 0)
    print(String(format: "  %@ 中位 %6.2f ms  最小 %6.2f  最大 %6.2f",
                 pad, mid, samples.first!, samples.last!))
    return mid
}

// MARK: 选目标窗口

var window: PMWindow?
var owner = "?"
if let wechat = NSWorkspace.shared.runningApplications
    .first(where: { $0.bundleIdentifier == "com.tencent.xinWeChat" }),
   let w = pmFrontWindow(pid: wechat.processIdentifier) {
    window = w
    owner = "微信"
} else {
    // 微信没开着（或被隐藏）就退到任意一个可见窗口，绝对值会不同但规律一致
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
        if let w = pmFrontWindow(pid: app.processIdentifier) {
            window = w
            owner = app.localizedName ?? "?"
            break
        }
    }
}
guard let window else { print("找不到任何可用窗口"); exit(1) }
guard pmScreenRecordingGranted() else {
    print("本进程没有屏幕录制授权，测不出结果。")
    print("如果是终端里运行：给终端授权，或从已授权的上下文启动。")
    exit(2)
}

print("目标：\(owner) 窗口 #\(window.id)  \(Int(window.bounds.width))×\(Int(window.bounds.height))pt\n")

// MARK: 截取成本

print("— 截取（含灰度转换）—")
let winKeys = ["bestResolution", "nominalResolution"]
var fullFrames: [PMFrame?] = []
var capBest = 0.0, capNominal = 0.0, capBand = 0.0, capSmall = 0.0
for (i, key) in winKeys.enumerated() {
    let opts: CGWindowImageOption = i == 0 ? [.bestResolution] : [.nominalResolution]
    if let f = cap(window, extra: opts) {
        print("  帧 \(key)：\(f.width)×\(f.height) = \(f.width * f.height / 1024)K 像素")
        fullFrames.append(f)
        let m = stats("整窗 \(key)", rounds: 20) { _ = cap(window, extra: opts) }
        if i == 0 { capBest = m } else { capNominal = m }
    }
}
// 区域截取：验证「缩小范围能省多少」——结论是省不了多少，固定开销占大头
let band = CGRect(x: 200, y: max(0, window.bounds.height - 140), width: 560, height: 140)
let small = CGRect(x: 200, y: max(0, window.bounds.height - 140), width: 200, height: 60)
if let f = cap(window, region: band, extra: [.bestResolution]) {
    print("  条带帧：\(f.width)×\(f.height) = \(f.width * f.height / 1024)K 像素")
    capBand = stats("条带 560x140", rounds: 20) { _ = cap(window, region: band, extra: [.bestResolution]) }
}
if let f = cap(window, region: small, extra: [.bestResolution]) {
    print("  小块帧：\(f.width)×\(f.height) = \(f.width * f.height / 1024)K 像素")
    capSmall = stats("小块 200x60", rounds: 20) { _ = cap(window, region: small, extra: [.bestResolution]) }
}

// MARK: 差分成本

print("\n— 差分（纯计算，打字路径每次按键都做）—")
var diffBest = 0.0, diffBand = 0.0
if let f = fullFrames.first ?? nil {
    diffBest = stats("整窗差分", rounds: 12) { _ = pmLocateCaret(previous: f, current: f) }
}
if let f = cap(window, region: band, extra: [.bestResolution]) {
    diffBand = stats("条带差分", rounds: 12) { _ = pmLocateCaret(previous: f, current: f) }
}

// 注意：上面用「同一帧和自己差分」得到的是**下限**（变化像素为 0，后续连通域几乎不做功）。
// 画面越脏、变化像素越多，差分越贵。真实打字时约在 1.3~5.5ms（微信实测）。
print("  （同一帧自差 = 下限；画面越脏差分越贵，微信实测打字时约 1.3~5.5 ms）")

// MARK: 汇总

print("\n— 汇总 —")
// 打字峰值频率取自真实日志统计：最快的一秒里发生 11 次取点
let peakPerSecond = 11.0
if capBest > 0 {
    let perKeyLow = capBest + diffBest
    let perKeyHigh = capBest + 5.5        // 脏画面下的差分上限
    print(String(format: "  单键成本：%.1f ~ %.1f ms（截取 %.1f + 差分 %.1f~5.5，单核）",
                 perKeyLow, perKeyHigh, capBest, diffBest))
    print(String(format: "  按打字峰值 %.0f 次/秒：占单核约 %.0f%%~%.0f%%",
                 peakPerSecond, perKeyLow * peakPerSecond / 10, perKeyHigh * peakPerSecond / 10))
}
if capNominal > 0 && capBest > 0 {
    print(String(format: "  换 nominalResolution（帧降 1x）：截取 %.1f→%.1f ms，省 %.0f%%，"
                 + "但插入符只有 1~4px 宽、字体高减半，会削弱识别鲁棒性",
                 capBest, capNominal, (1 - capNominal / capBest) * 100))
}
if capBand > 0 && capBest > 0 {
    print(String(format: "  只截 560x140 的条带：截取 %.1f ms（比整窗省 %.0f%%），"
                 + "但 200x60 的小块也要 %.1f ms —— 说明存在约 %.0f ms 的固定开销",
                 capBand, (1 - capBand / capBest) * 100, capSmall, capSmall))
}
print("  空闲时：0 —— 不打字不截屏，粒子散尽后帧循环自动停")
print("  只在 AX 取不到插入点的 App 里工作（微信/企业微信/QQ/钉钉/飞书/Electron 系）；")
print("  终端、TextEdit、Safari 等走 AX 通道，一次截屏都不做。")
