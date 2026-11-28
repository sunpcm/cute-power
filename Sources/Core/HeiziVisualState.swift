import CoreGraphics
import Foundation

struct HeiziPawMark {
    let center: CGPoint
    let bornAt: TimeInterval
    let gentle: Bool
    let settings: MotionSettings

    var duration: TimeInterval {
        let configured = Self.clamped(
            settings.pawDuration,
            to: MotionSettings.pawDurationRange
        )
        return gentle ? configured * (0.42 / 0.62) : configured
    }

    func opacity(at now: TimeInterval) -> CGFloat {
        let age = max(0, now - bornAt)
        guard age < duration else { return 0 }
        let fadeStart = duration * 0.58
        if age <= fadeStart { return gentle ? 0.38 : 0.82 }
        let remaining = (duration - age) / (duration - fadeStart)
        return CGFloat(remaining) * (gentle ? 0.38 : 0.82)
    }

    func size(at now: TimeInterval) -> CGFloat {
        let age = max(0, now - bornAt)
        let entrance = min(1, age / 0.12)
        let eased = 1 - pow(1 - entrance, 3)
        let configured = Self.clamped(
            settings.pawSize,
            to: MotionSettings.pawSizeRange
        )
        let base = configured * (gentle ? 13 / 19 : 1)
        return base * (0.88 + 0.12 * eased)
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> CGFloat {
        CGFloat(min(max(value, range.lowerBound), range.upperBound))
    }
}

struct HeiziPeekMark {
    let rect: CGRect
    let bornAt: TimeInterval
    let settings: MotionSettings

    var duration: TimeInterval {
        min(
            max(settings.headDuration, MotionSettings.headDurationRange.lowerBound),
            MotionSettings.headDurationRange.upperBound
        )
    }

    func progress(at now: TimeInterval) -> CGFloat {
        let age = max(0, now - bornAt)
        return min(1, max(0, CGFloat(age / duration)))
    }

    func opacity(at now: TimeInterval) -> CGFloat {
        let age = max(0, now - bornAt)
        guard age < duration else { return 0 }
        let enter = min(1, age / 0.18)
        let exitStart = duration * 0.88
        let exit = age <= exitStart ? 1 : max(0, (duration - age) / (duration - exitStart))
        return CGFloat(min(enter, exit))
    }
}

/// Visual-only state. Positions and canvas rectangles use the y-down coordinate
/// space of the flipped overlay view.
struct HeiziVisualState {
    private(set) var paws: [HeiziPawMark] = []
    private(set) var peek: HeiziPeekMark?
    private let maximumPawCount = 24

    var hasArtwork: Bool {
        !paws.isEmpty || peek != nil
    }

    mutating func addPaw(at center: CGPoint,
                         gentle: Bool,
                         now: TimeInterval,
                         settings: MotionSettings = MotionSettings()) {
        paws.append(
            HeiziPawMark(
                center: center,
                bornAt: now,
                gentle: gentle,
                settings: settings
            )
        )
        if paws.count > maximumPawCount {
            paws.removeFirst(paws.count - maximumPawCount)
        }
    }

    mutating func addPeek(above anchor: CGPoint,
                          in canvas: CGRect,
                          now: TimeInterval,
                          settings: MotionSettings = MotionSettings()) {
        guard let rect = Self.peekRect(
            above: anchor,
            in: canvas,
            settings: settings
        ) else {
            return
        }
        peek = HeiziPeekMark(rect: rect, bornAt: now, settings: settings)
    }

    mutating func prune(at now: TimeInterval) {
        paws.removeAll { now - $0.bornAt >= $0.duration }
        if let peek, now - peek.bornAt >= peek.duration {
            self.peek = nil
        }
    }

    /// Returns whether this screen needs a frame now and whether its animation
    /// remains alive. The final expired frame requests one clear without
    /// keeping the shared frame timer running.
    mutating func advanceFrame(at now: TimeInterval) -> (redraw: Bool, animating: Bool) {
        let redraw = hasArtwork
        guard redraw else { return (false, false) }

        prune(at: now)
        return (true, isAnimating(at: now))
    }

    mutating func clear() {
        paws.removeAll()
        peek = nil
    }

    func isAnimating(at now: TimeInterval) -> Bool {
        if paws.contains(where: { now - $0.bornAt < $0.duration }) {
            return true
        }
        if let peek, now - peek.bornAt < peek.duration {
            return true
        }
        return false
    }

    func draw(in context: CGContext,
              now: TimeInterval,
              theme: MotionThemeStore? = nil) {
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        for paw in paws {
            HeiziArtwork.drawPaw(
                in: context,
                center: paw.center,
                size: paw.size(at: now),
                rotation: 0,
                opacity: paw.opacity(at: now),
                image: theme?.image(for: .paw)
            )
        }

        if let peek {
            HeiziArtwork.drawPeek(
                in: context,
                rect: peek.rect,
                progress: peek.progress(at: now),
                opacity: peek.opacity(at: now),
                image: theme?.image(for: .head)
            )
        }
    }

    private static func peekRect(above anchor: CGPoint,
                                 in canvas: CGRect,
                                 settings: MotionSettings) -> CGRect? {
        let configuredWidth = CGFloat(
            min(
                max(settings.headSize, MotionSettings.headSizeRange.lowerBound),
                MotionSettings.headSizeRange.upperBound
            )
        )
        let width = min(configuredWidth, max(0, canvas.width - 4))
        let availableHeight = max(0, anchor.y - canvas.minY - 6)
        // The original 96 x 60 peek area remains the default visual anchor.
        let height = min(configuredWidth * (60 / 96), availableHeight)
        guard width >= 24, height >= 20 else { return nil }

        let preferredY = anchor.y - height - 6
        let y = min(max(preferredY, canvas.minY + 2), canvas.maxY - height - 2)

        let rightEdge = anchor.x + 20
        let preferredX = rightEdge - width
        let x = min(max(preferredX, canvas.minX + 2), max(canvas.minX + 2, canvas.maxX - width - 2))
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

enum HeiziArtworkGeometry {
    /// Moves the paw slightly above the caret so it does not cover the text or
    /// an IME candidate row, while keeping the complete mark on screen.
    static func pawPoint(above caret: CGPoint,
                         in canvas: CGRect,
                         gentle: Bool,
                         settings: MotionSettings = MotionSettings()) -> CGPoint {
        let configuredSize = CGFloat(
            min(
                max(settings.pawSize, MotionSettings.pawSizeRange.lowerBound),
                MotionSettings.pawSizeRange.upperBound
            )
        )
        let visualSize = configuredSize * (gentle ? 13 / 19 : 1)
        let upwardOffset = max(gentle ? 6 : 12, visualSize / 2 + 2)
        let inset = max(12, visualSize / 2 + 2)
        let minX = canvas.minX + inset
        let maxX = max(minX, canvas.maxX - inset)
        let minY = canvas.minY + inset
        let maxY = max(minY, canvas.maxY - inset)
        return CGPoint(
            x: min(max(caret.x, minX), maxX),
            y: min(max(caret.y - upwardOffset, minY), maxY)
        )
    }
}
