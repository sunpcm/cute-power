import Darwin
import Foundation

@main
enum DesktopProbe {
    static func main() {
        let files = CommandLine.arguments.dropFirst()
        guard !files.isEmpty else { exit(2) }
        for (index, path) in files.enumerated() {
            do {
                try autoreleasepool {
                    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                        .appendingPathComponent(UUID().uuidString, isDirectory: true)
                    let store = MotionThemeStore(directory: folder)
                    try store.importTheme(from: URL(fileURLWithPath: path))
                    let stored = MotionThemeStore(directory: folder)
                    let exported = try stored.themeData()
                    let copy = MotionThemeStore(directory: folder.appendingPathComponent("reimport"))
                    try copy.importTheme(data: exported)
                    guard stored.settings == store.settings, copy.settings == stored.settings else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                }
            } catch {
                // Do not include downloaded file names or theme contents in logs.
                fputs("桌面回读失败，序号 \(index + 1)\n", stderr)
                exit(1)
            }
        }
        print("桌面导入、重新打开、导出再导入通过，共 \(files.count) 份")
    }
}
