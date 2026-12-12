import Foundation

@main
enum FeedbackPolicyTests {
    private static func target(_ pid: pid_t, _ bundle: String?) -> FeedbackTarget? {
        FeedbackTarget(pid: pid, bundleID: bundle, ownPID: 1, ownBundleID: "test.self")
    }

    static func main() {
        precondition(target(1, "test.external") == nil && target(2, "test.self") == nil)
        precondition(target(2, nil) == nil && target(2, " ") == nil)
        let app = target(10, "test.editor")!
        let other = target(11, "test.browser")!
        let now = Date(timeIntervalSince1970: 100)
        var policy = FeedbackPolicy(excludedBundleIDs: [])
        let monitors = GlobalFeedbackMonitors()
        var installed = 0
        var removed: [Int] = []
        var stops = 0
        var failure: GlobalFeedbackMonitors.Input?

        func check(_ app: FeedbackTarget?, after seconds: TimeInterval = 0,
                   enabled: Bool = true, trusted: Bool = true, active: Bool = true) {
            let date = now.addingTimeInterval(seconds)
            policy.expirePause(at: date)
            let target = policy.allowedTarget(app, at: date, enabled: enabled,
                                              authorized: trusted, sessionActive: active)
            monitors.reconcile(with: target, install: { kind, registration in
                precondition(registration.target == target)
                guard kind != failure else { return nil }
                installed += 1
                return installed
            }, remove: { handle in
                precondition(monitors.current == nil)
                removed.append(handle as! Int)
            }, onStop: { stops += 1 })
            precondition(installed - removed.count == (monitors.current == nil ? 0 : 2))
            precondition(Set(removed).count == removed.count)
        }

        check(nil)
        check(app, enabled: false)
        check(app, trusted: false)
        check(app, active: false)
        precondition(installed == 0)
        check(app)
        let first = monitors.current!
        check(app)
        precondition(installed == 2 && monitors.current === first)
        policy.pause(at: now)
        check(app)
        precondition(stops == 1 && removed == [1, 2] && monitors.current == nil)
        check(other, after: 1799.99)
        precondition(installed == 2 && policy.pauseUntil != nil)
        check(app, after: 1800)
        precondition(monitors.current?.target == app && monitors.current !== first)
        precondition(policy.pauseUntil == nil)
        policy.pause(at: now)
        check(app)
        policy.resume()
        check(app)
        precondition(monitors.current?.target == app)
        check(other)
        precondition(monitors.current?.target == other && stops == 3)
        policy.excludedBundleIDs.insert(other.bundleID)
        check(other)
        check(target(12, other.bundleID))
        precondition(monitors.current == nil && stops == 4)
        check(app)
        precondition(monitors.current?.target == app)
        check(app, trusted: false)
        check(app, trusted: false)
        precondition(monitors.current == nil && stops == 5)

        // Wake and the pause deadline cannot clear a lock, a resigned session,
        // a disabled master switch, a revoked permission or a per-app exclusion.
        policy.pause(at: now)
        policy.sleeping = true
        policy.locked = true
        policy.inactiveSession = true
        let prior = installed
        check(app, after: 1900)
        policy.sleeping = false
        check(app, after: 1901)
        policy.inactiveSession = false
        check(app, after: 1902)
        policy.locked = false
        check(app, after: 1903, enabled: false)
        check(app, after: 1904, trusted: false)
        check(other, after: 1905)
        precondition(policy.pauseUntil == nil && installed == prior)
        policy.excludedBundleIDs.remove(other.bundleID)
        check(other)
        precondition(monitors.current?.target == other)
        check(nil)
        failure = .keyboard
        check(app)
        precondition(monitors.current == nil)
        failure = .interaction
        check(app)
        precondition(monitors.current == nil && removed.count == installed)
        failure = nil
        check(app)
        precondition(monitors.current?.target == app)
        check(nil)
        precondition(removed.count == installed)
        print("feedback-policy-tests: PASS")
    }
}
