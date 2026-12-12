import Foundation

/// Owns the temporary store for a single preset preview. Keep the session
/// alive for as long as its store is displayed by the preview canvas.
final class MotionPresetPreviewSession {
    let store: MotionThemeStore

    private let directory: URL

    convenience init(theme: BuiltInMotionTheme, in bundle: Bundle = .main) throws {
        try self.init(data: Data(contentsOf: theme.url(in: bundle)))
    }

    init(data: Data) throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(
            "cute-power-preset-preview-\(UUID().uuidString)",
            isDirectory: true
        )
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        do {
            let store = MotionThemeStore(directory: directory)
            try store.importTheme(data: data, recordPrevious: false)
            self.store = store
            self.directory = directory
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}
