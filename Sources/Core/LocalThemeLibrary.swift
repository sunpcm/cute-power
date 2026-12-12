import Foundation
import CoreGraphics
import CryptoKit

/// Each work is an immutable portable theme with independent metadata.
/// The backup queue is only an eviction permit, never a source of works.
struct LocalThemeLibrary {
    enum ID: Hashable {
        case original
        case preset(BuiltInMotionTheme)
        case saved(UUID)

        var isSaved: Bool {
            if case .saved = self { return true }
            return false
        }

        fileprivate var key: String {
            switch self {
            case .original: return "original"
            case .preset(let theme): return theme.rawValue
            case .saved(let uuid): return uuid.uuidString
            }
        }
    }

    struct Item: Identifiable, Equatable {
        let id: ID
        fileprivate var info: Metadata
        fileprivate(set) var automatic = false

        var name: String { info.name }
        var favorite: Bool { info.favorite }
        var lastUsed: Date? { info.lastUsed }
    }

    struct Catalog {
        var items: [Item] = []
        var unreadable = 0

        var recent: [Item] {
            items.filter { $0.lastUsed != nil }.sorted {
                ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast)
            }
        }
    }

    struct Snapshot {
        let data: Data
        let settings: MotionSettings
        /// Only keep a thumbnail source for each layer, including the first
        /// frame of a sequence. The portable bytes retain every frame.
        let images: [UUID: CGImage]
    }

    fileprivate struct Metadata: Codable, Equatable {
        let version: Int
        let key: String
        var name: String
        var favorite = false
        var lastUsed: Date?
        let created: Date
        let digest: Data?
        var backup = false

        var registration: Metadata {
            var entry = self
            entry.lastUsed = nil
            return entry
        }
    }

    enum Failure: LocalizedError {
        case invalidName, damaged, readOnly, unsafePath, changed, protection

        var errorDescription: String? {
            switch self {
            case .invalidName: return "请用 1–40 个字命名，避免换行、斜杠和冒号。"
            case .damaged: return "这份主题不完整或已损坏。原文件已保留，可重新导入备份。"
            case .readOnly: return "内置主题不能改名或删除，请先复制一份。"
            case .unsafePath: return "无法安全访问这个位置，请检查本地文件夹和权限。"
            case .protection: return "未能安全备份当前作品，已中止切换。请检查磁盘空间及主题库权限，或先导出当前作品。"
            case .changed: return "主题已在其他位置变更，请刷新后再试。"
            }
        }
    }

    static var defaultDirectory: URL {
        let manager = FileManager.default
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("cute-power/Library", isDirectory: true)
    }

    private let directory: URL
    private let bundle: Bundle
    private let files = FileManager.default
    private static let themeLimit = 32 * 1024 * 1024
    private static let infoLimit = 4096

    init(directory: URL = LocalThemeLibrary.defaultDirectory, bundle: Bundle = .main) {
        self.directory = directory
        self.bundle = bundle
    }

    static func checkedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
            .union(CharacterSet(charactersIn: "/:\\"))
        guard !name.isEmpty, name != ".", name != "..",
              name.count <= 40, name.utf8.count <= 200,
              name.rangeOfCharacter(from: forbidden) == nil else { throw Failure.invalidName }
        return name
    }

    private func folder(_ id: ID) -> URL {
        bucket(String(id.key.prefix(2))).appendingPathComponent(id.key, isDirectory: true)
    }

    private func bucket(_ prefix: String) -> URL {
        directory.appendingPathComponent(prefix, isDirectory: true)
    }

    private func entries(in prefix: String) throws -> [ID] {
        let url = bucket(prefix)
        try ensureDirectory(url)
        return try files.contentsOfDirectory(atPath: url.path).compactMap {
            guard $0.hasPrefix(prefix), let uuid = UUID(uuidString: $0), uuid.uuidString == $0 else { return nil }
            return ID.saved(uuid)
        }
    }

    private func infoURL(_ id: ID) -> URL {
        id.isSaved ? folder(id).appendingPathComponent("info.json")
            : directory.appendingPathComponent(id.key + ".json")
    }

    private func themeURL(_ id: ID) -> URL {
        folder(id).appendingPathComponent("theme.cutepower")
    }

    private func ensureDirectory(_ url: URL, create: Bool = false) throws {
        guard url.isFileURL else { throw Failure.unsafePath }
        if create {
            try files.createDirectory(at: url, withIntermediateDirectories: true,
                                      attributes: [.posixPermissions: 0o700])
        }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw Failure.unsafePath }
    }

    private func prepare() throws {
        try ensureDirectory(directory.deletingLastPathComponent(), create: true)
        try ensureDirectory(directory, create: true)
    }

    private func read(_ url: URL, limit: Int) throws -> Data {
        guard url.isFileURL else { throw Failure.unsafePath }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size > 0, size <= limit else { throw Failure.damaged }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: limit + 1), data.count == size else { throw Failure.damaged }
        return data
    }

    private func loadInfo(_ id: ID) throws -> Metadata {
        if id.isSaved {
            try ensureDirectory(folder(id).deletingLastPathComponent())
            try ensureDirectory(folder(id))
        }
        let data = try read(infoURL(id), limit: Self.infoLimit)
        let info = try JSONDecoder().decode(Metadata.self, from: data)
        guard info.version == 1, info.key == id.key, try Self.checkedName(info.name) == info.name,
              id.isSaved ? info.digest?.count == 32 : info.digest == nil else { throw Failure.damaged }
        return info
    }

    private func builtIn(_ id: ID) -> Item {
        let name: String
        if case .preset(let theme) = id { name = theme.title } else { name = "原版" }
        return Item(id: id, info: Metadata(version: 1, key: id.key, name: name, created: .distantPast, digest: nil))
    }

    func catalog() throws -> Catalog {
        try prepare()
        let names = try files.contentsOfDirectory(atPath: directory.path)
        var result = Catalog()
        let queue: [Metadata]
        do { queue = try registeredBackups() }
        catch { queue = []; result.unreadable += 1 }
        for prefix in names where prefix.count == 2 && UInt8(prefix, radix: 16) != nil {
            do {
                for id in try entries(in: prefix) {
                    do {
                        let info = try loadInfo(id)
                        result.items.append(Item(id: id, info: info, automatic: queue.contains(info.registration)))
                    } catch { result.unreadable += 1 }
                }
            } catch { result.unreadable += 1 }
        }
        result.items.sort { $0.info.created > $1.info.created }
        for id in [ID.original] + BuiltInMotionTheme.allCases.map(ID.preset) {
            var item = builtIn(id)
            if names.contains(infoURL(id).lastPathComponent) {
                do {
                    let info = try loadInfo(id)
                    guard info.name == item.name else { throw Failure.damaged }
                    item.info = info
                } catch {
                    // Bad preferences must never hide the bundled artwork.
                    result.unreadable += 1
                }
            }
            result.items.append(item)
        }
        return result
    }

    /// The store is the sole parser/normalizer for v1–4, PNGs and frame budgets.
    /// Neither browsing nor importing into the library touches the live store.
    private func validated<T>(_ data: Data, _ body: (MotionThemeStore) throws -> T) throws -> T {
        guard !data.isEmpty, data.count <= Self.themeLimit else { throw Failure.damaged }
        let scratch = files.temporaryDirectory.appendingPathComponent("cute-power-library-\(UUID())")
        try files.createDirectory(at: scratch, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: scratch) }
        let store = MotionThemeStore(directory: scratch)
        try store.importTheme(data: data, recordPrevious: false)
        return try body(store)
    }

    func snapshot(for item: Item) throws -> Snapshot {
        let data: Data
        switch item.id {
        case .original:
            data = try MotionThemeStore.originalThemeData()
        case .preset(let preset):
            data = try read(preset.url(in: bundle), limit: Self.themeLimit)
        case .saved:
            try prepare()
            guard try loadInfo(item.id) == item.info else { throw Failure.changed }
            data = try read(themeURL(item.id), limit: Self.themeLimit)
            guard Data(SHA256.hash(data: data)) == item.info.digest else { throw Failure.damaged }
        }
        return try validated(data) { store in
            var images: [UUID: CGImage] = [:]
            for part in MotionPart.allCases {
                for layer in store.settings.layers(for: part) {
                    images[layer.id] = store.image(for: layer.id)
                }
            }
            let portable = item.id.isSaved ? data : try store.themeData()
            return Snapshot(data: portable, settings: store.settings, images: images)
        }
    }

    @discardableResult
    func save(name: String, data: Data) throws -> Item {
        let title = try Self.checkedName(name)
        let bytes = try validated(data) { try $0.themeData() }
        return try insert(title, bytes: bytes, digest: Data(SHA256.hash(data: bytes)))
    }

    func duplicate(_ item: Item, name: String) throws -> Item {
        let title = try Self.checkedName(name)
        let data = try snapshot(for: item).data
        return try insert(title, bytes: data, digest: Data(SHA256.hash(data: data)))
    }

    private func insert(_ title: String, bytes: Data, digest: Data, backup: Bool = false) throws -> Item {
        try prepare()
        // Partition by the first digest byte so switching never lists the entire library.
        let prefix = String(format: "%02X", digest[0])
        try ensureDirectory(bucket(prefix), create: true)
        var uuid = UUID().uuid
        uuid.0 = digest[0]
        let id = ID.saved(UUID(uuid: uuid))
        let info = Metadata(version: 1, key: id.key, name: title, created: Date(),
                            digest: digest, backup: backup)
        let staging = directory.appendingPathComponent(".pending-\(id.key)", isDirectory: true)
        try files.createDirectory(at: staging, withIntermediateDirectories: false,
                                  attributes: [.posixPermissions: 0o700])
        do {
            try bytes.write(to: staging.appendingPathComponent("theme.cutepower"))
            try JSONEncoder().encode(info).write(to: staging.appendingPathComponent("info.json"))
            try files.moveItem(at: staging, to: folder(id))
        } catch {
            try? files.removeItem(at: staging)
            throw error
        }
        return Item(id: id, info: info)
    }

    func importTheme(from url: URL, name: String) throws -> Item {
        guard url.pathExtension.lowercased() == "cutepower" else { throw MotionThemeError.invalidDestination }
        return try save(name: name, data: read(url, limit: Self.themeLimit))
    }

    func export(_ item: Item, to url: URL) throws {
        let target = url.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        let root = directory.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        guard url.isFileURL, url.pathExtension.lowercased() == "cutepower",
              !target.hasPrefix(root + "/") else { throw MotionThemeError.invalidDestination }
        try snapshot(for: item).data.write(to: url, options: .atomic)
    }

    @discardableResult
    func update(_ item: Item, name: String? = nil, favorite: Bool? = nil, used: Date? = nil) throws -> Item {
        var next = item
        if let name {
            guard item.id.isSaved else { throw Failure.readOnly }
            next.info.name = try Self.checkedName(name)
        }
        if let favorite { next.info.favorite = favorite }
        if name != nil || favorite == true {
            next.info.backup = false
            next.automatic = false
        }
        if let used { next.info.lastUsed = used }
        try prepare()
        let url = infoURL(item.id)
        if item.id.isSaved || files.fileExists(atPath: url.path) {
            guard try loadInfo(item.id) == item.info else { throw Failure.changed }
        }
        try JSONEncoder().encode(next.info).write(to: url, options: .atomic)
        return next
    }

    func delete(_ item: Item) throws {
        guard item.id.isSaved else { throw Failure.readOnly }
        try prepare()
        guard try loadInfo(item.id) == item.info else { throw Failure.changed }
        let url = folder(item.id)
        let contents = try files.contentsOfDirectory(atPath: url.path)
        guard Set(contents).isSubset(of: ["theme.cutepower", "info.json", ".DS_Store"]) else {
            throw Failure.unsafePath
        }
        for name in contents {
            let values = try url.appendingPathComponent(name).resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw Failure.unsafePath }
        }
        try files.removeItem(at: url)
    }
}

extension LocalThemeLibrary {
    private static let backupLimit = 5
    private static let switchLock = NSRecursiveLock()
    private static var applying: ID?
    private static var bundledDigests: [URL: Set<Data>] = [:]

    // The app may use different library instances for its window and switch hook.
    // Keep the selected backup alive until the synchronous apply callback returns.
    func whileApplying(_ item: Item, perform: () throws -> Void) rethrows {
        Self.switchLock.lock()
        let previous = Self.applying
        Self.applying = item.id
        defer {
            Self.applying = previous
            Self.switchLock.unlock()
        }
        try perform()
    }

    private var registrationURL: URL { directory.appendingPathComponent("backups.json") }

    private func registeredBackups() throws -> [Metadata] {
        guard files.fileExists(atPath: registrationURL.path) else { return [] }
        let bytes = try read(registrationURL, limit: Self.infoLimit * Self.backupLimit)
        let queue = try JSONDecoder().decode([Metadata].self, from: bytes)
        guard queue.count <= Self.backupLimit, Set(queue.map(\.key)).count == queue.count,
              queue.allSatisfy({ $0.backup && !$0.favorite && $0.name.hasPrefix("自动备份 ") &&
                  $0.digest?.count == 32 && UUID(uuidString: $0.key)?.uuidString == $0.key })
        else { throw Failure.damaged }
        return queue
    }

    private func isBuiltIn(_ digest: Data) throws -> Bool {
        if let cached = Self.bundledDigests[bundle.bundleURL] { return cached.contains(digest) }
        var known: Set<Data> = [Data(SHA256.hash(data: try MotionThemeStore.originalThemeData()))]
        for preset in BuiltInMotionTheme.allCases {
            guard let bytes = try? read(preset.url(in: bundle), limit: Self.themeLimit),
                  let normalized = try? validated(bytes, { try $0.themeData() }) else { continue }
            known.insert(Data(SHA256.hash(data: bytes)))
            known.insert(Data(SHA256.hash(data: normalized)))
        }
        Self.bundledDigests[bundle.bundleURL] = known
        return known.contains(digest)
    }

    private func intact(_ id: ID, digest: Data) -> Bool {
        guard let data = try? read(themeURL(id), limit: Self.themeLimit) else { return false }
        return Data(SHA256.hash(data: data)) == digest
    }

    /// Exclusively for fresh, already validated MotionThemeStore.themeData().
    /// User-supplied documents always enter via save/importTheme instead.
    func protectBeforeSwitch(_ data: Data) throws {
        Self.switchLock.lock()
        defer { Self.switchLock.unlock() }
        do {
            guard !data.isEmpty, data.count <= Self.themeLimit else { throw Failure.damaged }
            let digest = Data(SHA256.hash(data: data))
            if try isBuiltIn(digest) { return }
            try prepare()
            let prefix = String(format: "%02X", digest[0])
            if files.fileExists(atPath: bucket(prefix).path) {
                for id in try entries(in: prefix) {
                    guard let info = try? loadInfo(id), info.digest == digest else { continue }
                    if intact(id, digest: digest) { return }
                }
            }

            // A missing registration, changed metadata, favorite or damaged file
            // never grants permission to remove an entry. Only hash a candidate
            // when we actually need its slot.
            var queue = try registeredBackups().compactMap { registered -> Item? in
                guard let uuid = UUID(uuidString: registered.key) else { return nil }
                let id = ID.saved(uuid)
                guard let info = try? loadInfo(id), info.registration == registered else { return nil }
                return Item(id: id, info: info, automatic: true)
            }
            var victim: Item?
            if queue.count == Self.backupLimit,
               let slot = queue.firstIndex(where: { $0.id != Self.applying }) {
                let oldest = queue.remove(at: slot)
                if let hash = oldest.info.digest, intact(oldest.id, digest: hash) { victim = oldest }
            }

            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
            let name = "自动备份 " + formatter.string(from: Date())
            let item = try insert(name, bytes: data, digest: digest, backup: true)
            queue.append(item)
            // First publish the new copy and its registration. On failure an
            // unregistered copy stays discoverable but cannot ever be evicted.
            try JSONEncoder().encode(queue.map { $0.info.registration })
                .write(to: registrationURL, options: .atomic)
            if let victim { try delete(victim) }
        } catch {
            throw Failure.protection
        }
    }
}
