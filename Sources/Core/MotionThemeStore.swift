import Combine
import CoreGraphics
import Foundation
import ImageIO

enum MotionPart: String, CaseIterable, Codable {
    case paw
    case head
}

struct MotionSettings: Codable, Equatable {
    var pawSize: Double = 19
    var headSize: Double = 96
    var pawDuration: Double = 0.62
    var headDuration: Double = 2.4

    static let pawSizeRange = 8.0...64.0
    static let headSizeRange = 40.0...160.0
    static let pawDurationRange = 0.2...2.0
    static let headDurationRange = 0.6...5.0

    func validated() throws -> MotionSettings {
        guard pawSize.isFinite,
              headSize.isFinite,
              pawDuration.isFinite,
              headDuration.isFinite,
              Self.pawSizeRange.contains(pawSize),
              Self.headSizeRange.contains(headSize),
              Self.pawDurationRange.contains(pawDuration),
              Self.headDurationRange.contains(headDuration) else {
            throw MotionThemeError.invalidSettings
        }
        return self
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
        let part: MotionPart
        let fileName: String
        let displayName: String
    }

    private struct StateDocument: Codable {
        let format: String
        let version: Int
        let settings: MotionSettings
        let images: [ImageRecord]
    }

    private struct ThemeDocument: Codable {
        let format: String
        let version: Int
        let settings: MotionSettings
        let images: [ThemeImage]
    }

    private struct ThemeImage: Codable {
        let part: MotionPart
        let name: String
        let data: Data
    }

    private static let stateFormat = "cute-power-motion-theme-state"
    private static let themeFormat = "cute-power-motion-theme"
    private static let version = 1
    private static let maximumStateBytes = 64 * 1024
    private static let maximumSourceImageBytes = 16 * 1024 * 1024
    private static let maximumStoredImageBytes = 8 * 1024 * 1024
    private static let maximumThemeBytes = 32 * 1024 * 1024

    private let directory: URL
    private let fileManager = FileManager.default
    private let stateLock = NSRecursiveLock()
    private var imageRecords: [MotionPart: ImageRecord] = [:]
    private var loadedImages: [MotionPart: CGImage] = [:]

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
        self.settings = MotionSettings()
        loadPersistedState()
    }

    func update(_ settings: MotionSettings) throws {
        let validated = try settings.validated()
        try withStateLock {
            guard validated != self.settings else { return }
            let document = stateDocument(settings: validated, records: imageRecords)
            try persistState(document)
            self.settings = validated
        }
    }

    func image(for part: MotionPart) -> CGImage? {
        withStateLock { loadedImages[part] }
    }

    func imageName(for part: MotionPart) -> String? {
        withStateLock { imageRecords[part]?.displayName }
    }

    func replaceImage(for part: MotionPart, with url: URL) throws {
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
            displayName: Self.displayName(for: url, part: part)
        )
        try prepareDirectories()
        let fileName = Self.newFileName(for: part)
        let imageURL = storedImageURL(fileName: fileName)
        try writeAtomically(normalized.pngData, to: imageURL)

        let oldRecord: ImageRecord?
        do {
            oldRecord = try withStateLock {
                var records = imageRecords
                var images = loadedImages
                let old = records.updateValue(
                    ImageRecord(part: part, fileName: fileName, displayName: normalized.displayName),
                    forKey: part
                )
                images[part] = normalized.image
                let document = stateDocument(settings: settings, records: records)
                try persistState(document)
                objectWillChange.send()
                imageRecords = records
                loadedImages = images
                return old
            }
        } catch {
            try? fileManager.removeItem(at: imageURL)
            throw error
        }
        removeStoredImage(oldRecord)
    }

    func restoreImage(for part: MotionPart) throws {
        let oldRecord = try withStateLock { () -> ImageRecord? in
            var records = imageRecords
            guard let old = records.removeValue(forKey: part) else { return nil }
            var images = loadedImages
            images.removeValue(forKey: part)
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
            let images = try MotionPart.allCases.compactMap { part -> ThemeImage? in
                guard let record = imageRecords[part] else { return nil }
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
                    return ThemeImage(part: part, name: stored.displayName, data: stored.pngData)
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
        var importedImages: [MotionPart: ThemeImage] = [:]
        var normalized: [MotionPart: ThemeImageProcessor.NormalizedImage] = [:]
        for image in document.images {
            guard importedImages[image.part] == nil,
                  image.data.count <= Self.maximumStoredImageBytes,
                  Self.isValidDisplayName(image.name) else {
                throw MotionThemeError.invalidTheme
            }
            importedImages[image.part] = image
            do {
                normalized[image.part] = try ThemeImageProcessor.decodePortableImage(
                    image.data,
                    displayName: image.name
                )
            } catch {
                throw MotionThemeError.unsupportedImage
            }
        }

        try prepareDirectories()
        var newURLs: [URL] = []
        var committedRecords: [MotionPart: ImageRecord] = [:]
        do {
            for part in MotionPart.allCases {
                guard let image = normalized[part] else { continue }
                let fileName = Self.newFileName(for: part)
                let imageURL = storedImageURL(fileName: fileName)
                try writeAtomically(image.pngData, to: imageURL)
                newURLs.append(imageURL)
                committedRecords[part] = ImageRecord(
                    part: part,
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
                for part in MotionPart.allCases {
                    records.removeValue(forKey: part)
                    images.removeValue(forKey: part)
                    if let record = committedRecords[part] {
                        records[part] = record
                        images[part] = normalized[part]?.image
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
            document = try JSONDecoder().decode(ThemeDocument.self, from: data)
        } catch {
            throw MotionThemeError.invalidTheme
        }
        guard document.format == Self.themeFormat else {
            throw MotionThemeError.invalidTheme
        }
        guard document.version == Self.version else {
            throw MotionThemeError.unsupportedVersion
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
            guard document.version == Self.version else {
                throw MotionThemeError.unsupportedVersion
            }
            let nextSettings = try document.settings.validated()

            var records: [MotionPart: ImageRecord] = [:]
            var images: [MotionPart: CGImage] = [:]
            for record in document.images {
                guard records[record.part] == nil,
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
                records[record.part] = record
                images[record.part] = stored.image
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

    private func ordered<T>(_ records: [MotionPart: T]) -> [T] {
        MotionPart.allCases.compactMap { part in
            records[part]
        }
    }

    private func stateDocument(
        settings: MotionSettings,
        records: [MotionPart: ImageRecord]
    ) -> StateDocument {
        StateDocument(
            format: Self.stateFormat,
            version: Self.version,
            settings: settings,
            images: ordered(records)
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

    private static func newFileName(for part: MotionPart) -> String {
        "\(part.rawValue)-\(UUID().uuidString.lowercased()).png"
    }

    private static func displayName(for url: URL, part: MotionPart) -> String {
        let name = url.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "\(part.rawValue).png" : name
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
