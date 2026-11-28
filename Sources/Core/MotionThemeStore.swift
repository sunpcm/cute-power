import Combine
import CoreGraphics
import Foundation
import ImageIO

enum MotionPart: String, CaseIterable, Codable {
    case paw
    case head
}

struct MotionPoint: Codable, Equatable {
    var x: Double
    var y: Double

    static let coordinateRange = -160.0...160.0
    static let zero = MotionPoint(x: 0, y: 0)
}

struct MotionPath: Codable, Equatable {
    var start: MotionPoint
    var control: MotionPoint
    var end: MotionPoint

    static let stationary = MotionPath(
        start: .zero,
        control: .zero,
        end: .zero
    )

    static let rise = MotionPath(
        start: MotionPoint(x: 0, y: 48),
        control: MotionPoint(x: 0, y: -24),
        end: MotionPoint(x: 0, y: -64)
    )

    static let arc = MotionPath(
        start: MotionPoint(x: -56, y: 18),
        control: MotionPoint(x: 0, y: -72),
        end: MotionPoint(x: 56, y: 18)
    )

    func offset(at progress: Double) -> MotionPoint {
        let clamped = progress.isFinite ? min(1, max(0, progress)) : 0
        let inverse = 1 - clamped
        let startWeight = inverse * inverse
        let controlWeight = 2 * inverse * clamped
        let endWeight = clamped * clamped
        return MotionPoint(
            x: start.x * startWeight + control.x * controlWeight + end.x * endWeight,
            y: start.y * startWeight + control.y * controlWeight + end.y * endWeight
        )
    }
}

enum MotionEffect: String, CaseIterable, Codable {
    case classic
    case pop
    case fade
}

struct MotionLayer: Identifiable, Codable, Equatable {
    var id: UUID
    var size: Double
    var duration: Double
    var delay: Double
    var path: MotionPath
    var effect: MotionEffect

    static let delayRange = 0.0...2.0

    init(
        id: UUID = UUID(),
        size: Double,
        duration: Double,
        delay: Double,
        path: MotionPath,
        effect: MotionEffect
    ) {
        self.id = id
        self.size = size
        self.duration = duration
        self.delay = delay
        self.path = path
        self.effect = effect
    }

    init(part: MotionPart) {
        let defaults = Self.defaultLayer(for: part)
        self.init(
            id: UUID(),
            size: defaults.size,
            duration: defaults.duration,
            delay: defaults.delay,
            path: defaults.path,
            effect: defaults.effect
        )
    }

    static func defaultLayer(for part: MotionPart) -> MotionLayer {
        switch part {
        case .paw:
            return MotionLayer(
                id: UUID(uuidString: "C0DEC0DE-0000-4000-8000-000000000001")!,
                size: 19,
                duration: 0.62,
                delay: 0,
                path: .stationary,
                effect: .classic
            )
        case .head:
            return MotionLayer(
                id: UUID(uuidString: "C0DEC0DE-0000-4000-8000-000000000002")!,
                size: 96,
                duration: 2.4,
                delay: 0,
                path: .stationary,
                effect: .classic
            )
        }
    }
}

struct MotionSettings: Codable, Equatable {
    static let pawSizeRange = 8.0...64.0
    static let headSizeRange = 40.0...160.0
    static let pawDurationRange = 0.2...2.0
    static let headDurationRange = 0.6...5.0
    static let delayRange = MotionLayer.delayRange
    static let coordinateRange = MotionPoint.coordinateRange
    static let maximumLayers = 8

    private var groupedLayers: [MotionPart: [MotionLayer]]

    init(
        pawSize: Double = 19,
        headSize: Double = 96,
        pawDuration: Double = 0.62,
        headDuration: Double = 2.4
    ) {
        var paw = MotionLayer.defaultLayer(for: .paw)
        paw.size = pawSize
        paw.duration = pawDuration
        var head = MotionLayer.defaultLayer(for: .head)
        head.size = headSize
        head.duration = headDuration
        groupedLayers = [
            .paw: [paw],
            .head: [head],
        ]
    }

    init(layers: [MotionPart: [MotionLayer]]) {
        groupedLayers = layers
    }

    var pawSize: Double {
        get { layers(for: .paw).first?.size ?? 19 }
        set {
            var next = layers(for: .paw)
            guard !next.isEmpty else { return }
            next[0].size = newValue
            setLayers(next, for: .paw)
        }
    }

    var headSize: Double {
        get { layers(for: .head).first?.size ?? 96 }
        set {
            var next = layers(for: .head)
            guard !next.isEmpty else { return }
            next[0].size = newValue
            setLayers(next, for: .head)
        }
    }

    var pawDuration: Double {
        get { layers(for: .paw).first?.duration ?? 0.62 }
        set {
            var next = layers(for: .paw)
            guard !next.isEmpty else { return }
            next[0].duration = newValue
            setLayers(next, for: .paw)
        }
    }

    var headDuration: Double {
        get { layers(for: .head).first?.duration ?? 2.4 }
        set {
            var next = layers(for: .head)
            guard !next.isEmpty else { return }
            next[0].duration = newValue
            setLayers(next, for: .head)
        }
    }

    func layers(for part: MotionPart) -> [MotionLayer] {
        groupedLayers[part] ?? []
    }

    mutating func setLayers(_ layers: [MotionLayer], for part: MotionPart) {
        groupedLayers[part] = layers
    }

    func sceneDuration(for part: MotionPart) -> Double {
        layers(for: part).map { layer in
            layer.delay + layer.duration
        }.max() ?? 0
    }

    func validated() throws -> MotionSettings {
        let allLayers = MotionPart.allCases.flatMap { layers(for: $0) }
        guard Set(allLayers.map(\.id)).count == allLayers.count else {
            throw MotionThemeError.invalidSettings
        }

        for part in MotionPart.allCases {
            let partLayers = layers(for: part)
            guard (1...Self.maximumLayers).contains(partLayers.count) else {
                throw MotionThemeError.invalidSettings
            }
            for layer in partLayers {
                guard layer.size.isFinite,
                      layer.duration.isFinite,
                      layer.delay.isFinite,
                      Self.sizeRange(for: part).contains(layer.size),
                      Self.durationRange(for: part).contains(layer.duration),
                      MotionLayer.delayRange.contains(layer.delay),
                      Self.isValid(point: layer.path.start),
                      Self.isValid(point: layer.path.control),
                      Self.isValid(point: layer.path.end) else {
                    throw MotionThemeError.invalidSettings
                }
            }
        }
        return self
    }

    private enum CodingKeys: String, CodingKey {
        case layers
        case pawSize
        case headSize
        case pawDuration
        case headDuration
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let decodedLayers = try container.decodeIfPresent(
            [String: [MotionLayer]].self,
            forKey: .layers
        ) {
            self.init(
                layers: [
                    .paw: decodedLayers[MotionPart.paw.rawValue] ?? [],
                    .head: decodedLayers[MotionPart.head.rawValue] ?? [],
                ]
            )
            return
        }

        let pawSize = try container.decode(Double.self, forKey: .pawSize)
        let headSize = try container.decode(Double.self, forKey: .headSize)
        let pawDuration = try container.decode(Double.self, forKey: .pawDuration)
        let headDuration = try container.decode(Double.self, forKey: .headDuration)
        self.init(
            pawSize: pawSize,
            headSize: headSize,
            pawDuration: pawDuration,
            headDuration: headDuration
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(
            [
                MotionPart.paw.rawValue: layers(for: .paw),
                MotionPart.head.rawValue: layers(for: .head),
            ],
            forKey: .layers
        )
    }

    private static func sizeRange(for part: MotionPart) -> ClosedRange<Double> {
        part == .paw ? pawSizeRange : headSizeRange
    }

    private static func durationRange(for part: MotionPart) -> ClosedRange<Double> {
        part == .paw ? pawDurationRange : headDurationRange
    }

    private static func isValid(point: MotionPoint) -> Bool {
        point.x.isFinite
            && point.y.isFinite
            && MotionPoint.coordinateRange.contains(point.x)
            && MotionPoint.coordinateRange.contains(point.y)
    }
}

enum MotionThemeError: LocalizedError {
    case invalidSettings
    case invalidTheme
    case unsupportedVersion
    case invalidDestination
    case imageTooLarge
    case unsupportedImage
    case unreadableTheme
    case unreadableImage
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidSettings: return "参数超出允许范围。"
        case .invalidTheme: return "主题文件已损坏或格式不正确。"
        case .unsupportedVersion: return "主题版本不受支持。"
        case .invalidDestination: return "主题文件必须使用 .cutepower 扩展名。"
        case .imageTooLarge: return "图片过大，请先缩小后再试。"
        case .unsupportedImage: return "只支持静态 PNG 或 JPEG 图片。"
        case .unreadableTheme: return "无法读取主题文件。"
        case .unreadableImage: return "无法读取这张图片。"
        case .writeFailed: return "无法保存主题，请检查磁盘空间和访问权限。"
        }
    }
}

final class MotionThemeStore: ObservableObject {
    static let shared = MotionThemeStore(directory: MotionThemeStore.defaultDirectory)

    @Published private(set) var settings: MotionSettings

    private struct ImageRecord: Codable {
        let layerID: UUID
        let fileName: String
        let displayName: String
    }

    private struct LegacyImageRecord: Codable {
        let part: MotionPart
        let fileName: String
        let displayName: String
    }

    private struct StateDocument: Codable {
        let format: String
        let version: Int
        let settings: MotionSettings
        let images: [ImageRecord]

        private enum CodingKeys: String, CodingKey {
            case format
            case version
            case settings
            case images
        }

        init(
            format: String,
            version: Int,
            settings: MotionSettings,
            images: [ImageRecord]
        ) {
            self.format = format
            self.version = version
            self.settings = settings
            self.images = images
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            format = try container.decode(String.self, forKey: .format)
            version = try container.decode(Int.self, forKey: .version)
            let decodedSettings = try container.decode(
                MotionSettings.self,
                forKey: .settings
            )
            settings = decodedSettings
            if version == 1 {
                let legacyImages = try container.decode(
                    [LegacyImageRecord].self,
                    forKey: .images
                )
                images = try legacyImages.map { image in
                    guard let layer = decodedSettings.layers(for: image.part).first else {
                        throw MotionThemeError.invalidTheme
                    }
                    return ImageRecord(
                        layerID: layer.id,
                        fileName: image.fileName,
                        displayName: image.displayName
                    )
                }
            } else {
                images = try container.decode([ImageRecord].self, forKey: .images)
            }
        }
    }

    private struct ThemeDocument: Codable {
        let format: String
        let version: Int
        let settings: MotionSettings
        let images: [ThemeImage]

        private enum CodingKeys: String, CodingKey {
            case format
            case version
            case settings
            case images
        }

        init(
            format: String,
            version: Int,
            settings: MotionSettings,
            images: [ThemeImage]
        ) {
            self.format = format
            self.version = version
            self.settings = settings
            self.images = images
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            format = try container.decode(String.self, forKey: .format)
            version = try container.decode(Int.self, forKey: .version)
            let decodedSettings = try container.decode(
                MotionSettings.self,
                forKey: .settings
            )
            settings = decodedSettings
            if version == 1 {
                let legacyImages = try container.decode(
                    [LegacyThemeImage].self,
                    forKey: .images
                )
                images = try legacyImages.map { image in
                    guard let layer = decodedSettings.layers(for: image.part).first else {
                        throw MotionThemeError.invalidTheme
                    }
                    return ThemeImage(
                        layerID: layer.id,
                        name: image.name,
                        data: image.data
                    )
                }
            } else {
                images = try container.decode([ThemeImage].self, forKey: .images)
            }
        }
    }

    private struct ThemeImage: Codable {
        let layerID: UUID
        let name: String
        let data: Data
    }

    private struct LegacyThemeImage: Codable {
        let part: MotionPart
        let name: String
        let data: Data
    }

    private struct DocumentEnvelope: Decodable {
        let format: String
        let version: Int
    }

    private static let stateFormat = "cute-power-motion-theme-state"
    private static let themeFormat = "cute-power-motion-theme"
    private static let version = 2
    private static let supportedVersions = 1...2
    private static let maximumStateBytes = 64 * 1024
    private static let maximumSourceImageBytes = 16 * 1024 * 1024
    private static let maximumStoredImageBytes = 8 * 1024 * 1024
    private static let maximumThemeBytes = 32 * 1024 * 1024
    private static let maximumTotalImageBytes = 20 * 1024 * 1024

    private let directory: URL
    private let fileManager = FileManager.default
    private let stateLock = NSRecursiveLock()
    private var imageRecords: [UUID: ImageRecord] = [:]
    private var loadedImages: [UUID: CGImage] = [:]

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
        self.settings = MotionSettings()
        loadPersistedState()
    }

    func update(_ settings: MotionSettings) throws {
        let validated = try settings.validated()
        var removedRecords: [ImageRecord] = []
        try withStateLock {
            guard validated != self.settings else { return }
            let retainedIDs = Self.layerIDs(in: validated)
            let nextRecords = imageRecords.filter { retainedIDs.contains($0.key) }
            removedRecords = imageRecords.compactMap { layerID, record in
                retainedIDs.contains(layerID) ? nil : record
            }
            let nextImages = loadedImages.filter { retainedIDs.contains($0.key) }
            let document = stateDocument(settings: validated, records: nextRecords)
            try persistState(document)
            self.settings = validated
            imageRecords = nextRecords
            loadedImages = nextImages
        }
        removedRecords.forEach(removeStoredImage)
    }

    func image(for part: MotionPart) -> CGImage? {
        guard let first = settings.layers(for: part).first else { return nil }
        return image(for: first.id)
    }

    func imageName(for part: MotionPart) -> String? {
        guard let first = settings.layers(for: part).first else { return nil }
        return imageName(for: first.id)
    }

    func replaceImage(for part: MotionPart, with url: URL) throws {
        guard let first = settings.layers(for: part).first else {
            throw MotionThemeError.invalidSettings
        }
        try replaceImage(for: first.id, with: url)
    }

    func restoreImage(for part: MotionPart) throws {
        guard let first = settings.layers(for: part).first else {
            throw MotionThemeError.invalidSettings
        }
        try restoreImage(for: first.id)
    }

    func image(for layerID: UUID) -> CGImage? {
        withStateLock { loadedImages[layerID] }
    }

    func imageName(for layerID: UUID) -> String? {
        withStateLock { imageRecords[layerID]?.displayName }
    }

    func replaceImage(for layerID: UUID, with url: URL) throws {
        guard withStateLock({ Self.layerIDs(in: settings).contains(layerID) }) else {
            throw MotionThemeError.invalidSettings
        }

        let sourceData: Data
        do {
            sourceData = try Self.readFile(
                at: url,
                maximumBytes: Self.maximumSourceImageBytes
            )
        } catch MotionThemeError.imageTooLarge {
            throw MotionThemeError.imageTooLarge
        } catch {
            throw MotionThemeError.unreadableImage
        }

        let normalized = try ThemeImageProcessor.normalizeSource(
            sourceData,
            displayName: Self.displayName(for: url, layerID: layerID)
        )
        try prepareDirectories()
        let fileName = Self.newFileName(for: layerID)
        let imageURL = storedImageURL(fileName: fileName)
        try writeAtomically(normalized.pngData, to: imageURL)

        let oldRecord: ImageRecord?
        do {
            oldRecord = try withStateLock {
                guard Self.layerIDs(in: settings).contains(layerID) else {
                    throw MotionThemeError.invalidSettings
                }
                var records = imageRecords
                var images = loadedImages
                let old = records.updateValue(
                    ImageRecord(
                        layerID: layerID,
                        fileName: fileName,
                        displayName: normalized.displayName
                    ),
                    forKey: layerID
                )
                try ensureImageBudget(
                    records: records,
                    replacing: layerID,
                    extraBytes: normalized.pngData.count
                )
                images[layerID] = normalized.image
                let document = stateDocument(settings: settings, records: records)
                try persistState(document)
                objectWillChange.send()
                imageRecords = records
                loadedImages = images
                return old
            }
        } catch {
            try? fileManager.removeItem(at: imageURL)
            if let themeError = error as? MotionThemeError {
                throw themeError
            }
            throw MotionThemeError.writeFailed
        }
        removeStoredImage(oldRecord)
    }

    func restoreImage(for layerID: UUID) throws {
        guard withStateLock({ Self.layerIDs(in: settings).contains(layerID) }) else {
            throw MotionThemeError.invalidSettings
        }
        let oldRecord = try withStateLock { () -> ImageRecord? in
            var records = imageRecords
            guard let old = records.removeValue(forKey: layerID) else { return nil }
            var images = loadedImages
            images.removeValue(forKey: layerID)
            let document = stateDocument(settings: settings, records: records)
            try persistState(document)
            objectWillChange.send()
            imageRecords = records
            loadedImages = images
            return old
        }
        removeStoredImage(oldRecord)
    }

    func exportTheme(to url: URL) throws {
        guard url.pathExtension.lowercased() == "cutepower" else {
            throw MotionThemeError.invalidDestination
        }

        try withStateLock {
            let expectedIDs = Self.layerIDs(in: settings)
            let records = imageRecords.filter { expectedIDs.contains($0.key) }
            guard records.count == imageRecords.count else {
                throw MotionThemeError.invalidTheme
            }

            var totalBytes = 0
            let images = try orderedRecords(records, for: settings).map { record -> ThemeImage in
                let data: Data
                do {
                    data = try Self.readFile(
                        at: storedImageURL(fileName: record.fileName),
                        maximumBytes: Self.maximumStoredImageBytes
                    )
                    let stored = try ThemeImageProcessor.decodeStoredPNG(
                        data,
                        displayName: record.displayName
                    )
                    let (nextTotal, overflow) = totalBytes.addingReportingOverflow(
                        stored.pngData.count
                    )
                    guard !overflow,
                          nextTotal <= Self.maximumTotalImageBytes else {
                        throw MotionThemeError.imageTooLarge
                    }
                    totalBytes = nextTotal
                    return ThemeImage(
                        layerID: record.layerID,
                        name: stored.displayName,
                        data: stored.pngData
                    )
                } catch MotionThemeError.imageTooLarge {
                    throw MotionThemeError.imageTooLarge
                } catch {
                    throw MotionThemeError.unreadableImage
                }
            }
            let document = ThemeDocument(
                format: Self.themeFormat,
                version: Self.version,
                settings: settings,
                images: images
            )
            let data: Data
            do {
                data = try Self.encode(document)
            } catch {
                throw MotionThemeError.invalidTheme
            }
            guard data.count <= Self.maximumThemeBytes else {
                throw MotionThemeError.imageTooLarge
            }
            try writeAtomically(data, to: url)
        }
    }

    func importTheme(from url: URL) throws {
        guard url.pathExtension.lowercased() == "cutepower" else {
            throw MotionThemeError.invalidDestination
        }

        let document = try readThemeDocument(from: url)
        let expectedIDs = Self.layerIDs(in: document.settings)
        let importedImages = try resolveThemeImages(document.images, expectedIDs: expectedIDs)
        var normalized: [UUID: ThemeImageProcessor.NormalizedImage] = [:]
        var totalBytes = 0
        for layerID in expectedIDs where importedImages[layerID] != nil {
            guard let image = importedImages[layerID] else { continue }
            let decoded: ThemeImageProcessor.NormalizedImage
            do {
                decoded = try ThemeImageProcessor.decodePortableImage(
                    image.data,
                    displayName: image.name
                )
            } catch MotionThemeError.imageTooLarge {
                throw MotionThemeError.imageTooLarge
            } catch {
                throw MotionThemeError.unsupportedImage
            }
            let (nextTotal, overflow) = totalBytes.addingReportingOverflow(
                decoded.pngData.count
            )
            guard !overflow,
                  nextTotal <= Self.maximumTotalImageBytes else {
                throw MotionThemeError.imageTooLarge
            }
            totalBytes = nextTotal
            normalized[layerID] = decoded
        }

        try prepareDirectories()
        var newURLs: [URL] = []
        var committedRecords: [UUID: ImageRecord] = [:]
        do {
            for layerID in Self.orderedLayerIDs(document.settings) {
                guard let image = normalized[layerID] else { continue }
                let fileName = Self.newFileName(for: layerID)
                let imageURL = storedImageURL(fileName: fileName)
                try writeAtomically(image.pngData, to: imageURL)
                newURLs.append(imageURL)
                committedRecords[layerID] = ImageRecord(
                    layerID: layerID,
                    fileName: fileName,
                    displayName: image.displayName
                )
            }
        } catch {
            newURLs.forEach { try? fileManager.removeItem(at: $0) }
            throw MotionThemeError.writeFailed
        }

        let oldRecords: [ImageRecord]
        do {
            oldRecords = try withStateLock {
                var records = imageRecords
                var images = loadedImages
                for layerID in Self.layerIDs(in: settings) {
                    records.removeValue(forKey: layerID)
                    images.removeValue(forKey: layerID)
                }
                for layerID in Self.layerIDs(in: document.settings) {
                    if let record = committedRecords[layerID] {
                        records[layerID] = record
                        images[layerID] = normalized[layerID]?.image
                    }
                }
                let old = Array(imageRecords.values)
                let state = stateDocument(settings: document.settings, records: records)
                try persistState(state)
                objectWillChange.send()
                imageRecords = records
                loadedImages = images
                settings = document.settings
                return old
            }
        } catch {
            newURLs.forEach { try? fileManager.removeItem(at: $0) }
            throw error
        }

        let retainedNames = Set(committedRecords.values.map(\.fileName))
        oldRecords
            .filter { !retainedNames.contains($0.fileName) }
            .forEach(removeStoredImage)
    }

    private func readThemeDocument(from url: URL) throws -> ThemeDocument {
        let data: Data
        do {
            data = try Self.readFile(at: url, maximumBytes: Self.maximumThemeBytes)
        } catch MotionThemeError.imageTooLarge {
            throw MotionThemeError.imageTooLarge
        } catch {
            throw MotionThemeError.unreadableTheme
        }

        let document: ThemeDocument
        do {
            let envelope = try JSONDecoder().decode(DocumentEnvelope.self, from: data)
            guard envelope.format == Self.themeFormat else {
                throw MotionThemeError.invalidTheme
            }
            guard Self.supportedVersions.contains(envelope.version) else {
                throw MotionThemeError.unsupportedVersion
            }
            document = try JSONDecoder().decode(ThemeDocument.self, from: data)
        } catch let error as MotionThemeError {
            throw error
        } catch {
            throw MotionThemeError.invalidTheme
        }
        do {
            _ = try document.settings.validated()
        } catch {
            throw MotionThemeError.invalidSettings
        }
        return document
    }

    private func loadPersistedState() {
        let stateURL = directory.appendingPathComponent("state.json", isDirectory: false)
        guard fileManager.fileExists(atPath: stateURL.path) else { return }

        do {
            let data = try Self.readFile(at: stateURL, maximumBytes: Self.maximumStateBytes)
            let document = try JSONDecoder().decode(StateDocument.self, from: data)
            guard document.format == Self.stateFormat else {
                throw MotionThemeError.invalidTheme
            }
            guard Self.supportedVersions.contains(document.version) else {
                throw MotionThemeError.unsupportedVersion
            }
            let nextSettings = try document.settings.validated()
            let expectedIDs = Self.layerIDs(in: nextSettings)
            guard document.images.count <= expectedIDs.count else {
                throw MotionThemeError.invalidTheme
            }

            var records: [UUID: ImageRecord] = [:]
            var images: [UUID: CGImage] = [:]
            var totalBytes = 0
            for record in document.images {
                guard expectedIDs.contains(record.layerID),
                      records[record.layerID] == nil,
                      Self.isSafeStoredFileName(record.fileName),
                      Self.isValidDisplayName(record.displayName) else {
                    throw MotionThemeError.invalidTheme
                }
                let imageData = try Self.readFile(
                    at: storedImageURL(fileName: record.fileName),
                    maximumBytes: Self.maximumStoredImageBytes
                )
                let stored = try ThemeImageProcessor.decodeStoredPNG(
                    imageData,
                    displayName: record.displayName
                )
                let (nextTotal, overflow) = totalBytes.addingReportingOverflow(
                    imageData.count
                )
                guard !overflow,
                      nextTotal <= Self.maximumTotalImageBytes else {
                    throw MotionThemeError.imageTooLarge
                }
                totalBytes = nextTotal
                records[record.layerID] = record
                images[record.layerID] = stored.image
            }
            imageRecords = records
            loadedImages = images
            settings = nextSettings
        } catch {
            imageRecords.removeAll()
            loadedImages.removeAll()
            settings = MotionSettings()
        }
    }

    private func persistState(_ document: StateDocument) throws {
        do {
            try prepareDirectories()
            let data = try Self.encode(document)
            guard data.count <= Self.maximumStateBytes else {
                throw MotionThemeError.invalidTheme
            }
            try writeAtomically(
                data,
                to: directory.appendingPathComponent("state.json", isDirectory: false)
            )
        } catch MotionThemeError.invalidTheme {
            throw MotionThemeError.invalidTheme
        } catch {
            throw MotionThemeError.writeFailed
        }
    }

    private func prepareDirectories() throws {
        do {
            try fileManager.createDirectory(
                at: storedImagesDirectory,
                withIntermediateDirectories: true
            )
        } catch {
            throw MotionThemeError.writeFailed
        }
    }

    private func removeStoredImage(_ record: ImageRecord?) {
        guard let record else { return }
        try? fileManager.removeItem(at: storedImageURL(fileName: record.fileName))
    }

    private func stateDocument(
        settings: MotionSettings,
        records: [UUID: ImageRecord]
    ) -> StateDocument {
        StateDocument(
            format: Self.stateFormat,
            version: Self.version,
            settings: settings,
            images: orderedRecords(records, for: settings)
        )
    }

    private func writeAtomically(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw MotionThemeError.writeFailed
        }
    }

    private var storedImagesDirectory: URL {
        directory.appendingPathComponent("images", isDirectory: true)
    }

    private func storedImageURL(fileName: String) -> URL {
        storedImagesDirectory.appendingPathComponent(fileName, isDirectory: false)
    }

    private func withStateLock<T>(_ operation: () throws -> T) rethrows -> T {
        stateLock.lock()
        defer { stateLock.unlock() }
        return try operation()
    }

    private func ensureImageBudget(
        records: [UUID: ImageRecord],
        replacing layerID: UUID,
        extraBytes: Int
    ) throws {
        var total = extraBytes
        for (existingID, record) in records where existingID != layerID {
            let values = try storedImageURL(fileName: record.fileName).resourceValues(
                forKeys: [.fileSizeKey]
            )
            let (next, overflow) = total.addingReportingOverflow(values.fileSize ?? 0)
            guard !overflow,
                  next <= Self.maximumTotalImageBytes else {
                throw MotionThemeError.imageTooLarge
            }
            total = next
        }
    }

    private func orderedRecords(
        _ records: [UUID: ImageRecord],
        for settings: MotionSettings
    ) -> [ImageRecord] {
        Self.orderedLayerIDs(settings).compactMap { records[$0] }
    }

    private static func orderedLayerIDs(_ settings: MotionSettings) -> [UUID] {
        MotionPart.allCases.flatMap { part in
            settings.layers(for: part).map(\.id)
        }
    }

    private static func layerIDs(in settings: MotionSettings) -> Set<UUID> {
        Set(orderedLayerIDs(settings))
    }

    private func resolveThemeImages(
        _ images: [ThemeImage],
        expectedIDs: Set<UUID>
    ) throws -> [UUID: ThemeImage] {
        guard images.count <= expectedIDs.count else {
            throw MotionThemeError.invalidTheme
        }
        var resolved: [UUID: ThemeImage] = [:]
        for image in images {
            guard expectedIDs.contains(image.layerID),
                  resolved[image.layerID] == nil,
                  image.data.count <= Self.maximumStoredImageBytes,
                  Self.isValidDisplayName(image.name) else {
                throw MotionThemeError.invalidTheme
            }
            resolved[image.layerID] = image
        }
        return resolved
    }

    private static func newFileName(for layerID: UUID) -> String {
        "layer-\(layerID.uuidString.lowercased())-\(UUID().uuidString.lowercased()).png"
    }

    private static func displayName(for url: URL, layerID: UUID) -> String {
        let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "\(layerID.uuidString.lowercased()).png" : name
    }

    private static func isValidDisplayName(_ name: String) -> Bool {
        !name.isEmpty
            && name.count <= 255
            && name == URL(fileURLWithPath: name).lastPathComponent
            && !name.unicodeScalars.contains(where: { $0.value < 0x20 })
    }

    private static func isSafeStoredFileName(_ name: String) -> Bool {
        isValidDisplayName(name)
            && name.lowercased().hasSuffix(".png")
            && !name.contains("/")
            && !name.contains("\\")
            && !name.hasPrefix(".")
    }

    private static func readFile(at url: URL, maximumBytes: Int) throws -> Data {
        do {
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
            ])
            guard values.isRegularFile == true, values.isSymbolicLink != true else {
                throw MotionThemeError.unreadableTheme
            }
            if let fileSize = values.fileSize, fileSize > maximumBytes {
                throw MotionThemeError.imageTooLarge
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = handle.readData(ofLength: maximumBytes + 1)
            guard data.count <= maximumBytes else {
                throw MotionThemeError.imageTooLarge
            }
            return data
        } catch let error as MotionThemeError {
            throw error
        } catch {
            throw MotionThemeError.unreadableTheme
        }
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private static var defaultDirectory: URL {
        let manager = FileManager.default
        if let applicationSupport = manager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first {
            return applicationSupport
                .appendingPathComponent("cute-power", isDirectory: true)
                .appendingPathComponent("MotionTheme", isDirectory: true)
        }
        return manager.temporaryDirectory
            .appendingPathComponent("cute-power-MotionTheme", isDirectory: true)
    }
}

private enum ThemeImageProcessor {
    struct NormalizedImage {
        let image: CGImage
        let pngData: Data
        let displayName: String
    }

    private struct InspectedImage {
        let image: CGImage
        let type: String
        let width: Int
        let height: Int
        let orientation: Int
    }

    private static let maximumDimension = 8_192
    private static let maximumPixelCount: Int64 = 24_000_000
    private static let normalizedMaximumDimension = 1_024
    private static let maximumNormalizedBytes = 8 * 1024 * 1024

    static func normalizeSource(_ data: Data, displayName: String) throws -> NormalizedImage {
        let inspected = try inspect(data)
        return NormalizedImage(
            image: inspected.image,
            pngData: try encodePNG(inspected.image),
            displayName: sanitizedDisplayName(displayName)
        )
    }

    static func decodeStoredPNG(_ data: Data, displayName: String) throws -> NormalizedImage {
        let inspected = try inspect(data)
        guard isCanonicalPNG(inspected) else {
            throw MotionThemeError.unsupportedImage
        }
        return NormalizedImage(
            image: inspected.image,
            pngData: data,
            displayName: sanitizedDisplayName(displayName)
        )
    }

    static func decodePortableImage(_ data: Data, displayName: String) throws -> NormalizedImage {
        let inspected = try inspect(data)
        return NormalizedImage(
            image: inspected.image,
            pngData: isCanonicalPNG(inspected) ? data : try encodePNG(inspected.image),
            displayName: sanitizedDisplayName(displayName)
        )
    }

    private static func isCanonicalPNG(_ inspected: InspectedImage) -> Bool {
        inspected.type == "public.png"
            && inspected.orientation == 1
            && inspected.width <= normalizedMaximumDimension
            && inspected.height <= normalizedMaximumDimension
    }

    private static func inspect(_ data: Data) throws -> InspectedImage {
        let png = isPNG(data)
        let jpeg = isJPEG(data)
        guard !data.isEmpty,
              png || jpeg,
              let source = CGImageSourceCreateWithData(
                data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary
              ),
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete else {
            throw MotionThemeError.unsupportedImage
        }

        let expectedType = png ? "public.png" : "public.jpeg"
        guard CGImageSourceGetType(source) as String? == expectedType,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)
                as? [CFString: Any],
              let widthNumber = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let heightNumber = properties[kCGImagePropertyPixelHeight] as? NSNumber else {
            throw MotionThemeError.unsupportedImage
        }

        let width = widthNumber.intValue
        let height = heightNumber.intValue
        guard width > 0,
              height > 0,
              width <= maximumDimension,
              height <= maximumDimension else {
            throw MotionThemeError.imageTooLarge
        }
        let (pixelCount, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
        guard !overflow, pixelCount <= maximumPixelCount else {
            throw MotionThemeError.imageTooLarge
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard (1...8).contains(orientation),
              !((properties[kCGImagePropertyIsFloat] as? NSNumber)?.boolValue ?? false) else {
            throw MotionThemeError.unsupportedImage
        }

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: normalizedMaximumDimension,
            kCGImageSourceShouldCacheImmediately: false,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw MotionThemeError.unsupportedImage
        }
        return InspectedImage(
            image: image,
            type: expectedType,
            width: width,
            height: height,
            orientation: orientation
        )
    }

    private static func encodePNG(_ image: CGImage) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            "public.png" as CFString,
            1,
            nil
        ) else {
            throw MotionThemeError.unsupportedImage
        }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImagePropertyOrientation: 1] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination),
              output.length > 0,
              output.length <= maximumNormalizedBytes else {
            throw MotionThemeError.imageTooLarge
        }
        return output as Data
    }

    private static func sanitizedDisplayName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let leaf = URL(fileURLWithPath: trimmed).lastPathComponent
        return leaf.isEmpty ? "artwork.png" : String(leaf.prefix(255))
    }

    private static func isPNG(_ data: Data) -> Bool {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    private static func isJPEG(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xD8, 0xFF])
    }
}
