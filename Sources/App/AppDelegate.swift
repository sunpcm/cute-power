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
    private let localPhraseHeadDisplayGate = PhraseHeadDisplayGate()
    private let systemPhraseHeadDisplayGate = PhraseHeadDisplayGate()
    private var enabled = Settings.enabled
    private var pianoMelodyEnabled = Settings.pianoMelodyEnabled
    private let pianoMelodyController = PianoMelodyController(
        label: "io.github.sunpcm.cute-power.piano-melody"
    ) {
        PianoMelodyPlayer()
    }
    private var lastFocusToken: CaretFocusToken?

    private var enhancedUIApps: [pid_t: Int] = [:]
    private var axEnablementUnsupported: Set<pid_t> = []
    private let maximumEnhancedUIAttempts = 6

    private lazy var tryWindow = HeiziTryWindow(
        onPulse: { [weak self] point, isBackspace, physicalEventID in
            self?.handleLocalPulse(
                at: point,
                isBackspace: isBackspace,
                physicalEventID: physicalEventID
            )
        },
        onReset: { [weak self] in
            self?.resetRhythm(clearArtwork: true, resetFocus: true)
        },
        onOpenMotionStudio: { [weak self] in
            self?.openMotionStudio()
        },
        onPhysicalKeyDown: { [weak self] physicalEventID in
            self?.handleLocalPhysicalKeyDown(physicalEventID: physicalEventID)
        }
    )

    private var motionStudioWindow: MotionStudioWindow?

    init(workbenchWindow: MotionStudioWindow? = nil) {
        self.motionStudioWindow = workbenchWindow
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        menuBar = MenuBarController(actions: self)
        rebuildOverlays()
        installObservers()

        installGlobalMonitorsIfTrusted()
        synchronizePianoMelodyActivity()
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
        removeGlobalInputMonitors()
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
            systemPhraseHeadDisplayGate.invalidate()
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
            systemPhraseHeadDisplayGate.invalidate()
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
            guard let frontmostPID = NSWorkspace.shared.frontmostApplication?
                    .processIdentifier,
                  let caret = exactTextInsertionContext(),
                  caret.focusToken.processIdentifier == frontmostPID
            else {
                return
            }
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
                    processIdentifier: frontmostPID,
                    focusToken: caret.focusToken,
                    displayToken: displayToken
                )
            )

        case .backspace:
            guard let point = exactTextInsertionPoint() else { return }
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
    private func synchronizeGlobalMonitorsWithSystemState() {
        guard AXIsProcessTrusted() else {
            systemPhraseHeadDisplayGate.invalidate()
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

    private func exactTextInsertionContext() -> (
        point: CGPoint,
        focusToken: CaretFocusToken
    )? {
        enableEnhancedAccessibilityForFrontmost()
        let resolution = resolveCaret()

        guard let focusToken = resolution.focusToken,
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

    private func exactTextInsertionPoint() -> CGPoint? {
        exactTextInsertionContext()?.point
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

    private func handleLocalPhysicalKeyDown(physicalEventID: UInt64) {
        let displayToken = localPhraseHeadDisplayGate.capture()
        playPianoNoteIfActive(
            headEventID: physicalEventID,
            phraseContext: .local(displayToken: displayToken)
        )
    }

    private enum PhraseDisplayContext {
        case local(displayToken: UInt64)
        case system(
            processIdentifier: pid_t,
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
        case .local(let displayToken):
            guard localPhraseHeadDisplayGate.isCurrent(displayToken),
                  let screenPoint = tryWindow.currentPhraseHeadCaretScreenPoint()
            else {
                return
            }
            addPhraseHead(
                gesture,
                headEventID: headEventID,
                at: screenPoint
            )

        case .system(
            let processIdentifier,
            let previousFocusToken,
            let displayToken
        ):
            guard systemPhraseHeadDisplayGate.isCurrent(displayToken),
                  AXIsProcessTrusted(),
                  !IsSecureEventInputEnabled(),
                  sessionAllowsFeedback(),
                  let frontmostProcessIdentifier =
                    NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  frontmostProcessIdentifier == processIdentifier,
                  frontmostProcessIdentifier
                    != ProcessInfo.processInfo.processIdentifier
            else {
                return
            }
            let resolution = resolveCaret()
            guard let point = resolution.point,
                  let focusToken = resolution.focusToken,
                  focusToken == previousFocusToken,
                  focusToken.processIdentifier == processIdentifier
            else {
                return
            }
            addPhraseHead(
                gesture,
                headEventID: headEventID,
                at: point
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
            headEventID: physicalEventID
        )
    }

    private func applyPulse(
        at screenPoint: CGPoint,
        kind: HeiziPulseKind,
        headEventID: UInt64?
    ) {
        let decision = rhythm.pulse(kind, at: ProcessInfo.processInfo.systemUptime)
        guard decision.accepted else { return }

        tryWindow.updateStreak(decision.count, didPeek: decision.didPeek)

        if decision.drawPaw {
            addArtwork(
                at: screenPoint,
                gentle: decision.gentle,
                startPeek: decision.startedPeek,
                headEventID: headEventID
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

    private func addArtwork(
        at screenPoint: CGPoint,
        gentle: Bool,
        startPeek: Bool,
        headEventID: UInt64?
    ) {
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
            theme: MotionThemeStore.shared,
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
                theme: MotionThemeStore.shared,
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
        at screenPoint: CGPoint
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
            settings: MotionThemeStore.shared.settings,
            theme: MotionThemeStore.shared,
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

    private var menuBarState: MenuBarState {
        MenuBarState(
            enabled: enabled,
            pianoMelodyEnabled: pianoMelodyEnabled,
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
        synchronizePianoMelodyActivity()
        refreshMenuBar()
    }

    func togglePianoMelody() {
        invalidatePhraseHeadDisplays()
        pianoMelodyEnabled.toggle()
        Settings.pianoMelodyEnabled = pianoMelodyEnabled
        synchronizePianoMelodyActivity()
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

extension PianoMelodyPlayer: PianoMelodyPlaying {}
