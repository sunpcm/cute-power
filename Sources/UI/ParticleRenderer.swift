//
//  ParticleRenderer.swift
//  Power Mode —— 把粒子画到 CGContext 上
//
//  单独抽出来（而不是塞在 ParticleView 里）是为了能脱离窗口验证：Tests/render-preview.sh
//  用同一份代码把一簇粒子渲染成 PNG，这样「爱心长什么样、有没有画倒」不需要真机截图就能看。
//
//  形状的画法分三类：
//    · 圆点：fillEllipse，直接以粒子位置为中心；
//    · 爱心：取系统字体 ♡ / ♥ 的字形轮廓路径再填充 —— 填 ♡ 得到空心的心环，
//      填 ♥ 得到实心心。跟 VS Code 扩展版同源，观感一致。
//    · 星形：用五角星贝塞尔路径直接填充；
//    · ¥ / $：取系统字体字形轮廓路径填充，与爱心同机制。
//

import AppKit
import CoreText

/// 符号字形路径缓存（爱心 / ¥ / $ 共用）。
///
/// `CTFontCreatePathForGlyph` 本身不贵，但一簇符号逐帧、逐颗都去取一次就是浪费；
/// 而且倾角已经量化过，所以按 (符号, 尺寸, 实心) 三档缓存，每帧只剩 translate + fill。
final class HeartGlyphCache {
    static let shared = HeartGlyphCache()

    private struct Key: Hashable {
        /// 符号标识，区分不同字形
        let symbol: Int
        /// 尺寸放大 10 倍取整，避免浮点误差把 7.0000001 和 7.0 当成两档
        let sizeTenths: Int
        let solid: Bool
    }

    private var cache: [Key: (path: CGPath, bounds: CGRect)] = [:]

    /// 心形轮廓在 y 轴向上的坐标系里、且原点在字形基线左侧。调用方负责摆正与居中。
    func glyph(size: Double, solid: Bool) -> (path: CGPath, bounds: CGRect)? {
        glyph(text: solid ? "\u{2665}\u{FE0E}" : "\u{2661}\u{FE0E}",
              symbol: 0, size: size)
    }

    /// 通用符号字形：爱心（symbol 0）、¥（symbol 1）、$（symbol 2）。
    func glyph(text: String, symbol: Int, size: Double) -> (path: CGPath, bounds: CGRect)? {
        let key = Key(symbol: symbol, sizeTenths: Int((size * 10).rounded()), solid: false)
        if let hit = cache[key] { return hit }

        let font = NSFont.systemFont(ofSize: CGFloat(size))
        let ctFont = font as CTFont
        guard let path = Self.glyphPath(text, ctFont: ctFont) else { return nil }
        let bounds = path.boundingBoxOfPath
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let entry = (path: path, bounds: bounds)
        cache[key] = entry
        return entry
    }

    /// 从一个字符串里把所有字形的轮廓拼成一条路径（带 VS15，字体可能给它零宽字形，
    /// 所以按 run 逐个取、跳过空路径）。
    private static func glyphPath(_ text: String, ctFont: CTFont) -> CGPath? {
        let attributed = NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
        let line = CTLineCreateWithAttributedString(attributed)
        let combined = CGMutablePath()
        var drewSomething = false

        for run in (CTLineGetGlyphRuns(line) as! [CTRun]) {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(run) as NSDictionary
            // 走 NSFont 这条桥而不是直接 `as? CTFont`：对 CoreFoundation 类型做条件
            // 向下转型编译器会直接报错（它认为必然成功）。字体缺失时回退到本行字体。
            var runFont = ctFont
            if let font = (attributes as? [NSAttributedString.Key: Any])?[.font] as? NSFont {
                runFont = font as CTFont
            }

            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            let range = CFRange(location: 0, length: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)

            for index in 0..<count {
                guard let single = CTFontCreatePathForGlyph(runFont, glyphs[index], nil) else { continue }
                combined.addPath(single, transform: CGAffineTransform(translationX: positions[index].x,
                                                                      y: positions[index].y))
                drewSomething = true
            }
        }
        return drewSomething ? combined : nil
    }
}

enum ParticleRenderer {

    /// 把一簇粒子画到当前图形上下文。
    ///
    /// - Parameter flipped: 视图是否是 isFlipped 的。Core Graphics 的坐标系 y 轴向上，
    ///   而字形路径也是 y 向上定义的；AppKit 给 flipped 视图的 CGContext 已经翻了 y 轴，
    ///   所以直接在 flipped 视图里填字形路径会得到 **倒置的心**。传 true 时这里把 y 轴
    ///   掰回去再画。圆点是各向同性的，不受影响。
    static func draw(_ particles: [Particle], in ctx: CGContext, flipped: Bool) {
        for particle in particles {
            let color = particle.color.withAlphaComponent(CGFloat(particle.alpha)).cgColor
            ctx.setFillColor(color)
            // 光晕：给每颗粒子套一层同色的柔和阴影，让它像「发光」而不是硬边色块。
            // 阴影颜色复用粒子色（同样吃 alpha），模糊半径随尺寸缩放，越大的粒子光晕越散。
            ctx.setShadow(offset: .zero, blur: CGFloat(particle.size) * 0.6,
                          color: particle.color.withAlphaComponent(CGFloat(particle.alpha) * 0.9).cgColor)

            switch particle.shape {
            case .dot:
                ctx.fillEllipse(in: CGRect(x: particle.x - particle.size / 2,
                                           y: particle.y - particle.size / 2,
                                           width: particle.size, height: particle.size))

            case .star:
                let path = starPath(center: CGPoint(x: particle.x, y: particle.y),
                                    radius: CGFloat(particle.size) / 2)
                ctx.addPath(path)
                ctx.fillPath()

            case .heart:
                guard let glyph = HeartGlyphCache.shared.glyph(size: particle.size,
                                                               solid: particle.solid)
                else { continue }
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(particle.x), y: CGFloat(particle.y))
                if flipped { ctx.scaleBy(x: 1, y: -1) }
                if particle.tilt != 0 {
                    ctx.rotate(by: CGFloat(particle.tilt) * .pi / 180)
                }
                // 把字形墨迹的几何中心对到粒子位置上（字形原点在基线，不是中心）
                ctx.translateBy(x: -glyph.bounds.midX, y: -glyph.bounds.midY)
                ctx.addPath(glyph.path)
                ctx.fillPath()
                ctx.restoreGState()

            case .yen, .dollar:
                // ¥ / $ 用字形轮廓路径填充，和爱心同机制；符号不倾斜，直接摆正。
                let text = particle.shape == .yen ? "¥" : "$"
                let symbolId = particle.shape == .yen ? 1 : 2
                guard let glyph = HeartGlyphCache.shared.glyph(text: text, symbol: symbolId,
                                                               size: particle.size)
                else { continue }
                ctx.saveGState()
                ctx.translateBy(x: CGFloat(particle.x), y: CGFloat(particle.y))
                if flipped { ctx.scaleBy(x: 1, y: -1) }
                ctx.translateBy(x: -glyph.bounds.midX, y: -glyph.bounds.midY)
                ctx.addPath(glyph.path)
                ctx.fillPath()
                ctx.restoreGState()
            }
        }
    }

    /// 生成一个摆正的五角星贝塞尔路径，中心在 center、外接圆半径为 radius。
    ///
    /// 五角星的 10 个顶点在内外两个圆上交替（外圆半径 radius、内圆半径约为
    /// 外圆的 0.382，取黄金分割比例的倒数，让星形比例接近常见的规整五角星）。
    /// 顶部尖角朝上（-90° 起），符合「星」的直觉朝向。
    static func starPath(center: CGPoint, radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let inner = radius * 0.382
        for i in 0..<10 {
            let r = i.isMultiple(of: 2) ? radius : inner
            let angle = -CGFloat.pi / 2 + CGFloat(i) * CGFloat.pi / 5
            let x = center.x + r * cos(angle)
            let y = center.y + r * sin(angle)
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }
}
