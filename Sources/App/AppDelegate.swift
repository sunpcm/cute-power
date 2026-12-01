import AppKit
import ApplicationServices
import Carbon
import CoreGraphics

final class AppDelegate: NSObject, NSApplicationDelegate, MenuBarActions {
    private var menuBar: MenuBarController!
    private var overlays: [(screen: NSScreen, window: OverlayWindow, view: HeiziOverlayView)] = []

    private var keyboardMonitor: Any?
    private var interactionMonitor: Any?
    private var monitorHealthTimer: Timer?
    private var rhythmResetTimer: Timer?
    private var frameTimer: Timer?

    private let rhythm = HeiziRhythmState()
    private var enabled = Settings.enabled
    private var lastFocusToken: CaretFocusToken?

    private var enhancedUIApps: [pid_t: Int] = [:]
    private var axEnablementUnsupported: Set<pid_t> = []
    private let maximumEnhancedUIAttempts = 6

    private lazy var tryWindow = HeiziTryWindow(
        onPulse: { [weak self] point, isBackspace in
            self?.handleLocalPulse(at: point, isBackspace: isBackspace)
        },
        onReset: { [weak self] in
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
        },
        onOpenMotionStudio: { [weak self] in
            self?.openMotionStudio()
        }
    )

    private var motionStudioWindow: MotionStudioWindow?

    private enum GlobalKeyAction {
        case text
        case backspace
        case reset
        case ignore
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(actions: self)
        rebuildOverlays()
        installObservers()

        installGlobalMonitorsIfTrusted()
        refreshMenuBar()

        let opensStudioOnly = ProcessInfo.processInfo.arguments.contains("--studio")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if opensStudioOnly {
                self.openMotionStudio()
            } else {
                self.tryWindow.show()
            }
        }
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        motionStudioWindow?.commitPendingEdits()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        rhythmResetTimer?.invalidate()
        frameTimer?.invalidate()
        monitorHealthTimer?.invalidate()
        removeGlobalInputMonitors()
    }

    private func installObservers() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.resetRhythm(clearArtwork: true, resetFocus: true)
            self.rebuildOverlays()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self else { return }
            self.resetRhythm(clearArtwork: true, resetFocus: true)
            self.synchronizeGlobalMonitorsWithSystemState()

            guard AXIsProcessTrusted(),
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication
            else {
                return
            }
            self.enhancedUIApps.removeValue(forKey: app.processIdentifier)
            self.enableEnhancedAccessibility(for: app.processIdentifier)
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
            self?.synchronizeGlobalMonitorsWithSystemState()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
            self?.synchronizeGlobalMonitorsWithSystemState()
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
        }

        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(
                forName: Notification.Name(name),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.resetRhythm(clearArtwork: true, resetFocus: true)
                self?.synchronizeGlobalMonitorsWithSystemState()
            }
        }
    }

    // MARK: - Permission and read-only global monitoring

    @discardableResult
    private func installGlobalMonitorsIfTrusted() -> Bool {
        guard AXIsProcessTrusted(), sessionAllowsFeedback() else {
            removeGlobalInputMonitors()
            refreshMenuBar()
            return false
        }

        if keyboardMonitor == nil {
            keyboardMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.keyDown]
            ) { [weak self] event in
                self?.handleGlobalKeyDown(event)
            }
        }

        if interactionMonitor == nil {
            interactionMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [
                    .leftMouseDown,
                    .rightMouseDown,
                    .otherMouseDown,
                    .scrollWheel,
                    .flagsChanged,
                ]
            ) { [weak self] event in
                guard let self, self.enabled else { return }
                if event.type == .flagsChanged {
                    let shortcutModifiers = event.modifierFlags.intersection([
                        .command,
                        .control,
                        .option,
                        .function,
                    ])
                    if !shortcutModifiers.isEmpty {
                        self.resetRhythm(clearArtwork: true, resetFocus: false)
                    }
                    return
                }
                self.resetRhythm(clearArtwork: true, resetFocus: true)
            }
        }

        startMonitorHealthChecks()
        refreshMenuBar()
        return keyboardMonitor != nil
    }

    func requestAccessibilityPermission() {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
        ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        installGlobalMonitorsIfTrusted()
    }

    func recheckAccessibilityPermission() {
        installGlobalMonitorsIfTrusted()
        synchronizeGlobalMonitorsWithSystemState()
    }

    private func handleGlobalKeyDown(_ event: NSEvent) {
        guard enabled else { return }
        guard AXIsProcessTrusted() else {
            removeGlobalInputMonitors()
            monitorHealthTimer?.invalidate()
            monitorHealthTimer = nil
            refreshMenuBar()
            return
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier
                != ProcessInfo.processInfo.processIdentifier
        else {
            return
        }

        guard !IsSecureEventInputEnabled(), sessionAllowsFeedback() else {
            resetRhythm(clearArtwork: true, resetFocus: true)
            return
        }

        let action = classify(event)
        if event.isARepeat, action == .text || action == .backspace {
            return
        }

        switch action {
        case .reset:
            resetRhythm(clearArtwork: true, resetFocus: true)

        case .ignore:
            return

        case .text:
            guard let point = exactTextInsertionPoint() else { return }
            applyPulse(at: point, kind: .text)

        case .backspace:
            guard let point = exactTextInsertionPoint() else { return }
            applyPulse(at: point, kind: .backspace)
        }
    }

    private func classify(_ event: NSEvent) -> GlobalKeyAction {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if !modifiers.intersection([.command, .control, .option, .function]).isEmpty {
            return .reset
        }

        if event.keyCode == 51 {
            return .backspace
        }

        if Self.resetKeyCodes.contains(event.keyCode) {
            return .reset
        }

        if Self.textKeyCodes.contains(event.keyCode) {
            return .text
        }

        return .ignore
    }

    private static let resetKeyCodes: Set<UInt16> = [
        48, 53, 71, 109, 110, 111, 113, 114,
        115, 116, 117, 118, 119, 120, 121,
        122, 123, 124, 125, 126,
    ]

    /// ANSI text, space, return, keypad digits and keypad punctuation.
    private static let textKeyCodes: Set<UInt16> = {
        var codes = Set(UInt16(0)...UInt16(50))
        codes.remove(48)  // Tab
        codes.remove(51)  // Backspace has its own gentle path
        codes.remove(53)  // Escape
        codes.formUnion(36...38)
        codes.formUnion(65...70)
        codes.formUnion(75...82)
        codes.formUnion(83...92)
        return codes
    }()

    private func sessionAllowsFeedback() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as NSDictionary? else {
            return false
        }
        if let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool, !onConsole {
            return false
        }
        if let onConsole = session["kCGSSessionOnConsoleKey"] as? NSNumber,
           !onConsole.boolValue {
            return false
        }
        if let locked = session["CGSSessionScreenIsLocked"] as? Bool {
            return !locked
        }
        if let locked = session["CGSSessionScreenIsLocked"] as? NSNumber {
            return !locked.boolValue
        }
        return true
    }

    private func startMonitorHealthChecks() {
        guard monitorHealthTimer == nil else { return }
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            self?.synchronizeGlobalMonitorsWithSystemState()
        }
        RunLoop.main.add(timer, forMode: .common)
        monitorHealthTimer = timer
    }

    /// Reconciles monitoring after wake, console changes and permission
    /// revocation. It never asks macOS to show a permission prompt.
    private func synchronizeGlobalMonitorsWithSystemState() {
        guard AXIsProcessTrusted() else {
            monitorHealthTimer?.invalidate()
            monitorHealthTimer = nil
            removeGlobalInputMonitors()
            refreshMenuBar()
            return
        }

        guard sessionAllowsFeedback() else {
            resetRhythm(clearArtwork: true, resetFocus: true)
            removeGlobalInputMonitors()
            startMonitorHealthChecks()
            return
        }

        if keyboardMonitor == nil || interactionMonitor == nil {
            installGlobalMonitorsIfTrusted()
        } else {
            startMonitorHealthChecks()
            refreshMenuBar()
        }
    }

    private func removeGlobalInputMonitors() {
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
        if let interactionMonitor {
            NSEvent.removeMonitor(interactionMonitor)
            self.interactionMonitor = nil
        }
    }

    private func exactTextInsertionPoint() -> CGPoint? {
        enableEnhancedAccessibilityForFrontmost()
        let resolution = resolveCaret()

        if let token = resolution.focusToken {
            if let lastFocusToken, lastFocusToken != token {
                resetRhythm(clearArtwork: true, resetFocus: false)
            }
            lastFocusToken = token
        } else {
            resetRhythm(clearArtwork: true, resetFocus: true)
        }

        guard let point = resolution.point else {
            return nil
        }
        return point
    }

    @discardableResult
    private func enableEnhancedAccessibility(for pid: pid_t) -> Bool {
        guard pid != ProcessInfo.processInfo.processIdentifier else { return false }
        guard !axEnablementUnsupported.contains(pid) else { return false }
        let attempts = enhancedUIApps[pid] ?? 0
        guard attempts < maximumEnhancedUIAttempts else { return false }
        enhancedUIApps[pid] = attempts + 1

        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, axMessagingTimeout)

        var requests = ["AXEnhancedUserInterface", "AXManualAccessibility"]
        if attempts == 0 {
            requests.append("window:AXEnhancedUserInterface")
        }

        var blockedEverywhere = true
        for request in requests {
            let onWindow = request.hasPrefix("window:")
            let attribute = (onWindow ? String(request.dropFirst(7)) : request) as CFString
            guard let target = onWindow
                    ? axChild(appElement, kAXFocusedWindowAttribute as CFString)
                    : appElement
            else {
                blockedEverywhere = false
                continue
            }
            if onWindow {
                AXUIElementSetMessagingTimeout(target, axMessagingTimeout)
            }
            let error = AXUIElementSetAttributeValue(target, attribute, kCFBooleanTrue)
            if error.rawValue != -25205 && error.rawValue != -25208 {
                blockedEverywhere = false
            }
        }

        if blockedEverywhere {
            axEnablementUnsupported.insert(pid)
        }
        return !blockedEverywhere
    }

    private func enableEnhancedAccessibilityForFrontmost() {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            return
        }
        enableEnhancedAccessibility(for: pid)
    }

    // MARK: - Shared rhythm

    private func handleLocalPulse(at point: CGPoint, isBackspace: Bool) {
        guard enabled else {
            tryWindow.updateStreak(0, didPeek: false)
            return
        }
        applyPulse(at: point, kind: isBackspace ? .backspace : .text)
    }

    private func applyPulse(at screenPoint: CGPoint, kind: HeiziPulseKind) {
        let decision = rhythm.pulse(kind, at: ProcessInfo.processInfo.systemUptime)
        guard decision.accepted else { return }

        tryWindow.updateStreak(decision.count, didPeek: decision.didPeek)

        if decision.drawPaw {
            addArtwork(
                at: screenPoint,
                gentle: decision.gentle,
                startPeek: decision.startedPeek
            )
        }

        if kind == .text {
            scheduleRhythmExpiry()
        }
    }

    private func scheduleRhythmExpiry() {
        rhythmResetTimer?.invalidate()
        guard let deadline = rhythm.resetDeadline() else { return }
        let interval = max(0.01, deadline - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            guard let self else { return }
            guard let currentDeadline = self.rhythm.resetDeadline() else { return }
            if ProcessInfo.processInfo.systemUptime + 0.01 < currentDeadline {
                self.scheduleRhythmExpiry()
            } else {
                self.resetRhythm(clearArtwork: false, resetFocus: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        rhythmResetTimer = timer
    }

    private func resetRhythm(clearArtwork: Bool, resetFocus: Bool) {
        rhythmResetTimer?.invalidate()
        rhythmResetTimer = nil
        rhythm.reset()
        tryWindow.updateStreak(0, didPeek: false)
        if resetFocus {
            lastFocusToken = nil
        }

        if clearArtwork {
            frameTimer?.invalidate()
            frameTimer = nil
            for entry in overlays {
                entry.view.visualState.clear()
                entry.view.needsDisplay = true
            }
        }
    }

    // MARK: - Artwork

    private func addArtwork(at screenPoint: CGPoint, gentle: Bool, startPeek: Bool) {
        guard let entry = overlays.first(where: {
            $0.screen.frame.contains(screenPoint)
        }) else {
            return
        }

        let windowPoint = entry.window.convertPoint(fromScreen: screenPoint)
        let caretPoint = entry.view.convert(windowPoint, from: nil)
        guard entry.view.bounds.contains(caretPoint) else { return }

        let settings = MotionThemeStore.shared.settings
        let canvas = entry.view.bounds
        let now = ProcessInfo.processInfo.systemUptime
        entry.view.visualState.addComposition(
            for: .paw,
            at: caretPoint,
            in: canvas,
            gentle: gentle,
            now: now,
            settings: settings,
            theme: MotionThemeStore.shared
        )
        if startPeek {
            entry.view.visualState.addComposition(
                for: .head,
                at: caretPoint,
                in: canvas,
                gentle: false,
                now: now,
                settings: settings,
                theme: MotionThemeStore.shared
            )
        }
        entry.view.needsDisplay = true
        startFrameLoop()
    }

    private func startFrameLoop() {
        guard frameTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.tickArtwork()
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func tickArtwork() {
        let now = ProcessInfo.processInfo.systemUptime
        var alive = false

        for entry in overlays {
            if entry.view.advanceArtwork(at: now) {
                alive = true
            }
        }

        if !alive {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    private func rebuildOverlays() {
        for entry in overlays {
            entry.window.orderOut(nil)
        }

        overlays = NSScreen.screens.map { screen in
            let window = OverlayWindow(
                contentRect: screen.frame,
                styleMask: .borderless,
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.level = .statusBar
            window.collectionBehavior = [
                .canJoinAllSpaces,
                .fullScreenAuxiliary,
                .stationary,
                .ignoresCycle,
            ]

            let view = HeiziOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.wantsLayer = true
            window.contentView = view
            window.orderFrontRegardless()
            return (screen, window, view)
        }
    }

    // MARK: - Menu actions

    private var menuBarState: MenuBarState {
        MenuBarState(
            enabled: enabled,
            accessibilityGranted: AXIsProcessTrusted()
        )
    }

    private func refreshMenuBar() {
        menuBar.render(menuBarState)
    }

    func toggleEnabled() {
        enabled.toggle()
        Settings.enabled = enabled
        if !enabled {
            resetRhythm(clearArtwork: true, resetFocus: true)
        }
        refreshMenuBar()
    }

    func openTryWindow() {
        tryWindow.show()
    }

    func openMotionStudio() {
        let window = motionStudioWindow ?? MotionStudioWindow(
            store: MotionThemeStore.shared,
            onTryTyping: { [weak self] in
                self?.tryWindow.show()
            }
        )
        motionStudioWindow = window
        window.show()
    }
}
