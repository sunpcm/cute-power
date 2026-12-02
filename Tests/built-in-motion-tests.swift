import AppKit
import Foundation
import CoreGraphics
import ImageIO

/// Standalone headless regression; accepts the repository's Resources directory.
@main
@MainActor
enum BuiltInMotionTests {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        guard condition() else { throw Failure(description: message) }
    }

    private static func unwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(description: message) }
        return value
    }

    static func main() throws {
        let resources = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources",
                            isDirectory: true).standardizedFileURL
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-built-in-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = try makeBundle(resources: resources, root: root)
        let themes: [BuiltInMotionTheme] = [.doublePaw, .stardust, .comboFirework]
        let assets = try assetCatalog(bundle: bundle, root: root)
        for (index, theme) in themes.enumerated() {
            try rebuild(theme, bundle: bundle, assets: assets,
                        root: root.appendingPathComponent("rebuild-\(index)"))
        }
        try previewAndRecovery(themes, bundle: bundle, root: root)
        print("built-in-motion-tests: PASS (three independent rebuilds, round trips, preview and recovery)")
    }

    private static func makeBundle(resources: URL, root: URL) throws -> Bundle {
        let app = root.appendingPathComponent("Fixtures.bundle")
        let contents = app.appendingPathComponent("Contents")
        let destination = contents.appendingPathComponent("Resources")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "local.cute-power.motion-tests",
                    "CFBundleName": "Fixtures", "CFBundlePackageType": "BNDL",
                    "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        for name in ["BuiltInThemes", "BuiltInAssets"] {
            try FileManager.default.copyItem(at: resources.appendingPathComponent(name),
                                             to: destination.appendingPathComponent(name))
        }
        return try unwrap(Bundle(url: app), "cannot open isolated resource bundle")
    }

    private struct Pixels: Equatable {
        let width: Int
        let height: Int
        let rgba: Data
    }

    /// Canonical premultiplied RGBA, not compressed PNG bytes or image names.
    private static func pixels(_ image: CGImage?) throws -> Pixels? {
        guard let image else { return nil }
        let context = try bitmap(width: image.width, height: image.height)
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try pixels(context)
    }

    private static func bitmap(width: Int, height: Int) throws -> CGContext {
        try unwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                             bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), "RGBA context")
    }

    private static func pixels(_ context: CGContext) throws -> Pixels {
        let data = try unwrap(context.data, "RGBA data")
        return Pixels(width: context.width, height: context.height,
                      rgba: Data(bytes: data, count: context.bytesPerRow * context.height))
    }

    private struct CatalogEntry {
        let asset: BuiltInMotionAsset
        let pixels: Pixels
    }

    private static func assetCatalog(bundle: Bundle, root: URL) throws -> [CatalogEntry] {
        let store = MotionThemeStore(directory: root.appendingPathComponent("asset-probe"))
        let model = MotionStudioModel(store: store)
        let id = try unwrap(model.selectedLayerID, "asset probe layer")
        var result: [CatalogEntry] = []
        for asset in BuiltInMotionAsset.allCases {
            let url = try asset.url(in: bundle)
            try check(url.pathExtension.lowercased() == "png", "asset is not a PNG: \(url)")
            // Reference normalization goes through the ordinary file-picker path;
            // this is independent of the new built-in-asset action under test.
            model.replaceImage(for: id, with: url)
            try check(model.feedback?.kind == .success, "asset URL cannot be loaded: \(url)")
            let content = try unwrap(try pixels(store.image(for: id)), "asset has no pixels: \(url)")
            result.append(CatalogEntry(asset: asset, pixels: content))
        }
        try check(!result.isEmpty, "empty built-in asset catalog")
        return result
    }

    private static func rebuild(_ theme: BuiltInMotionTheme, bundle: Bundle,
                                assets: [CatalogEntry], root: URL) throws {
        let label = theme.title
        let sourceURL = try theme.url(in: bundle)
        try check(sourceURL.pathExtension == "cutepower", "\(label): invalid theme URL")
        let reference = try MotionPresetPreviewSession(theme: theme, in: bundle)
        let expected = reference.store
        // Pin the semantic recipe independently of the manifest so a dropped/replaced
        // layer, asset or chance cannot silently redefine the regression's expectation.
        let recipe: [MotionPart: [BuiltInMotionAsset?]]
        let probability: [MotionPart: [Double]]
        switch theme {
        case .doublePaw:
            recipe = [.paw: [nil, .rosePaw], .head: [nil, nil]]
            probability = [.paw: [1, 0.25], .head: [1, 1]]
        case .stardust:
            recipe = [.paw: [.goldStar, .goldStar], .head: [nil]]
            probability = [.paw: [1, 0.35], .head: [1]]
        case .comboFirework:
            recipe = [.paw: [nil], .head: [nil, .goldStar, .goldStar, .goldStar]]
            probability = [.paw: [1], .head: [1, 1, 1, 1]]
        }
        let directory = root.appendingPathComponent("editor")
        let editor = MotionThemeStore(directory: directory)
        let model = MotionStudioModel(store: editor)
        var customImages = 0
        for part in MotionPart.allCases {
            try check(model.select(part: part), "\(label): select \(part)")
            let target = expected.settings.layers(for: part)
            let recipeAssets = try unwrap(recipe[part], "\(label): missing recipe group")
            try check(model.layers.count == 1 && target.count == recipeAssets.count,
                      "\(label): fresh group / recipe layer count")
            try check(target.map(\.appearanceProbability) == probability[part],
                      "\(label): recipe probability")
            for (index, layer) in target.enumerated() {
                if index > 0 { try check(model.addLayer(), "\(label): add \(part) #\(index)") }
                let id = model.layers[index].id
                model.select(layerID: id)
                // Individual editor fields only: do not copy any MotionLayer or MotionSettings.
                model.updateLayer(id: id) { $0.size = layer.size }
                model.updateLayer(id: id) { $0.duration = layer.duration }
                model.updateLayer(id: id) { $0.delay = layer.delay }
                model.updateLayer(id: id) { $0.path.start = layer.path.start }
                model.updateLayer(id: id) { $0.path.control = layer.path.control }
                model.updateLayer(id: id) { $0.path.end = layer.path.end }
                model.updateAppearanceProbability(id: id, probability: layer.appearanceProbability)
                // Set fade while visible in the editor, then switch to the requested effect;
                // classic/pop must retain the hidden fade parameters too.
                model.updateLayer(id: id) { $0.effect = .fade }
                model.updateFadeDuration(id: id, segment: .fadeIn, seconds: 0)
                model.updateFadeDuration(id: id, segment: .fadeOut, seconds: layer.duration * layer.fadeOutFraction)
                model.updateFadeDuration(id: id, segment: .fadeIn, seconds: layer.duration * layer.fadeInFraction)
                model.updateLayer(id: id) { $0.effect = layer.effect }
                let targetImage = try pixels(expected.image(for: layer.id))
                if let asset = recipeAssets[index] {
                    let entry = try unwrap(assets.first { $0.asset == asset },
                                            "\(label) \(part) #\(index): missing library PNG")
                    try check(targetImage == entry.pixels, "\(label) \(part) #\(index): wrong recipe image")
                    try check(model.useBuiltInAsset(asset, for: id, in: bundle),
                              "\(label) \(part) #\(index): replace with library PNG")
                    customImages += 1
                } else {
                    try check(targetImage == nil, "\(label) \(part) #\(index): expected default artwork")
                }
            }
        }
        try check(customImages > 0, "\(label): no embedded assets exercised")
        try check(model.commitPendingSettings(), "\(label): commit")
        try equivalent(expected, editor, "\(label): manual rebuild")
        try compareRendering(expected, editor, "\(label): manual rebuild")
        let file = root.appendingPathComponent("manual.cutepower")
        model.exportTheme(to: file)
        try check(model.feedback?.kind == .success, "\(label): export")
        // Remove the authoring store before import: only the exported file can supply its images.
        try FileManager.default.removeItem(at: directory)
        let importedDirectory = root.appendingPathComponent("recipient")
        let imported = MotionThemeStore(directory: importedDirectory)
        let receiver = MotionStudioModel(store: imported)
        receiver.importTheme(from: file)
        try check(receiver.feedback?.kind == .success, "\(label): reimport")
        try equivalent(expected, imported, "\(label): exported-file round trip")
        try compareRendering(expected, imported, "\(label): exported-file round trip")
        try FileManager.default.removeItem(at: file)
        try equivalent(expected, MotionThemeStore(directory: importedDirectory), "\(label): reopened recipient")
        print("built-in-motion-tests: \(label) rebuild + portable round trip PASS (\(customImages) images)")
    }

    private static func equivalent(_ expected: MotionThemeStore, _ actual: MotionThemeStore,
                                   _ label: String) throws {
        for part in MotionPart.allCases {
            let a = expected.settings.layers(for: part), b = actual.settings.layers(for: part)
            try check(a.count == b.count, "\(label): \(part) layer count")
            for (index, pair) in zip(a, b).enumerated() {
                let (x, y) = pair
                let key = "\(label) \(part) #\(index)"
                try check(x.size == y.size && x.duration == y.duration && x.delay == y.delay &&
                          x.path == y.path && x.effect == y.effect, "\(key): order/geometry/effect")
                try check(abs(x.appearanceProbability - y.appearanceProbability) < 1e-12 &&
                          abs(x.fadeInFraction - y.fadeInFraction) < 1e-12 &&
                          abs(x.fadeOutFraction - y.fadeOutFraction) < 1e-12,
                          "\(key): probability/hidden fade parameters")
                let expectedImage = try pixels(expected.image(for: x.id))
                let actualImage = try pixels(actual.image(for: y.id))
                try check(expectedImage == actualImage, "\(key): image RGBA")
            }
        }
    }

    private static func compareRendering(_ expected: MotionThemeStore, _ actual: MotionThemeStore,
                                         _ label: String) throws {
        let canvas = CGRect(x: 0, y: 0, width: 480, height: 360)
        for part in MotionPart.allCases {
            let layers = expected.settings.layers(for: part)
            // Include just-below / exactly-at thresholds and all layer interval boundaries.
            let rolls = Set([0.0, 0.5, 0.999999] + layers.flatMap {
                [max(0, $0.appearanceProbability - 1e-9), min(0.999999999, $0.appearanceProbability)]
            })
            let times = Set(layers.flatMap { layer in
                [layer.delay, layer.delay + layer.duration * 0.21,
                 layer.delay + layer.duration * 0.55, layer.delay + layer.duration * 0.9,
                 layer.delay + layer.duration]
            })
            for roll in rolls.sorted() {
                func state(_ store: MotionThemeStore) -> HeiziVisualState {
                    var state = HeiziVisualState()
                    state.addComposition(for: part, at: CGPoint(x: 240, y: 275), in: canvas,
                                         gentle: false, now: 0, settings: store.settings,
                                         theme: store, probabilityRoll: { _ in roll })
                    return state
                }
                let x = state(expected), y = state(actual)
                let idsX = layers.map(\.id), idsY = actual.settings.layers(for: part).map(\.id)
                for time in times.sorted() {
                    let a = x.renderedLayers(at: time), b = y.renderedLayers(at: time)
                    let key = "\(label): \(part) roll=\(roll) t=\(time)"
                    try check(a.count == b.count, "\(key): visible count")
                    for (l, r) in zip(a, b) {
                        try check(idsX.firstIndex(of: l.layerID) == idsY.firstIndex(of: r.layerID) &&
                                  l.frame == r.frame && abs(l.opacity - r.opacity) < 1e-10 &&
                                  l.scale == r.scale && l.progress == r.progress &&
                                  l.displayPhase == r.displayPhase && l.effect == r.effect,
                                  "\(key): rendered order/geometry/opacity")
                    }
                    // Raster assertion includes actual artwork, compositing and z-order.
                    if roll == 0 || roll == 0.5 {
                        let c = try bitmap(width: 480, height: 360), d = try bitmap(width: 480, height: 360)
                        for context in [c, d] { context.clear(canvas); context.translateBy(x: 0, y: 360); context.scaleBy(x: 1, y: -1) }
                        x.draw(in: c, now: time, theme: expected)
                        y.draw(in: d, now: time, theme: actual)
                        let p = try pixels(c), q = try pixels(d)
                        try check(p == q, "\(key): core rendered RGBA")
                    }
                }
            }
        }
    }

    private static func directoryBytes(_ directory: URL) throws -> [String: Data] {
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        var result: [String: Data] = [:]
        while let url = files?.nextObject() as? URL {
            if try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
                result[String(url.path.dropFirst(directory.path.count))] = try Data(contentsOf: url)
            }
        }
        return result
    }

    private static func previewAndRecovery(_ themes: [BuiltInMotionTheme], bundle: Bundle, root: URL) throws {
        let directory = root.appendingPathComponent("live")
        let live = MotionThemeStore(directory: directory)
        let model = MotionStudioModel(store: live)
        let originalID = try unwrap(model.selectedLayerID, "live layer")
        model.updateLayer(id: originalID) { $0.size = 37 }
        let asset = try unwrap(BuiltInMotionAsset.allCases.first, "live asset")
        try check(model.useBuiltInAsset(asset, for: originalID, in: bundle), "seed live custom image")
        let originalImage = try pixels(live.image(for: originalID))
        let originalSettings = live.settings
        try check(model.applyBuiltInTheme(themes[0], in: bundle), "seed existing recovery snapshot")
        try check(live.canRestorePreviousTheme, "apply records previous theme")
        let before = live.settings, beforeRevision = model.assetRevision
        let beforeFiles = try directoryBytes(directory)
        var session: MotionPresetPreviewSession?
        for theme in themes + [themes[0]] {
            session = try MotionPresetPreviewSession(theme: theme, in: bundle)
            let preview = try unwrap(session, "preview session")
            let oracle = MotionThemeStore(directory: root.appendingPathComponent("oracle-\(UUID())"))
            try oracle.importTheme(from: theme.url(in: bundle))
            try equivalent(oracle, preview.store, "\(theme.title): preview loads the chosen resource")
            try check(live.settings == before && model.settings == before && model.assetRevision == beforeRevision &&
                      live.canRestorePreviousTheme && model.canRestorePreviousTheme, "preview mutates live model")
            let files = try directoryBytes(directory)
            try check(files == beforeFiles, "preview must not touch live persisted files/snapshot")
        }
        session = nil
        let afterDiscard = try directoryBytes(directory)
        try check(afterDiscard == beforeFiles && live.canRestorePreviousTheme, "discard consumes existing snapshot")
        var reopened = MotionThemeStore(directory: directory)
        var reopenedModel = MotionStudioModel(store: reopened)
        try check(reopened.canRestorePreviousTheme, "snapshot survives reopen after preview")
        reopenedModel.restorePreviousTheme()
        try check(reopenedModel.feedback?.kind == .success && reopened.settings == originalSettings,
                  "original snapshot survives preview switching/discard")
        let restoredImage = try pixels(reopened.image(for: originalID))
        try check(restoredImage == originalImage && !reopened.canRestorePreviousTheme, "original asset restored once")
        // Every apply route should replace the snapshot with the immediately previous live theme.
        for theme in themes {
            try check(reopenedModel.applyBuiltInTheme(theme, in: bundle), "\(theme.title): apply")
            let preview = try MotionPresetPreviewSession(theme: theme, in: bundle)
            try equivalent(preview.store, reopened, "\(theme.title): applied")
            try check(reopenedModel.settings == reopened.settings && reopenedModel.canRestorePreviousTheme,
                      "\(theme.title): live model refreshed and restore available")
            let applied = MotionThemeStore(directory: directory)
            try equivalent(preview.store, applied, "\(theme.title): applied theme survives reopen")
            let restoreModel = MotionStudioModel(store: applied)
            try check(restoreModel.canRestorePreviousTheme, "\(theme.title): reopened snapshot available")
            // Restore with the original live model too in subsequent iterations: use
            // the reopened model here, then advance from its persisted result below.
            restoreModel.restorePreviousTheme()
            try check(restoreModel.feedback?.kind == .success && applied.settings == originalSettings &&
                      !applied.canRestorePreviousTheme, "\(theme.title): apply/restore one-shot")
            reopenedModel = restoreModel
            reopened = applied
            let persisted = MotionThemeStore(directory: directory)
            let image = try pixels(persisted.image(for: originalID))
            try check(persisted.settings == originalSettings && image == originalImage && !persisted.canRestorePreviousTheme,
                      "\(theme.title): restored theme and asset survive reopen")
        }
    }
}
