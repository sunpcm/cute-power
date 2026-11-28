import CoreGraphics
import Combine
import Foundation
import ImageIO

@main
enum MotionThemeTests {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-theme-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testDefaultsAndSettingsPersistence(in: root)
        try testImagePersistenceAndUpdates(in: root)
        try testPortableExportImport(in: root)
        try testImportValidationAndRollback(in: root)
        try testCorruptLocalStateFallsBack(in: root)
        print("motion-theme-tests: PASS")
    }

    private static func testDefaultsAndSettingsPersistence(in root: URL) throws {
        let directory = root.appendingPathComponent("settings-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        require(store.settings == MotionSettings(), "new store uses exact defaults")
        require(store.image(for: .paw) == nil, "new store has no custom paw")
        require(store.imageName(for: .head) == nil, "new store has no custom head")

        var changed = MotionSettings()
        changed.pawSize = 8
        changed.headSize = 160
        changed.pawDuration = 0.2
        changed.headDuration = 5
        try store.update(changed)
        require(store.settings == changed, "valid settings update immediately")

        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == changed, "settings survive restart")

        var belowMinimum = changed
        belowMinimum.pawSize = 7.999
        expect(.invalidSettings, "paw size below range") {
            try store.update(belowMinimum)
        }
        var aboveMaximum = changed
        aboveMaximum.headSize = 160.001
        expect(.invalidSettings, "head size above range") {
            try store.update(aboveMaximum)
        }
        var nonFinite = changed
        nonFinite.pawDuration = .nan
        expect(.invalidSettings, "non-finite duration") {
            try store.update(nonFinite)
        }

        require(store.settings == changed, "invalid settings leave in-memory state unchanged")
        let afterFailures = MotionThemeStore(directory: directory)
        require(afterFailures.settings == changed, "invalid settings never overwrite disk state")
    }

    private static func testImagePersistenceAndUpdates(in root: URL) throws {
        let directory = root.appendingPathComponent("image-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let sourceDirectory = root.appendingPathComponent("image-sources", isDirectory: true)
        try FileManager.default.createDirectory(at: sourceDirectory, withIntermediateDirectories: true)
        var imageChanges = 0
        let observation = store.objectWillChange.sink { imageChanges += 1 }
        defer { observation.cancel() }

        let transparentURL = sourceDirectory.appendingPathComponent("transparent.png")
        try writeImage(width: 80, height: 40, alpha: true, to: transparentURL, type: "public.png")
        let changesBeforeReplace = imageChanges
        try store.replaceImage(for: .paw, with: transparentURL)
        require(imageChanges > changesBeforeReplace, "image replacement publishes a change")

        let paw = try requireImage(store.image(for: .paw), "transparent PNG is cached")
        require(paw.width == 80 && paw.height == 40, "small PNG keeps its exact ratio")
        require(paw.alphaInfo != .none, "transparent PNG keeps an alpha channel")
        require(store.imageName(for: .paw) == "transparent.png", "source basename is retained")

        let orientedURL = sourceDirectory.appendingPathComponent("oriented.jpg")
        try writeImage(
            width: 80,
            height: 40,
            alpha: false,
            to: orientedURL,
            type: "public.jpeg",
            orientation: 6
        )
        try store.replaceImage(for: .head, with: orientedURL)
        let head = try requireImage(store.image(for: .head), "JPEG is cached")
        require(head.width == 40 && head.height == 80, "EXIF orientation is applied to the JPEG")

        try FileManager.default.removeItem(at: transparentURL)
        try FileManager.default.removeItem(at: orientedURL)

        let imageDirectory = directory.appendingPathComponent("images", isDirectory: true)
        let before = try storedImageContents(in: imageDirectory)
        var updated = MotionSettings()
        updated.pawSize = 32
        updated.headDuration = 3.1
        try store.update(updated)
        let after = try storedImageContents(in: imageDirectory)
        require(before == after, "settings-only updates do not rewrite image files")

        let beforeRestart = try storedImageContents(in: imageDirectory)
        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == updated, "image store settings survive restart")
        let restartedPaw = try requireImage(restarted.image(for: .paw), "PNG survives restart")
        let restartedHead = try requireImage(restarted.image(for: .head), "JPEG survives restart")
        require(restartedPaw.width == 80 && restartedPaw.height == 40, "restart preserves paw ratio")
        require(restartedHead.width == 40 && restartedHead.height == 80, "restart preserves orientation")
        require(restarted.imageName(for: .head) == "oriented.jpg", "display name survives restart")
        let afterRestart = try storedImageContents(in: imageDirectory)
        require(
            afterRestart == beforeRestart,
            "restart validates stored PNG bytes without rewriting them"
        )

        let oversizedURL = sourceDirectory.appendingPathComponent("wide.png")
        try writeImage(width: 8_193, height: 1, alpha: true, to: oversizedURL, type: "public.png")
        expect(.imageTooLarge, "image beyond maximum dimension") {
            try store.replaceImage(for: .paw, with: oversizedURL)
        }
        require(store.imageName(for: .paw) == "transparent.png", "oversized image is rejected before commit")

        let damagedURL = sourceDirectory.appendingPathComponent("damaged.png")
        var damaged = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        damaged.append(Data(repeating: 0, count: 64))
        try damaged.write(to: damagedURL)
        expect(.unsupportedImage, "damaged PNG content") {
            try store.replaceImage(for: .head, with: damagedURL)
        }
        require(store.imageName(for: .head) == "oriented.jpg", "damaged image leaves old image intact")

        let animatedURL = sourceDirectory.appendingPathComponent("animated.gif")
        try writeAnimatedGIF(to: animatedURL)
        expect(.unsupportedImage, "animated image format") {
            try store.replaceImage(for: .paw, with: animatedURL)
        }

        let changesBeforeRestore = imageChanges
        try store.restoreImage(for: .paw)
        require(imageChanges > changesBeforeRestore, "image restore publishes a change")
        require(store.image(for: .paw) == nil, "restore removes the custom image")
        require(MotionThemeStore(directory: directory).image(for: .paw) == nil,
                "restore is durable")
    }

    private static func testPortableExportImport(in root: URL) throws {
        let sourceDirectory = root.appendingPathComponent("portable-source", isDirectory: true)
        let store = MotionThemeStore(directory: sourceDirectory)
        var settings = MotionSettings()
        settings.pawSize = 41
        settings.headSize = 144
        settings.pawDuration = 1.25
        settings.headDuration = 4.5
        try store.update(settings)

        let imageURL = root.appendingPathComponent("portable-paw.png")
        try writeImage(width: 120, height: 60, alpha: true, to: imageURL, type: "public.png")
        try store.replaceImage(for: .paw, with: imageURL)
        try FileManager.default.removeItem(at: imageURL)

        let storedDirectory = sourceDirectory.appendingPathComponent("images", isDirectory: true)
        let storedPNG = try storedImageContents(in: storedDirectory).values.first
        let storedPNGBytes = try requireValue(storedPNG, "stored PNG data")

        let exported = root.appendingPathComponent("portable.cutepower")
        try store.exportTheme(to: exported)
        let packageData = try Data(contentsOf: exported)
        let packageText = String(decoding: packageData, as: UTF8.self)
        require(!packageText.contains(root.path), "export contains no absolute source path")
        require(packageText.contains("portable-paw.png"), "export retains a display basename")
        let packageJSON = try requireValue(
            JSONSerialization.jsonObject(with: packageData) as? [String: Any],
            "parse exported theme"
        )
        let exportedImages = try requireValue(
            packageJSON["images"] as? [[String: Any]],
            "read exported images"
        )
        let exportedBase64 = try requireValue(
            exportedImages.first?["data"] as? String,
            "read exported image data"
        )
        require(
            Data(base64Encoded: exportedBase64) == storedPNGBytes,
            "export reuses canonical PNG bytes without another encode"
        )

        let moved = root.appendingPathComponent("moved-portable.cutepower")
        try FileManager.default.moveItem(at: exported, to: moved)

        let recipientDirectory = root.appendingPathComponent("portable-recipient", isDirectory: true)
        let recipient = MotionThemeStore(directory: recipientDirectory)
        try recipient.importTheme(from: moved)
        require(recipient.settings == settings, "import restores settings")
        let importedPaw = try requireImage(recipient.image(for: .paw), "import restores bundled image")
        require(importedPaw.width == 120 && importedPaw.height == 60, "import preserves image ratio")
        require(recipient.imageName(for: .paw) == "portable-paw.png", "import preserves display name")

        let restarted = MotionThemeStore(directory: recipientDirectory)
        require(restarted.settings == settings, "imported settings survive restart")
        let restartedPaw = try requireImage(restarted.image(for: .paw), "imported image survives restart")
        require(restartedPaw.width == 120 && restartedPaw.height == 60, "restart preserves imported ratio")

        let invalidDestination = root.appendingPathComponent("portable.zip")
        expect(.invalidDestination, "export extension") {
            try store.exportTheme(to: invalidDestination)
        }
        expect(.invalidDestination, "import extension") {
            try store.importTheme(from: invalidDestination)
        }
    }

    private static func testImportValidationAndRollback(in root: URL) throws {
        let fixtureDirectory = root.appendingPathComponent("import-fixture", isDirectory: true)
        let fixture = MotionThemeStore(directory: fixtureDirectory)
        var fixtureSettings = MotionSettings()
        fixtureSettings.pawSize = 27
        try fixture.update(fixtureSettings)
        let fixtureImage = root.appendingPathComponent("fixture-head.png")
        try writeImage(width: 32, height: 64, alpha: true, to: fixtureImage, type: "public.png")
        try fixture.replaceImage(for: .head, with: fixtureImage)

        let validURL = root.appendingPathComponent("fixture.cutepower")
        try fixture.exportTheme(to: validURL)

        let targetDirectory = root.appendingPathComponent("rollback-target", isDirectory: true)
        let target = MotionThemeStore(directory: targetDirectory)
        var originalSettings = MotionSettings()
        originalSettings.headDuration = 2.9
        try target.update(originalSettings)
        let originalImageURL = root.appendingPathComponent("original-paw.png")
        try writeImage(width: 24, height: 12, alpha: true, to: originalImageURL, type: "public.png")
        try target.replaceImage(for: .paw, with: originalImageURL)

        let damagedURL = root.appendingPathComponent("damaged.cutepower")
        try Data([0x7B, 0x00, 0x01]).write(to: damagedURL)
        expect(.invalidTheme, "damaged theme archive") {
            try target.importTheme(from: damagedURL)
        }
        require(target.settings == originalSettings, "damaged import leaves settings unchanged")
        require(target.imageName(for: .paw) == "original-paw.png",
                "damaged import leaves images unchanged")

        let unknownVersionURL = root.appendingPathComponent("unknown-version.cutepower")
        try mutateJSON(at: validURL, to: unknownVersionURL) { document in
            document["version"] = 99
        }
        expect(.unsupportedVersion, "unknown theme version") {
            try target.importTheme(from: unknownVersionURL)
        }
        require(target.settings == originalSettings, "unknown version leaves old settings")
        require(target.imageName(for: .paw) == "original-paw.png", "unknown version leaves old image")

        let invalidSettingsURL = root.appendingPathComponent("invalid-settings.cutepower")
        try mutateJSON(at: validURL, to: invalidSettingsURL) { document in
            var settings = document["settings"] as? [String: Any] ?? [:]
            settings["pawSize"] = 1
            document["settings"] = settings
        }
        expect(.invalidSettings, "out-of-range imported settings") {
            try target.importTheme(from: invalidSettingsURL)
        }
        require(target.settings == originalSettings, "invalid imported settings preserve old state")

        let imageDirectory = targetDirectory.appendingPathComponent("images", isDirectory: true)
        let filesBeforeFailedCommit = try storedImageContents(in: imageDirectory)
        let stateURL = targetDirectory.appendingPathComponent("state.json")
        try FileManager.default.removeItem(at: stateURL)
        try FileManager.default.createDirectory(at: stateURL, withIntermediateDirectories: false)
        expect(.writeFailed, "failed manifest commit rolls back imported image files") {
            try target.importTheme(from: validURL)
        }
        let filesAfterFailedCommit = try storedImageContents(in: imageDirectory)
        require(filesAfterFailedCommit == filesBeforeFailedCommit,
                "failed import commit removes newly written image files")
        require(target.settings == originalSettings, "failed import commit preserves in-memory settings")
        require(target.imageName(for: .paw) == "original-paw.png",
                "failed import commit preserves in-memory image")
    }

    private static func testCorruptLocalStateFallsBack(in root: URL) throws {
        let directory = root.appendingPathComponent("corrupt-local", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        var settings = MotionSettings()
        settings.pawSize = 37
        try store.update(settings)
        let source = root.appendingPathComponent("local.png")
        try writeImage(width: 48, height: 24, alpha: true, to: source, type: "public.png")
        try store.replaceImage(for: .paw, with: source)

        try Data("{bad json".utf8).write(
            to: directory.appendingPathComponent("state.json"),
            options: .atomic
        )
        let restarted = MotionThemeStore(directory: directory)
        require(restarted.settings == MotionSettings(), "corrupt local state falls back to defaults")
        require(restarted.image(for: .paw) == nil, "corrupt local state does not expose an image")
    }

    private static func writeImage(
        width: Int,
        height: Int,
        alpha: Bool,
        to url: URL,
        type: String,
        orientation: Int = 1
    ) throws {
        let bytesPerPixel = 4
        var pixels = [UInt8](repeating: 0, count: width * height * bytesPerPixel)
        let centerX = width / 3
        let centerY = height / 3
        let endX = max(centerX + 1, width * 2 / 3)
        let endY = max(centerY + 1, height * 2 / 3)
        for y in centerY..<endY {
            for x in centerX..<endX {
                let index = (y * width + x) * bytesPerPixel
                pixels[index] = 230
                pixels[index + 1] = 120
                pixels[index + 2] = 40
                pixels[index + 3] = alpha ? 180 : 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let provider = try requireValue(
            CGDataProvider(data: Data(pixels) as CFData),
            "create image data provider"
        )
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.union(
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        )
        let image = try requireValue(
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * bytesPerPixel,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            ),
            "create source image"
        )
        let destination = try requireValue(
            CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil),
            "create image destination"
        )
        let properties = [kCGImagePropertyOrientation: orientation] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        require(CGImageDestinationFinalize(destination), "write test image")
    }

    private static func writeAnimatedGIF(to url: URL) throws {
        let imageURL = url.deletingLastPathComponent().appendingPathComponent("gif-frame.png")
        try writeImage(width: 8, height: 8, alpha: false, to: imageURL, type: "public.png")
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                "com.compuserve.gif" as CFString,
                2,
                nil
              ) else {
            throw TestFailure("create animated GIF")
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationAddImage(destination, image, nil)
        require(CGImageDestinationFinalize(destination), "write animated GIF")
    }

    private static func mutateJSON(
        at sourceURL: URL,
        to destinationURL: URL,
        mutation: (inout [String: Any]) -> Void
    ) throws {
        let data = try Data(contentsOf: sourceURL)
        var document = try requireValue(
            JSONSerialization.jsonObject(with: data) as? [String: Any],
            "parse JSON fixture"
        )
        mutation(&document)
        let output = try JSONSerialization.data(withJSONObject: document, options: [.sortedKeys])
        try output.write(to: destinationURL, options: .atomic)
    }

    private static func storedImageContents(in directory: URL) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        var contents: [String: Data] = [:]
        for name in names {
            contents[name] = try Data(contentsOf: directory.appendingPathComponent(name))
        }
        return contents
    }

    private static func expect(
        _ expected: MotionThemeError,
        _ label: String,
        operation: () throws -> Void
    ) {
        do {
            try operation()
            fail("\(label): expected \(expected), but operation succeeded")
        } catch let actual as MotionThemeError {
            require(
                actual.errorDescription == expected.errorDescription,
                "\(label): expected \(expected), got \(actual)"
            )
        } catch {
            fail("\(label): unexpected error \(error)")
        }
    }

    private static func requireImage(_ image: CGImage?, _ message: String) throws -> CGImage {
        try requireValue(image, message)
    }

    private static func requireValue<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else {
            throw TestFailure(message)
        }
        return value
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fail(message)
        }
    }

    private static func fail(_ message: String) -> Never {
        fputs("motion-theme-tests: FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private struct TestFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
