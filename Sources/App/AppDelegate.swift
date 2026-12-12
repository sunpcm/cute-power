import AppKit
import ApplicationServices
import Carbon
import Combine
import CoreGraphics

final class AppDelegate: NSObject, NSApplicationDelegate, MenuBarActions {
    private var menuBar: MenuBarController?
    private var lastMenuState: MenuBarState?
    private var overlays: [(screen: NSScreen, window: OverlayWindow, view: HeiziOverlayView)] = []

    private var policy = FeedbackPolicy(excludedBundleIDs: Settings.excludedBundleIDs())
    private let monitors = GlobalFeedbackMonitors()
    private var pauseTimer: Timer?
    private var terminating = false
    private var monitorHealthTimer: Timer?
    private var rhythmResetTimer: Timer?
    private var frameTimer: Timer?

    private let rhythm = HeiziRhythmState()
    private let localPhraseHeadDisplayGate = PhraseHeadDisplayGate()
    private let systemPhraseHeadDisplayGate = PhraseHeadDisplayGate()
    private var enabled = Settings.enabled
    private var pianoMelodyEnabled = Settings.pianoMelodyEnabled
    private let pianoMelodyController = PianoMelodyController(
        label: "io.github.sunpcm.cute-power.piano-melody"
    ) {
        PianoMelodyPlayer()
    }
    private var playingGlobalNotes = false
    private var lastFocusToken: CaretFocusToken?

    private var enhancedUIApps: [pid_t: Int] = [:]
    private var axEnablementUnsupported: Set<pid_t> = []
    private let maximumEnhancedUIAttempts = 6

    private(set) lazy var tryWindow: HeiziTryWindow = {
        let trial = HeiziTryWindow(
            onPulse: { [weak self] point, isBackspace, physicalEventID in
                self?.handleLocalPulse(at: point, isBackspace: isBackspace, physicalEventID: physicalEventID)
            },
            onReset: { [weak self] in
                self?.resetRhythm(clearArtwork: true, resetFocus: true)
            },
            onOpenMotionStudio: { [weak self] in self?.openMotionStudio() },
            onPhysicalKeyDown: { [weak self] in self?.handleLocalPhysicalKeyDown(physicalEventID: $0) }
        )
        trial.onOpenLibrary = { [weak self] in self?.openLibrary() }
        trial.onTogglePause = { [weak self] in self?.toggleEnabled() }
        trial.onRequestAccess = { [weak self] in self?.requestAccessibilityPermission() }
        trial.onDemo = { [weak self] point in
            guard let self, self.enabled else { return }
            self.addArtwork(at: point, gentle: false, startPeek: true, headEventID: nil,
                            theme: self.localTheme, demo: true)
        }
        trial.onApplyTheme = { [weak self] data in
            guard let self else { throw ThemeTransitionError.unavailable }
            try self.applyTheme(data, fromTrial: true)
        }
        return trial
    }()

    private var libraryWindow: LocalThemeLibraryWindow?
    private var trialUndo: AnyCancellable? {
        didSet {
            guard trialUndo != nil else {
                tryWindow.onUndoTheme = nil
                return
            }
            tryWindow.onUndoTheme = { [weak self] in
                guard let self else { throw ThemeTransitionError.unavailable }
                try self.undoTrialTheme()
            }
        }
    }
    private var localTheme: MotionThemeStore {
        tryWindow.previewStore ?? motionStudioWindow?.model.store ?? MotionThemeStore.shared
    }

    private var motionStudioWindow: MotionStudioWindow?

    init(workbenchWindow: MotionStudioWindow? = nil) {
        self.motionStudioWindow = workbenchWindow
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(actions: self)
        rebuildOverlays()
        installObservers()

        startMonitorHealthChecks()
        synchronizeGlobalMonitorsWithSystemState()
        synchronizePianoMelodyActivity()

        let opensStudioOnly = ProcessInfo.processInfo.arguments.contains("--studio")
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if opensStudioOnly {
                self.openMotionStudio()
            } else {
                self.openTryWindow()
            }
        }
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard motionStudioWindow?.prepareForClosing() ?? true else {
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        invalidatePhraseHeadDisplays()
        rhythmResetTimer?.invalidate()
        frameTimer?.invalidate()
        monitorHealthTimer?.invalidate()
        terminating = true
        pauseTimer?.invalidate()
        reconcileMonitors(with: nil)
        pianoMelodyController.stopAndWait()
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
            let activated = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self.synchronizeGlobalMonitorsWithSystemState(activatedPID: activated?.processIdentifier)
            if let registration = self.monitors.current {
                self.enhancedUIApps.removeValue(forKey: registration.target.pid)
                self.enableEnhancedAccessibility(for: registration)
            }
        }

        let workspaceEvents: [Notification.Name] = [
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
        ]
        for name in workspaceEvents {
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                switch name {
                case NSWorkspace.willSleepNotification: self.policy.sleeping = true
                case NSWorkspace.didWakeNotification: self.policy.sleeping = false
                default: self.policy.inactiveSession = name == NSWorkspace.sessionDidResignActiveNotification
                }
                self.resetRhythm(clearArtwork: true, resetFocus: true)
                self.synchronizeGlobalMonitorsWithSystemState()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.cancelTrialPreview()
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
        }
        // Also cover clicking an already open studio or library behind the trial.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let window = note.object as? NSWindow,
                  window === self.motionStudioWindow?.window || window === self.libraryWindow?.window
            else { return }
            self.cancelTrialPreview()
        }

        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributed.addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.policy.locked = name == "com.apple.screenIsLocked"
                self.resetRhythm(clearArtwork: true, resetFocus: true)
                self.synchronizeGlobalMonitorsWithSystemState()
            }
        }
    }

    // MARK: - Permission and read-only global monitoring

    private func feedbackTarget(_ app: NSRunningApplication?) -> FeedbackTarget? {
        guard let app, !app.isTerminated else { return nil }
        return FeedbackTarget(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                              ownPID: ProcessInfo.processInfo.processIdentifier,
                              ownBundleID: Bundle.main.bundleIdentifier)
    }

    private func allowedTarget(authorized: Bool) -> FeedbackTarget? {
        guard !terminating, enabled, authorized else { return nil }
        return policy.allowedTarget(feedbackTarget(NSWorkspace.shared.frontmostApplication),
                                    at: Date(), enabled: enabled, authorized: authorized,
                                    sessionActive: sessionAllowsFeedback())
    }

    private func reconcileMonitors(with target: FeedbackTarget?) {
        monitors.reconcile(with: target, install: installMonitor, remove: NSEvent.removeMonitor) {
            self.resetRhythm(clearArtwork: true, resetFocus: true)
            if self.playingGlobalNotes {
                self.pianoMelodyController.stop()
                self.playingGlobalNotes = false
            }
        }
    }

    private func installMonitor(_ input: GlobalFeedbackMonitors.Input,
                                registration: GlobalFeedbackMonitors.Registration) -> Any? {
        switch input {
        case .keyboard:
            return NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                self?.handleGlobalKeyDown(event, registration: registration)
            }
        case .interaction:
            return NSEvent.addGlobalMonitorForEvents(matching: [
                .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .flagsChanged,
            ]) { [weak self] event in
                guard let self, self.accepts(registration) else { return }
                if event.type == .flagsChanged {
                    let modifiers = event.modifierFlags.intersection([.command, .control, .option, .function])
                    if !modifiers.isEmpty {
                        self.resetRhythm(clearArtwork: true, resetFocus: false)
                    }
                    return
                }
                self.resetRhythm(clearArtwork: true, resetFocus: true)
            }
        }
    }

    func requestAccessibilityPermission() {
        if !AXIsProcessTrusted() {
            let options = [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
        synchronizeGlobalMonitorsWithSystemState()
    }

    func recheckAccessibilityPermission() {
        synchronizeGlobalMonitorsWithSystemState()
    }

    /// Revalidate before AX and again after a potentially slow cross-process call.
    private func accepts(_ registration: GlobalFeedbackMonitors.Registration) -> Bool {
        guard monitors.current === registration else { return false }
        guard allowedTarget(authorized: AXIsProcessTrusted()) == registration.target else {
            reconcileMonitors(with: nil)
            refreshMenuBar()
            return false
        }
        guard !IsSecureEventInputEnabled() else {
            resetRhythm(clearArtwork: true, resetFocus: true)
            return false
        }
        return true
    }

    private func handleGlobalKeyDown(_ event: NSEvent, registration: GlobalFeedbackMonitors.Registration) {
        guard accepts(registration) else { return }
        let action = PhysicalKeyClassifier.classify(event)
        if event.isARepeat, action == .text || action == .backspace {
            return
        }

        switch action {
        case .reset:
            resetRhythm(clearArtwork: true, resetFocus: true)

        case .ignore:
            return

        case .text:
            guard let caret = exactTextInsertionContext(for: registration) else { return }
            let physicalEventID = event.timestamp.bitPattern
            let displayToken = systemPhraseHeadDisplayGate.capture()
            applyPulse(
                at: caret.point,
                kind: .text,
                headEventID: physicalEventID
            )
            playPianoNoteIfActive(
                headEventID: physicalEventID,
                phraseContext: .system(
                    registration: registration,
                    focusToken: caret.focusToken,
                    displayToken: displayToken
                )
            )

        case .backspace:
            guard let point = exactTextInsertionContext(for: registration)?.point else { return }
            applyPulse(at: point, kind: .backspace, headEventID: nil)
        }
    }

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
    private func synchronizeGlobalMonitorsWithSystemState(activatedPID: pid_t? = nil) {
        guard !terminating else { return }
        policy.expirePause(at: Date())
        if policy.pauseUntil == nil {
            pauseTimer?.invalidate()
            pauseTimer = nil
        }
        let authorized = AXIsProcessTrusted()
        let target = allowedTarget(authorized: authorized)
        if let activatedPID, activatedPID != target?.pid {
            reconcileMonitors(with: nil)
        } else {
            reconcileMonitors(with: target)
        }
        refreshMenuBar(authorized: authorized)
    }

    private func exactTextInsertionContext(for registration: GlobalFeedbackMonitors.Registration) -> (
        point: CGPoint,
        focusToken: CaretFocusToken
    )? {
        enableEnhancedAccessibility(for: registration)
        guard accepts(registration) else { return nil }
        let resolution = resolveCaret()

        guard accepts(registration),
              let focusToken = resolution.focusToken,
              focusToken.processIdentifier == registration.target.pid,
              let point = resolution.point
        else {
            resetRhythm(clearArtwork: true, resetFocus: true)
            return nil
        }

        if let lastFocusToken, lastFocusToken != focusToken {
            resetRhythm(clearArtwork: true, resetFocus: false)
        }
        lastFocusToken = focusToken
        return (point, focusToken)
    }

    @discardableResult
    private func enableEnhancedAccessibility(for registration: GlobalFeedbackMonitors.Registration) -> Bool {
        let pid = registration.target.pid
        guard !axEnablementUnsupported.contains(pid) else { return false }
        let attempts = enhancedUIApps[pid] ?? 0
        guard attempts < maximumEnhancedUIAttempts, accepts(registration) else { return false }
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
            guard accepts(registration) else { return false }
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

    // MARK: - Shared rhythm

    private func handleLocalPhysicalKeyDown(physicalEventID: UInt64) {
        let displayToken = localPhraseHeadDisplayGate.capture()
        playPianoNoteIfActive(
            headEventID: physicalEventID,
            phraseContext: .local(displayToken: displayToken, theme: localTheme)
        )
    }

    private enum PhraseDisplayContext {
        case local(displayToken: UInt64, theme: MotionThemeStore)
        case system(
            registration: GlobalFeedbackMonitors.Registration,
            focusToken: CaretFocusToken,
            displayToken: UInt64
        )
    }

    private func invalidatePhraseHeadDisplays() {
        localPhraseHeadDisplayGate.invalidate()
        systemPhraseHeadDisplayGate.invalidate()
    }

    private func playPianoNoteIfActive(
        headEventID: UInt64,
        phraseContext: PhraseDisplayContext
    ) {
        guard enabled, pianoMelodyEnabled else { return }
        if case .system = phraseContext {
            playingGlobalNotes = true
        } else {
            playingGlobalNotes = false
        }
        // A global stop cancels queued notes. A later local note can always restart the player.
        pianoMelodyController.setActive(true)
        pianoMelodyController.play(onPhrase: { [weak self] gesture in
            self?.displayPhraseHead(
                gesture,
                headEventID: headEventID,
                context: phraseContext
            )
        })
    }

    private func displayPhraseHead(
        _ gesture: PianoPhraseGesture,
        headEventID: UInt64,
        context: PhraseDisplayContext
    ) {
        guard enabled, pianoMelodyEnabled else { return }

        switch context {
        case .local(let displayToken, let theme):
            guard localPhraseHeadDisplayGate.isCurrent(displayToken), theme === localTheme,
                  let screenPoint = tryWindow.currentPhraseHeadCaretScreenPoint()
            else {
                return
            }
            addPhraseHead(
                gesture,
                headEventID: headEventID,
                at: screenPoint,
                theme: theme
            )

        case .system(
            let registration,
            let previousFocusToken,
            let displayToken
        ):
            guard systemPhraseHeadDisplayGate.isCurrent(displayToken),
                  accepts(registration) else { return }
            let resolution = resolveCaret()
            guard accepts(registration), systemPhraseHeadDisplayGate.isCurrent(displayToken),
                  let point = resolution.point,
                  let focusToken = resolution.focusToken,
                  focusToken == previousFocusToken,
                  focusToken.processIdentifier == registration.target.pid
            else { return }
            addPhraseHead(
                gesture,
                headEventID: headEventID,
                at: point,
                theme: MotionThemeStore.shared
            )
        }
    }

    private func synchronizePianoMelodyActivity() {
        pianoMelodyController.setActive(enabled && pianoMelodyEnabled)
    }

    private func handleLocalPulse(
        at point: CGPoint,
        isBackspace: Bool,
        physicalEventID: UInt64?
    ) {
        guard enabled else {
            tryWindow.updateStreak(0, didPeek: false)
            return
        }
        applyPulse(
            at: point,
            kind: isBackspace ? .backspace : .text,
            headEventID: physicalEventID,
            theme: localTheme
        )
    }

    private func applyPulse(
        at screenPoint: CGPoint,
        kind: HeiziPulseKind,
        headEventID: UInt64?,
        theme: MotionThemeStore = MotionThemeStore.shared
    ) {
        let decision = rhythm.pulse(kind, at: ProcessInfo.processInfo.systemUptime)
        guard decision.accepted else { return }

        tryWindow.updateStreak(decision.count, didPeek: decision.didPeek)

        if decision.drawPaw {
            addArtwork(
                at: screenPoint,
                gentle: decision.gentle,
                startPeek: decision.startedPeek,
                headEventID: headEventID,
                theme: theme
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
        invalidatePhraseHeadDisplays()
        rhythmResetTimer?.invalidate()
        rhythmResetTimer = nil
        rhythm.reset()
        tryWindow.updateStreak(0, didPeek: false)
        if resetFocus {
            lastFocusToken = nil
        }

        if clearArtwork { self.clearArtwork() }
    }

    private func clearArtwork() {
        frameTimer?.invalidate()
        frameTimer = nil
        for entry in overlays {
            entry.view.visualState.clear()
            entry.view.needsDisplay = true
        }
    }

    // MARK: - Artwork

    private func addArtwork(
        at screenPoint: CGPoint,
        gentle: Bool,
        startPeek: Bool,
        headEventID: UInt64?,
        theme: MotionThemeStore,
        demo: Bool = false
    ) {
        guard let entry = overlays.first(where: {
            $0.screen.frame.contains(screenPoint)
        }) else {
            return
        }

        let windowPoint = entry.window.convertPoint(fromScreen: screenPoint)
        let caretPoint = entry.view.convert(windowPoint, from: nil)
        guard entry.view.bounds.contains(caretPoint) else { return }

        var settings = theme.settings
        if demo {
            // Demonstrate both groups once, even when the theme uses rare layers.
            for part in MotionPart.allCases {
                var layers = settings.layers(for: part)
                for i in layers.indices { layers[i].appearanceProbability = 1 }
                settings.setLayers(layers, for: part)
            }
            clearArtwork()
        }
        let canvas = entry.view.bounds
        let now = ProcessInfo.processInfo.systemUptime
        entry.view.visualState.addComposition(
            for: .paw,
            at: caretPoint,
            in: canvas,
            gentle: gentle,
            now: now,
            settings: settings,
            theme: theme,
            phraseGesture: nil,
            headEventID: nil
        )
        if startPeek {
            entry.view.visualState.addComposition(
                for: .head,
                at: caretPoint,
                in: canvas,
                gentle: false,
                now: now,
                settings: settings,
                theme: theme,
                phraseGesture: nil,
                headEventID: headEventID
            )
        }
        entry.view.needsDisplay = true
        startFrameLoop()
    }

    private func addPhraseHead(
        _ gesture: PianoPhraseGesture,
        headEventID: UInt64,
        at screenPoint: CGPoint,
        theme: MotionThemeStore
    ) {
        guard let entry = overlays.first(where: {
            $0.screen.frame.contains(screenPoint)
        }) else {
            return
        }

        let windowPoint = entry.window.convertPoint(fromScreen: screenPoint)
        let caretPoint = entry.view.convert(windowPoint, from: nil)
        guard entry.view.bounds.contains(caretPoint) else { return }

        let now = ProcessInfo.processInfo.systemUptime
        entry.view.visualState.addComposition(
            for: .head,
            at: caretPoint,
            in: entry.view.bounds,
            gentle: false,
            now: now,
            settings: theme.settings,
            theme: theme,
            phraseGesture: gesture,
            headEventID: headEventID
        )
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
        invalidatePhraseHeadDisplays()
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

    func refreshFeedbackState() {
        synchronizeGlobalMonitorsWithSystemState()
    }

    private func refreshMenuBar(authorized: Bool = AXIsProcessTrusted()) {
        let app = NSWorkspace.shared.frontmostApplication
        let state = MenuBarState(
            enabled: enabled,
            pianoMelodyEnabled: pianoMelodyEnabled,
            accessibilityGranted: authorized,
            pauseUntil: policy.pauseUntil,
            target: feedbackTarget(app),
            targetName: app?.localizedName,
            excludedBundleIDs: policy.excludedBundleIDs
        )
        guard let menuBar, state != lastMenuState else { return }
        if lastMenuState?.enabled != enabled || lastMenuState?.accessibilityGranted != authorized {
            tryWindow.updateAvailability(paused: !enabled, authorized: authorized)
        }
        lastMenuState = state
        menuBar.render(state)
    }

    func setTemporaryPause(_ paused: Bool) {
        pauseTimer?.invalidate()
        if paused {
            policy.pause(at: Date())
            if let deadline = policy.pauseUntil {
                let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                    self?.synchronizeGlobalMonitorsWithSystemState()
                }
                RunLoop.main.add(timer, forMode: .common)
                pauseTimer = timer
            }
        } else {
            policy.resume()
        }
        synchronizeGlobalMonitorsWithSystemState()
    }

    func toggleExclusion(for target: FeedbackTarget) {
        guard target == feedbackTarget(NSWorkspace.shared.frontmostApplication) else {
            synchronizeGlobalMonitorsWithSystemState()
            return
        }
        if policy.excludedBundleIDs.contains(target.bundleID) {
            removeExclusion(bundleID: target.bundleID)
            return
        }
        policy.excludedBundleIDs.insert(target.bundleID)
        saveExclusions()
    }

    func removeExclusion(bundleID: String) {
        policy.excludedBundleIDs.remove(bundleID)
        saveExclusions()
    }

    private func saveExclusions() {
        Settings.saveExcludedBundleIDs(policy.excludedBundleIDs)
        synchronizeGlobalMonitorsWithSystemState()
    }

    func toggleEnabled() {
        enabled.toggle()
        Settings.enabled = enabled
        if !enabled {
            resetRhythm(clearArtwork: true, resetFocus: true)
        }
        synchronizePianoMelodyActivity()
        synchronizeGlobalMonitorsWithSystemState()
    }

    func togglePianoMelody() {
        invalidatePhraseHeadDisplays()
        pianoMelodyEnabled.toggle()
        Settings.pianoMelodyEnabled = pianoMelodyEnabled
        synchronizePianoMelodyActivity()
        refreshMenuBar()
    }

    // MARK: - Theme transitions

    private enum ThemeTransitionError: LocalizedError {
        case unavailable, unsaved, staleUndo, undoFailed

        var errorDescription: String? {
            switch self {
            case .unavailable: return "主题窗口不可用。"
            case .unsaved: return "工作台草稿尚未保存，请先返回工作台处理。"
            case .staleUndo: return "作品已更改，请在动效工作台查看撤销记录。"
            case .undoFailed: return "未能撤销本次换肤，请在动效工作台检查保存状态。"
            }
        }
    }

    private var studio: MotionStudioWindow {
        if let motionStudioWindow { return motionStudioWindow }
        let window = MotionStudioWindow(store: MotionThemeStore.shared) { [weak self] in
            self?.openTryWindow()
        }
        window.model.onBeforeThemeSwitch = { try LocalThemeLibrary().protectBeforeSwitch($0) }
        window.onOpenLibrary = { [weak self] in self?.openLibrary() }
        motionStudioWindow = window
        return window
    }

    private func cancelTrialPreview() {
        guard tryWindow.previewStore != nil else { return }
        tryWindow.cancelThemePreview()
    }

    func openTryWindow() {
        cancelTrialPreview()
        if let window = motionStudioWindow, !window.commitPendingEdits() {
            window.show()
            return
        }
        refreshMenuBar()
        tryWindow.show()
    }

    func openMotionStudio() {
        cancelTrialPreview()
        studio.show()
    }

    func openLibrary() {
        cancelTrialPreview()
        if let window = motionStudioWindow, !window.commitPendingEdits() {
            window.show()
            return
        }
        if libraryWindow == nil {
            libraryWindow = LocalThemeLibraryWindow(currentData: { [weak self] in
                guard let self else { throw ThemeTransitionError.unavailable }
                return try self.currentThemeData()
            }, apply: { [weak self] data in
                guard let self else { throw ThemeTransitionError.unavailable }
                try self.applyTheme(data, fromTrial: false)
            })
        }
        libraryWindow?.show()
    }

    func currentThemeData() throws -> Data {
        guard studio.commitPendingEdits() else { throw ThemeTransitionError.unsaved }
        return try studio.model.store.themeData()
    }

    func applyTheme(_ data: Data, fromTrial: Bool) throws {
        guard studio.commitPendingEdits() else { throw ThemeTransitionError.unsaved }
        let model = studio.model
        try model.applyThemeData(data)
        trialUndo = nil
        if fromTrial, model.canUndoEdit {
            // Even editing a slider back to its initial value can move the undo
            // cursor without a store write. Invalidate on either kind of change.
            trialUndo = model.$settings.dropFirst().map { _ in () }
                .merge(with: model.store.objectWillChange)
                .sink { [weak self] _ in self?.trialUndo = nil }
        }
        cancelTrialPreview()
        resetRhythm(clearArtwork: true, resetFocus: true)
    }

    private func undoTrialTheme() throws {
        guard studio.commitPendingEdits() else { throw ThemeTransitionError.unsaved }
        guard trialUndo != nil, studio.model.canUndoEdit else { throw ThemeTransitionError.staleUndo }
        guard studio.model.undoEdit() else { throw ThemeTransitionError.undoFailed }
        trialUndo = nil
        cancelTrialPreview()
        resetRhythm(clearArtwork: true, resetFocus: true)
    }
}

extension PianoMelodyPlayer: PianoMelodyPlaying {}
