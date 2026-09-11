//
//  Presets.swift
//  Power Mode —— 特效风格预设与配色
//
//  数值与 VS Code 扩展版（原 src/particles.ts）逐项对齐，源头都是 sqlsec 的
//  activate-power-mode：单位是 px / 帧@60fps。
//

import AppKit

/// 爱心默认的实心占比。实心 ♥ 更抢眼、也更挡字，所以让空心 ♡ 占多数。
let heartSolidRatio = 0.3

/// 爱心可读的最小尺寸(px)。小于这个尺寸时 ♥ 会糊成一个点、♡ 的描边也细到看不见，
/// 所以「把任意风格强制成爱心」时要把尺寸抬到这条线以上，否则改了个寂寞。
/// 6px 是实测出来的：再小一档空心 ♡ 的笔画就不到 1px 了（Retina 上还能看见，1x 屏开始糊）。
let heartMinSize = 6.0

/// 尺寸不足下限时的随机跨度(px)。不用「一刀切到 heartMinSize」是为了保住大小参差：
/// 小尺寸风格（比如魔法星尘的 1~3px）被强制成爱心时，整簇都一样大反而呆板。
let heartMinSpan = 2.0

/// 爱心的最大倾角(度)与量化步长。让每颗心姿态不同；量化是为了让同一档倾角的粒子
/// 能复用同一份字形路径缓存，而不是每颗粒子都生成一条新路径。
let heartTilt = 18.0
let tiltStep = 6.0

struct Preset {
    let name: String
    /// 每次输入的粒子数区间
    let count: ClosedRange<Int>
    /// 粒子尺寸区间(px)：圆点是直径，爱心是字号（约等于心形高度）
    let size: ClosedRange<Double>
    /// 水平初速度，正值向右
    let vx: ClosedRange<Double>
    /// 垂直初速度，负值向上（视图 isFlipped = true，y 向下为正）
    let vy: ClosedRange<Double>
    /// 重力加速度，正值向下
    let gravity: Double
    /// 每帧透明度衰减系数
    let decay: Double
    /// 原地爆闪粒子数量
    let flash: Int
    /// 该风格默认的形状；`.mix` 表示圆点与爱心混着出
    let shape: ShapeMode
    /// 爱心里的实心占比
    let solid: Double

    /// 后三项带默认值，但没有交给编译器合成 memberwise init ——
    /// `let` 属性一旦写了初值就不会出现在合成的初始化器里，那样调用处就没法省略它们。
    init(name: String, count: ClosedRange<Int>, size: ClosedRange<Double>,
         vx: ClosedRange<Double>, vy: ClosedRange<Double>,
         gravity: Double, decay: Double,
         flash: Int = 0, shape: ShapeMode = .dot, solid: Double = heartSolidRatio) {
        self.name = name
        self.count = count
        self.size = size
        self.vx = vx
        self.vy = vy
        self.gravity = gravity
        self.decay = decay
        self.flash = flash
        self.shape = shape
        self.solid = solid
    }
}

/// 三种风格。
///
/// 「粒子」的数值与 POWERMODE 原版一一对应：count 5~15、size 2~3、vx -1~1、
/// vy -3.5~-1.5、gravity 0.075、alpha *= 0.96。
///
/// 已移除的风格：
///   · 「爆裂」——45~90 颗粒子、直径最大 5px、外加 8 颗贴在插入符上的爆闪，
///     一簇糊在字上，既不好看也挡字。
///   · 「爱心」——心形风格与「粒子形状 → 爱心」重复，风格维度不该再塞一个形状。
///   · 「魔法星尘」——与「粒子」同属细碎圆点，只有尺寸更小、数量更少，区分度太低。
let presets: [Preset] = [
    Preset(name: "粒子", count: 5...15, size: 2...3, vx: -1...1, vy: -3.5...(-1.5),
           gravity: 0.075, decay: 0.96),
    Preset(name: "烟花", count: 26...52, size: 2...4, vx: -3.5...3.5, vy: -4.5...1,
           gravity: 0.1, decay: 0.945, flash: 3),
    Preset(name: "火焰", count: 10...22, size: 2...5, vx: -1...1, vy: -4.5...(-1.5),
           gravity: -0.02, decay: 0.95),
]

/// 固定的基础色，对应原版的 FALLBACK_COLOR (#ffcc00)。
/// 用户没选过固定色、或偏好里存的十六进制解析不出来时，用它兜底。
let baseColor = pmColor(fromHex: pmDefaultFixedColorHex) ?? NSColor(srgbRed: 1, green: 0.8, blue: 0, alpha: 1)

/// 多彩色系（原版 POWERMODE 的 colorful 模式）。
///
/// 和固定色的区别在于「一次迸发一个色系」：先随机一个基础色相，簇内每颗粒子只在
/// ±10° 内微扰、亮度在 50%~80% 之间浮动。这样一簇粒子看起来是一朵同色系的花火，
/// 而不是一把打翻的调色盘——原版就是这么写的（`hsla(c(t-10,t+10), 100%, c(50,80)%, 1)`）。
///
/// 返回的是一个取色函数，每次按键调用一次，由它闭包住本次的基础色相。
func colorfulPalette() -> () -> NSColor {
    let base = Double.random(in: 0..<360)
    return {
        colorFromHSL(hue: base + Double.random(in: -10...10),
                     saturation: 1,
                     lightness: Double.random(in: 0.5...0.8))
    }
}

/// 彩虹色系：每颗粒子独立随机一个色相（不共用基础色相），亮度 55%~75%。
///
/// 和多采的区别在于「一簇里五颜六色」——每颗粒子都是不同色相，观感像一把彩虹糖，
/// 而不是多彩模式那种「一朵同色系的花火」。用户明确想要「一次按键多种颜色」时选它。
func rainbowPalette() -> () -> NSColor {
    return {
        colorFromHSL(hue: Double.random(in: 0..<360),
                     saturation: 1,
                     lightness: Double.random(in: 0.55...0.75))
    }
}

/// HSL → NSColor。
///
/// 原版写的是 `hsla(h, 100%, L%, 1)`，那是 **HSL**；而 `NSColor(hue:saturation:brightness:)`
/// 是 HSB。两者在饱和度 100% 时只有 L = 50% / B = 100% 这一个点重合，直接把
/// 50%~80% 当亮度喂给 HSB 会得到整体偏亮偏淡的颜色，跟原版观感对不上。
func colorFromHSL(hue: Double, saturation: Double, lightness: Double) -> NSColor {
    let h = ((hue.truncatingRemainder(dividingBy: 360)) + 360)
        .truncatingRemainder(dividingBy: 360) / 360
    let s = min(max(saturation, 0), 1)
    let l = min(max(lightness, 0), 1)
    if s == 0 {
        return NSColor(srgbRed: CGFloat(l), green: CGFloat(l), blue: CGFloat(l), alpha: 1)
    }
    let q = l < 0.5 ? l * (1 + s) : l + s - l * s
    let p = 2 * l - q
    func channel(_ input: Double) -> Double {
        var t = input
        if t < 0 { t += 1 }
        if t > 1 { t -= 1 }
        if t < 1.0 / 6 { return p + (q - p) * 6 * t }
        if t < 1.0 / 2 { return q }
        if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
        return p
    }
    return NSColor(srgbRed: CGFloat(channel(h + 1.0 / 3)),
                   green: CGFloat(channel(h)),
                   blue: CGFloat(channel(h - 1.0 / 3)),
                   alpha: 1)
}

/// 按配色模式给出「一次迸发」的取色函数。
/// 多彩模式的基础色相在这里定下，再由返回的闭包共享给整簇粒子。
///
/// 固定色要由调用方传进来（而不是读全局变量），这样「改配色」和「正在迸发的这一簇」
/// 之间没有共享可变状态——一次迸发从头到尾用同一个颜色，不会改到一半换色。
func colorProvider(for mode: ColorMode, fixedColor: NSColor) -> () -> NSColor {
    switch mode {
    case .colorful: return colorfulPalette()
    case .rainbow: return rainbowPalette()
    case .fixed: return { fixedColor }
    }
}

/// 把「风格自带的形状」与「用户配置的形状策略」合成本次迸发真正使用的形状。
/// 用户配置始终优先；风格只提供默认值（现在预设都不再自带形状，恒为 .dot）。
func resolveShape(_ preset: Preset, _ mode: ShapeMode) -> (shape: ShapeMode, solidRatio: Double) {
    return (mode, heartSolidRatio)
}

/// 逐粒子决定形状：每个 ShapeMode 直接对应一种粒子形状。
func pickShape(_ spec: ShapeMode) -> ParticleShape {
    switch spec {
    case .dot: return .dot
    case .heart: return .heart
    case .star: return .star
    case .yen: return .yen
    case .dollar: return .dollar
    }
}
