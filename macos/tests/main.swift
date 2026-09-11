//
//  PixelCaret 合成用例
//
//  pmLocateCaret 是纯函数（两帧灰度图进、插入点坐标出），不依赖截屏与前台焦点，
//  所以判定逻辑可以在这里用合成帧确定性地验证，不必反复到微信里手敲。
//
//  运行：./run.sh
//
//  每个用例都对应一个真实踩过的坑，改动判定逻辑时请保持它们全绿：
//    1 普通录入              插入符跟在新增字形右侧
//    2 行尾空输入            只有插入符在闪时也要能找到
//    3 退格                  插入符左移，旧位置的残影不能被当成插入符
//    4 插入符紧贴新字形      只隔 1px 时不能把字形当成插入符
//    5 大面积重绘            整窗变化（滚动）应直接放弃，不能瞎猜
//    6 子区域截取            origin 偏移必须计入坐标换算
//    7 滚动条 / 碎片干扰     细长但高度不对的竖线必须被滤掉
//    8 插入符换行跳位        远离上次位置时仍要能命中
//    9 点击后连拍            插入符闪烁翻转，从相邻帧里把位置恢复出来
//   10 连拍里混入更大重绘    挑「变化像素最少」的那一对，不能被别处的变化带跑
//   11 播种的宽度判据        挨在一起连成一块的宽条纹不能当成插入符
//   12 跨区域假阳性          远处（别的行）的碎片再靠右，也不能把落点带走
//   13 脏帧不可信            高度不像插入符的帧要标记为不可信，不许写进缓存
//

import AppKit
import CoreGraphics

/// 画一帧合成灰度图：白底、一行"描边字形"、可选一根插入符，以及若干干扰竖线
func makeFrame(width: Int, height: Int, caretX: Int?,
               glyphs: [(x: Int, width: Int)],
               noise: [(x0: Int, x1: Int, y0: Int, y1: Int)] = [],
               hollowGlyphs: Bool = true) -> PMFrame {
    var pixels = [UInt8](repeating: 255, count: width * height)
    func fill(_ x0: Int, _ x1: Int, _ y0: Int, _ y1: Int, _ value: UInt8) {
        guard x0 <= x1, y0 <= y1, x0 >= 0, x1 < width, y0 >= 0, y1 < height else { return }
        for y in y0...y1 { for x in x0...x1 { pixels[y * width + x] = value } }
    }
    for glyph in glyphs {
        if hollowGlyphs {
            // 描边字形：左右两条竖笔画，比实心块更接近真实字形
            fill(glyph.x, glyph.x + 1, 80, 110, 30)
            fill(glyph.x + glyph.width - 2, glyph.x + glyph.width - 1, 80, 110, 30)
        } else {
            fill(glyph.x, glyph.x + glyph.width - 1, 80, 110, 30)
        }
    }
    for item in noise { fill(item.x0, item.x1, item.y0, item.y1, 30) }
    // 插入符：宽 6px、高 37px 的实心竖条（2x 屏幕下约等于 3pt × 18pt）
    if let caretX { fill(caretX, caretX + 5, 76, 112, 0) }
    return PMFrame(width: width, height: height, origin: .zero, scale: 2, gray: pixels)
}

var failures = 0
func check(_ name: String, got: CGPoint?, expect: CGPoint, tolerance: Double) {
    guard let got else {
        print("  ✗ \(name)：没有定位到插入点")
        failures += 1
        return
    }
    let dx = abs(Double(got.x) - expect.x)
    let dy = abs(Double(got.y) - expect.y)
    let ok = dx <= tolerance && dy <= tolerance
    if !ok { failures += 1 }
    print("  \(ok ? "✓" : "✗") \(name)：得到(\(String(format: "%.1f", got.x)),\(String(format: "%.1f", got.y)))"
        + " 期望(\(expect.x),\(expect.y)) 偏差(\(String(format: "%.1f", dx)),\(String(format: "%.1f", dy)))")
}

// 2x 下插入符的落点：右缘回退整条宽度 = 左缘，y 取竖条中点
let caretLow = CGPoint(x: 30.2, y: 47.2)

print("用例 1：普通按键「ab」→「abc」，插入符跟在新增字形右侧")
let case1a = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30), (55, 30)])
let case1b = makeFrame(width: 800, height: 200, caretX: 126, glyphs: [(20, 30), (55, 30), (90, 30)])
check("定位插入符", got: pmLocateCaret(previous: case1a, current: case1b)?.point,
      expect: CGPoint(x: 63.2, y: 47.2), tolerance: 2.0)

print("用例 2：行尾空输入，只有插入符在闪")
let case2a = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let case2b = makeFrame(width: 800, height: 200, caretX: 60, glyphs: [(20, 30)])
check("闪烁的插入符", got: pmLocateCaret(previous: case2a, current: case2b)?.point,
      expect: caretLow, tolerance: 2.0)

print("用例 3：退格删除右侧窄字形，插入符在它左边——旧位置的残影要被排除")
let case3a = makeFrame(width: 800, height: 200, caretX: 126, glyphs: [(20, 30), (55, 30), (90, 8)])
let case3b = makeFrame(width: 800, height: 200, caretX: 86, glyphs: [(20, 30), (55, 30)])
check("选中左边的插入符", got: pmLocateCaret(previous: case3a, current: case3b, hintX: 126)?.point,
      expect: CGPoint(x: 43.2, y: 47.2), tolerance: 2.0)

print("用例 4：插入符紧贴新输入的字形（只隔 1px），不应被字形抢走")
let case4a = makeFrame(width: 800, height: 200, caretX: 86, glyphs: [(20, 30), (55, 30)])
let case4b = makeFrame(width: 800, height: 200, caretX: 121, glyphs: [(20, 30), (55, 30), (90, 30)])
check("紧贴字形仍选插入符", got: pmLocateCaret(previous: case4a, current: case4b)?.point,
      expect: CGPoint(x: 60.7, y: 47.2), tolerance: 2.0)

print("用例 5：整窗重绘（滚动）不应误判——变化量超上限直接放弃")
var noisy = [UInt8](repeating: 255, count: 800 * 200)
for index in stride(from: 0, to: noisy.count, by: 3) { noisy[index] = 0 }
let case5a = PMFrame(width: 800, height: 200, origin: .zero, scale: 2, gray: noisy)
let case5b = PMFrame(width: 800, height: 200, origin: .zero, scale: 2,
                     gray: [UInt8](repeating: 255, count: 800 * 200))
if pmLocateCaret(previous: case5a, current: case5b) == nil {
    print("  ✓ 大面积变化被拒绝")
} else {
    print("  ✗ 大面积变化未被拒绝")
    failures += 1
}

print("用例 6：子区域截取的坐标换算（origin 非零）")
let case6a = PMFrame(width: case1a.width, height: case1a.height,
                     origin: CGPoint(x: 100, y: 300), scale: 2, gray: case1a.gray)
let case6b = PMFrame(width: case1b.width, height: case1b.height,
                     origin: CGPoint(x: 100, y: 300), scale: 2, gray: case1b.gray)
check("origin 偏移被计入", got: pmLocateCaret(previous: case6a, current: case6b)?.point,
      expect: CGPoint(x: 163.2, y: 347.2), tolerance: 2.0)

print("用例 7：画面里有滚动条长竖线 / 短碎片时，只应选中真正的插入符")
// 一根 151px 高的"滚动条"、一根 80px 高的"气泡描边"、一根 12px 的碎片
let interference: [(x0: Int, x1: Int, y0: Int, y1: Int)] =
    [(700, 704, 20, 170), (600, 602, 120, 199), (400, 400, 90, 101)]
let case7a = makeFrame(width: 800, height: 200, caretX: nil,
                       glyphs: [(20, 30), (55, 30)], noise: interference)
let case7b = makeFrame(width: 800, height: 200, caretX: 126,
                       glyphs: [(20, 30), (55, 30), (90, 30)], noise: interference)
check("无视滚动条与碎片", got: pmLocateCaret(previous: case7a, current: case7b)?.point,
      expect: CGPoint(x: 63.2, y: 47.2), tolerance: 2.0)

print("用例 8：插入符换行跳位时，不该被 hint 拽回旧位置")
let case8a = makeFrame(width: 800, height: 200, caretX: 126,
                       glyphs: [(20, 30), (55, 30)], noise: interference)
let case8b = makeFrame(width: 800, height: 200, caretX: 40,
                       glyphs: [(20, 30)], noise: interference)
check("换行后仍能命中", got: pmLocateCaret(previous: case8a, current: case8b, hintX: 126)?.point,
      expect: CGPoint(x: 20.2, y: 47.2), tolerance: 2.5)

print("用例 9：点击后连拍——插入符先灭后亮，要从相邻帧里把它恢复出来")
let blink0 = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let blink1 = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let blink2 = makeFrame(width: 800, height: 200, caretX: 60, glyphs: [(20, 30)])
let blink3 = makeFrame(width: 800, height: 200, caretX: 60, glyphs: [(20, 30)])
check("闪烁连拍恢复插入符", got: pmLocateCaretFromBlink([blink0, blink1, blink2, blink3])?.point,
      expect: caretLow, tolerance: 2.0)

print("用例 10：连拍里混进更大的重绘（占位符消失）时，要挑变化最小的那一对")
// 中间那一帧冒出一根 151px 高的「滚动条」：它单独出现的差分比插入符大得多，
// 而且因为它自己是画面里唯一一根竖线，很容易被误当成插入符。
let bigNoise: [(x0: Int, x1: Int, y0: Int, y1: Int)] = [(300, 304, 20, 170)]
let burst0 = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let burst1 = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)], noise: bigNoise)
let burst2 = makeFrame(width: 800, height: 200, caretX: 60, glyphs: [(20, 30)], noise: bigNoise)
check("忽略更大的重绘", got: pmLocateCaretFromBlink([burst0, burst1, burst2])?.point,
      expect: caretLow, tolerance: 2.0)

print("用例 11：播种的宽度判据——挨在一起连成一块的宽条纹不能当成插入符")
// 10px 宽、37px 高的竖条：高度和「像插入符」都满足，但真插入符在 2x 下只有 3~6px。
// 实机就踩过这个坑：宽区域里一个 10px 宽的闪烁块把落点带偏了 42pt。
let mergeA = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let mergeB = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)],
                       noise: [(300, 309, 76, 112)])
let loose = pmLocateCaret(previous: mergeA, current: mergeB) != nil
let strict = pmLocateCaret(previous: mergeA, current: mergeB,
                           maxWidthPx: pmSeedMaxCaretWidthPx) != nil
if loose, !strict {
    print("  ✓ 打字判据接受、播种判据拒绝")
} else {
    print("  ✗ 不符合预期：打字判据=\(loose) 播种判据=\(strict)")
    failures += 1
}

print("用例 12：别的行上的碎片再靠右，也不能把落点从插入符那一行带走")
// 还原实机现场：微信输入框在屏幕 y≈782，消息区 y≈650 有东西在动，
// 落点于是跑到了消息区。关键在于——既有那层「行直方图」过滤这时候是**被跳过**的：
// 一旦变化像素竖着连成 60px 以上的一片（消息区的图片/视频动画就是），
// 行信息就没有参考价值，那层保护自动失效。所以这里必须构造出同样的条件，
// 否则测的不是同一个 bug。
//   560…700 列、100…190 行的一块动画区域：把上下两段变化连成一片 → 行过滤被跳过
//   750…754 列、150…186 行的一根 5px 细条：藏在动画区右侧、且比插入符更靠右
let animationBlock: [(x0: Int, x1: Int, y0: Int, y1: Int)] = [(560, 700, 100, 190)]
let farChip: [(x0: Int, x1: Int, y0: Int, y1: Int)] = [(750, 754, 150, 186)]
let farA = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30), (55, 30)])
let farB = makeFrame(width: 800, height: 200, caretX: 126,
                     glyphs: [(20, 30), (55, 30), (90, 30)],
                     noise: animationBlock + farChip)
// (a) 先证明这确实是个陷阱：不给纵向提示时，落点被远处那根细条带走了
check("无纵向提示时被碎片带走", got: pmLocateCaret(previous: farA, current: farB)?.point,
      expect: CGPoint(x: 375.3, y: 84.3), tolerance: 2.5)
// (b) 给了纵向提示（插入符那一行的中心）之后，碎片必须出局
check("有纵向提示时回到插入符", got: pmLocateCaret(previous: farA, current: farB, hintY: 94)?.point,
      expect: CGPoint(x: 63.2, y: 47.2), tolerance: 2.5)

print("用例 13：高度不像插入符的帧要标记为不可信（只显示、不写缓存）")
// 一根 18px 的短碎片，而这一屏的字体高度是 31px——比值 0.58，
// 正是实机里那批假阳性的样子（高12 / 字体高19）。
let dirtyA = makeFrame(width: 800, height: 200, caretX: nil, glyphs: [(20, 30)])
let dirtyB = makeFrame(width: 800, height: 200, caretX: nil,
                       glyphs: [(20, 30), (55, 30)], noise: [(400, 400, 90, 107)])
let dirty = pmLocateCaret(previous: dirtyA, current: dirtyB)
let clean = pmLocateCaret(previous: case2a, current: case2b)
if let dirty, !dirty.trusted, let clean, clean.trusted {
    print("  ✓ 短碎片帧=不可信，干净插入符帧=可信")
} else {
    print("  ✗ 不符合预期：短碎片帧=\(dirty.map { "可信=\($0.trusted)" } ?? "没有结果")"
        + " 干净帧=\(clean.map { "可信=\($0.trusted)" } ?? "没有结果")")
    failures += 1
}

print(failures == 0 ? "全部通过" : "\(failures) 个用例失败")
exit(failures == 0 ? 0 : 1)
