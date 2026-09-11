//
//  Style.swift
//  Power Mode —— 特效的「形状」与「配色」两个可选项
//
//  这两个枚举都同时被三处使用：菜单（要显示中文标题）、偏好存储（要用稳定字符串
//  落盘）、粒子引擎（要拿它决定怎么画）。放在一处，避免菜单文案和存储键各写一份。
//
//  固定色板（pmPalette）也放这里：「常见颜色列表 + 十六进制互转」是同一条链路上的
//  三件事——菜单要拿它建项、偏好要拿它落盘、引擎要拿它取色——拆开写迟早会走样。
//

import AppKit
import Foundation

/// 单颗粒子的形状
enum ParticleShape {
    case dot
    case heart
    case star
    case yen
    case dollar
}

/// 形状策略。用户直接选一种形状，不再有「跟随风格 / 混合」这种间接选项。
///
/// 移除 `auto`（跟随风格）与 `mix`（圆点 + 爱心混出）：两者都是「让系统替我决定」，
/// 对用户而言少一层可控、多一层意外。现在每个形状都直观对应一个粒子形态。
enum ShapeMode: String, CaseIterable {
    case dot
    case heart
    case star
    case yen
    case dollar

    var title: String {
        switch self {
        case .dot: return "圆点"
        case .heart: return "爱心"
        case .star: return "星形"
        case .yen: return "人民币"
        case .dollar: return "美元"
        }
    }
}

/// 配色来源。
///
/// 扩展版还有一个 `code`（跟随语法高亮取色），这里没有——菜单栏 App 不在编辑器里跑，
/// 拿不到 token 颜色，硬做只能靠猜，不如不做。
///
/// 三种模式各自对应一种「一次迸发」的取色策略：
///   · `colorful` 多彩：一次迸发共用一个色系（原版 POWERMODE 的 colorful），默认；
///   · `rainbow` 彩虹：每颗粒子独立随机一个色相，一簇里五颜六色；
///   · `fixed` 固定：整簇都用用户选定的那一色。
enum ColorMode: String, CaseIterable {
    /// 多彩：一次迸发共用一个色系（原版 POWERMODE 的 colorful），默认
    case colorful
    /// 彩虹：每颗粒子独立随机一个色相（一簇里五颜六色）
    case rainbow
    /// 固定：整簇都用用户选定的那一色（默认是原版的 #ffcc00）
    case fixed

    var title: String {
        switch self {
        case .colorful: return "多彩（每次按键换一个色系）"
        case .rainbow: return "彩虹（一次按键多种颜色）"
        case .fixed: return "固定色（用下面选中的颜色）"
        }
    }
}

// MARK: - 固定色板

/// 固定色的默认值，对应原版的 FALLBACK_COLOR (#ffcc00)
let pmDefaultFixedColorHex = "FFCC00"

/// 「固定色」可选的颜色。每项是 (名称, #RRGGBB)。
///
/// 顺序按暖 → 冷 → 中性排，和色盘上的直觉一致；名称取中文常用叫法，
/// 便于在菜单里一眼认出，而不是让人对着十六进制猜。
///
/// 只列常见颜色，不做全色域覆盖——需要精确取色时走「自定义颜色…」打开系统色盘。
let pmPalette: [(name: String, hex: String)] = [
    ("金黄", "FFCC00"),
    ("琥珀", "FFA000"),
    ("橙", "FF7A00"),
    ("珊瑚", "FF6B5A"),
    ("朱红", "FF3B30"),
    ("玫红", "FF2D78"),
    ("粉", "FF9EC4"),
    ("紫", "A855F7"),
    ("靛蓝", "5B5BF0"),
    ("蓝", "2F9BFF"),
    ("天青", "00C7BE"),
    ("薄荷", "34C759"),
    ("草绿", "8BC34A"),
    ("青柠", "D4E157"),
    ("白", "FFFFFF"),
    ("浅灰", "C7C7CC"),
    ("深灰", "48484A"),
]

/// #RRGGBB / RRGGBB → sRGB NSColor。解析失败返回 nil，由调用方决定回落。
///
/// 一律构造 sRGB 而不是 deviceRGB：粒子最终画在叠加层上，用设备色彩空间会因为
/// 显示器描述文件不同而显示成另一个颜色，落盘的十六进制也就对不上了。
func pmColor(fromHex hex: String) -> NSColor? {
    var text = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    if text.hasPrefix("#") { text.removeFirst() }
    guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
    return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
                   green: CGFloat((value >> 8) & 0xFF) / 255,
                   blue: CGFloat(value & 0xFF) / 255,
                   alpha: 1)
}

/// NSColor → "RRGGBB"。先转到 sRGB 再取分量，否则从色盘拿到的颜色（可能是
/// 通用 RGB 或设备色彩空间）取分量会抛异常或给出另一套数值。
func pmHex(from color: NSColor) -> String {
    guard let srgb = color.usingColorSpace(.sRGB) else { return pmDefaultFixedColorHex }
    func channel(_ value: CGFloat) -> Int {
        Int((min(max(value, 0), 1) * 255).rounded())
    }
    return String(format: "%02X%02X%02X",
                  channel(srgb.redComponent), channel(srgb.greenComponent), channel(srgb.blueComponent))
}

/// 十六进制 → 菜单里用的色块图标。菜单项只有图能表达颜色，所以每项都得配一个。
func pmSwatchImage(hex: String, size: NSSize = NSSize(width: 14, height: 14)) -> NSImage {
    let color = pmColor(fromHex: hex) ?? .black
    return NSImage(size: size, flipped: false) { rect in
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        color.setFill()
        path.fill()
        // 描一圈淡边，否则白色/浅灰的色块在浅色菜单上会「消失」
        NSColor.separatorColor.setStroke()
        path.lineWidth = 0.5
        path.stroke()
        return true
    }
}
