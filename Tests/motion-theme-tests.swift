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

    private struct ThemeFixture {
        let url: URL
        let settings: MotionSettings
        let layerIDs: [UUID]
        let imageNames: [String]
        let imageSizes: [(width: Int, height: Int)]
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-theme-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try testLayerSettingsAndCompatibility(in: root)
        try testLayerExtensionCompatibilityAndValidation(in: root)
        try testCurveThemeCompatibilityAndAtomicRejection(in: root)
        try testDefaultsAndSettingsPersistence(in: root)
        try testImagePersistenceAndUpdates(in: root)
        try testMultiLayerImagesAndCleanup(in: root)
        try testPortableExportImport(in: root)
        try testPreviousThemeBackupAndRestore(in: root)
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

    private static func testLayerExtensionCompatibilityAndValidation(in root: URL) throws {
        let defaults = MotionSettings()
        for part in MotionPart.allCases {
            for layer in defaults.layers(for: part) + [MotionLayer(part: part)] {
                require(layer.appearanceProbability == 1, "default probability")
                require(layer.fadeInFraction == 0.22 && layer.fadeOutFraction == 0.32,
                        "default fade fractions")
            }
        }

        let fixture = try makeThemeFixture(named: "extension-v2", in: root, pawSize: 25)
        let directory = root.appendingPathComponent("extension-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        try store.importTheme(from: fixture.url)
        try requireTheme(store, matches: fixture, "extended v2")
        let oldURL = root.appendingPathComponent("legacy-v2.cutepower")
        let keys = ["appearanceProbability", "fadeInFraction", "fadeOutFraction"]
        func stripExtensions(_ document: inout [String: Any]) {
            var settings = document["settings"] as! [String: Any]
            var groups = settings["layers"] as! [String: [[String: Any]]]
            for part in MotionPart.allCases {
                for index in groups[part.rawValue]!.indices {
                    for key in keys { groups[part.rawValue]![index].removeValue(forKey: key) }
                }
            }
            settings["layers"] = groups
            document["settings"] = settings
        }
        try mutateJSON(at: fixture.url, to: oldURL, mutation: stripExtensions)
        try store.importTheme(from: oldURL)
        var legacyExpected = fixture.settings
        for part in MotionPart.allCases {
            var layers = legacyExpected.layers(for: part)
            for index in layers.indices {
                layers[index].appearanceProbability = 1
                layers[index].fadeInFraction = 0.22
                layers[index].fadeOutFraction = 0.32
                require(store.imageName(for: layers[index].id) != nil, "legacy v2 retains images")
            }
            legacyExpected.setLayers(layers, for: part)
        }
        require(store.settings == legacyExpected, "missing v2 fields default independently")
        let stateURL = directory.appendingPathComponent("state.json")
        let originalManifest = try Data(contentsOf: stateURL)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)
        let originalImages = try storedImageContents(in: imagesDirectory)

        let invalidCases: [(String, Any, MotionThemeError)] = [
            ("appearanceProbability", -0.001, .invalidSettings),
            ("appearanceProbability", 1.001, .invalidSettings),
            ("fadeInFraction", -0.001, .invalidSettings),
            ("fadeOutFraction", 1.001, .invalidSettings),
            ("fadeInFraction", 0.99, .invalidSettings),
            ("fadeOutFraction", "0.3", .invalidTheme),
            ("appearanceProbability", NSNull(), .invalidTheme),
        ]
        for (index, item) in invalidCases.enumerated() {
            let badURL = root.appendingPathComponent("bad-extension-\(index).cutepower")
            try mutateJSON(at: oldURL, to: badURL) { document in
                var settings = document["settings"] as! [String: Any]
                var groups = settings["layers"] as! [String: [[String: Any]]]
                groups["paw"]![0][item.0] = item.1
                settings["layers"] = groups
                document["settings"] = settings
            }
            expect(item.2, "invalid extension \(index)") { try store.importTheme(from: badURL) }
            require(store.settings == legacyExpected, "invalid import preserves settings")
            let manifest = try Data(contentsOf: stateURL)
            let images = try storedImageContents(in: imagesDirectory)
            require(manifest == originalManifest && images == originalImages,
                    "invalid import preserves both snapshots and image files")
        }

        let restarted = MotionThemeStore(directory: directory)
        try restarted.restorePreviousTheme()
        try requireTheme(restarted, matches: fixture, "restored extended v2")
        let reopened = MotionThemeStore(directory: directory)
        try requireTheme(reopened, matches: fixture, "persisted restored extension")
        try reopened.importTheme(from: oldURL)
        try mutateJSON(at: stateURL, to: stateURL) { document in
            stripExtensions(&document)
            var previous = document["previousTheme"] as! [String: Any]
            stripExtensions(&previous)
            document["previousTheme"] = previous
        }
        let legacyRestart = MotionThemeStore(directory: directory)
        require(legacyRestart.settings == legacyExpected, "legacy v2 persisted settings")
        try legacyRestart.restorePreviousTheme()
        require(legacyRestart.settings == legacyExpected, "legacy v2 previous snapshot defaults")
        for id in fixture.layerIDs {
            require(legacyRestart.imageName(for: id) != nil, "legacy snapshot retains layer image")
        }

        var boundary = defaults
        var paw = boundary.layers(for: .paw)
        paw[0].appearanceProbability = 0
        paw[0].fadeInFraction = 1
        paw[0].fadeOutFraction = 0
        boundary.setLayers(paw, for: .paw)
        _ = try boundary.validated()
        paw[0].fadeInFraction = 0.5
        paw[0].fadeOutFraction = 0.5.nextUp.nextUp
        boundary.setLayers(paw, for: .paw)
        _ = try boundary.validated()
        paw[0].fadeOutFraction = 0.500001
        boundary.setLayers(paw, for: .paw)
        expect(.invalidSettings, "combined fade exceeds tolerance") { _ = try boundary.validated() }
        for key in [\MotionLayer.appearanceProbability, \MotionLayer.fadeInFraction,
                    \MotionLayer.fadeOutFraction] {
            for invalid in [Double.nan, .infinity, -.infinity] {
                paw = defaults.layers(for: .paw)
                paw[0][keyPath: key] = invalid
                boundary.setLayers(paw, for: .paw)
                expect(.invalidSettings, "non-finite extension") { _ = try boundary.validated() }
            }
        }
    }

    private static func testCurveThemeCompatibilityAndAtomicRejection(in root: URL) throws {
        let legacy = try makeThemeFixture(named: "curves-legacy", in: root, pawSize: 25)
        let incoming = try makeThemeFixture(named: "curves-incoming", in: root, pawSize: 31)
        let directory = root.appendingPathComponent("curves-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let keys = ["opacityKeyframes", "scaleKeyframes", "positionEasing"]

        func version(at url: URL) throws -> Int {
            let document = try requireValue(
                JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
                "read exported theme document"
            )
            return try requireValue(document["version"] as? Int, "exported theme version")
        }

        func mutateLayers(_ document: inout [String: Any],
                          _ change: (inout [String: [[String: Any]]]) -> Void) {
            var settings = document["settings"] as! [String: Any]
            var groups = settings["layers"] as! [String: [[String: Any]]]
            change(&groups)
            settings["layers"] = groups
            document["settings"] = settings
        }

        func points(_ values: [(Double, Double)]) -> [MotionKeyframe] {
            values.map { MotionKeyframe(time: $0.0, value: $0.1) }
        }
        func jsonPoints(_ values: [(Double, Double)]) -> [[String: Double]] {
            values.map { ["time": $0.0, "value": $0.1] }
        }

        let opacity = points([(0, 0), (0.2, 0.8), (0.65, 0.35), (1, 1)])
        let scale = points([(0, 2), (0.35, 0), (0.8, 1.6), (1, 0.4)])
        let plainVersion = try version(at: legacy.url)
        require(plainVersion == 2, "a theme without curve overrides still exports as v2")
        let missingURL = root.appendingPathComponent("curve-keys-absent.cutepower")
        try mutateJSON(at: legacy.url, to: missingURL) { document in
            mutateLayers(&document) { groups in
                for part in MotionPart.allCases {
                    for index in groups[part.rawValue]!.indices {
                        for key in keys { groups[part.rawValue]![index].removeValue(forKey: key) }
                    }
                }
            }
        }
        try store.importTheme(from: missingURL)
        try requireTheme(store, matches: legacy, "legacy v2 missing curve keys")
        for part in MotionPart.allCases {
            for layer in store.settings.layers(for: part) + [MotionLayer(part: part)] {
                require(layer.opacityKeyframes == nil && layer.scaleKeyframes == nil
                        && layer.positionEasing == .linear, "missing fields preserve legacy behavior")
            }
        }

        // Exercise each feature independently: no extra channel is required to trigger v3.
        let exportURL = root.appendingPathComponent("curves-roundtrip.cutepower")
        for feature in 0..<3 {
            var settings = legacy.settings
            var layers = settings.layers(for: .paw)
            switch feature {
            case 0: layers[0].opacityKeyframes = opacity
            case 1: layers[0].scaleKeyframes = scale
            default: layers[0].positionEasing = .easeOut
            }
            settings.setLayers(layers, for: .paw)
            try store.update(settings)
            try store.exportTheme(to: exportURL)
            let exported = try version(at: exportURL)
            require(exported == 3, "each custom channel independently requires v3: \(feature)")
            let restarted = MotionThemeStore(directory: directory)
            require(restarted.settings == settings, "individual channel survives restart")
        }
        try store.update(legacy.settings)
        try store.exportTheme(to: exportURL)
        let clearedVersion = try version(at: exportURL)
        require(clearedVersion == 2, "disabling all overrides restores ordinary v2 export")

        // Hand-authored v3, not just a round trip through the same encoder.
        let v3URL = root.appendingPathComponent("curves-handwritten-v3.cutepower")
        try mutateJSON(at: incoming.url, to: v3URL) { document in
            document["version"] = 3
            mutateLayers(&document) { groups in
                groups["paw"]![0]["opacityKeyframes"] = jsonPoints([(0, 0), (0.2, 0.8), (0.65, 0.35), (1, 1)])
                groups["paw"]![0]["positionEasing"] = "easeIn"
                groups["paw"]![1]["scaleKeyframes"] = jsonPoints([(0, 2), (0.35, 0), (0.8, 1.6), (1, 0.4)])
                groups["paw"]![1]["positionEasing"] = "easeOut"
                groups["head"]![0]["opacityKeyframes"] = groups["paw"]![0]["opacityKeyframes"]
                groups["head"]![0]["scaleKeyframes"] = groups["paw"]![1]["scaleKeyframes"]
                groups["head"]![0]["positionEasing"] = "easeInOut"
            }
        }
        var expected = incoming.settings
        var paws = expected.layers(for: .paw)
        paws[0].opacityKeyframes = opacity
        paws[0].positionEasing = .easeIn
        paws[1].scaleKeyframes = scale
        paws[1].positionEasing = .easeOut
        expected.setLayers(paws, for: .paw)
        var heads = expected.layers(for: .head)
        heads[0].opacityKeyframes = opacity
        heads[0].scaleKeyframes = scale
        heads[0].positionEasing = .easeInOut
        expected.setLayers(heads, for: .head)
        let custom = ThemeFixture(url: v3URL, settings: expected, layerIDs: incoming.layerIDs,
                                  imageNames: incoming.imageNames, imageSizes: incoming.imageSizes)
        try store.importTheme(from: v3URL)
        try requireTheme(store, matches: custom, "hand-authored v3")
        try store.exportTheme(to: exportURL)
        let v3Version = try version(at: exportURL)
        require(v3Version == 3, "combined custom channels export v3")
        let copy = MotionThemeStore(directory: root.appendingPathComponent("curves-copy"))
        try copy.importTheme(from: exportURL)
        try requireTheme(copy, matches: custom, "round trip through v3 exporter")
        let reopened = MotionThemeStore(directory: directory)
        try requireTheme(reopened, matches: custom, "v3 current theme after restart")
        try reopened.restorePreviousTheme()
        try requireTheme(reopened, matches: legacy, "v2 snapshot under v3 current theme")

        // Reverse direction: current v2, previous v3, also with distinct images.
        try reopened.importTheme(from: v3URL)
        try reopened.importTheme(from: missingURL)
        let mixed = MotionThemeStore(directory: directory)
        try requireTheme(mixed, matches: legacy, "v2 current theme under v3 snapshot")
        require(mixed.canRestorePreviousTheme, "v3 snapshot survives restart")
        let stateURL = directory.appendingPathComponent("state.json")
        let imagesURL = directory.appendingPathComponent("images", isDirectory: true)
        let savedManifest = try Data(contentsOf: stateURL)
        let savedImages = try storedImageContents(in: imagesURL)

        func requireUnchanged(_ label: String) throws {
            try requireTheme(mixed, matches: legacy, label)
            require(mixed.canRestorePreviousTheme, "\(label): preserves previous snapshot")
            let manifest = try Data(contentsOf: stateURL)
            let images = try storedImageContents(in: imagesURL)
            require(manifest == savedManifest && images == savedImages,
                    "\(label): no manifest/image writes or cleanup on rejection")
        }

        // Direct settings validation/update additionally covers non-JSON finite requirements.
        for key in [\MotionLayer.opacityKeyframes, \MotionLayer.scaleKeyframes] {
            let maximum = key == \MotionLayer.opacityKeyframes ? 1.0 : 2.0
            let valid = points([(0, 0), (0.2, maximum), (0.7, 0), (1, maximum)])
            var badCurves: [[MotionKeyframe]] = [
                [], Array(valid.prefix(3)), valid + [MotionKeyframe(time: 1, value: 0)],
                points([(0.01, 0), (0.2, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (0.7, 0), (0.99, maximum)]),
                points([(0, 0), (0.7, maximum), (0.2, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (0.2, 0), (1, maximum)]),
                points([(0, 0), (0, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (1, 0), (1, maximum)]),
                points([(0, 0), (-0.01, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum), (1.01, 0), (1, maximum)]),
                points([(0, -0.001), (0.2, maximum), (0.7, 0), (1, maximum)]),
                points([(0, 0), (0.2, maximum + 0.001), (0.7, 0), (1, maximum)]),
            ]
            for invalid in [Double.nan, .infinity, -.infinity] {
                var badTime = valid; badTime[1].time = invalid
                var badValue = valid; badValue[2].value = invalid
                badCurves.append(contentsOf: [badTime, badValue])
            }
            var boundary = legacy.settings
            var group = boundary.layers(for: .head)
            group[1][keyPath: key] = valid
            boundary.setLayers(group, for: .head)
            _ = try boundary.validated()
            for (index, curve) in badCurves.enumerated() {
                var invalid = boundary
                group[1][keyPath: key] = curve
                invalid.setLayers(group, for: .head)
                expect(.invalidSettings, "invalid direct curve \(index)") { _ = try invalid.validated() }
                expect(.invalidSettings, "invalid update curve \(index)") { try mixed.update(invalid) }
                try requireUnchanged("invalid curve update \(index)")
            }
        }

        // Malformed portable payloads must reject atomically, even in a later head layer.
        for (key, maximum) in [("opacityKeyframes", 1.0), ("scaleKeyframes", 2.0)] {
            let valid = jsonPoints([(0, 0), (0.2, maximum), (0.7, 0), (1, maximum)])
            let cases: [Any] = [
                [], Array(valid.prefix(3)), valid + [["time": 1, "value": 0]],
                jsonPoints([(0.01, 0), (0.2, maximum), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (0.7, 0), (0.99, maximum)]),
                jsonPoints([(0, 0), (0.7, maximum), (0.2, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (0.2, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0, maximum), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum), (1, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, -0.001), (0.7, 0), (1, maximum)]),
                jsonPoints([(0, 0), (0.2, maximum + 0.001), (0.7, 0), (1, maximum)]),
                "not an array", [["time": 0], ["time": 0.2, "value": maximum],
                                 ["time": 0.7, "value": 0], ["time": 1, "value": maximum]],
                [["time": 0, "value": 0], ["time": "0.2", "value": maximum],
                 ["time": 0.7, "value": 0], ["time": 1, "value": maximum]]
            ]
            for (index, value) in cases.enumerated() {
                let badURL = root.appendingPathComponent("invalid-curve.cutepower")
                try mutateJSON(at: v3URL, to: badURL) { document in
                    mutateLayers(&document) { $0["head"]![1][key] = value }
                }
                do {
                    try mixed.importTheme(from: badURL)
                    fail("accepted invalid portable \(key) \(index)")
                } catch let error as MotionThemeError {
                    require(error.errorDescription == MotionThemeError.invalidSettings.errorDescription
                            || error.errorDescription == MotionThemeError.invalidTheme.errorDescription,
                            "invalid portable field reports validation/decoding error")
                }
                try requireUnchanged("invalid portable \(key) \(index)")
            }
        }
        for value in ["ease-in", 2, NSNull()] as [Any] {
            let badURL = root.appendingPathComponent("invalid-easing.cutepower")
            try mutateJSON(at: v3URL, to: badURL) { document in
                mutateLayers(&document) { $0["head"]![1]["positionEasing"] = value }
            }
            expect(.invalidTheme, "malformed position easing") { try mixed.importTheme(from: badURL) }
            try requireUnchanged("invalid position easing")
        }

        let final = MotionThemeStore(directory: directory)
        try final.restorePreviousTheme()
        try requireTheme(final, matches: custom, "v3 snapshot restored after all rejections")
        let finalRestart = MotionThemeStore(directory: directory)
        try requireTheme(finalRestart, matches: custom, "restored v3 survives restart")
        require(!finalRestart.canRestorePreviousTheme, "v3 restore remains one-shot")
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

    private static func testPreviousThemeBackupAndRestore(in root: URL) throws {
        let themeA = try makeThemeFixture(named: "backup-a", in: root, pawSize: 21)
        let themeB = try makeThemeFixture(named: "backup-b", in: root, pawSize: 35)
        let themeC = try makeThemeFixture(named: "backup-c", in: root, pawSize: 49)
        let directory = root.appendingPathComponent("previous-theme-store", isDirectory: true)
        let store = MotionThemeStore(directory: directory)
        let imagesDirectory = directory.appendingPathComponent("images", isDirectory: true)

        require(!store.canRestorePreviousTheme, "new store has no previous theme")
        expect(.noPreviousTheme, "restore requires an imported previous theme") {
            try store.restorePreviousTheme()
        }

        try store.importTheme(from: themeA.url)
        require(store.settings == themeA.settings, "first import becomes current")
        require(store.canRestorePreviousTheme,
                "first import retains the complete default theme")
        try store.restorePreviousTheme()
        require(store.settings == MotionSettings(), "first import can restore default settings")
        require(store.image(for: .paw) == nil && store.image(for: .head) == nil,
                "first import can restore the default theme without images")
        require(!store.canRestorePreviousTheme,
                "restoring the first prior theme consumes it")

        try store.importTheme(from: themeA.url)
        try store.importTheme(from: themeB.url)
        require(store.settings == themeB.settings, "second import becomes current")
        require(store.canRestorePreviousTheme, "successful import retains the prior complete theme")
        let imagesAfterSecondImport = try storedImageContents(in: imagesDirectory)
        require(imagesAfterSecondImport.count == 8,
                "current and previous themes retain all eight image files")

        let restartedAfterB = MotionThemeStore(directory: directory)
        require(restartedAfterB.settings == themeB.settings,
                "current imported theme survives restart")
        require(restartedAfterB.canRestorePreviousTheme,
                "previous theme availability survives restart")
        try restartedAfterB.restorePreviousTheme()
        try requireTheme(restartedAfterB, matches: themeA, "restarted previous theme")
        require(!restartedAfterB.canRestorePreviousTheme,
                "restore consumes the previous theme")
        let imagesAfterRestore = try storedImageContents(in: imagesDirectory)
        require(imagesAfterRestore.count == 4,
                "restore removes the displaced current theme images")
        expect(.noPreviousTheme, "previous theme can only be restored once") {
            try restartedAfterB.restorePreviousTheme()
        }
        let restartedAfterRestore = MotionThemeStore(directory: directory)
        try requireTheme(restartedAfterRestore, matches: themeA, "restored theme after restart")
        require(!restartedAfterRestore.canRestorePreviousTheme,
                "consumed backup stays consumed after restart")

        try restartedAfterRestore.importTheme(from: themeB.url)
        try restartedAfterRestore.importTheme(from: themeC.url)
        require(restartedAfterRestore.settings == themeC.settings,
                "last consecutive import becomes current")
        require(restartedAfterRestore.canRestorePreviousTheme,
                "consecutive imports keep one previous theme")
        let imagesAfterConsecutiveImports = try storedImageContents(in: imagesDirectory)
        require(imagesAfterConsecutiveImports.count == 8,
                "consecutive imports recycle images beyond the latest backup")

        let restartedAfterC = MotionThemeStore(directory: directory)
        require(restartedAfterC.settings == themeC.settings,
                "latest consecutive import survives restart")
        require(restartedAfterC.canRestorePreviousTheme,
                "latest previous theme survives restart")
        try restartedAfterC.restorePreviousTheme()
        try requireTheme(restartedAfterC, matches: themeB, "only the latest previous theme is restored")
        require(restartedAfterC.settings != themeA.settings,
                "older backup is not retained after consecutive imports")

        let failureDirectory = root.appendingPathComponent(
            "previous-theme-failures",
            isDirectory: true
        )
        let failureStore = MotionThemeStore(directory: failureDirectory)
        try failureStore.importTheme(from: themeA.url)
        try failureStore.importTheme(from: themeB.url)
        let failureImagesDirectory = failureDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let failureStateURL = failureDirectory.appendingPathComponent("state.json")
        let savedStateURL = failureDirectory.appendingPathComponent("state.saved.json")

        let invalidURL = root.appendingPathComponent("invalid-backup-import.cutepower")
        try Data("{invalid".utf8).write(to: invalidURL, options: .atomic)
        expect(.invalidTheme, "invalid import preserves existing backup") {
            try failureStore.importTheme(from: invalidURL)
        }
        require(failureStore.settings == themeB.settings,
                "invalid import preserves current theme")
        require(failureStore.canRestorePreviousTheme,
                "invalid import preserves existing previous theme")

        let imagesBeforeFailedImport = try storedImageContents(in: failureImagesDirectory)
        try FileManager.default.moveItem(at: failureStateURL, to: savedStateURL)
        try FileManager.default.createDirectory(
            at: failureStateURL,
            withIntermediateDirectories: false
        )
        expect(.writeFailed, "failed import state commit keeps editable state") {
            try failureStore.importTheme(from: themeC.url)
        }
        require(failureStore.settings == themeB.settings,
                "failed import state commit preserves current theme")
        require(failureStore.canRestorePreviousTheme,
                "failed import state commit preserves previous theme")
        let imagesAfterFailedImport = try storedImageContents(in: failureImagesDirectory)
        require(imagesAfterFailedImport == imagesBeforeFailedImport,
                "failed import state commit reclaims newly written images")
        try FileManager.default.removeItem(at: failureStateURL)
        try FileManager.default.moveItem(at: savedStateURL, to: failureStateURL)

        try FileManager.default.moveItem(at: failureStateURL, to: savedStateURL)
        try FileManager.default.createDirectory(
            at: failureStateURL,
            withIntermediateDirectories: false
        )
        expect(.writeFailed, "failed restore keeps backup available") {
            try failureStore.restorePreviousTheme()
        }
        require(failureStore.settings == themeB.settings,
                "failed restore leaves current theme unchanged")
        require(failureStore.canRestorePreviousTheme,
                "failed restore leaves previous theme available for retry")
        try FileManager.default.removeItem(at: failureStateURL)
        try FileManager.default.moveItem(at: savedStateURL, to: failureStateURL)

        try failureStore.restorePreviousTheme()
        try requireTheme(failureStore, matches: themeA, "retried previous theme")
        require(!failureStore.canRestorePreviousTheme,
                "successful retry consumes the previous theme")

        let corruptBackupDirectory = root.appendingPathComponent(
            "previous-theme-corrupt-backup",
            isDirectory: true
        )
        let corruptBackupStore = MotionThemeStore(directory: corruptBackupDirectory)
        try corruptBackupStore.importTheme(from: themeA.url)
        try corruptBackupStore.importTheme(from: themeB.url)
        let corruptStateURL = corruptBackupDirectory.appendingPathComponent("state.json")
        try mutateJSON(at: corruptStateURL, to: corruptStateURL) { document in
            document["previousTheme"] = "damaged"
        }
        let recoveredCurrent = MotionThemeStore(directory: corruptBackupDirectory)
        try requireTheme(
            recoveredCurrent,
            matches: themeB,
            "damaged backup preserves current theme"
        )
        require(!recoveredCurrent.canRestorePreviousTheme,
                "damaged backup is not offered for restore")

        let runtimeDamageDirectory = root.appendingPathComponent(
            "previous-theme-runtime-damage",
            isDirectory: true
        )
        let runtimeDamageStore = MotionThemeStore(directory: runtimeDamageDirectory)
        try runtimeDamageStore.importTheme(from: themeA.url)
        try runtimeDamageStore.importTheme(from: themeB.url)
        let runtimeImagesDirectory = runtimeDamageDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let runtimeBackupFiles = try previousThemeImageFileNames(
            in: runtimeDamageDirectory
        )
        require(runtimeBackupFiles.count == 4,
                "runtime damage fixture has four previous image files")
        let damagedBackupURL = runtimeImagesDirectory.appendingPathComponent(
            runtimeBackupFiles[0]
        )
        let healthyBackupData = try Data(contentsOf: damagedBackupURL)
        try FileManager.default.removeItem(at: damagedBackupURL)
        let imagesAfterRuntimeDeletion = try storedImageContents(
            in: runtimeImagesDirectory
        )

        expect(.unreadableTheme, "runtime backup image deletion blocks restore") {
            try runtimeDamageStore.restorePreviousTheme()
        }
        try requireTheme(
            runtimeDamageStore,
            matches: themeB,
            "runtime backup image deletion preserves current theme"
        )
        require(runtimeDamageStore.canRestorePreviousTheme,
                "runtime missing-image restore remains retryable")
        let imagesAfterMissingRestore = try storedImageContents(
            in: runtimeImagesDirectory
        )
        require(imagesAfterMissingRestore == imagesAfterRuntimeDeletion,
                "failed missing-image restore deletes no current or remaining backup files")

        let restoredWhileMissing = MotionThemeStore(directory: runtimeDamageDirectory)
        try requireTheme(
            restoredWhileMissing,
            matches: themeB,
            "backup manifest and current theme survive restart while image is missing"
        )
        require(restoredWhileMissing.canRestorePreviousTheme,
                "missing backup image stays retryable after restart")

        var corruptImageData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        corruptImageData.append(Data(repeating: 0, count: 64))
        try corruptImageData.write(to: damagedBackupURL, options: .atomic)
        let imagesAfterRuntimeCorruption = try storedImageContents(
            in: runtimeImagesDirectory
        )
        expect(.unsupportedImage, "runtime backup image corruption blocks restore") {
            try restoredWhileMissing.restorePreviousTheme()
        }
        try requireTheme(
            restoredWhileMissing,
            matches: themeB,
            "runtime corrupt-image restore preserves current theme"
        )
        require(restoredWhileMissing.canRestorePreviousTheme,
                "runtime corrupt-image restore remains retryable")
        let imagesAfterCorruptRestore = try storedImageContents(
            in: runtimeImagesDirectory
        )
        require(imagesAfterCorruptRestore == imagesAfterRuntimeCorruption,
                "failed corrupt-image restore deletes no current or backup files")

        try healthyBackupData.write(to: damagedBackupURL, options: .atomic)
        try restoredWhileMissing.restorePreviousTheme()
        try requireTheme(
            restoredWhileMissing,
            matches: themeA,
            "repaired backup image restores successfully"
        )
        require(!restoredWhileMissing.canRestorePreviousTheme,
                "successful repair retry consumes the previous theme")

        let importGuardDirectory = root.appendingPathComponent(
            "previous-theme-import-guard",
            isDirectory: true
        )
        let importGuardStore = MotionThemeStore(directory: importGuardDirectory)
        try importGuardStore.importTheme(from: themeA.url)
        try importGuardStore.importTheme(from: themeB.url)
        let importGuardImagesDirectory = importGuardDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let currentFiles = try currentThemeImageFileNames(in: importGuardDirectory)
        let healthyPreviousFiles = try previousThemeImageFileNames(
            in: importGuardDirectory
        )
        require(currentFiles.count == 4 && healthyPreviousFiles.count == 4,
                "import guard fixture has current and previous image sets")
        let damagedCurrentURL = importGuardImagesDirectory.appendingPathComponent(
            currentFiles[0]
        )
        try corruptImageData.write(to: damagedCurrentURL, options: .atomic)
        let stateURL = importGuardDirectory.appendingPathComponent("state.json")
        let stateBeforeFailedImport = try Data(contentsOf: stateURL)
        let imagesBeforeGuardedImport = try storedImageContents(
            in: importGuardImagesDirectory
        )

        expect(.unsupportedImage, "damaged current image blocks import") {
            try importGuardStore.importTheme(from: themeC.url)
        }
        try requireTheme(
            importGuardStore,
            matches: themeB,
            "failed import preserves current in-memory theme"
        )
        require(importGuardStore.canRestorePreviousTheme,
                "failed import preserves healthy previous manifest")
        let stateAfterFailedImport = try Data(contentsOf: stateURL)
        require(stateAfterFailedImport == stateBeforeFailedImport,
                "failed import leaves current and previous state manifest unchanged")
        let imagesAfterGuardedImport = try storedImageContents(
            in: importGuardImagesDirectory
        )
        require(imagesAfterGuardedImport == imagesBeforeGuardedImport,
                "failed import reclaims new files without deleting current or previous images")
        requireBackupFilesExist(
            healthyPreviousFiles,
            in: importGuardImagesDirectory,
            "failed import"
        )

        try importGuardStore.restorePreviousTheme()
        try requireTheme(
            importGuardStore,
            matches: themeA,
            "healthy previous theme survives failed backup replacement"
        )
        requireBackupFilesExist(
            healthyPreviousFiles,
            in: importGuardImagesDirectory,
            "restore after failed import"
        )

        let cleanupDirectory = root.appendingPathComponent(
            "previous-theme-cleanup",
            isDirectory: true
        )
        let cleanupStore = MotionThemeStore(directory: cleanupDirectory)
        try cleanupStore.importTheme(from: themeA.url)
        try cleanupStore.importTheme(from: themeB.url)
        let cleanupImagesDirectory = cleanupDirectory.appendingPathComponent(
            "images",
            isDirectory: true
        )
        let retainedBackupFiles = try previousThemeImageFileNames(in: cleanupDirectory)
        for fileName in retainedBackupFiles {
            require(
                FileManager.default.fileExists(
                    atPath: cleanupImagesDirectory.appendingPathComponent(fileName).path
                ),
                "previous image starts present before cleanup checks"
            )
        }

        let replacementURL = root.appendingPathComponent("cleanup-replacement.png")
        try writeImage(width: 26, height: 13, alpha: true, to: replacementURL, type: "public.png")
        try cleanupStore.replaceImage(
            for: themeB.layerIDs[0],
            with: replacementURL
        )
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "replace image cleanup"
        )

        var prunedCurrent = themeB.settings
        var prunedPawLayers = prunedCurrent.layers(for: .paw)
        prunedPawLayers.removeAll { $0.id == themeB.layerIDs[1] }
        prunedCurrent.setLayers(prunedPawLayers, for: .paw)
        try cleanupStore.update(prunedCurrent)
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "remove layer cleanup"
        )

        try cleanupStore.restoreImage(for: themeB.layerIDs[2])
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "restore image cleanup"
        )
        require(cleanupStore.canRestorePreviousTheme,
                "current cleanup operations keep the previous manifest")

        try cleanupStore.restorePreviousTheme()
        try requireTheme(cleanupStore, matches: themeA, "cleanup paths preserve previous theme")
        requireBackupFilesExist(
            retainedBackupFiles,
            in: cleanupImagesDirectory,
            "restore previous theme cleanup"
        )
        let remainingImageNames = try storedImageContents(in: cleanupImagesDirectory).keys.sorted()
        require(remainingImageNames == retainedBackupFiles.sorted(),
                "restore removes current-theme files while retaining restored references")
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

    private static func makeThemeFixture(
        named name: String,
        in root: URL,
        pawSize: Double
    ) throws -> ThemeFixture {
        let layerIDs = (0..<4).map { _ in UUID() }
        let settings = MotionSettings(
            layers: [
                .paw: [
                    MotionLayer(
                        id: layerIDs[0],
                        size: pawSize,
                        duration: 0.8,
                        delay: 0,
                        path: .stationary,
                        effect: .classic,
                        appearanceProbability: 0.35,
                        fadeInFraction: 0.1,
                        fadeOutFraction: 0.6
                    ),
                    MotionLayer(
                        id: layerIDs[1],
                        size: pawSize + 7,
                        duration: 1.1,
                        delay: 0.3,
                        path: .arc,
                        effect: .pop,
                        appearanceProbability: 0,
                        fadeInFraction: 0,
                        fadeOutFraction: 1
                    ),
                ],
                .head: [
                    MotionLayer(
                        id: layerIDs[2],
                        size: 72,
                        duration: 1.4,
                        delay: 0.1,
                        path: .stationary,
                        effect: .classic
                    ),
                    MotionLayer(
                        id: layerIDs[3],
                        size: 112,
                        duration: 1.9,
                        delay: 0.55,
                        path: .rise,
                        effect: .fade,
                        appearanceProbability: 0.8,
                        fadeInFraction: 0.55,
                        fadeOutFraction: 0.45
                    ),
                ],
            ]
        )
        let sourceDirectory = root.appendingPathComponent(
            "\(name)-source",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: sourceDirectory,
            withIntermediateDirectories: true
        )
        let source = MotionThemeStore(directory: sourceDirectory)
        try source.update(settings)

        let imageNames = (0..<4).map { "\(name)-image-\($0 + 1).png" }
        let imageSizes = [
            (width: 20, height: 10),
            (width: 28, height: 14),
            (width: 36, height: 24),
            (width: 44, height: 30),
        ]
        for index in layerIDs.indices {
            let url = root.appendingPathComponent(imageNames[index])
            try writeImage(
                width: imageSizes[index].width,
                height: imageSizes[index].height,
                alpha: true,
                to: url,
                type: "public.png",
                color: (UInt8(30 + index * 35), UInt8(80 + index * 20), 170)
            )
            try source.replaceImage(for: layerIDs[index], with: url)
            try FileManager.default.removeItem(at: url)
        }

        let exported = root.appendingPathComponent("\(name).cutepower")
        try source.exportTheme(to: exported)
        return ThemeFixture(
            url: exported,
            settings: settings,
            layerIDs: layerIDs,
            imageNames: imageNames,
            imageSizes: imageSizes
        )
    }

    private static func requireTheme(
        _ store: MotionThemeStore,
        matches fixture: ThemeFixture,
        _ label: String
    ) throws {
        require(store.settings == fixture.settings, "\(label): settings match")
        for index in fixture.layerIDs.indices {
            require(
                store.imageName(for: fixture.layerIDs[index]) == fixture.imageNames[index],
                "\(label): image name \(index + 1) matches"
            )
            let image = try requireImage(
                store.image(for: fixture.layerIDs[index]),
                "\(label): image \(index + 1) exists"
            )
            require(
                image.width == fixture.imageSizes[index].width
                    && image.height == fixture.imageSizes[index].height,
                "\(label): image \(index + 1) dimensions match"
            )
        }
    }

    private static func previousThemeImageFileNames(in directory: URL) throws -> [String] {
        try stateImageFileNames(in: directory, section: "previousTheme")
    }

    private static func currentThemeImageFileNames(in directory: URL) throws -> [String] {
        try stateImageFileNames(in: directory, section: nil)
    }

    private static func stateImageFileNames(
        in directory: URL,
        section: String?
    ) throws -> [String] {
        let stateURL = directory.appendingPathComponent("state.json")
        let document = try requireValue(
            JSONSerialization.jsonObject(with: Data(contentsOf: stateURL))
                as? [String: Any],
            "read state for theme images"
        )
        let themeDocument: [String: Any]
        if let section {
            themeDocument = try requireValue(
                document[section] as? [String: Any],
                "read \(section) theme manifest"
            )
        } else {
            themeDocument = document
        }
        let images = try requireValue(
            themeDocument["images"] as? [[String: Any]],
            "read theme image records"
        )
        return try images.map { image in
            try requireValue(
                image["fileName"] as? String,
                "read theme image file name"
            )
        }
    }

    private static func requireBackupFilesExist(
        _ fileNames: [String],
        in imagesDirectory: URL,
        _ label: String
    ) {
        for fileName in fileNames {
            require(
                FileManager.default.fileExists(
                    atPath: imagesDirectory.appendingPathComponent(fileName).path
                ),
                "\(label) preserves referenced backup file \(fileName)"
            )
        }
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
