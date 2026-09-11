//
//  Log.swift
//  Power Mode —— 运行日志
//
//  取点与主控制器都要写日志，所以做成自由函数，而不是挂在 AppDelegate 上的私有方法。
//
//  诊断日志：~/Library/Logs/PowerMode.log
//
//  除了写文件，还维护一份内存里的「实时日志流」：流有长度上限（环形丢弃最旧的），
//  避免长期运行后内存无限增长。当前没有 GUI 消费该流，预留给将来要做的日志窗口。
//

import Foundation

/// 一条实时日志（时间戳 + 正文），供调试窗口展示。
struct LogEntry {
    let stamp: Date
    let text: String
}

/// 实时日志流的通知名。调试窗口监听它，在 object 里拿到新增的日志数组。
let logStreamDidAppend = Notification.Name("PowerModeLogStreamDidAppend")

/// 实时日志流的环形缓冲。容量写死成常量，超了就丢弃最旧的条目——
/// 调试窗口只关心「最近的几百行」，旧的可去日志文件里翻。
private var logBuffer: [LogEntry] = []
private let logBufferCapacity = 600

/// 追加一行运行日志。超过 256KB 就从头截断，别让日志无限长大。
func appendLog(_ body: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/PowerMode.log")
    let stamp = ISO8601DateFormatter().string(from: Date())
    let text = "[\(stamp)] \(body)\n"
    guard let data = text.data(using: .utf8) else { return }
    if let handle = try? FileHandle(forWritingTo: url) {
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        if size > 256 * 1024 { try? handle.truncate(atOffset: 0) }
        handle.write(data)
    } else {
        try? data.write(to: url)
    }

    // 实时流：追加到环形缓冲，并把新条目广播给订阅者。写入频繁（打字峰值 11 次/秒，
    // 每键可能好几行），所以通知里直接携带新增条目，订阅方不用回头再读缓冲。
    logBuffer.append(LogEntry(stamp: Date(), text: body))
    if logBuffer.count > logBufferCapacity {
        logBuffer.removeFirst(logBuffer.count - logBufferCapacity)
    }
    NotificationCenter.default.post(name: logStreamDidAppend, object: [logBuffer.last!])
}

/// 当前实时日志流的全部条目（调试窗口初次打开时一次性填满）。
func currentLogEntries() -> [LogEntry] {
    logBuffer
}
