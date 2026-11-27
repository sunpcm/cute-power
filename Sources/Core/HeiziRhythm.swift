import Foundation

enum HeiziPulseKind {
    case text
    case backspace
}

struct HeiziRhythmConfiguration {
    var peekThreshold = 8
    var maximumInterval: TimeInterval = 2.0
    var mergeInterval: TimeInterval = 0.035
    var backspaceThrottle: TimeInterval = 0.24
}

struct HeiziRhythmDecision: Equatable {
    let accepted: Bool
    let count: Int
    let didPeek: Bool
    let startedPeek: Bool
    let drawPaw: Bool
    let gentle: Bool
}

/// Shared rhythm state for global input and the local trial editor.
///
/// The model only receives already-validated pulses. It deliberately contains no
/// key-code or text handling so that the safety policy stays at the event boundary.
final class HeiziRhythmState {
    private let configuration: HeiziRhythmConfiguration

    private(set) var count = 0
    private(set) var didPeek = false

    private var lastTextPulseAt: TimeInterval = -.greatestFiniteMagnitude
    private var lastBackspaceAt: TimeInterval = -.greatestFiniteMagnitude

    init(configuration: HeiziRhythmConfiguration = HeiziRhythmConfiguration()) {
        self.configuration = configuration
    }

    var hasProgress: Bool {
        count > 0 || didPeek
    }

    var peekThreshold: Int {
        configuration.peekThreshold
    }

    func pulse(_ kind: HeiziPulseKind, at now: TimeInterval) -> HeiziRhythmDecision {
        switch kind {
        case .text:
            return textPulse(at: now)
        case .backspace:
            return backspacePulse(at: now)
        }
    }

    func reset() {
        count = 0
        didPeek = false
        lastTextPulseAt = -.greatestFiniteMagnitude
        lastBackspaceAt = -.greatestFiniteMagnitude
    }

    /// Returns the time at which the current text run expires, or nil when there
    /// is no run to expire.
    func resetDeadline() -> TimeInterval? {
        guard hasProgress else { return nil }
        return lastTextPulseAt + configuration.maximumInterval
    }

    private func textPulse(at now: TimeInterval) -> HeiziRhythmDecision {
        if lastTextPulseAt > -.greatestFiniteMagnitude {
            let interval = now - lastTextPulseAt
            if interval < configuration.mergeInterval {
                return decision(accepted: false, drawPaw: false)
            }
            if interval > configuration.maximumInterval {
                resetProgress()
            }
        }

        let wasAlreadyPeeking = didPeek
        count = min(count + 1, configuration.peekThreshold)
        if count >= configuration.peekThreshold {
            didPeek = true
        }
        lastTextPulseAt = now

        return HeiziRhythmDecision(
            accepted: true,
            count: count,
            didPeek: didPeek,
            startedPeek: didPeek && !wasAlreadyPeeking,
            drawPaw: true,
            gentle: false
        )
    }

    private func backspacePulse(at now: TimeInterval) -> HeiziRhythmDecision {
        if now - lastBackspaceAt < configuration.backspaceThrottle {
            return decision(accepted: false, drawPaw: false)
        }
        lastBackspaceAt = now
        return HeiziRhythmDecision(
            accepted: true,
            count: count,
            didPeek: didPeek,
            startedPeek: false,
            drawPaw: true,
            gentle: true
        )
    }

    private func resetProgress() {
        count = 0
        didPeek = false
        lastTextPulseAt = -.greatestFiniteMagnitude
    }

    private func decision(accepted: Bool, drawPaw: Bool) -> HeiziRhythmDecision {
        HeiziRhythmDecision(
            accepted: accepted,
            count: count,
            didPeek: didPeek,
            startedPeek: false,
            drawPaw: drawPaw,
            gentle: false
        )
    }
}
