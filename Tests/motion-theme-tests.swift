import CoreGraphics
import Combine
import Foundation
import ImageIO

@main
enum MotionThemeTests {
    private struct ThemeImagePayload {
        let name: String
        let data: Data
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-theme-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testLayerSettingsAndCompatibility(in: root)
        try testDefaultsAndSettingsPersistence(in: root)
        try testImagePersistenceAndUpdates(in: root)
        try testMultiLayerImagesAndCleanup(in: root)
        try testPortableExportImport(in: root)
        try testVersionOneMigration(in: root)
        try testImportValidationAndRollback(in: root)
        try testCorruptLocalStateFallsBack(in: root)
        print("motion-theme-tests: PASS")
    }

    private static func testLayerSettingsAndCompatibility(in root: URL) throws {
        var settings = MotionSettings()
        let pawID = try requireValue(settings.layers(for: .paw).first?.id, "default paw layer")
        let headID = try requireValue(settings.layers(for: .head).first?.id, "default head layer")
        require(pawID != headID, "default layer IDs are unique across the theme")
        require(
            settings.layers(for: .head).first?.path == .stationary,
            "default head relies on the peek effect without a second translation"
        )
        require(
            MotionPoint.coordinateRange == -160.0...160.0,
            "coordinate range belongs to MotionPoint"
        )
        require(
            MotionLayer.delayRange == 0.0...2.0,
            "delay range belongs to MotionLayer"
        )
        require(
            MotionSettings().layers(for: .paw).first?.id == pawID,
            "fresh default settings keep a reproducible paw layer ID"
        )

        settings.pawSize = 33
        settings.headDuration = 3.2
        require(settings.layers(for: .paw).first?.size == 33, "legacy paw size maps to first layer")
        require(
            settings.layers(for: .head).first?.duration == 3.2,
            "legacy head duration maps to first layer"
        )
        require(settings.layers(for: .paw).first?.id == pawID, "legacy alias preserves layer ID")

        var pawLayers = settings.layers(for: .paw)
        pawLayers[0].delay = 1.25
        let second = MotionLayer(
            size: 42,
            duration: 1.4,
            delay: 2,
            path: .arc,
            effect: .pop
        )
        pawLayers.append(second)
        settings.setLayers(pawLayers, for: .paw)
        require(settings.sceneDuration(for: .paw) == 3.4, "scene duration includes delay")
        _ = try settings.validated()

        let midpoint = MotionPath(
            start: MotionPoint(x: 0, y: 0),
            control: MotionPoint(x: 100, y: 200),
            end: MotionPoint(x: 200, y: 0)
        ).offset(at: 0.5)
        require(midpoint == MotionPoint(x: 100, y: 100), "quadratic path samples midpoint")
        require(
            MotionPath.arc.offset(at: .nan) == MotionPath.arc.start,
            "non-finite progress uses the path start"
        )

        var empty = settings
        empty.setLayers([], for: .head)
        expect(.invalidSettings, "last layer cannot be removed") {
            _ = try empty.validated()
        }

        var duplicateIDs = settings
        var headLayers = duplicateIDs.layers(for: .head)
        headLayers.append(
            MotionLayer(
                id: pawLayers[0].id,
                size: 96,
                duration: 2,
                delay: 0,
                path: .rise,
                effect: .fade
            )
        )
        duplicateIDs.setLayers(headLayers, for: .head)
        expect(.invalidSettings, "layer IDs are unique across both groups") {
            _ = try duplicateIDs.validated()
        }

        var tooManyLayers = settings
        tooManyLayers.setLayers(
            (0...MotionSettings.maximumLayers).map { _ in
                MotionLayer(part: .head)
            },
            for: .head
        )
        expect(.invalidSettings, "layer count is capped") {
            _ = try tooManyLayers.validated()
        }

        var invalidDelay = settings
        var invalidDelayLayers = invalidDelay.layers(for: .paw)
        invalidDelayLayers[0].delay = 2.01
        invalidDelay.setLayers(invalidDelayLayers, for: .paw)
        expect(.invalidSettings, "delay is bounded") {
            _ = try invalidDelay.validated()
        }

        var invalidCoordinate = settings
        var invalidPathLayers = invalidCoordinate.layers(for: .paw)
        invalidPathLayers[1].path.control.x = 161
        invalidCoordinate.setLayers(invalidPathLayers, for: .paw)
        expect(.invalidSettings, "path coordinates are bounded") {
            _ = try invalidCoordinate.validated()
        }

        let firstRandom = MotionLayer(part: .paw)
        let secondRandom = MotionLayer(part: .paw)
        require(firstRandom.id != secondRandom.id, "new part layers receive independent IDs")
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

    private static func testMultiLayerImagesAndCleanup(in root: URL) throws {
        let directory = root.appendingPathComponent("multi-layer-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let importedDirectory = root.appendingPathComponent("multi-imported", isDirectory: true)
        let recipient = MotionThemeStore(directory: importedDirectory)
        let recipientDefaultIDs = Set(
            MotionPart.allCases.flatMap { recipient.settings.layers(for: $0).map(\.id) }
        )

        let sourceIDs = (0..<4).map { _ in UUID() }
        require(Set(sourceIDs).count == 4, "source layers use four unique IDs")
        require(
            recipientDefaultIDs.isDisjoint(with: Set(sourceIDs)),
            "source layer IDs differ completely from recipient defaults"
        )

        let pawFirst = MotionLayer(
            id: sourceIDs[0],
            size: 24,
            duration: 0.7,
            delay: 0,
            path: .stationary,
            effect: .classic
        )
        let pawSecond = MotionLayer(
            id: sourceIDs[1],
            size: 38,
            duration: 1.1,
            delay: 0.45,
            path: .arc,
            effect: .pop
        )
        let headFirst = MotionLayer(
            id: sourceIDs[2],
            size: 80,
            duration: 1.2,
            delay: 0,
            path: .stationary,
            effect: .classic
        )
        let headSecond = MotionLayer(
            id: sourceIDs[3],
            size: 120,
            duration: 1.6,
            delay: 0.8,
            path: .arc,
            effect: .fade
        )
        let settings = MotionSettings(
            layers: [
                .paw: [pawFirst, pawSecond],
                .head: [headFirst, headSecond],
            ]
        )
        try store.update(settings)

        let imageFixtures: [(URL, Int, Int, (UInt8, UInt8, UInt8))] = [
            (root.appendingPathComponent("multi-paw-first.png"), 24, 12, (231, 81, 41)),
            (root.appendingPathComponent("multi-paw-second.png"), 36, 18, (42, 151, 211)),
            (root.appendingPathComponent("multi-head-first.png"), 48, 30, (73, 191, 93)),
            (root.appendingPathComponent("multi-head-second.png"), 64, 40, (181, 65, 211)),
        ]
        for (index, fixture) in imageFixtures.enumerated() {
            try writeImage(
                width: fixture.1,
                height: fixture.2,
                alpha: true,
                to: fixture.0,
                type: "public.png",
                color: fixture.3
            )
            try store.replaceImage(for: sourceIDs[index], with: fixture.0)
        }

        require(store.imageName(for: pawSecond.id) == "multi-paw-second.png",
                "non-first layer image replacement is keyed by layer ID")
        let nonFirstImage = try requireImage(
            store.image(for: pawSecond.id),
            "non-first layer image is cached"
        )
        require(nonFirstImage.width == 36 && nonFirstImage.height == 18,
                "non-first layer image keeps its dimensions")

        let exported = root.appendingPathComponent("multi.cutepower")
        try store.exportTheme(to: exported)
        let sourceImages = try themeImagePayloads(at: exported)
        require(sourceImages.count == 4, "source export contains four distinct layer images")

        let imported = MotionThemeStore(directory: importedDirectory)
        try imported.importTheme(from: exported)
        require(imported.settings == settings, "all layer geometry round-trips")
        for (index, fixture) in imageFixtures.enumerated() {
            require(
                imported.imageName(for: sourceIDs[index]) == fixture.0.lastPathComponent,
                "import exposes image name for layer \(index + 1)"
            )
            let image = try requireImage(
                imported.image(for: sourceIDs[index]),
                "import exposes image for layer \(index + 1)"
            )
            require(
                image.width == fixture.1 && image.height == fixture.2,
                "import preserves pixel dimensions for layer \(index + 1)"
            )
        }

        let recipientImagesDirectory = importedDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let sentinelURL = recipientImagesDirectory.appendingPathComponent(
            "unlisted-sentinel.txt"
        )
        let sentinelDirectory = recipientImagesDirectory.appendingPathComponent(
            "another-instance",
            isDirectory: true
        )
        try Data("keep me".utf8).write(to: sentinelURL, options: .atomic)
        try FileManager.default.createDirectory(
            at: sentinelDirectory,
            withIntermediateDirectories: false
        )

        let restarted = MotionThemeStore(directory: importedDirectory)
        require(restarted.settings == settings, "all imported layers survive restart")
        require(
            FileManager.default.fileExists(atPath: sentinelURL.path),
            "store startup does not delete unlisted image files"
        )
        require(
            FileManager.default.fileExists(atPath: sentinelDirectory.path),
            "store startup does not delete unrelated image subdirectories"
        )
        try FileManager.default.removeItem(at: sentinelURL)
        try FileManager.default.removeItem(at: sentinelDirectory)
        let stateURL = importedDirectory.appendingPathComponent("state.json")
        let stateDocument = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))
                as? [String: Any],
            "read restarted recipient state"
        )
        let stateImages = try requireValue(
            stateDocument["images"] as? [[String: Any]],
            "read restarted recipient images"
        )
        require(stateImages.count == 4, "restarted recipient state references all four images")

        let restartedExport = root.appendingPathComponent("multi-restarted.cutepower")
        try restarted.exportTheme(to: restartedExport)
        let restartedImages = try themeImagePayloads(at: restartedExport)
        require(restartedImages.count == 4, "restarted recipient re-exports four images")
        for layerID in sourceIDs {
            let source = try requireValue(sourceImages[layerID], "source image payload")
            let destination = try requireValue(restartedImages[layerID], "restarted image payload")
            require(destination.name == source.name, "restart preserves image name by layer ID")
            require(destination.data == source.data, "restart preserves exact PNG pixels by layer ID")
        }

        var pruned = restarted.settings
        var prunedLayers = pruned.layers(for: .paw)
        prunedLayers.removeAll { $0.id == pawSecond.id }
        pruned.setLayers(prunedLayers, for: .paw)
        try restarted.update(pruned)
        require(restarted.image(for: pawSecond.id) == nil,
                "removed layer image is evicted from memory")
        require(restarted.imageName(for: pawSecond.id) == nil,
                "removed layer image name is evicted")
        let storedDirectory = importedDirectory.appendingPathComponent("images", isDirectory: true)
        let storedAfterPrune = try storedImageContents(in: storedDirectory)
        require(storedAfterPrune.count == 3,
                "removed layer image file is deleted")

        let prunedRestart = MotionThemeStore(directory: importedDirectory)
        require(prunedRestart.settings.layers(for: .paw).map(\.id) == prunedLayers.map(\.id),
                "pruned layer list survives restart")
        require(prunedRestart.imageName(for: headSecond.id) == "multi-head-second.png",
                "retained later head image survives pruning and restart")

        var invalid = prunedRestart.settings
        invalid.setLayers([], for: .head)
        expect(.invalidSettings, "store rejects removal of final head layer") {
            try prunedRestart.update(invalid)
        }
        require(prunedRestart.settings == pruned, "failed layer deletion leaves settings intact")
        require(prunedRestart.imageName(for: headFirst.id) == "multi-head-first.png",
                "failed layer deletion leaves images intact")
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

    private static func testVersionOneMigration(in root: URL) throws {
        let directory = root.appendingPathComponent("legacy-state", isDirectory: true)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        try FileManager.default.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true
        )
        let legacyPawURL = imagesDirectory.appendingPathComponent("paw-legacy.png")
        try writeImage(width: 120, height: 60, alpha: true, to: legacyPawURL, type: "public.png")

        let legacySettings: [String: Any] = [
            "pawSize": 31,
            "headSize": 128,
            "pawDuration": 1.2,
            "headDuration": 3.8,
        ]
        let legacyState: [String: Any] = [
            "format": "cute-power-motion-theme-state",
            "version": 1,
            "settings": legacySettings,
            "images": [
                [
                    "part": "paw",
                    "fileName": "paw-legacy.png",
                    "displayName": "legacy-paw.png",
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacyState, options: [.sortedKeys])
            .write(to: directory.appendingPathComponent("state.json"), options: .atomic)

        let migrated = MotionThemeStore(directory: directory)
        require(migrated.settings.pawSize == 31, "v1 paw size maps to first paw layer")
        require(migrated.settings.headDuration == 3.8, "v1 head duration maps to first head layer")
        require(migrated.settings.layers(for: .paw).count == 1,
                "v1 paw migrates to one layer")
        require(
            migrated.settings.layers(for: .head).first?.path == .stationary,
            "v1 head migration preserves the fixed peek area"
        )
        require(migrated.imageName(for: .paw) == "legacy-paw.png",
                "v1 custom image keeps its display name")
        let migratedImage = try requireImage(
            migrated.image(for: .paw),
            "v1 custom image is loaded"
        )
        require(migratedImage.width == 120 && migratedImage.height == 60,
                "v1 custom image keeps its dimensions")

        let expectedLegacyIDs = MotionSettings(
            pawSize: 31,
            headSize: 128,
            pawDuration: 1.2,
            headDuration: 3.8
        )
        require(
            migrated.settings.layers(for: .paw).first?.id
                == expectedLegacyIDs.layers(for: .paw).first?.id,
            "v1 mapping uses a reproducible layer ID"
        )

        let migratedTheme = root.appendingPathComponent("migrated-v2.cutepower")
        try migrated.exportTheme(to: migratedTheme)
        let migratedDocument = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: migratedTheme))
                as? [String: Any],
            "read migrated v2 theme"
        )
        require(migratedDocument["version"] as? Int == 2, "migrated export is v2")
        let migratedSettings = try requireValue(
            migratedDocument["settings"] as? [String: Any],
            "migrated v2 settings"
        )
        let migratedLayers = try requireValue(
            migratedSettings["layers"] as? [String: Any],
            "migrated v2 layers"
        )
        require(migratedLayers["paw"] is [[String: Any]], "v2 stores layers by part")
        let migratedImages = try requireValue(
            migratedDocument["images"] as? [[String: Any]],
            "migrated v2 images"
        )
        require(migratedImages.first?["layerID"] as? String != nil,
                "v2 images are keyed by layer ID")

        let legacyThemeURL = root.appendingPathComponent("legacy.cutepower")
        let legacyHeadData = try Data(contentsOf: legacyPawURL)
        let legacyTheme: [String: Any] = [
            "format": "cute-power-motion-theme",
            "version": 1,
            "settings": legacySettings,
            "images": [
                [
                    "part": "head",
                    "name": "legacy-head.png",
                    "data": legacyHeadData.base64EncodedString(),
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: legacyTheme, options: [.sortedKeys])
            .write(to: legacyThemeURL, options: .atomic)

        let recipientDirectory = root.appendingPathComponent("legacy-imported", isDirectory: true)
        let recipient = MotionThemeStore(directory: recipientDirectory)
        try recipient.importTheme(from: legacyThemeURL)
        require(recipient.settings.headSize == 128, "v1 theme settings migrate")
        require(recipient.imageName(for: .head) == "legacy-head.png",
                "v1 theme image migrates to head first layer")
        let importedHead = try requireImage(
            recipient.image(for: .head),
            "v1 theme image is restored"
        )
        require(importedHead.width == 120 && importedHead.height == 60,
                "v1 theme image keeps its dimensions")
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

        let orphanImageURL = root.appendingPathComponent("orphan-image.cutepower")
        try mutateJSON(at: validURL, to: orphanImageURL) { document in
            var images = document["images"] as? [[String: Any]] ?? []
            images[0]["layerID"] = UUID().uuidString.lowercased()
            document["images"] = images
        }
        expect(.invalidTheme, "orphan layer image is rejected") {
            try target.importTheme(from: orphanImageURL)
        }
        require(target.settings == originalSettings, "orphan image leaves settings intact")
        require(target.imageName(for: .paw) == "original-paw.png",
                "orphan image leaves old image intact")

        let invalidSettingsURL = root.appendingPathComponent("invalid-settings.cutepower")
        try mutateJSON(at: validURL, to: invalidSettingsURL) { document in
            var settings = document["settings"] as? [String: Any] ?? [:]
            var layers = settings["layers"] as? [String: Any] ?? [:]
            var pawLayers = layers["paw"] as? [[String: Any]] ?? []
            pawLayers[0]["size"] = 1
            layers["paw"] = pawLayers
            settings["layers"] = layers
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
        orientation: Int = 1,
        color: (UInt8, UInt8, UInt8) = (230, 120, 40)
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
                pixels[index] = color.0
                pixels[index + 1] = color.1
                pixels[index + 2] = color.2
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

    private static func themeImagePayloads(at url: URL) throws -> [UUID: ThemeImagePayload] {
        let document = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: url))
                as? [String: Any],
            "parse theme image payloads"
        )
        let images = try requireValue(
            document["images"] as? [[String: Any]],
            "read theme image payload list"
        )
        var payloads: [UUID: ThemeImagePayload] = [:]
        for image in images {
            let idString = try requireValue(
                image["layerID"] as? String,
                "read layer ID from theme image"
            )
            let layerID = try requireValue(
                UUID(uuidString: idString),
                "parse layer ID from theme image"
            )
            let name = try requireValue(
                image["name"] as? String,
                "read name from theme image"
            )
            let base64 = try requireValue(
                image["data"] as? String,
                "read data from theme image"
            )
            let data = try requireValue(
                Data(base64Encoded: base64),
                "decode theme image data"
            )
            payloads[layerID] = ThemeImagePayload(name: name, data: data)
        }
        return payloads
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
