//
//  HeiziArtwork.swift
//  Heizi
//
//  Core Graphics artwork for the typing paw and the small black-cat peek.
//  Both entry points expect a y-down context.
//

import CoreGraphics

enum HeiziArtwork {
    private static let pawGold = CGColor(srgbRed: 0.95, green: 0.70, blue: 0.20, alpha: 1)
    private static let pawOutline = CGColor(srgbRed: 0.14, green: 0.10, blue: 0.08, alpha: 1)
    private static let catBlack = CGColor(srgbRed: 0.035, green: 0.030, blue: 0.045, alpha: 1)
    private static let catCream = CGColor(srgbRed: 0.98, green: 0.80, blue: 0.42, alpha: 1)
    private static let catEyeGold = CGColor(srgbRed: 1.00, green: 0.79, blue: 0.24, alpha: 1)
    private static let catPink = CGColor(srgbRed: 0.82, green: 0.30, blue: 0.31, alpha: 1)

    /// Draws a paw centred at `center`. `size` is the nominal diameter of the
    /// complete mark and `rotation` is measured in radians.
    static func drawPaw(in ctx: CGContext,
                        center: CGPoint,
                        size: CGFloat,
                        rotation: CGFloat,
                        opacity: CGFloat,
                        image: CGImage? = nil) {
        let alpha = clamped(opacity)
        guard size > 0, alpha > 0 else { return }

        if let image {
            drawImage(
                image,
                in: ctx,
                center: center,
                size: CGSize(width: size, height: size),
                rotation: rotation,
                opacity: alpha
            )
            return
        }

        ctx.saveGState()
        defer { ctx.restoreGState() }

        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.setLineWidth(max(0.55, size * 0.045))
        ctx.setFillColor(pawGold.copy(alpha: alpha) ?? pawGold)
        ctx.setStrokeColor(pawOutline.copy(alpha: alpha) ?? pawOutline)

        let toes: [(CGPoint, CGSize, CGFloat)] = [
            (CGPoint(x: -0.255, y: -0.220), CGSize(width: 0.200, height: 0.260), -0.35),
            (CGPoint(x: -0.095, y: -0.320), CGSize(width: 0.170, height: 0.270), -0.12),
            (CGPoint(x: 0.095, y: -0.320), CGSize(width: 0.170, height: 0.270), 0.12),
            (CGPoint(x: 0.255, y: -0.220), CGSize(width: 0.200, height: 0.260), 0.35),
        ]

        for toe in toes {
            ctx.saveGState()
            ctx.translateBy(x: toe.0.x * size, y: toe.0.y * size)
            ctx.rotate(by: toe.2)
            let toeRect = CGRect(x: -toe.1.width * size / 2,
                                 y: -toe.1.height * size / 2,
                                 width: toe.1.width * size,
                                 height: toe.1.height * size)
            ctx.addEllipse(in: toeRect)
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
        }

        let mainPad = CGMutablePath()
        mainPad.move(to: CGPoint(x: 0, y: -0.035 * size))
        mainPad.addCurve(to: CGPoint(x: -0.240 * size, y: 0.100 * size),
                         control1: CGPoint(x: -0.110 * size, y: -0.125 * size),
                         control2: CGPoint(x: -0.225 * size, y: -0.060 * size))
        mainPad.addCurve(to: CGPoint(x: 0, y: 0.430 * size),
                         control1: CGPoint(x: -0.260 * size, y: 0.285 * size),
                         control2: CGPoint(x: -0.120 * size, y: 0.420 * size))
        mainPad.addCurve(to: CGPoint(x: 0.240 * size, y: 0.100 * size),
                         control1: CGPoint(x: 0.120 * size, y: 0.420 * size),
                         control2: CGPoint(x: 0.260 * size, y: 0.285 * size))
        mainPad.addCurve(to: CGPoint(x: 0, y: -0.035 * size),
                         control1: CGPoint(x: 0.225 * size, y: -0.060 * size),
                         control2: CGPoint(x: 0.110 * size, y: -0.125 * size))
        mainPad.closeSubpath()
        ctx.addPath(mainPad)
        ctx.drawPath(using: .fillStroke)

        // A small translucent catchlight keeps the fill from reading as a flat
        // blob when the mark is drawn large, while disappearing at menu sizes.
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.91, blue: 0.65,
                                 alpha: alpha * 0.45))
        ctx.fillEllipse(in: CGRect(x: -0.085 * size, y: 0.095 * size,
                                   width: 0.090 * size, height: 0.055 * size))
    }

    /// Draws a cat peeking in from the right edge of `rect`.
    ///
    /// `progress` maps to emergence from 0...0.28, a held blink around 0.56,
    /// and retraction from 0.76...1. The whole silhouette is clipped to
    /// `rect`, so it cannot cover content outside the caller's measured bounds.
    static func drawPeek(in ctx: CGContext,
                         rect: CGRect,
                         progress: CGFloat,
                         opacity: CGFloat,
                         image: CGImage? = nil,
                         scale: CGFloat = 1,
                         reveal: CGFloat? = nil,
                         useRevealOpacity: Bool = true) {
        let alpha = clamped(opacity)
        let phase = clamped(progress)
        let artworkScale = max(0, scale)
        guard rect.width > 0, rect.height > 0, alpha > 0,
              phase > 0, phase < 1, artworkScale > 0 else { return }

        let enter = smoothstep(clamped(phase / 0.28))
        let exit = smoothstep(clamped((phase - 0.76) / 0.24))
        let visible = reveal.map(clamped) ?? min(enter, 1 - exit)
        guard visible > 0 else { return }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        if artworkScale != 1 {
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: artworkScale, y: artworkScale)
            ctx.translateBy(x: -rect.midX, y: -rect.midY)
        }

        if let image {
            let imageCenter = CGPoint(
                x: rect.midX + (1 - visible) * rect.width,
                y: rect.midY + (1 - visible) * rect.height * 0.26
            )
            drawImage(
                image,
                in: ctx,
                center: imageCenter,
                size: rect.size,
                rotation: 0,
                // The classic reveal still controls position/clipping, but
                // its implicit alpha envelope must not multiply a custom track.
                opacity: reveal == nil && useRevealOpacity ? alpha * visible : alpha,
                clip: rect
            )
            return
        }

        let faceSize = min(rect.width * 0.46, rect.height * 0.92)
        guard faceSize > 1 else { return }

        let radius = faceSize / 2
        let blinkPulse = max(0, 1 - abs(phase - 0.56) / 0.065)
        let eyeOpen = 1 - smoothstep(blinkPulse) * 0.88
        let bob = sin(phase * .pi * 5) * radius * 0.025 * visible
        let hiddenShift = faceSize * (reveal == nil ? 1.16 : 0.88)
        let center = CGPoint(
            x: rect.maxX - radius * 0.88 + (1 - visible) * hiddenShift,
            y: rect.minY + radius * 0.92 + (1 - visible) * faceSize * 0.26 + bob
        )

        let head = CGMutablePath()
        head.move(to: CGPoint(x: center.x - radius * 0.75, y: center.y - radius * 0.18))
        head.addLine(to: CGPoint(x: center.x - radius * 0.67, y: center.y - radius * 0.94))
        head.addLine(to: CGPoint(x: center.x - radius * 0.17, y: center.y - radius * 0.56))
        head.addQuadCurve(to: CGPoint(x: center.x + radius * 0.17, y: center.y - radius * 0.56),
                          control: CGPoint(x: center.x, y: center.y - radius * 0.64))
        head.addLine(to: CGPoint(x: center.x + radius * 0.67, y: center.y - radius * 0.94))
        head.addLine(to: CGPoint(x: center.x + radius * 0.75, y: center.y - radius * 0.18))
        head.addCurve(to: CGPoint(x: center.x + radius * 0.20, y: center.y + radius * 0.78),
                      control1: CGPoint(x: center.x + radius * 0.87, y: center.y + radius * 0.38),
                      control2: CGPoint(x: center.x + radius * 0.58, y: center.y + radius * 0.76))
        head.addCurve(to: CGPoint(x: center.x - radius * 0.20, y: center.y + radius * 0.78),
                      control1: CGPoint(x: center.x + radius * 0.07, y: center.y + radius * 0.73),
                      control2: CGPoint(x: center.x - radius * 0.07, y: center.y + radius * 0.73))
        head.addCurve(to: CGPoint(x: center.x - radius * 0.75, y: center.y - radius * 0.18),
                      control1: CGPoint(x: center.x - radius * 0.58, y: center.y + radius * 0.76),
                      control2: CGPoint(x: center.x - radius * 0.87, y: center.y + radius * 0.38))
        head.closeSubpath()

        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)

        ctx.setFillColor(catBlack.copy(alpha: alpha) ?? catBlack)
        ctx.setStrokeColor(catCream.copy(alpha: alpha) ?? catCream)
        ctx.setLineWidth(max(0.7, radius * 0.055))
        ctx.addPath(head)
        ctx.drawPath(using: .fillStroke)

        ctx.saveGState()
        ctx.addPath(head)
        ctx.clip()

        let innerEar = CGMutablePath()
        innerEar.move(to: CGPoint(x: center.x - radius * 0.55, y: center.y - radius * 0.55))
        innerEar.addLine(to: CGPoint(x: center.x - radius * 0.51, y: center.y - radius * 0.83))
        innerEar.addLine(to: CGPoint(x: center.x - radius * 0.29, y: center.y - radius * 0.57))
        innerEar.closeSubpath()
        innerEar.move(to: CGPoint(x: center.x + radius * 0.29, y: center.y - radius * 0.57))
        innerEar.addLine(to: CGPoint(x: center.x + radius * 0.51, y: center.y - radius * 0.83))
        innerEar.addLine(to: CGPoint(x: center.x + radius * 0.55, y: center.y - radius * 0.55))
        innerEar.closeSubpath()
        ctx.setFillColor(catPink.copy(alpha: alpha * 0.72) ?? catPink)
        ctx.addPath(innerEar)
        ctx.fillPath()

        let eyeWidth = radius * 0.29
        let eyeHeight = radius * (0.08 + 0.11 * eyeOpen)
        let eyeCenters = [
            CGPoint(x: center.x - radius * 0.28, y: center.y + radius * 0.02),
            CGPoint(x: center.x + radius * 0.28, y: center.y + radius * 0.02),
        ]
        ctx.setFillColor(catEyeGold.copy(alpha: alpha) ?? catEyeGold)
        for eyeCenter in eyeCenters {
            ctx.fillEllipse(in: CGRect(x: eyeCenter.x - eyeWidth / 2,
                                       y: eyeCenter.y - eyeHeight / 2,
                                       width: eyeWidth,
                                       height: eyeHeight))
        }

        if eyeOpen > 0.24 {
            ctx.setFillColor(catBlack.copy(alpha: alpha) ?? catBlack)
            for eyeCenter in eyeCenters {
                let pupilWidth = eyeWidth * 0.25
                let pupilHeight = eyeHeight * 0.78
                ctx.fillEllipse(in: CGRect(x: eyeCenter.x - pupilWidth / 2,
                                           y: eyeCenter.y - pupilHeight / 2,
                                           width: pupilWidth,
                                           height: pupilHeight))
            }
        }

        let nose = CGMutablePath()
        nose.move(to: CGPoint(x: center.x - radius * 0.075, y: center.y + radius * 0.30))
        nose.addLine(to: CGPoint(x: center.x + radius * 0.075, y: center.y + radius * 0.30))
        nose.addLine(to: CGPoint(x: center.x, y: center.y + radius * 0.39))
        nose.closeSubpath()
        ctx.setFillColor(catPink.copy(alpha: alpha) ?? catPink)
        ctx.addPath(nose)
        ctx.fillPath()

        ctx.setStrokeColor(catCream.copy(alpha: alpha * 0.80) ?? catCream)
        ctx.setLineWidth(max(0.55, radius * 0.025))
        let mouth = CGMutablePath()
        mouth.move(to: CGPoint(x: center.x, y: center.y + radius * 0.39))
        mouth.addCurve(to: CGPoint(x: center.x - radius * 0.13, y: center.y + radius * 0.49),
                       control1: CGPoint(x: center.x - radius * 0.01, y: center.y + radius * 0.48),
                       control2: CGPoint(x: center.x - radius * 0.08, y: center.y + radius * 0.50))
        mouth.move(to: CGPoint(x: center.x, y: center.y + radius * 0.39))
        mouth.addCurve(to: CGPoint(x: center.x + radius * 0.13, y: center.y + radius * 0.49),
                       control1: CGPoint(x: center.x + radius * 0.01, y: center.y + radius * 0.48),
                       control2: CGPoint(x: center.x + radius * 0.08, y: center.y + radius * 0.50))
        ctx.addPath(mouth)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Draws an imported bitmap in the y-down coordinate space used by the
    /// overlay and the artwork preview. Aspect ratio and source alpha are
    /// preserved, and the whole bitmap stays inside the optional clip rect.
    private static func drawImage(_ image: CGImage,
                                  in ctx: CGContext,
                                  center: CGPoint,
                                  size: CGSize,
                                  rotation: CGFloat,
                                  opacity: CGFloat,
                                  clip: CGRect? = nil) {
        guard image.width > 0,
              image.height > 0,
              size.width > 0,
              size.height > 0,
              opacity > 0
        else {
            return
        }

        let sourceAspect = CGFloat(image.width) / CGFloat(image.height)
        let targetAspect = size.width / size.height
        let drawSize: CGSize
        if sourceAspect > targetAspect {
            drawSize = CGSize(width: size.width, height: size.width / sourceAspect)
        } else {
            drawSize = CGSize(width: size.height * sourceAspect, height: size.height)
        }

        ctx.saveGState()
        defer { ctx.restoreGState() }
        if let clip {
            ctx.clip(to: clip)
        }
        ctx.interpolationQuality = .high
        ctx.setAlpha(opacity)
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: rotation)
        ctx.translateBy(x: -drawSize.width / 2, y: -drawSize.height / 2)

        // The host and preview contexts use y-down coordinates while bitmap
        // rows are naturally top-down. Flip only the image's local y axis.
        ctx.translateBy(x: 0, y: drawSize.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(
            image,
            in: CGRect(origin: .zero, size: drawSize)
        )
    }

    private static func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    private static func smoothstep(_ value: CGFloat) -> CGFloat {
        value * value * (3 - 2 * value)
    }
}
