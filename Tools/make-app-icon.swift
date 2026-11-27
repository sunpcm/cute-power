//
//  make-app-icon.swift
//  Heizi
//
//  Renders the app icon iconset with the same paw artwork used by the app.
//  Run through Tools/make-app-icon.sh.
//

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 3 else {
    fatalError("usage: make-app-icon <output.iconset> <output.icns>")
}

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let icnsURL = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: outputDirectory,
                                        withIntermediateDirectories: true)

let entries: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

let charcoal = CGColor(srgbRed: 0.055, green: 0.060, blue: 0.075, alpha: 1)
let charcoalEdge = CGColor(srgbRed: 0.16, green: 0.17, blue: 0.19, alpha: 1)
let goldWash = CGColor(srgbRed: 0.56, green: 0.39, blue: 0.12, alpha: 0.42)

func renderIcon(pixels: Int) -> CGImage {
    guard let ctx = CGContext(data: nil, width: pixels, height: pixels,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else {
        fatalError("Unable to create \(pixels)px context")
    }

    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let side = CGFloat(pixels)
    let tile = CGRect(x: side * 0.035, y: side * 0.035,
                      width: side * 0.93, height: side * 0.93)
    let tilePath = CGPath(roundedRect: tile,
                          cornerWidth: side * 0.205,
                          cornerHeight: side * 0.205,
                          transform: nil)
    ctx.setFillColor(charcoal)
    ctx.addPath(tilePath)
    ctx.fillPath()
    ctx.setStrokeColor(charcoalEdge)
    ctx.setLineWidth(max(0.35, side * 0.008))
    ctx.addPath(tilePath)
    ctx.strokePath()

    let halo = CGRect(x: side * 0.17, y: side * 0.15,
                      width: side * 0.66, height: side * 0.70)
    ctx.setFillColor(goldWash)
    ctx.fillEllipse(in: halo)

    // Two small ear silhouettes are separate from the paw so the icon still
    // reads as a cat at 16px without depending on fine facial features.
    let leftEar = CGMutablePath()
    leftEar.move(to: CGPoint(x: side * 0.245, y: side * 0.255))
    leftEar.addLine(to: CGPoint(x: side * 0.315, y: side * 0.125))
    leftEar.addLine(to: CGPoint(x: side * 0.405, y: side * 0.265))
    leftEar.closeSubpath()
    let rightEar = CGMutablePath()
    rightEar.move(to: CGPoint(x: side * 0.755, y: side * 0.255))
    rightEar.addLine(to: CGPoint(x: side * 0.685, y: side * 0.125))
    rightEar.addLine(to: CGPoint(x: side * 0.595, y: side * 0.265))
    rightEar.closeSubpath()
    ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.70, blue: 0.20, alpha: 0.72))
    ctx.addPath(leftEar)
    ctx.fillPath()
    ctx.addPath(rightEar)
    ctx.fillPath()

    HeiziArtwork.drawPaw(in: ctx,
                         center: CGPoint(x: side * 0.5, y: side * 0.555),
                         size: side * 0.58,
                         rotation: -0.08,
                         opacity: 1)

    guard let image = ctx.makeImage() else {
        fatalError("Unable to make \(pixels)px icon")
    }
    return image
}

for entry in entries {
    let image = renderIcon(pixels: entry.pixels)
    let url = outputDirectory.appendingPathComponent(entry.name)
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        fatalError("Unable to create \(entry.name)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        fatalError("Unable to write \(entry.name)")
    }
}

let icnsChunks: [(type: String, file: String)] = [
    ("icp4", "icon_16x16.png"),
    ("ic11", "icon_16x16@2x.png"),
    ("icp5", "icon_32x32.png"),
    ("ic12", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic13", "icon_128x128@2x.png"),
    ("ic08", "icon_256x256.png"),
    ("ic14", "icon_256x256@2x.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
]

var chunkPayloads: [(type: String, png: Data)] = []
var totalBytes = 8
for chunk in icnsChunks {
    let png = try Data(contentsOf: outputDirectory.appendingPathComponent(chunk.file))
    chunkPayloads.append((chunk.type, png))
    totalBytes += 8 + png.count
}

var icns = Data("icns".utf8)
appendBigEndian(UInt32(totalBytes), to: &icns)
for chunk in chunkPayloads {
    icns.append(contentsOf: chunk.type.utf8)
    appendBigEndian(UInt32(8 + chunk.png.count), to: &icns)
    icns.append(chunk.png)
}
try icns.write(to: icnsURL, options: .atomic)

print("Wrote \(entries.count) icon images and \(icnsURL.path)")

func appendBigEndian(_ value: UInt32, to data: inout Data) {
    data.append(UInt8((value >> 24) & 0xff))
    data.append(UInt8((value >> 16) & 0xff))
    data.append(UInt8((value >> 8) & 0xff))
    data.append(UInt8(value & 0xff))
}
