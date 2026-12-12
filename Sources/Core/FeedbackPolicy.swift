import Foundation

/// 只在内存中区分进程。排除清单只需要 bundle ID，重启应用后仍然有效。
struct FeedbackTarget: Equatable {
    let pid: pid_t
    let bundleID: String

    init?(pid: pid_t, bundleID: String?, ownPID: pid_t, ownBundleID: String?) {
        guard pid > 0, pid != ownPID, let bundleID,
              !bundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              bundleID != ownBundleID else { return nil }
        self.pid = pid
        self.bundleID = bundleID
    }
}

struct FeedbackPolicy {
    var excludedBundleIDs: Set<String>
    private(set) var pauseUntil: Date?
    // 系统通知与 CGSession 快照可能先后到达。解除其中一项不能顺带解除其他限制。
    var locked = false
    var inactiveSession = false
    var sleeping = false

    mutating func pause(at now: Date) {
        pauseUntil = now.addingTimeInterval(30 * 60)
    }

    mutating func resume() {
        pauseUntil = nil
    }

    mutating func expirePause(at now: Date) {
        if let pauseUntil, now >= pauseUntil { resume() }
    }

    func allowedTarget(_ frontmost: FeedbackTarget?, at now: Date, enabled: Bool,
                       authorized: Bool, sessionActive: Bool) -> FeedbackTarget? {
        guard enabled, authorized, sessionActive, !locked, !inactiveSession, !sleeping,
              pauseUntil.map({ now >= $0 }) ?? true,
              let frontmost, !excludedBundleIDs.contains(frontmost.bundleID)
        else { return nil }
        return frontmost
    }
}

/// 一对监听只服务于安装时的那个前台进程。即使同一进程暂停后又恢复，旧回调也已失效。
final class GlobalFeedbackMonitors {
    enum Input { case keyboard, interaction }
    final class Registration {
        let target: FeedbackTarget
        init(_ target: FeedbackTarget) { self.target = target }
    }

    private(set) var current: Registration?
    private var handles: [Any] = []

    func reconcile(
        with target: FeedbackTarget?,
        install: (Input, Registration) -> Any?,
        remove: (Any) -> Void,
        onStop: () -> Void
    ) {
        guard current?.target != target else { return }
        if current != nil {
            current = nil
            handles.forEach(remove)
            handles.removeAll()
            onStop()
        }
        guard let target else { return }
        let registration = Registration(target)
        guard let keyboard = install(.keyboard, registration) else { return }
        guard let interaction = install(.interaction, registration) else {
            remove(keyboard)
            return
        }
        handles = [keyboard, interaction]
        current = registration
    }
}
