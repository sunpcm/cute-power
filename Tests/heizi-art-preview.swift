//
//  heizi-art-preview.swift
//  Heizi
//
//  Renders a small, deterministic GIF that demonstrates the synthetic
//  HeiziArtwork API. This is an illustration, not a screen recording.
//

import AppKit
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "docs/typing-demo.gif"

let width = 600
let height = 280
let frameCount = 36
let frameDelay = 0.11
let background = CGColor(srgbRed: 0.965, green: 0.945, blue: 0.900, alpha: 1)
let mutedInk = CGColor(srgbRed: 0.36, green: 0.33, blue: 0.29, alpha: 1)
let paperInk = CGColor(srgbRed: 0.15, green: 0.13, blue: 0.11, alpha: 1)

func makeContext() -> CGContext {
    guard let context = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        fatalError("Unable to create preview bitmap")
    }
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 1, y: -1)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    return context
}

func drawText(_ text: String,
              in ctx: CGContext,
              at point: CGPoint,
              size: CGFloat,
              weight: NSFont.Weight = .regular,
              color: CGColor) {
    ctx.saveGState()
    ctx.translateBy(x: point.x, y: point.y)
    ctx.scaleBy(x: 1, y: -1)
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor(cgColor: color) ?? .black,
    ]
    let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes)
    )
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func makeTextLine(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CTLine {
    let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: NSColor(cgColor: paperInk) ?? .black,
    ]
    return CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes)
    )
}

func drawTextLine(_ line: CTLine, in ctx: CGContext, at point: CGPoint) {
    ctx.saveGState()
    ctx.translateBy(x: point.x, y: point.y)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = .zero
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func stencilPaw(in ctx: CGContext,
                center: CGPoint,
                size: CGFloat,
                rotation: CGFloat,
                opacity: CGFloat) {
    HeiziArtwork.drawPaw(in: ctx,
                         center: center,
                         size: size,
                         rotation: rotation,
                         opacity: opacity)
}

let text = "cute power 今天真乖呀"
let textFontSize: CGFloat = 29
let textOrigin = CGPoint(x: 66, y: 171)

guard let destination = CGImageDestinationCreateWithURL(
    URL(fileURLWithPath: outputPath) as CFURL,
    UTType.gif.identifier as CFString,
    frameCount,
    nil
) else {
    fatalError("Unable to create GIF destination at \(outputPath)")
}

CGImageDestinationSetProperties(destination, [
    kCGImagePropertyGIFDictionary: [
        kCGImagePropertyGIFLoopCount: 0,
    ],
] as CFDictionary)

for frame in 0..<frameCount {
    let ctx = makeContext()

    ctx.setFillColor(background)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

    let trialPanel = CGRect(x: 24, y: 24, width: 552, height: 222)
    let panelPath = CGPath(roundedRect: trialPanel, cornerWidth: 20, cornerHeight: 20,
                           transform: nil)
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0.988, blue: 0.960, alpha: 1))
    ctx.addPath(panelPath)
    ctx.fillPath()
    ctx.setStrokeColor(CGColor(srgbRed: 0.84, green: 0.79, blue: 0.69, alpha: 1))
    ctx.setLineWidth(1)
    ctx.addPath(panelPath)
    ctx.strokePath()

    drawText("cute power 试打", in: ctx, at: CGPoint(x: 50, y: 48),
             size: 20, weight: .semibold, color: paperInk)

    let typedCount = min(text.count, max(0, (frame + 2) / 3))
    let visibleText = String(text.prefix(typedCount))
    let visibleLine = makeTextLine(visibleText, size: textFontSize, weight: .medium)
    drawText("连击 \(typedCount) / 8",
             in: ctx,
             at: CGPoint(x: 454, y: 54),
             size: 13,
             weight: .medium,
             color: mutedInk)

    ctx.setFillColor(CGColor(srgbRed: 0.89, green: 0.84, blue: 0.76, alpha: 1))
    ctx.fill(CGRect(x: 50, y: 88, width: 500, height: 1))

    drawTextLine(visibleLine, in: ctx, at: textOrigin)

    let caretOffset = CTLineGetOffsetForStringIndex(visibleLine, visibleText.utf16.count, nil)
    let caretX = textOrigin.x + caretOffset
    let caretY = textOrigin.y - 24
    let confirmationStep = max(0, (frame - 1) % 3)
    let pawOpacity = 0.60 + CGFloat(confirmationStep) * 0.20
    if typedCount > 0 {
        let pawPulse = sin(CGFloat(frame) * 0.85) * 0.025
        stencilPaw(in: ctx,
                   center: CGPoint(x: caretX - 17, y: caretY - 24),
                   size: 18,
                   rotation: -0.18 + pawPulse,
                   opacity: pawOpacity)
    }

    ctx.setFillColor(CGColor(srgbRed: 0.91, green: 0.43, blue: 0.10, alpha: 1))
    ctx.fill(CGRect(x: caretX, y: caretY, width: 2.2, height: 30))

    let peekProgress = typedCount == text.count
        ? min(max((CGFloat(frame) - 22) / 11, 0), 1)
        : 0
    HeiziArtwork.drawPeek(in: ctx,
                          rect: CGRect(x: 260, y: 100, width: 210, height: 136),
                          progress: peekProgress,
                          opacity: 1)

    guard let image = ctx.makeImage() else { fatalError("Unable to make frame \(frame)") }
    let properties: [CFString: Any] = [
        kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: frameDelay,
            kCGImagePropertyGIFUnclampedDelayTime: frameDelay,
        ],
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
}

guard CGImageDestinationFinalize(destination) else {
    fatalError("Unable to finalize \(outputPath)")
}

let bytes = (try? FileManager.default.attributesOfItem(atPath: outputPath)[.size] as? NSNumber)??.intValue ?? 0
print("Wrote \(outputPath) (\(bytes) bytes, \(frameCount) frames)")
