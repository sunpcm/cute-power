//
//  render-preview.swift
//  Power Mode —— 粒子渲染预览台
//
//  把真实的几簇粒子渲染成 PNG，用来验证各种形状长什么样：
//    · 字形类形状（爱心 ♡/♥、¥、$）有没有被画倒（flipped 视图的坐标系陷阱）
//    · 星形五角星贝塞尔路径是否正确
//    · 符号形状在小尺寸下还认不认得出、空心 ♡ 压在文字上时文字读不读得清
//    · 圆点的尺寸分档、以及各种形状策略的实际口径
//  不需要授权、不开窗口，纯离屏位图，所以随时可以跑。
//
//  运行：./render-preview.sh [输出路径]
//

import AppKit
import CoreText

let args = CommandLine.arguments
let outputPath = args.count > 1 ? args[1] : "/tmp/powermode-render-preview.png"

let width = 960
let height = 680

guard let ctx = CGContext(data: nil, width: width, height: height,
                          bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("无法创建位图上下文")
}

// AppKit 给 isFlipped 视图的 CGContext 是翻了 y 轴的。位图上下文默认 y 向上，
// 这里手动翻一次来复刻 App 里的真实情形，这样 ParticleRenderer 传 flipped: true
// 才是被真正检验到的那条路径。
ctx.translateBy(x: 0, y: CGFloat(height))
ctx.scaleBy(x: 1, y: -1)

ctx.setFillColor(NSColor.white.cgColor)
ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

let labelFont = NSFont.systemFont(ofSize: 12)

/// 在翻转坐标系里正着画一行文字（文字自己也要先掰回 y 向上，否则会倒过来）
func drawLabel(_ text: String, at point: CGPoint, color: NSColor = .darkGray) {
    ctx.saveGState()
    ctx.translateBy(x: point.x, y: point.y)
    ctx.scaleBy(x: 1, y: -1)
    let attributed = NSAttributedString(string: text, attributes: [
        .font: labelFont, .foregroundColor: color,
    ])
    let line = CTLineCreateWithAttributedString(attributed)
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func makeContext(_ preset: Preset, shape: ShapeMode, solid: Double,
                 colorMode: ColorMode) -> BurstContext {
    let resolved = resolveShape(preset, shape)
    return BurstContext(nextColor: colorProvider(for: colorMode,
                                                 fixedColor: pmColor(fromHex: pmDefaultFixedColorHex) ?? baseColor),
                        shape: resolved.shape,
                        solidRatio: solid)
}

func staticParticle(x: Double, y: Double, size: Double, color: NSColor,
                    shape: ParticleShape, solid: Bool) -> Particle {
    Particle(x: x, y: y, vx: 0, vy: 0, gravity: 0, decay: 1, alpha: 1,
             size: size, color: color, shape: shape, solid: solid, tilt: 0)
}

/// 按 AppDelegate.tick() 的同一套物理推进若干帧。
/// 迸发的那一瞬所有粒子都叠在插入点上，直接渲染看不出效果；推进几帧才是
/// 用户真正看到的画面（也是判断「会不会糊住字」的正确时机）。
/// 改了 tick() 的物理公式，这里要跟着改——两处必须一致。
func advance(_ particles: inout [Particle], frames: Int, step: Double = 1) {
    for _ in 0..<frames {
        for index in particles.indices where !particles[index].fixed {
            particles[index].x += particles[index].vx * step
            particles[index].y += particles[index].vy * step
            particles[index].vy += particles[index].gravity * step
        }
        for index in particles.indices {
            particles[index].alpha *= pow(particles[index].decay, step)
        }
    }
}

// MARK: 第 1 段：圆点尺寸分档

drawLabel("① 圆点 2 / 3 / 4 / 5 px（粒子预设的尺寸区间）", at: CGPoint(x: 24, y: 24))
for (index, size) in [2.0, 3.0, 4.0, 5.0].enumerated() {
    let x = 80.0 + Double(index) * 150
    ParticleRenderer.draw([staticParticle(x: x, y: 75, size: size, color: baseColor,
                                          shape: .dot, solid: false)],
                          in: ctx, flipped: true)
    drawLabel("\(Int(size))px", at: CGPoint(x: x - 12, y: 96))
}

// MARK: 第 2 段：爱心尺寸分档（上排空心 ♡ / 下排实心 ♥）

drawLabel("② 爱心 6 / 7 / 8 / 9 / 10 px（上排空心 ♡，下排实心 ♥）",
          at: CGPoint(x: 24, y: 132))
let heartColors: [NSColor] = [
    colorFromHSL(hue: 350, saturation: 1, lightness: 0.62),
    colorFromHSL(hue: 275, saturation: 1, lightness: 0.68),
    colorFromHSL(hue: 200, saturation: 1, lightness: 0.60),
    colorFromHSL(hue: 40, saturation: 1, lightness: 0.65),
    colorFromHSL(hue: 150, saturation: 1, lightness: 0.55),
]
for (index, size) in [6.0, 7.0, 8.0, 9.0, 10.0].enumerated() {
    let x = 80.0 + Double(index) * 150
    let color = heartColors[index]
    ParticleRenderer.draw([
        staticParticle(x: x, y: 185, size: size, color: color, shape: .heart, solid: false),
        staticParticle(x: x, y: 245, size: size, color: color, shape: .heart, solid: true),
    ], in: ctx, flipped: true)
    drawLabel("\(Int(size))px", at: CGPoint(x: x - 14, y: 268))
}

// MARK: 第 3 段：星形 / ¥ / $ 三种新形状

drawLabel("③ 新形状：星形（五角星路径）、人民币 ¥、美元 $（字形轮廓）",
          at: CGPoint(x: 24, y: 320))
let newShapes: [(ParticleShape, String, NSColor)] = [
    (.star, "星形", colorFromHSL(hue: 210, saturation: 1, lightness: 0.60)),
    (.yen, "¥", colorFromHSL(hue: 45, saturation: 1, lightness: 0.55)),
    (.dollar, "$", colorFromHSL(hue: 130, saturation: 1, lightness: 0.50)),
]
for (index, entry) in newShapes.enumerated() {
    let x = 180.0 + Double(index) * 290
    let sizes: [Double] = [8, 12, 16, 20]
    var particles: [Particle] = []
    for (j, size) in sizes.enumerated() {
        particles.append(staticParticle(x: x + Double(j) * 55, y: 380, size: size,
                                        color: entry.2, shape: entry.0, solid: false))
    }
    ParticleRenderer.draw(particles, in: ctx, flipped: true)
    drawLabel("\(entry.1)  8/12/16/20px", at: CGPoint(x: x - 20, y: 405))
}

// MARK: 第 4 段：真实的粒子迸发压在正文上

let lineText = "const mixedText = 42;  // 粒子压在正文上，看看字还清不清楚"
let textFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
let baseline = 500.0
let lineOriginX = 40.0

ctx.saveGState()
ctx.translateBy(x: lineOriginX, y: CGFloat(baseline))
ctx.scaleBy(x: 1, y: -1)
let attributed = NSAttributedString(string: lineText, attributes: [
    .font: textFont, .foregroundColor: NSColor.black,
])
let textLine = CTLineCreateWithAttributedString(attributed)
ctx.textPosition = .zero
CTLineDraw(textLine, ctx)
ctx.restoreGState()

// 把迸发锚在 "mixedText" 起始处，模拟插入符所在位置。
let caretIndex = 6
let caretX = CTLineGetOffsetForStringIndex(textLine, caretIndex, nil)
let caretOrigin = CGPoint(x: lineOriginX + caretX, y: baseline - textFont.ascender / 2)

let dotPreset = presets[0]
var realBurst = spawnBurst(dotPreset, at: caretOrigin,
                           makeContext(dotPreset, shape: .dot, solid: heartSolidRatio,
                                       colorMode: .colorful))
advance(&realBurst, frames: 10)
ParticleRenderer.draw(realBurst, in: ctx, flipped: true)
drawLabel("④ 粒子预设的**真实迸发**（spawnBurst 产出 \(realBurst.count) 颗，推进 10 帧后的样子）"
          + "挂在插入点处；橙色竖线是插入符位置",
          at: CGPoint(x: 24, y: 532))
ctx.setFillColor(NSColor.systemOrange.cgColor)
ctx.fill(CGRect(x: caretOrigin.x - 0.5, y: caretOrigin.y - 9, width: 1.5, height: 18))

// MARK: 第 5 段：五种形状策略各来一簇

drawLabel("⑤ 形状策略对比（都用「粒子」预设，尺寸 2~3px，"
          + "正好检验「强制符号形状会把尺寸抬到 6px 以上」）", at: CGPoint(x: 24, y: 575))
for (index, shape) in ShapeMode.allCases.enumerated() {
    let preset = presets[0]
    let origin = CGPoint(x: 110 + Double(index) * 170, y: 615)
    var burst = spawnBurst(preset, at: origin,
                           makeContext(preset, shape: shape, solid: heartSolidRatio,
                                       colorMode: .colorful))
    advance(&burst, frames: 10)
    let symbols = burst.filter { $0.shape != .dot }
    let sizes = burst.map(\.size)
    ParticleRenderer.draw(burst, in: ctx, flipped: true)
    // 标签分两行：第一行是形状名+颗数，第二行是尺寸范围
    let shapeName = String(format: "%@ · %d 颗", shape.title, burst.count)
    let sizeInfo = String(format: "符号 %d 颗, 尺寸 %.1f~%.1fpx",
                          symbols.count, sizes.min() ?? 0, sizes.max() ?? 0)
    drawLabel(shapeName, at: CGPoint(x: 30 + CGFloat(index) * 170, y: 643), color: .black)
    drawLabel(sizeInfo, at: CGPoint(x: 30 + CGFloat(index) * 170, y: 660), color: .darkGray)
}

// MARK: 落盘

guard let image = ctx.makeImage() else { fatalError("无法生成图像") }
let rep = NSBitmapImageRep(cgImage: image)
guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("PNG 编码失败") }
try data.write(to: URL(fileURLWithPath: outputPath))
print("已写入 \(outputPath)  (\(width)x\(height))")
