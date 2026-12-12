import Combine
import CoreGraphics
import Darwin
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

struct MotionKeyframe: Codable, Equatable {
    var time: Double
    var value: Double

    static func isValid(_ keyframes: [MotionKeyframe], valueRange: ClosedRange<Double>) -> Bool {
        guard keyframes.count == 4,
              keyframes.first?.time == 0,
              keyframes.last?.time == 1,
              keyframes.allSatisfy({
                  $0.time.isFinite && $0.value.isFinite
                      && (0.0...1.0).contains($0.time) && valueRange.contains($0.value)
              }) else { return false }
        return zip(keyframes, keyframes.dropFirst()).allSatisfy { $0.0.time < $0.1.time }
    }

    /// Sample a validated four-point track in layer-local normalized time.
    static func value(at progress: Double, in keyframes: [MotionKeyframe]) -> Double? {
        guard let first = keyframes.first, let last = keyframes.last else { return nil }
        let t = progress.isFinite ? min(1, max(0, progress)) : 0
        if t <= first.time { return first.value }
        if t >= last.time { return last.value }
        for (start, end) in zip(keyframes, keyframes.dropFirst()) where t <= end.time {
            guard end.time > start.time else { return nil }
            if t == end.time { return end.value }
            let fraction = (t - start.time) / (end.time - start.time)
            return start.value + (end.value - start.value) * fraction
        }
        return last.value
    }
}

enum MotionPositionEasing: String, CaseIterable, Codable {
    case linear
    case easeIn
    case easeOut
    case easeInOut

    func parameter(at progress: Double) -> Double {
        let t = progress.isFinite ? min(1, max(0, progress)) : 0
        switch self {
        case .linear: return t
        case .easeIn: return t * t
        case .easeOut: return t * (2 - t)
        case .easeInOut:
            return t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) * (1 - t)
        }
    }
}

struct MotionImageFrame: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var holdMilliseconds: Int = 100

    static let countRange = 2...32
    static let holdRange = 1...5000
}

struct MotionLayer: Identifiable, Codable, Equatable {
    var id: UUID
    var size: Double
    var duration: Double
    var delay: Double
    var path: MotionPath
    var effect: MotionEffect
    var appearanceProbability: Double
    var fadeInFraction: Double
    var fadeOutFraction: Double
    var opacityKeyframes: [MotionKeyframe]?
    var scaleKeyframes: [MotionKeyframe]?
    var positionEasing: MotionPositionEasing
    var frames: [MotionImageFrame]

    var playbackDuration: Double {
        frames.isEmpty ? duration
            : frames.reduce(0.0) { $0 + Double($1.holdMilliseconds) } / 1000
    }

    var usesCustomMotion: Bool {
        opacityKeyframes != nil || scaleKeyframes != nil || positionEasing != .linear
    }

    static let delayRange = 0.0...2.0

    init(
        id: UUID = UUID(),
        size: Double,
        duration: Double,
        delay: Double,
        path: MotionPath,
        effect: MotionEffect,
        appearanceProbability: Double = 1,
        fadeInFraction: Double = 0.22,
        fadeOutFraction: Double = 0.32,
        opacityKeyframes: [MotionKeyframe]? = nil,
        scaleKeyframes: [MotionKeyframe]? = nil,
        positionEasing: MotionPositionEasing = .linear,
        frames: [MotionImageFrame] = []
    ) {
        self.id = id
        self.size = size
        self.duration = duration
        self.delay = delay
        self.path = path
        self.effect = effect
        self.appearanceProbability = appearanceProbability
        self.fadeInFraction = fadeInFraction
        self.fadeOutFraction = fadeOutFraction
        self.opacityKeyframes = opacityKeyframes
        self.scaleKeyframes = scaleKeyframes
        self.positionEasing = positionEasing
        self.frames = frames
    }

    private enum CodingKeys: String, CodingKey {
        case id, size, duration, delay, path, effect
        case appearanceProbability, fadeInFraction, fadeOutFraction
        case opacityKeyframes, scaleKeyframes, positionEasing, frames
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Missing extension keys are legacy v2; present malformed values are not defaults.
        func extensionValue(_ key: CodingKeys, default value: Double) throws -> Double {
            guard container.contains(key) else { return value }
            return try container.decode(Double.self, forKey: key)
        }
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            size: try container.decode(Double.self, forKey: .size),
            duration: try container.decode(Double.self, forKey: .duration),
            delay: try container.decode(Double.self, forKey: .delay),
            path: try container.decode(MotionPath.self, forKey: .path),
            effect: try container.decode(MotionEffect.self, forKey: .effect),
            appearanceProbability: try extensionValue(.appearanceProbability, default: 1),
            fadeInFraction: try extensionValue(.fadeInFraction, default: 0.22),
            fadeOutFraction: try extensionValue(.fadeOutFraction, default: 0.32),
            opacityKeyframes: try container.decodeIfPresent([MotionKeyframe].self, forKey: .opacityKeyframes),
            scaleKeyframes: try container.decodeIfPresent([MotionKeyframe].self, forKey: .scaleKeyframes),
            positionEasing: container.contains(.positionEasing)
                ? try container.decode(MotionPositionEasing.self, forKey: .positionEasing)
                : .linear,
            frames: container.contains(.frames)
                ? try container.decode([MotionImageFrame].self, forKey: .frames)
                : []
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(size, forKey: .size)
        try container.encode(duration, forKey: .duration)
        try container.encode(delay, forKey: .delay)
        try container.encode(path, forKey: .path)
        try container.encode(effect, forKey: .effect)
        try container.encode(appearanceProbability, forKey: .appearanceProbability)
        try container.encode(fadeInFraction, forKey: .fadeInFraction)
        try container.encode(fadeOutFraction, forKey: .fadeOutFraction)
        try container.encodeIfPresent(opacityKeyframes, forKey: .opacityKeyframes)
        try container.encodeIfPresent(scaleKeyframes, forKey: .scaleKeyframes)
        if !frames.isEmpty {
            try container.encode(frames, forKey: .frames)
        }
        if positionEasing != .linear {
            try container.encode(positionEasing, forKey: .positionEasing)
        }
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
            layer.delay + layer.playbackDuration
        }.max() ?? 0
    }

    var usesCustomMotion: Bool {
        MotionPart.allCases.contains { part in
            layers(for: part).contains(where: \.usesCustomMotion)
        }
    }

    var usesFrameSequences: Bool {
        MotionPart.allCases.contains { part in
            layers(for: part).contains { !$0.frames.isEmpty }
        }
    }

    func validated() throws -> MotionSettings {
        let allLayers = MotionPart.allCases.flatMap { layers(for: $0) }
        // Asset identities and layer identities share one namespace.
        let allIDs = allLayers.flatMap { [$0.id] + $0.frames.map(\.id) }
        guard Set(allIDs).count == allIDs.count else {
            throw MotionThemeError.invalidSettings
        }

        for part in MotionPart.allCases {
            let partLayers = layers(for: part)
            guard (1...Self.maximumLayers).contains(partLayers.count) else {
                throw MotionThemeError.invalidSettings
            }
            for layer in partLayers {
                guard (layer.frames.isEmpty || MotionImageFrame.countRange.contains(layer.frames.count)),
                      layer.frames.allSatisfy({ MotionImageFrame.holdRange.contains($0.holdMilliseconds) }),
                      layer.size.isFinite,
                      layer.duration.isFinite,
                      layer.delay.isFinite,
                      Self.sizeRange(for: part).contains(layer.size),
                      Self.durationRange(for: part).contains(layer.duration),
                      MotionLayer.delayRange.contains(layer.delay),
                      (0.0...1.0).contains(layer.appearanceProbability),
                      (0.0...1.0).contains(layer.fadeInFraction),
                      (0.0...1.0).contains(layer.fadeOutFraction),
                      // Allow one ULP of rounding at the combined boundary.
                      layer.fadeInFraction + layer.fadeOutFraction <= 1.0.nextUp,
                      layer.opacityKeyframes.map({ MotionKeyframe.isValid($0, valueRange: 0...1) }) ?? true,
                      layer.scaleKeyframes.map({ MotionKeyframe.isValid($0, valueRange: 0...2) }) ?? true,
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
    case noPreviousTheme
    case imageTooLarge
    case unsupportedImage
    case unsupportedSequenceImage
    case sequenceSizeMismatch
    case sequencePixelBudgetExceeded
    case unreadableTheme
    case unreadableImage
    case writeBusy
    case writeFailed

    var errorDescription: String? {
        switch self {
        case .invalidSettings: return "参数超出允许范围。"
        case .invalidTheme: return "主题文件已损坏或格式不正确。"
        case .unsupportedVersion: return "主题版本不受支持。"
        case .invalidDestination: return "主题文件必须使用 .cutepower 扩展名。"
        case .noPreviousTheme: return "没有可恢复的上一份主题。"
        case .imageTooLarge: return "图片过大，请先缩小后再试。"
        case .unsupportedImage: return "只支持静态 PNG 或 JPEG 图片。"
        case .unsupportedSequenceImage: return "帧序列只支持单帧 PNG 图片，不支持 JPEG、GIF、APNG 或损坏文件，请重新导出为静态 PNG。"
        case .sequenceSizeMismatch: return "帧序列的原始图片像素尺寸不一致，请将所有帧按实际显示方向统一为相同宽高后重试。"
        case .sequencePixelBudgetExceeded: return "帧序列总像素超出 3355 万像素限制，请缩小原图或减少帧数后重试。"
        case .unreadableTheme: return "无法读取主题文件。"
        case .unreadableImage: return "无法读取这张图片。"
        case .writeBusy: return "另一处正在保存主题，请稍后重试。"
        case .writeFailed: return "无法保存主题，请检查磁盘空间和访问权限。"
        }
    }
}

final class MotionThemeStore: ObservableObject {
    static let shared = MotionThemeStore(
        directory: legacyDefaultDirectory.deletingLastPathComponent()
            .appendingPathComponent("MotionTheme-v4", isDirectory: true),
        legacyDirectory: legacyDefaultDirectory
    )

    @Published private(set) var loadWarning: String?
    @Published private(set) var settings: MotionSettings

    private struct ImageRecord: Codable {
        // Keep the historical wire key; in v4 this is the image asset ID
        // (frame ID for sequences, layer ID for single-image layers).
        let layerID: UUID
        let fileName: String
        let displayName: String
    }

    private typealias Asset = ThemeImageProcessor.NormalizedImage

    private struct ThemeSnapshot {
        let settings: MotionSettings
        let records: [UUID: ImageRecord]
        let assets: [UUID: Asset]
    }

    private struct PreviousThemeSnapshot {
        let settings: MotionSettings
        let records: [UUID: ImageRecord]
    }

    // Decode this independently so a broken current layer cannot hide a valid rollback.
    private struct RecoveryDocument: Decodable {
        let previousTheme: PreviousThemeDocument
    }

    private struct PreviousThemeDocument: Codable {
        let settings: MotionSettings
        let images: [ImageRecord]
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
        let previousTheme: PreviousThemeDocument?

        private enum CodingKeys: String, CodingKey {
            case format
            case version
            case settings
            case images
            case previousTheme
        }

        init(
            format: String,
            version: Int,
            settings: MotionSettings,
            images: [ImageRecord],
            previousTheme: PreviousThemeDocument?
        ) {
            self.format = format
            self.version = version
            self.settings = settings
            self.images = images
            self.previousTheme = previousTheme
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
            do {
                previousTheme = try container.decodeIfPresent(
                    PreviousThemeDocument.self,
                    forKey: .previousTheme
                )
            } catch {
                previousTheme = nil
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
        // Same asset identity and wire key as ImageRecord.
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
    private static let legacyVersion = 2
    private static let customMotionVersion = 3
    private static let sequenceVersion = 4
    private static let supportedVersions = 1...4
    // A v4 state may contain two complete manifests of up to 512 frame
    // records each. Keep a bounded JSON budget for both snapshots.
    private static let maximumStateBytes = 4 * 1024 * 1024
    private static let maximumSourceImageBytes = 16 * 1024 * 1024
    private static let maximumStoredImageBytes = 8 * 1024 * 1024
    private static let maximumThemeBytes = 32 * 1024 * 1024
    private static let maximumTotalImageBytes = 20 * 1024 * 1024

    private let directory: URL
    private let fileManager = FileManager.default
    private let stateLock = NSRecursiveLock()
    private var imageRecords: [UUID: ImageRecord] = [:]
    private var loadedAssets: [UUID: Asset] = [:]
    private var previousTheme: PreviousThemeSnapshot?
    private let legacyDirectory: URL?
    private var failedSource: URL?
    private var observedState: URL?
    private var persistedData: Data?
    private var imageStamps: [UUID: FileStamp] = [:]
    private var portableCache: Data?
    private var publishing = false

    convenience init(directory: URL) {
        self.init(directory: directory, legacyDirectory: nil)
    }

    init(directory: URL, legacyDirectory: URL?) {
        self.directory = directory.standardizedFileURL
        self.legacyDirectory = legacyDirectory?.standardizedFileURL
        self.settings = MotionSettings()
        retryLoad()
    }

    var canRestorePreviousTheme: Bool {
        withStateLock { previousTheme != nil }
    }

    private func requireWritable() throws {
        guard !publishing else { throw MotionThemeError.writeBusy }
        guard loadWarning == nil else { throw MotionThemeError.unreadableTheme }
    }

    func update(_ settings: MotionSettings) throws {
        try withStateLock {
            try requireWritable()
            let validated = try settings.validated()
            guard validated != self.settings else { return }
            // Edits may retime/reorder existing frames, never transfer their identities.
            let oldOwners = Self.frameOwners(in: self.settings)
            guard Self.layerIDs(in: validated).isDisjoint(with: oldOwners.keys) else {
                throw MotionThemeError.invalidSettings
            }
            for (frameID, owner) in Self.frameOwners(in: validated) {
                guard oldOwners[frameID] == owner, loadedAssets[frameID] != nil else {
                    throw MotionThemeError.invalidSettings
                }
            }
            try commit(settings: validated, replacing: [], additions: [:], previous: previousTheme)
        }
    }

    @discardableResult
    func duplicateLayer(id: UUID) throws -> UUID {
        try withStateLock {
            try requireWritable()
            var next = settings
            guard let part = MotionPart.allCases.first(where: {
                next.layers(for: $0).contains { $0.id == id }
            }) else { throw MotionThemeError.invalidSettings }
            var layers = next.layers(for: part)
            guard layers.count < MotionSettings.maximumLayers,
                  let index = layers.firstIndex(where: { $0.id == id }) else {
                throw MotionThemeError.invalidSettings
            }
            var copy = layers[index]
            copy.id = UUID()
            var additions: [UUID: Asset] = [:]
            if copy.frames.isEmpty {
                additions[copy.id] = loadedAssets[id]
            }
            for i in copy.frames.indices {
                let original = copy.frames[i].id
                guard let asset = loadedAssets[original] else { throw MotionThemeError.unreadableImage }
                copy.frames[i].id = UUID()
                additions[copy.frames[i].id] = asset
            }
            layers.insert(copy, at: index + 1)
            next.setLayers(layers, for: part)
            try commit(settings: next, replacing: [], additions: additions, previous: previousTheme)
            return copy.id
        }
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

    func image(for imageID: UUID) -> CGImage? {
        withStateLock {
            (loadedAssets[imageID] ?? loadedAssets[Self.thumbnailID(for: imageID, in: settings)])?.image
        }
    }

    func imageName(for imageID: UUID) -> String? {
        withStateLock {
            imageRecords[imageID]?.displayName
                ?? imageRecords[Self.thumbnailID(for: imageID, in: settings)]?.displayName
        }
    }

    func replaceImage(for layerID: UUID, with url: URL) throws {
        try withStateLock { try requireWritable() }
        guard withStateLock({ Self.layerIDs(in: settings).contains(layerID) }) else {
            throw MotionThemeError.invalidSettings
        }
        let normalized = try ThemeImageProcessor.normalizeSource(
            Self.readSourceImage(at: url),
            displayName: Self.displayName(for: url, layerID: layerID)
        )
        try replaceLayerAssets(for: layerID, frames: [], assets: [(layerID, normalized)])
    }

    func replaceSequence(for layerID: UUID, with urls: [URL]) throws {
        try withStateLock { try requireWritable() }
        guard MotionImageFrame.countRange.contains(urls.count),
              withStateLock({ Self.layerIDs(in: settings).contains(layerID) }) else {
            throw MotionThemeError.invalidSettings
        }

        // Limit cumulative *source* pixels during metadata inspection, before
        // the thumbnail decoder runs. Only one source file is read at a time.
        var budget = ThemeImageProcessor.SequenceBudget()
        var frames: [MotionImageFrame] = []
        var assets: [(UUID, ThemeImageProcessor.NormalizedImage)] = []
        var totalBytes = 0
        for url in urls {
            let frame = MotionImageFrame()
            let normalized = try autoreleasepool {
                try ThemeImageProcessor.decodeSequencePNG(
                    Self.readSourceImage(at: url),
                    displayName: Self.displayName(for: url, layerID: frame.id),
                    layerID: layerID,
                    budget: &budget,
                    requireCanonical: false,
                    alwaysNormalize: true
                )
            }
            totalBytes += normalized.pngData.count
            guard totalBytes <= Self.maximumTotalImageBytes else {
                throw MotionThemeError.imageTooLarge
            }
            frames.append(frame)
            assets.append((frame.id, normalized))
        }
        try replaceLayerAssets(for: layerID, frames: frames, assets: assets)
    }

    func restoreImage(for layerID: UUID) throws {
        try replaceLayerAssets(for: layerID, frames: [], assets: [])
    }

    private static func readSourceImage(at url: URL) throws -> Data {
        do {
            return try readFile(at: url, maximumBytes: maximumSourceImageBytes)
        } catch MotionThemeError.imageTooLarge {
            throw MotionThemeError.imageTooLarge
        } catch {
            throw MotionThemeError.unreadableImage
        }
    }

    // All image changes and the accompanying frame manifest commit together.
    // Old files are reclaimed only after the new state has been persisted.
    private func replaceLayerAssets(
        for layerID: UUID,
        frames: [MotionImageFrame],
        assets: [(UUID, ThemeImageProcessor.NormalizedImage)]
    ) throws {
        try withStateLock {
            try requireWritable()
            var next = settings
            guard let part = MotionPart.allCases.first(where: {
                next.layers(for: $0).contains { $0.id == layerID }
            }) else { throw MotionThemeError.invalidSettings }
            var layers = next.layers(for: part)
            guard let index = layers.firstIndex(where: { $0.id == layerID }) else {
                throw MotionThemeError.invalidSettings
            }
            layers[index].frames = frames
            next.setLayers(layers, for: part)
            if next == settings, assets.isEmpty, imageRecords[layerID] == nil { return }
            try commit(settings: next, replacing: [layerID],
                       additions: Dictionary(uniqueKeysWithValues: assets), previous: previousTheme)
        }
    }

    // One transaction for settings, layer copies, replacements and portable imports.
    // Only the manifest makes new files visible. Never mutate an existing asset.
    private func commit(
        settings next: MotionSettings, replacing: Set<UUID>,
        additions: [UUID: Asset], previous: PreviousThemeSnapshot?
    ) throws {
        try requireWritable()
        let retained = Self.imageIDs(in: next).subtracting(replacing)
        var records = imageRecords.filter { retained.contains($0.key) }
        var assets = loadedAssets.filter { retained.contains($0.key) }
        for (id, asset) in additions {
            records[id] = ImageRecord(layerID: id, fileName: Self.newFileName(for: id),
                                      displayName: asset.displayName)
            assets[id] = asset
        }
        _ = try validateThemeManifest(settings: next, records: Array(records.values))
        try Self.validateLoadedSequenceImages(assets, settings: next)
        guard assets.values.reduce(0, { $0 + $1.pngData.count }) <= Self.maximumTotalImageBytes else {
            throw MotionThemeError.imageTooLarge
        }
        let writer = try lockDirectory(directory, create: true)
        defer { close(writer) }
        try checkCurrentFiles()
        var stamps = imageStamps.filter { retained.contains($0.key) }
        var written: [URL] = []
        do {
            if !additions.isEmpty { try prepareDirectories() }
            for (id, asset) in additions {
                guard let record = records[id] else { throw MotionThemeError.invalidTheme }
                let url = storedImageURL(fileName: record.fileName)
                try writeAtomically(asset.pngData, to: url)
                written.append(url)
                stamps[id] = try Self.stamp(at: url)
            }
            try persistState(stateDocument(settings: next, records: records, previousTheme: previous))
        } catch {
            written.forEach { try? fileManager.removeItem(at: $0) }
            throw error
        }
        var discarded = Array(imageRecords.values)
        if let previousTheme { discarded += previousTheme.records.values }
        install(ThemeSnapshot(settings: next, records: records, assets: assets),
                previous: previous, stamps: stamps)
        removeStoredImagesIfUnreferenced(discarded)
    }

    static func originalThemeData() throws -> Data {
        try encode(ThemeDocument(format: themeFormat, version: legacyVersion,
                                 settings: MotionSettings(), images: []))
    }

    // Data and CGImage are immutable here. History can retain a snapshot across
    // file reclamation without re-reading or decoding the PNGs on every edit.
    func themeData() throws -> Data {
        try withStateLock {
            guard loadWarning == nil else { throw MotionThemeError.unreadableTheme }
            if let portableCache { return portableCache }
            let images = try orderedRecords(imageRecords, for: settings).map { record -> ThemeImage in
                guard let asset = loadedAssets[record.layerID] else { throw MotionThemeError.unreadableImage }
                return ThemeImage(layerID: record.layerID, name: record.displayName, data: asset.pngData)
            }
            let data = try Self.encode(ThemeDocument(
                format: Self.themeFormat, version: Self.version(for: settings),
                settings: settings, images: images
            ))
            guard data.count <= Self.maximumThemeBytes else { throw MotionThemeError.imageTooLarge }
            portableCache = data
            return data
        }
    }

    func exportTheme(to url: URL) throws {
        guard url.pathExtension.lowercased() == "cutepower" else {
            throw MotionThemeError.invalidDestination
        }
        try withStateLock {
            try requireWritable()
            try checkCurrentFiles()
            try checkDestination(url)
            try writeAtomically(themeData(), to: url)
        }
    }

    func importTheme(from url: URL) throws {
        guard url.pathExtension.lowercased() == "cutepower" else {
            throw MotionThemeError.invalidDestination
        }
        try importTheme(data: Self.readFile(at: url, maximumBytes: Self.maximumThemeBytes))
    }

    func importTheme(data: Data, recordPrevious: Bool = true) throws {
        try withStateLock { try requireWritable() }
        guard data.count <= Self.maximumThemeBytes else { throw MotionThemeError.imageTooLarge }
        let document = try readThemeDocument(data: data)
        let importedImages = try resolveThemeImages(document.images, settings: document.settings)
        let owners = Self.frameOwners(in: document.settings)
        // Undo often restores a deletion or copy. Reuse only byte-identical
        // assets of the same type and owner, still subject to the combined quotas.
        if !recordPrevious {
            let reused = try withStateLock { () -> Bool in
                let currentOwners = Self.frameOwners(in: settings)
                guard importedImages.allSatisfy({ id, image in
                    currentOwners[id] == owners[id] && loadedAssets[id]?.pngData == image.data
                        && imageRecords[id]?.displayName == image.name
                }) else { return false }
                let removed = Set(imageRecords.keys).subtracting(importedImages.keys)
                try commit(settings: document.settings, replacing: removed, additions: [:], previous: previousTheme)
                return true
            }
            if reused { return }
        }
        var budget = ThemeImageProcessor.SequenceBudget()
        var normalized: [UUID: ThemeImageProcessor.NormalizedImage] = [:]
        var totalBytes = 0
        for layerID in Self.orderedImageIDs(document.settings) {
            guard let image = importedImages[layerID] else { continue }
            let decoded: ThemeImageProcessor.NormalizedImage
            do {
                decoded = try autoreleasepool {
                    if let owner = owners[layerID] {
                        return try ThemeImageProcessor.decodeSequencePNG(
                            image.data, displayName: image.name, layerID: owner,
                            budget: &budget, requireCanonical: false
                        )
                    }
                    return try ThemeImageProcessor.decodePortableImage(image.data, displayName: image.name)
                }
            } catch let error as MotionThemeError where Self.isSequenceValidationError(error) {
                throw error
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

        try withStateLock {
            let previous = recordPrevious
                ? PreviousThemeSnapshot(settings: settings, records: imageRecords)
                : previousTheme
            try commit(settings: document.settings, replacing: Set(imageRecords.keys),
                       additions: normalized, previous: previous)
        }
    }

    func restorePreviousTheme() throws {
        try withStateLock {
            guard !publishing else { throw MotionThemeError.writeBusy }
            guard let previousTheme else { throw MotionThemeError.noPreviousTheme }
            if loadWarning == nil {
                // If the current copy broke since launch, preserve it on explicit restore too.
                do { try checkCurrentFiles() } catch {
                    if loadWarning == nil { throw error }
                }
            }
            if loadWarning != nil { try rejectConflictingRecovery() }
            let source = failedSource ?? directory
            let restored = try loadSnapshot(
                settings: previousTheme.settings, records: Array(previousTheme.records.values), in: source
            )
            if loadWarning != nil {
                try recover(with: restored)
            } else {
                // The other editor may have saved while the rollback PNGs decoded.
                let writer = try lockDirectory(directory)
                defer { close(writer) }
                try checkCurrentFiles()
                let discarded = Array(imageRecords.values)
                try persistState(stateDocument(settings: restored.settings, records: restored.records,
                                               previousTheme: nil))
                install(restored, previous: nil)
                removeStoredImagesIfUnreferenced(discarded)
            }
        }
    }

    private func readThemeDocument(data: Data) throws -> ThemeDocument {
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
        guard document.version >= Self.sequenceVersion || !document.settings.usesFrameSequences else {
            throw MotionThemeError.invalidTheme
        }
        do {
            _ = try document.settings.validated()
        } catch {
            throw MotionThemeError.invalidSettings
        }
        return document
    }

    private static var emptyTheme: ThemeSnapshot {
        ThemeSnapshot(settings: MotionSettings(), records: [:], assets: [:])
    }

    private func install(
        _ current: ThemeSnapshot, previous: PreviousThemeSnapshot?, stamps: [UUID: FileStamp]? = nil
    ) {
        // Combine delivers willChange synchronously, before @Published changes
        // settings. Keep the entire outgoing generation readable until observers
        // return, including when only an image changes. A callback may populate
        // the old portable cache, so invalidate it *after* that notification.
        publishing = true
        defer { publishing = false }
        if current.settings == settings {
            objectWillChange.send()
        } else {
            settings = current.settings
        }
        imageRecords = current.records
        loadedAssets = current.assets
        imageStamps = stamps ?? current.records.compactMapValues {
            try? Self.stamp(at: storedImageURL(fileName: $0.fileName))
        }
        previousTheme = previous
        portableCache = nil
        failedSource = nil
        if loadWarning != nil { loadWarning = nil }
    }

    private func warn(source: URL, error: Error) {
        failedSource = source
        let action = source == directory ? "加载" : "迁移"
        let reason = (error as? MotionThemeError) ?? .unreadableTheme
        loadWarning = "主题\(action)失败，已暂停保存。\(reason.localizedDescription) 文件位置：\(source.path)"
    }

    // A draft belongs to the exact generation that was open when editing began.
    // A nil manifest means a first unsaved work, never a wildcard for a new file.
    private func matchesCurrent(_ candidate: ThemeSnapshot, manifest: Data) -> Bool {
        persistedData == manifest && candidate.settings == settings &&
            candidate.assets.count == loadedAssets.count && candidate.assets.allSatisfy { id, asset in
                loadedAssets[id]?.pngData == asset.pngData
            }
    }

    private func warnConflict(in source: URL) {
        failedSource = source
        loadWarning = "发现磁盘上的作品已变更，已暂停保存。请先保留或处理原稿，或明确放弃未保存的编辑后再重试加载。"
    }

    // A failed consistency check can mean another editor saved successfully.
    // Only damage warrants replacing the directory with a recovery snapshot.
    private func hasConflictingTheme(in source: URL) -> Bool {
        guard let data = try? Self.readFile(at: source.appendingPathComponent("state.json"),
                                            maximumBytes: Self.maximumStateBytes),
              let document = try? JSONDecoder().decode(StateDocument.self, from: data),
              document.format == Self.stateFormat, Self.supportedVersions.contains(document.version),
              document.version >= Self.sequenceVersion || !document.settings.usesFrameSequences,
              let disk = try? loadSnapshot(settings: document.settings, records: document.images, in: source)
        else { return false }
        return !matchesCurrent(disk, manifest: data)
    }

    private func rejectConflictingRecovery() throws {
        let source = failedSource ?? directory
        guard hasConflictingTheme(in: source) else { return }
        warnConflict(in: source)
        throw MotionThemeError.unreadableTheme
    }

    func retryLoad(preservingCurrent: Bool = false) {
        withStateLock {
            guard !publishing else { return }
            var source = directory
            var previous: PreviousThemeSnapshot?
            do {
                try checkDestination(directory)
                // A caller-provided path blocked by a regular file is a save failure,
                // not a damaged theme. Existing editors retain their retryable draft.
                if legacyDirectory == nil, persistedData == nil, failedSource == nil,
                   let info = try Self.metadata(directory), info.st_mode & S_IFMT == S_IFREG { return }
                // A directory (or a half-created images folder) is not a migration receipt.
                // A present but broken new manifest always takes priority over the old one.
                if try !Self.hasState(in: directory) {
                    if observedState == directory || persistedData != nil {
                        throw MotionThemeError.unreadableTheme
                    }
                    source = legacyDirectory ?? directory
                    if try legacyDirectory == nil || !Self.hasState(in: source) {
                        guard observedState == nil else { throw MotionThemeError.unreadableTheme }
                        if loadWarning != nil { install(Self.emptyTheme, previous: nil) }
                        return
                    }
                }
                if !preservingCurrent { observedState = source }
                let stateURL = source.appendingPathComponent("state.json")
                let data = try Self.readFile(at: stateURL, maximumBytes: Self.maximumStateBytes)
                let decoder = JSONDecoder()
                let envelope = try decoder.decode(DocumentEnvelope.self, from: data)
                guard envelope.format == Self.stateFormat else { throw MotionThemeError.invalidTheme }
                guard Self.supportedVersions.contains(envelope.version) else {
                    throw MotionThemeError.unsupportedVersion
                }
                let decoded = try? decoder.decode(StateDocument.self, from: data)
                let prior = decoded == nil
                    ? try? decoder.decode(RecoveryDocument.self, from: data).previousTheme
                    : decoded?.previousTheme
                if let prior, envelope.version >= Self.sequenceVersion || !prior.settings.usesFrameSequences {
                    previous = try? loadPreviousThemeSnapshot(settings: prior.settings, records: prior.images)
                }
                guard let document = decoded,
                      document.version >= Self.sequenceVersion || !document.settings.usesFrameSequences else {
                    throw MotionThemeError.invalidTheme
                }
                let current = try loadSnapshot(settings: document.settings, records: document.images, in: source)
                if preservingCurrent && (source != directory || !matchesCurrent(current, manifest: data)) {
                    warnConflict(in: source)
                    return
                }
                if source == directory {
                    persistedData = data
                    // A missing previous image is retryable after repair. It must not
                    // prevent editing a healthy current theme.
                    install(current, previous: previous)
                } else {
                    let prior = previous.flatMap {
                        try? loadSnapshot(settings: $0.settings, records: Array($0.records.values), in: source)
                    }
                    try activate(current, previous: prior, migrating: data)
                }
            } catch {
                if !preservingCurrent { previousTheme = previous }
                warn(source: source, error: error is DecodingError ? MotionThemeError.invalidTheme : error)
            }
        }
    }

    func recoverAsNew() throws {
        try withStateLock {
            guard !publishing else { throw MotionThemeError.writeBusy }
            guard loadWarning != nil else { throw MotionThemeError.invalidTheme }
            try rejectConflictingRecovery()
            try recover(with: Self.emptyTheme)
        }
    }

    private func recover(with current: ThemeSnapshot) throws {
        try checkDestination(directory)
        do {
            if let source = failedSource, source != directory {
                // The legacy app can still change its own directory after recovery.
                // Preserve the whole source, including bad JSON and orphan files.
                guard try Self.hasState(in: source), try !Self.hasState(in: directory) else {
                    throw MotionThemeError.unreadableTheme
                }
                let backup = backupURL()
                try fileManager.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fileManager.copyItem(at: source, to: backup)
            }
            try activate(current, previous: nil, migrating: nil)
        } catch let error as MotionThemeError {
            throw error
        } catch {
            throw MotionThemeError.writeFailed
        }
    }

    private func backupURL() -> URL {
        directory.deletingLastPathComponent().appendingPathComponent(
            "\(directory.lastPathComponent).backup-\(UUID().uuidString)", isDirectory: true
        )
    }

    // Stage siblings on the same volume. A single rename publishes the complete
    // set. On recovery the swap itself preserves the entire damaged directory.
    private func activate(_ current: ThemeSnapshot, previous: ThemeSnapshot?, migrating: Data?) throws {
        let stage = backupURL()
        let images = stage.appendingPathComponent("images", isDirectory: true)
        let state = stage.appendingPathComponent("state.json")
        try fileManager.createDirectory(at: stage.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: stage, withIntermediateDirectories: false)
        var published = false
        defer { if !published { try? fileManager.removeItem(at: stage) } }
        try fileManager.createDirectory(at: images, withIntermediateDirectories: false)
        var copied: [String: Data] = [:]
        for snapshot in [current, previous].compactMap({ $0 }) {
            for (id, record) in snapshot.records {
                guard let bytes = snapshot.assets[id]?.pngData else { throw MotionThemeError.invalidTheme }
                if let existing = copied[record.fileName] {
                    guard existing == bytes else { throw MotionThemeError.invalidTheme }
                    continue
                }
                let url = images.appendingPathComponent(record.fileName)
                try bytes.write(to: url, options: .withoutOverwriting)
                guard try Self.readFile(at: url, maximumBytes: Self.maximumStoredImageBytes) == bytes else {
                    throw MotionThemeError.writeFailed
                }
                copied[record.fileName] = bytes
            }
        }
        let prior = previous.map { PreviousThemeSnapshot(settings: $0.settings, records: $0.records) }
        let data = try Self.encode(stateDocument(
            settings: current.settings, records: current.records, previousTheme: prior
        ))
        guard data.count <= Self.maximumStateBytes else { throw MotionThemeError.invalidTheme }
        try data.write(to: state, options: .withoutOverwriting)
        guard try Self.readFile(at: state, maximumBytes: Self.maximumStateBytes) == data else {
            throw MotionThemeError.writeFailed
        }
        // Hold both inodes across the swap. When there is no target yet,
        // RENAME_EXCL arbitrates against a concurrent mkdir or first migration.
        let incoming = try lockDirectory(stage)
        defer { close(incoming) }
        let outgoing = try Self.directoryExists(directory) ? try lockDirectory(directory) : nil
        defer { if let outgoing { close(outgoing) } }
        if let migrating, let legacyDirectory {
            guard try Self.readFile(at: legacyDirectory.appendingPathComponent("state.json"),
                                    maximumBytes: Self.maximumStateBytes) == migrating else {
                throw MotionThemeError.unreadableTheme
            }
        }
        try checkDestination(directory)
        let replacingDamagedState = migrating == nil && failedSource == directory
        if replacingDamagedState {
            // Staging may take time. Recheck immediately before the destructive swap.
            try rejectConflictingRecovery()
        } else if try Self.hasState(in: directory) {
            throw MotionThemeError.writeFailed
        }
        let flags = outgoing != nil ? RENAME_SWAP : RENAME_EXCL
        guard renamex_np(stage.path, directory.path, UInt32(flags)) == 0 else {
            throw MotionThemeError.writeFailed
        }
        published = true
        persistedData = data
        install(current, previous: prior)
    }

    private func loadSnapshot(
        settings: MotionSettings,
        records documentRecords: [ImageRecord], in root: URL
    ) throws -> ThemeSnapshot {
        let (validatedSettings, records) = try validateThemeManifest(
            settings: settings,
            records: documentRecords
        )

        let folder = root.appendingPathComponent("images", isDirectory: true)
        if !records.isEmpty { _ = try Self.directoryExists(folder) }
        var images: [UUID: Asset] = [:]
        let owners = Self.frameOwners(in: validatedSettings)
        var budget = ThemeImageProcessor.SequenceBudget()
        var totalBytes = 0
        for record in documentRecords {
            let imageData = try Self.readFile(
                at: folder.appendingPathComponent(record.fileName),
                maximumBytes: Self.maximumStoredImageBytes
            )
            let stored = try autoreleasepool {
                if let owner = owners[record.layerID] {
                    return try ThemeImageProcessor.decodeSequencePNG(
                        imageData, displayName: record.displayName, layerID: owner,
                        budget: &budget, requireCanonical: true
                    )
                }
                return try ThemeImageProcessor.decodeStoredPNG(imageData, displayName: record.displayName)
            }
            let (nextTotal, overflow) = totalBytes.addingReportingOverflow(
                imageData.count
            )
            guard !overflow,
                  nextTotal <= Self.maximumTotalImageBytes else {
                throw MotionThemeError.imageTooLarge
            }
            totalBytes = nextTotal
            images[record.layerID] = stored
        }
        try Self.validateLoadedSequenceImages(images, settings: validatedSettings)
        return ThemeSnapshot(
            settings: validatedSettings,
            records: records,
            assets: images
        )
    }

    private func loadPreviousThemeSnapshot(
        settings: MotionSettings,
        records: [ImageRecord]
    ) throws -> PreviousThemeSnapshot {
        let (validatedSettings, validatedRecords) = try validateThemeManifest(
            settings: settings,
            records: records
        )
        return PreviousThemeSnapshot(
            settings: validatedSettings,
            records: validatedRecords
        )
    }

    private func validateThemeManifest(
        settings: MotionSettings,
        records documentRecords: [ImageRecord]
    ) throws -> (MotionSettings, [UUID: ImageRecord]) {
        let validatedSettings = try settings.validated()
        let expectedIDs = Self.imageIDs(in: validatedSettings)
        guard documentRecords.count <= expectedIDs.count else {
            throw MotionThemeError.invalidTheme
        }

        var records: [UUID: ImageRecord] = [:]
        for record in documentRecords {
            guard expectedIDs.contains(record.layerID),
                  records[record.layerID] == nil,
                  Self.isSafeStoredFileName(record.fileName),
                  Self.isValidDisplayName(record.displayName) else {
                throw MotionThemeError.invalidTheme
            }
            records[record.layerID] = record
        }
        guard Set(Self.frameOwners(in: validatedSettings).keys).isSubset(of: records.keys) else {
            throw MotionThemeError.invalidTheme
        }
        return (validatedSettings, records)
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
            persistedData = data
        } catch MotionThemeError.invalidTheme {
            throw MotionThemeError.invalidTheme
        } catch {
            throw MotionThemeError.writeFailed
        }
    }

    private func prepareDirectories() throws {
        do {
            try checkDestination(directory)
            _ = try Self.directoryExists(directory)
            _ = try Self.directoryExists(storedImagesDirectory)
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

    private func removeStoredImagesIfUnreferenced(_ candidates: [ImageRecord]) {
        withStateLock {
            var referencedNames = Set(imageRecords.values.map(\.fileName))
            if let previousTheme {
                referencedNames.formUnion(previousTheme.records.values.map(\.fileName))
            }
            var removedNames: Set<String> = []
            for record in candidates
                where !referencedNames.contains(record.fileName)
                && removedNames.insert(record.fileName).inserted {
                removeStoredImage(record)
            }
        }
    }

    private func stateDocument(
        settings: MotionSettings,
        records: [UUID: ImageRecord],
        previousTheme: PreviousThemeSnapshot?
    ) -> StateDocument {
        let previousDocument = previousTheme.map { snapshot in
            PreviousThemeDocument(
                settings: snapshot.settings,
                images: orderedRecords(snapshot.records, for: snapshot.settings)
            )
        }
        return StateDocument(
            format: Self.stateFormat,
            version: max(Self.version(for: settings), previousTheme.map { Self.version(for: $0.settings) } ?? Self.legacyVersion),
            settings: settings,
            images: orderedRecords(records, for: settings),
            previousTheme: previousDocument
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

    // Each open has a distinct advisory lock, including within one process.
    // The directory survives atomic state.json replacements. No sidecar files
    // or shared temporary-directory locks, and no waiting on the UI thread.
    private func lockDirectory(_ root: URL, create: Bool = false) throws -> Int32 {
        try checkDestination(root)
        if create, try !Self.directoryExists(root) {
            do {
                try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
            } catch {
                // Another first writer may have created it concurrently.
                guard (try? Self.directoryExists(root)) == true else { throw MotionThemeError.writeFailed }
            }
        }
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw MotionThemeError.writeFailed }
        do {
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                throw errno == EWOULDBLOCK ? MotionThemeError.writeBusy : MotionThemeError.writeFailed
            }
            // A migration could have swapped this inode out between open and flock.
            var held = stat()
            guard fstat(fd, &held) == 0, let live = try Self.metadata(root),
                  live.st_dev == held.st_dev, live.st_ino == held.st_ino else {
                throw MotionThemeError.writeBusy
            }
            return fd
        } catch {
            close(fd)
            throw error
        }
    }

    // lstat distinguishes absence from permission errors and dangling links.
    private static func metadata(_ url: URL) throws -> stat? {
        var info = stat()
        if lstat(url.path, &info) == 0 { return info }
        if errno == ENOENT { return nil }
        if errno == ENOTDIR { throw MotionThemeError.writeFailed }
        throw MotionThemeError.unreadableTheme
    }

    private static func directoryExists(_ url: URL) throws -> Bool {
        guard let info = try metadata(url) else { return false }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw MotionThemeError.writeFailed }
        return true
    }

    private static func hasState(in root: URL) throws -> Bool {
        guard try directoryExists(root) else { return false }
        return try metadata(root.appendingPathComponent("state.json")) != nil
    }

    private func checkDestination(_ url: URL) throws {
        guard let legacyDirectory else { return }
        let source = legacyDirectory.resolvingSymlinksInPath().path.lowercased() + "/"
        let destination = url.resolvingSymlinksInPath().path.lowercased() + "/"
        guard !destination.hasPrefix(source), !source.hasPrefix(destination) else {
            throw MotionThemeError.invalidDestination
        }
    }

    private struct FileStamp: Equatable {
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int
    }

    private static func stamp(at url: URL) throws -> FileStamp {
        guard let info = try metadata(url), info.st_mode & S_IFMT == S_IFREG else {
            throw MotionThemeError.unreadableTheme
        }
        return FileStamp(inode: info.st_ino, size: info.st_size,
                         seconds: info.st_ctimespec.tv_sec, nanos: info.st_ctimespec.tv_nsec)
    }

    // Detect changes since load without running ImageIO for every slider tick.
    private func checkCurrentFiles() throws {
        try checkDestination(directory)
        let state = directory.appendingPathComponent("state.json")
        if let info = try Self.metadata(directory), info.st_mode & S_IFMT != S_IFDIR {
            throw MotionThemeError.writeFailed
        }
        if let info = try Self.metadata(state), info.st_mode & S_IFMT == S_IFDIR {
            throw MotionThemeError.writeFailed
        }
        do {
            if let persistedData {
                guard try Self.readFile(at: state, maximumBytes: Self.maximumStateBytes) == persistedData else {
                    throw MotionThemeError.unreadableTheme
                }
            } else if try Self.hasState(in: directory) {
                throw MotionThemeError.unreadableTheme
            }
            if !imageRecords.isEmpty { _ = try Self.directoryExists(storedImagesDirectory) }
            for (id, record) in imageRecords {
                let url = storedImageURL(fileName: record.fileName)
                let stamp = try Self.stamp(at: url)
                guard imageStamps[id] != stamp else { continue }
                let data = try Self.readFile(at: url, maximumBytes: Self.maximumStoredImageBytes)
                guard data == loadedAssets[id]?.pngData else { throw MotionThemeError.unsupportedImage }
                imageStamps[id] = stamp
            }
        } catch {
            if hasConflictingTheme(in: directory) {
                warnConflict(in: directory)
            } else {
                warn(source: directory, error: error)
            }
            throw error
        }
    }

    private func orderedRecords(
        _ records: [UUID: ImageRecord],
        for settings: MotionSettings
    ) -> [ImageRecord] {
        Self.orderedImageIDs(settings).compactMap { records[$0] }
    }

    private static func orderedLayerIDs(_ settings: MotionSettings) -> [UUID] {
        MotionPart.allCases.flatMap { part in
            settings.layers(for: part).map(\.id)
        }
    }

    private static func layerIDs(in settings: MotionSettings) -> Set<UUID> {
        Set(orderedLayerIDs(settings))
    }

    private static func isSequenceValidationError(_ error: MotionThemeError) -> Bool {
        switch error {
        case .unsupportedSequenceImage, .sequenceSizeMismatch, .sequencePixelBudgetExceeded:
            return true
        default:
            return false
        }
    }

    private static func version(for settings: MotionSettings) -> Int {
        if settings.usesFrameSequences { return sequenceVersion }
        return settings.usesCustomMotion ? customMotionVersion : legacyVersion
    }

    private static func orderedImageIDs(_ settings: MotionSettings) -> [UUID] {
        MotionPart.allCases.flatMap { part in
            settings.layers(for: part).flatMap { layer in
                layer.frames.isEmpty ? [layer.id] : layer.frames.map(\.id)
            }
        }
    }

    private static func imageIDs(in settings: MotionSettings) -> Set<UUID> {
        Set(orderedImageIDs(settings))
    }

    private static func frameOwners(in settings: MotionSettings) -> [UUID: UUID] {
        var owners: [UUID: UUID] = [:]
        for part in MotionPart.allCases {
            for layer in settings.layers(for: part) {
                for frame in layer.frames { owners[frame.id] = layer.id }
            }
        }
        return owners
    }

    private static func thumbnailID(for id: UUID, in settings: MotionSettings) -> UUID {
        for part in MotionPart.allCases {
            if let layer = settings.layers(for: part).first(where: { $0.id == id }) {
                return layer.frames.first?.id ?? id
            }
        }
        return id
    }

    private static func validateLoadedSequenceImages(_ images: [UUID: Asset], settings: MotionSettings) throws {
        var budget = ThemeImageProcessor.SequenceBudget()
        for (frameID, owner) in frameOwners(in: settings) {
            guard let image = images[frameID]?.image else { throw MotionThemeError.invalidTheme }
            try budget.accept(width: image.width, height: image.height, orientation: 1, layerID: owner)
        }
    }

    private func resolveThemeImages(
        _ images: [ThemeImage],
        settings: MotionSettings
    ) throws -> [UUID: ThemeImage] {
        let expectedIDs = Self.imageIDs(in: settings)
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
        guard Set(Self.frameOwners(in: settings).keys).isSubset(of: resolved.keys) else {
            throw MotionThemeError.invalidTheme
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
            let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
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
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    private static var legacyDefaultDirectory: URL {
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

    // Cumulative limit across all sequence assets in one theme (or one new
    // sequence during replacement), checked on pre-thumbnail source pixels.
    // At most 32 1024² frames, even for highly compressible PNGs.
    struct SequenceBudget {
        private static let maximumPixels: Int64 = 32 * 1024 * 1024
        private var usedPixels: Int64 = 0
        private var dimensions: [UUID: (width: Int, height: Int)] = [:]

        mutating func accept(width: Int, height: Int, orientation: Int, layerID: UUID) throws {
            let oriented = (width: orientation >= 5 ? height : width,
                            height: orientation >= 5 ? width : height)
            if let expected = dimensions[layerID],
               expected.width != oriented.width || expected.height != oriented.height {
                throw MotionThemeError.sequenceSizeMismatch
            }
            let (pixels, overflow) = Int64(width).multipliedReportingOverflow(by: Int64(height))
            guard !overflow, pixels > 0, pixels <= Self.maximumPixels - usedPixels else {
                throw MotionThemeError.sequencePixelBudgetExceeded
            }
            usedPixels += pixels
            dimensions[layerID] = oriented
        }
    }

    static func decodeSequencePNG(
        _ data: Data,
        displayName: String,
        layerID: UUID,
        budget: inout SequenceBudget,
        requireCanonical: Bool,
        alwaysNormalize: Bool = false
    ) throws -> NormalizedImage {
        guard isPNG(data) else { throw MotionThemeError.unsupportedSequenceImage }
        var nextBudget = budget
        do {
            let inspected = try inspect(data) { width, height, orientation in
                if requireCanonical,
                   orientation != 1 || width > normalizedMaximumDimension || height > normalizedMaximumDimension {
                    throw MotionThemeError.unsupportedSequenceImage
                }
                try nextBudget.accept(width: width, height: height, orientation: orientation, layerID: layerID)
            }
            let result = NormalizedImage(
                image: inspected.image,
                pngData: !alwaysNormalize && isCanonicalPNG(inspected) ? data : try encodePNG(inspected.image),
                displayName: sanitizedDisplayName(displayName)
            )
            budget = nextBudget
            return result
        } catch MotionThemeError.unsupportedImage {
            throw MotionThemeError.unsupportedSequenceImage
        }
    }

    // ImageIO normally rejects multi-image files by image count. Explicitly
    // reject APNG animation chunks (including one-frame APNG) and trailing
    // concatenated images, independent of the host's ImageIO APNG support.
    private static func isSinglePNG(_ data: Data) -> Bool {
        guard isPNG(data) else { return false }
        return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            var offset = 8
            while bytes.count - offset >= 12 {
                let length = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16
                    | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
                guard length <= bytes.count - offset - 12 else { return false }
                let type = UInt32(bytes[offset + 4]) << 24 | UInt32(bytes[offset + 5]) << 16
                    | UInt32(bytes[offset + 6]) << 8 | UInt32(bytes[offset + 7])
                if offset == 8, type != 0x49484452 { return false } // IHDR
                switch type {
                case 0x6163544C, 0x6663544C, 0x66644154: // acTL, fcTL, fdAT
                    return false
                case 0x49454E44: // IEND
                    return length == 0 && offset + 12 == bytes.count
                default:
                    offset += 12 + length
                }
            }
            return false
        }
    }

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

    private static func inspect(
        _ data: Data,
        validateBeforeDecode: ((Int, Int, Int) throws -> Void)? = nil
    ) throws -> InspectedImage {
        let png = isPNG(data)
        let jpeg = isJPEG(data)
        guard !data.isEmpty,
              (png && isSinglePNG(data)) || jpeg,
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

        try validateBeforeDecode?(width, height, orientation)
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: normalizedMaximumDimension,
            kCGImageSourceShouldCacheImmediately: false,
        ] as CFDictionary
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw MotionThemeError.unsupportedImage
        }
        if CGImageSourceGetStatusAtIndex(source, 0) != .statusComplete {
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
