//
//  blinklive —— 实机验证「连拍差分定位插入符」
//
//  合成用例（main.swift）验证的是判定逻辑本身；这里验证的是另一半：
//  真实窗口里那根真会闪的插入符，能不能被这套连拍差分稳定地捞出来，
//  以及算出来的坐标能不能落回窗口内（坐标换算对不对）。
//
//  拿 TextEdit 当靶子——它有原生的、会闪的插入符，而且不会像微信那样
//  被误操作（往聊天框里乱点有发消息的风险），适合当受控实验。
//
//  这里整窗取帧而不是取点击点附近的小区域：一是不知道插入符在哪，
//  二是空文档窗口里除了插入符不会有别的东西在动，正好让「变化最小的一对
//  就是纯插入符」这个前提接受真实的检验。
//
//  运行前需要：终端已获得「屏幕录制」授权。运行时会自己把 TextEdit 叫到前台。
//
//    cd macos/tests && ./live-blink.sh
//
//  这个脚本不参与 run.sh 的日常回归——它依赖 GUI 和真实插入符，
//  结果受字体、光标动画设置影响，适合人工核对而不适合当断言。
//

import AppKit
import CoreGraphics
import Foundation

/// 连拍的间隔与帧数。0.07s 间隔、约 1.0s 跨度：插入符半个闪烁周期约 0.53s，
/// 这个窗口必定跨过一次翻转，翻转那一刻也必定被夹在相邻两帧之间。
let liveInterval: TimeInterval = 0.07
let liveFrameCount = 15

/// 把 TextEdit 叫到前台。
///
/// 这里用 NSRunningApplication.activate 而不是 AppleScript：后者要「自动化」授权，
/// 终端上通常没开，会被系统直接拒掉（-1743），于是 TextEdit 根本没到前台、
/// 插入符也就不闪——测出来会像「算法失效」，其实是靶子没就位。
///
/// 另外必须确认它真的拿到了键盘焦点：非前台窗口的插入符是静止不闪的。
func activateTextEdit() -> NSRunningApplication? {
    guard let app = NSWorkspace.shared.runningApplications
        .first(where: { $0.bundleIdentifier == "com.apple.TextEdit" }) else { return nil }
    app.activate(options: [.activateAllWindows])
    Thread.sleep(forTimeInterval: 1.0)
    return app
}

// MARK: 前置检查

guard pmScreenRecordingGranted() else {
    print("没有「屏幕录制」授权，无法取帧。")
    print("请到 系统设置 → 隐私与安全性 → 屏幕录制 里勾上终端，再重跑。")
    exit(1)
}
guard let textEdit = activateTextEdit() else {
    print("TextEdit 没在运行。先手动打开一个 TextEdit 窗口再重跑。")
    exit(1)
}
let pid = textEdit.processIdentifier
guard let window = pmFrontWindow(pid: pid) else {
    print("找不到 TextEdit 的窗口")
    exit(1)
}
print("目标窗口 #\(window.id)  \(Int(window.bounds.width))×\(Int(window.bounds.height))"
    + " @ (\(Int(window.bounds.minX)),\(Int(window.bounds.minY)))")

guard textEdit.isActive else {
    print("TextEdit 没能拿到前台焦点——插入符在非前台窗口里是不闪的，测不了。")
    print("请把 TextEdit 保持在前台（别让终端抢焦点）再重跑。")
    exit(3)
}
print("TextEdit 已在前台，插入符应当正在闪烁")

// MARK: 连拍

var frames: [PMFrame] = []
for _ in 0..<liveFrameCount {
    Thread.sleep(forTimeInterval: liveInterval)
    guard let frame = pmCapture(window, retries: 3) else { continue }
    frames.append(frame)
}
print("取到 \(frames.count) 帧")

guard frames.count >= 2 else {
    print("一帧都没取到")
    exit(1)
}

// MARK: 逐对看一遍，便于判断「是算法不行还是插入符根本没闪」

var pairs = 0, rawHits = 0
for index in 1..<frames.count {
    let hit = pmLocateCaret(previous: frames[index - 1], current: frames[index])
    pairs += 1
    if let hit {
        rawHits += 1
        if rawHits <= 4 { print("  第\(index)对命中：变化\(hit.changed)px  \(hit.detail)") }
    }
}
print("相邻帧共 \(pairs) 对，其中 \(rawHits) 对检出插入符")

// MARK: 结果

guard let best = pmLocateCaretFromBlink(frames) else {
    print("连拍里没有找到插入符。多半是这一段窗口内插入符没翻转（或该 App 插入符不闪）。")
    exit(2)
}

let inside = window.bounds.contains(best.point)
print("第一段（整窗连拍）定位到插入符：(\(Int(best.point.x)), \(Int(best.point.y)))"
    + "  变化\(best.changed)px  落在窗口内=\(inside ? "是" : "否")")
print(best.detail)

guard inside else {
    print("命中了但落在窗口外——坐标换算有问题")
    exit(1)
}

// MARK: 第二段：拿第一段的结果当「点击点」，完整走一遍 seed 管线
//
// 现实里点击点是人手点的，这里用刚刚测出来的真插入符位置代替它——
// 对 seed 来说等价，而且能顺带验证「两级取景区域是否把插入符框住了」。
// seed 是异步排期的，等它把 PMSeedDelays 跑完。

guard let stillActive = activateTextEdit(), stillActive.isActive else {
    print("第二段开跑前 TextEdit 丢了焦点，插入符不闪，seed 必然找不到。跳过。")
    exit(3)
}

let tracker = PMPixelCaretTracker()
tracker.logSink = { print("  · \($0)") }
tracker.seed(pid: pid, click: best.point)
Thread.sleep(forTimeInterval: 1.4)

guard let sample = tracker.cached(maxAge: 10) else {
    print("seed 管线没有产出插入点——两级区域可能都没框住真正的插入符")
    exit(2)
}
let seeded = sample.point
let drift = abs(seeded.x - best.point.x) + abs(seeded.y - best.point.y)
print("第二段（seed 管线）得到插入点：(\(Int(seeded.x)), \(Int(seeded.y)))  与真值相距 \(Int(drift))pt")
print(sample.detail)

guard window.bounds.contains(seeded), drift <= 12 else {
    print("seed 落点偏离过大")
    exit(1)
}
print("实机验证通过：整窗连拍与 seed 管线都能稳定命中真实插入符，坐标换算正确")
exit(0)
