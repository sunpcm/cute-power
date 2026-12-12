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

struct HeiziRenderedLayer {
    let layerID: UUID
    let part: MotionPart
    let frame: CGRect
    let opacity: CGFloat
    let scale: CGFloat
    let progress: CGFloat
    let displayPhase: CGFloat
    let image: CGImage?
    let effect: MotionEffect
    let reveal: CGFloat?
    let usesCustomOpacity: Bool
    let phraseGesture: PianoPhraseGesture?
}

struct HeiziCompositionLayer {
    let layer: MotionLayer
    let baseFrame: CGRect
    let image: CGImage?
    let startsAt: TimeInterval
    let endsAt: TimeInterval
    let duration: TimeInterval
    let sequence: [HeiziCompositionFrame]
}

struct HeiziCompositionFrame {
    let image: CGImage
    let endsAt: TimeInterval
}

struct HeiziComposition {
    let part: MotionPart
    let bornAt: TimeInterval
    let endAt: TimeInterval
    let caret: CGPoint
    let canvas: CGRect
    let gentle: Bool
    let layers: [HeiziCompositionLayer]
    var phraseGesture: PianoPhraseGesture?
    let headEventID: UInt64?
}

/// Visual-only state. Positions and canvas rectangles use the y-down coordinate
/// space of the flipped overlay view.
struct HeiziVisualState {
    private(set) var paws: [HeiziPawMark] = []
    private(set) var peek: HeiziPeekMark?
    private(set) var compositions: [HeiziComposition] = []
    private let maximumPawCount = 24
    private let maximumCompositionCountPerPart = 32
    private let maximumRememberedHeadEventCount = 128
    private var headEventBornAt: [UInt64: TimeInterval] = [:]
    private static let completeHeadDisplayPhase: CGFloat = 0.70
    private static let gentlePawSizeScale = 13.0 / 19.0
    private static let gentleClassicDurationScale = 0.42 / 0.62

    var hasArtwork: Bool {
        !paws.isEmpty || peek != nil || !compositions.isEmpty
    }

    mutating func addComposition(for part: MotionPart,
                                 at caret: CGPoint,
                                 in canvas: CGRect,
                                 gentle: Bool,
                                 now: TimeInterval,
                                 settings: MotionSettings,
                                 theme: MotionThemeStore? = nil,
                                 phraseGesture: PianoPhraseGesture? = nil,
                                 headEventID: UInt64? = nil,
                                 probabilityRoll: (UUID) -> Double = { _ in Double.random(in: 0..<1) }) {
        guard canvas.width > 0, canvas.height > 0 else { return }

        let nextPhraseGesture = part == .head ? phraseGesture : nil
        let nextHeadEventID = part == .head ? headEventID : nil
        var suppressOrdinaryHead = false
        if part == .head {
            if let nextHeadEventID,
               headEventBornAt[nextHeadEventID] != nil {
                upgradeHeadComposition(
                    eventID: nextHeadEventID,
                    phraseGesture: nextPhraseGesture,
                    now: now
                )
                return
            }

            suppressOrdinaryHead = nextPhraseGesture == nil
                && activePhraseCompositionIndex(at: now) != nil
        }

        let headAnchor = HeiziArtworkGeometry.pawPoint(
            above: caret,
            in: canvas,
            gentle: false,
            settings: settings
        )
        var snapshots: [HeiziCompositionLayer] = []
        var hasEligibleLayer = false

        for layer in settings.layers(for: part).prefix(MotionSettings.maximumLayers) {
            // A phrase suppresses duplicate ordinary *static* heads, not an
            // independently triggered image sequence.
            guard !suppressOrdinaryHead || !layer.frames.isEmpty else { continue }
            let duration = Self.effectiveDuration(
                of: layer,
                part: part,
                gentle: gentle
            )
            guard duration > 0 else { continue }

            let baseFrame: CGRect?
            switch part {
            case .paw:
                let size = Self.effectivePawSize(
                    layer.size,
                    gentle: gentle
                )
                let center = HeiziArtworkGeometry.pawPoint(
                    above: caret,
                    in: canvas,
                    gentle: gentle,
                    size: layer.size
                )
                baseFrame = CGRect(
                    x: center.x - CGFloat(size) / 2,
                    y: center.y - CGFloat(size) / 2,
                    width: CGFloat(size),
                    height: CGFloat(size)
                )

            case .head:
                baseFrame = Self.peekRect(
                    above: headAnchor,
                    in: canvas,
                    size: layer.size
                )
            }

            guard let baseFrame, baseFrame.width > 0, baseFrame.height > 0 else {
                continue
            }
            hasEligibleLayer = true
            let probability = layer.appearanceProbability
            guard probability > 0,
                  probability >= 1 || probabilityRoll(layer.id) < probability else {
                continue
            }
            let delay = Self.clampedDelay(layer.delay)
            let startsAt = now + delay
            let endsAt = layer.frames.isEmpty
                ? startsAt + duration
                : Self.sequenceBoundary(bornAt: now, delay: delay, seconds: duration)
            var sequence: [HeiziCompositionFrame] = []
            var elapsedMilliseconds = 0
            for frame in layer.frames {
                guard let image = theme?.image(for: frame.id) else { break }
                elapsedMilliseconds += frame.holdMilliseconds
                sequence.append(HeiziCompositionFrame(
                    image: image,
                    endsAt: Self.sequenceBoundary(
                        bornAt: now, delay: delay,
                        seconds: Double(elapsedMilliseconds) / 1000
                    )
                ))
            }
            // Never substitute built-in artwork or another frame when a
            // sequence's assets cannot all be resolved at trigger time.
            guard sequence.count == layer.frames.count else { continue }
            snapshots.append(
                HeiziCompositionLayer(
                    layer: layer,
                    baseFrame: baseFrame,
                    image: sequence.isEmpty ? theme?.image(for: layer.id) : nil,
                    startsAt: layer.frames.isEmpty ? startsAt : Self.sequenceBoundary(
                        bornAt: now, delay: delay, seconds: 0
                    ),
                    endsAt: endsAt,
                    duration: duration,
                    sequence: sequence
                )
            )
        }

        // A probability miss still consumes this head event. A second input
        // source may upgrade a visible group, but must not reroll a missed one.
        if hasEligibleLayer, let nextHeadEventID {
            rememberHeadEvent(nextHeadEventID, bornAt: now)
        }
        guard !snapshots.isEmpty else { return }
        if part == .head && nextPhraseGesture != nil {
            // Preserve the old static-head replacement policy without cutting
            // off sequences that belong to earlier, independent triggers.
            retireStaticHeads(at: now)
        }
        let endAt = snapshots.reduce(now) { latest, snapshot in
            max(latest, snapshot.endsAt)
        }
        compositions.append(
            HeiziComposition(
                part: part,
                bornAt: now,
                endAt: endAt,
                caret: caret,
                canvas: canvas,
                gentle: gentle,
                layers: snapshots,
                phraseGesture: nextPhraseGesture,
                headEventID: nextHeadEventID
            )
        )
        trimCompositions(for: part)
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
        compositions.removeAll { now >= $0.endAt }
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
        compositions.removeAll()
        headEventBornAt.removeAll()
    }

    func isAnimating(at now: TimeInterval) -> Bool {
        if paws.contains(where: { now - $0.bornAt < $0.duration }) {
            return true
        }
        if let peek, now - peek.bornAt < peek.duration {
            return true
        }
        if compositions.contains(where: { now < $0.endAt }) {
            return true
        }
        return false
    }

    func renderedLayers(at now: TimeInterval) -> [HeiziRenderedLayer] {
        compositions.flatMap { composition in
            composition.layers.compactMap { snapshot in
                renderedLayer(
                    snapshot,
                    composition: composition,
                    at: now
                )
            }
        }
    }

    func draw(in context: CGContext,
              now: TimeInterval,
              theme: MotionThemeStore? = nil) {
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)

        for composition in compositions {
            for snapshot in composition.layers {
                guard let layer = renderedLayer(
                    snapshot,
                    composition: composition,
                    at: now
                ) else {
                    continue
                }
                draw(layer, in: context)
            }
        }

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
        peekRect(
            above: anchor,
            in: canvas,
            size: settings.headSize
        )
    }

    private static func peekRect(above anchor: CGPoint,
                                 in canvas: CGRect,
                                 size: Double) -> CGRect? {
        let configuredWidth = CGFloat(
            min(
                max(size, MotionSettings.headSizeRange.lowerBound),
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

    private func renderedLayer(_ snapshot: HeiziCompositionLayer,
                               composition: HeiziComposition,
                               at now: TimeInterval) -> HeiziRenderedLayer? {
        let duration = snapshot.duration
        guard duration > 0 else { return nil }

        guard now >= snapshot.startsAt, now < snapshot.endsAt else { return nil }
        let image: CGImage?
        if snapshot.sequence.isEmpty {
            image = snapshot.image
        } else {
            // Half-open intervals: at the exact boundary use the next image.
            // Compare absolute times rather than subtracting bornAt and
            // rounding a potentially cancelled floating-point millisecond.
            guard let frame = snapshot.sequence.first(where: { now < $0.endsAt }) else {
                return nil
            }
            image = frame.image
        }

        let age = max(0, now - snapshot.startsAt)
        let progress = min(max(age / duration, 0), 1)
        let offset = snapshot.layer.path.offset(
            at: snapshot.layer.positionEasing.parameter(at: progress)
        )
        let phraseGesture = composition.part == .head
            ? composition.phraseGesture
            : nil
        let gestureOffset = phraseGesture == .nod
            ? Self.nodOffset(
                progress: progress,
                height: snapshot.baseFrame.height
            )
            : 0
        let legacySafeBottom = phraseGesture == .nod
            ? min(
                composition.canvas.maxY,
                composition.caret.y - 6
            )
            : snapshot.baseFrame.maxY
        let customScale = snapshot.layer.scaleKeyframes.flatMap {
            MotionKeyframe.value(at: progress, in: $0)
        }
        let safeBottom = customScale == nil ? legacySafeBottom : min(
            legacySafeBottom,
            composition.caret.y - (composition.part == .head ? 6 : 2)
        )
        // Translation alone cannot contain a scaled artwork larger than its
        // available canvas (or the caret-safe region). Cap only custom scales;
        // keep all legacy frame and scale calculations unchanged.
        let scale = customScale.map {
            Self.fittedCustomScale(
                CGFloat($0), frame: snapshot.baseFrame,
                canvas: composition.canvas, safeBottom: safeBottom
            )
        } ?? Self.effectScale(
            progress: progress,
            age: age,
            part: composition.part,
            effect: snapshot.layer.effect
        )
        let frame = Self.clamped(
            snapshot.baseFrame.offsetBy(
                dx: CGFloat(offset.x),
                dy: CGFloat(offset.y) + gestureOffset
            ),
            in: composition.canvas,
            scale: scale,
            safeBottom: safeBottom,
            useActualScale: customScale != nil
        )
        let opacity = Self.effectOpacity(
            progress: progress,
            age: age,
            duration: duration,
            part: composition.part,
            layer: snapshot.layer,
            gentle: composition.gentle
        )
        let reveal: CGFloat?
        // Sequence images replace only the artwork. Classic and phrase
        // reveals continue to use the same whole-layer progress as the path,
        // scale and opacity; a partially clipped final frame is intentional.
        switch phraseGesture {
        case .halfPeek:
            reveal = Self.halfPeekReveal(at: progress)
        case .nod:
            reveal = 1
        case nil:
            reveal = nil
        }

        return HeiziRenderedLayer(
            layerID: snapshot.layer.id,
            part: composition.part,
            frame: frame,
            opacity: opacity,
            scale: scale,
            progress: CGFloat(progress),
            displayPhase: composition.part == .head
                && (phraseGesture != nil || snapshot.layer.effect != .classic)
                ? Self.completeHeadDisplayPhase
                : CGFloat(progress),
            image: image,
            effect: snapshot.layer.effect,
            reveal: reveal,
            usesCustomOpacity: snapshot.layer.opacityKeyframes != nil,
            phraseGesture: phraseGesture
        )
    }

    private func draw(_ layer: HeiziRenderedLayer,
                      in context: CGContext) {
        switch layer.part {
        case .paw:
            HeiziArtwork.drawPaw(
                in: context,
                center: CGPoint(x: layer.frame.midX, y: layer.frame.midY),
                size: layer.frame.width * layer.scale,
                rotation: 0,
                opacity: layer.opacity,
                image: layer.image
            )

        case .head:
            HeiziArtwork.drawPeek(
                in: context,
                rect: layer.frame,
                progress: layer.displayPhase,
                opacity: layer.opacity,
                image: layer.image,
                scale: layer.scale,
                reveal: layer.reveal,
                useRevealOpacity: !layer.usesCustomOpacity
            )
        }
    }

    private static func effectOpacity(progress: Double,
                                      age: TimeInterval,
                                      duration: TimeInterval,
                                      part: MotionPart,
                                      layer: MotionLayer,
                                      gentle: Bool) -> CGFloat {
        if let track = layer.opacityKeyframes,
           let value = MotionKeyframe.value(at: progress, in: track) {
            // Preserve the light-feedback attenuation relative to a normal
            // paw without layering the legacy opacity envelope over the track.
            let gentleMultiplier = gentle && part == .paw
                ? (layer.effect == .classic ? 0.38 / 0.82 : 0.55)
                : 1
            return CGFloat(value * gentleMultiplier)
        }
        switch layer.effect {
        case .classic:
            switch part {
            case .paw:
                let fullOpacity = gentle ? 0.38 : 0.82
                let fadeStart = duration * 0.58
                if age <= fadeStart {
                    return CGFloat(fullOpacity)
                }
                let remaining = (duration - age) / (duration - fadeStart)
                return CGFloat(max(0, remaining) * fullOpacity)

            case .head:
                let enter = min(1, age / 0.18)
                let exitStart = duration * 0.88
                let exit = age <= exitStart
                    ? 1
                    : max(0, (duration - age) / (duration - exitStart))
                return CGFloat(min(enter, exit))
            }

        case .pop:
            let fadeIn = smoothstep(min(1, progress / 0.08))
            let fadeOut = smoothstep(min(1, (1 - progress) / 0.12))
            return CGFloat(min(fadeIn, fadeOut) * (gentle && part == .paw ? 0.55 : 1))

        case .fade:
            let fadeIn = layer.fadeInFraction == 0
                ? 1 : smoothstep(min(1, progress / layer.fadeInFraction))
            let fadeOut = layer.fadeOutFraction == 0
                ? 1 : smoothstep(min(1, (1 - progress) / layer.fadeOutFraction))
            return CGFloat(min(fadeIn, fadeOut) * (gentle && part == .paw ? 0.55 : 1))
        }
    }

    private static func effectScale(progress: Double,
                                    age: TimeInterval,
                                    part: MotionPart,
                                    effect: MotionEffect) -> CGFloat {
        switch effect {
        case .classic:
            guard part == .paw else { return 1 }
            let entrance = min(1, age / 0.12)
            let eased = 1 - pow(1 - entrance, 3)
            return CGFloat(0.88 + 0.12 * eased)

        case .fade:
            return 1

        case .pop:
            if progress < 0.18 {
                return CGFloat(0.48 + smoothstep(progress / 0.18) * 0.70)
            }
            if progress < 0.32 {
                return CGFloat(1.18 - smoothstep((progress - 0.18) / 0.14) * 0.18)
            }
            if progress < 0.78 {
                return 1
            }
            return CGFloat(1 - smoothstep((progress - 0.78) / 0.22) * 0.38)
        }
    }

    private static func fittedCustomScale(_ scale: CGFloat,
                                          frame: CGRect,
                                          canvas: CGRect,
                                          safeBottom: CGFloat) -> CGFloat {
        let availableHeight = max(0, min(canvas.maxY, safeBottom) - canvas.minY)
        return max(0, min(scale, canvas.width / frame.width, availableHeight / frame.height))
    }

    private static func clamped(_ frame: CGRect,
                                in canvas: CGRect,
                                scale: CGFloat,
                                safeBottom: CGFloat,
                                useActualScale: Bool = false) -> CGRect {
        let safeScale = useActualScale ? scale : max(1, scale)
        let scaledWidth = frame.width * safeScale
        let scaledHeight = frame.height * safeScale
        let halfWidth = scaledWidth / 2
        let halfHeight = scaledHeight / 2
        let centerX = min(
            max(frame.midX, canvas.minX + halfWidth),
            max(canvas.minX + halfWidth, canvas.maxX - halfWidth)
        )
        let minimumCenterY = canvas.minY + halfHeight
        let maximumScreenCenterY = max(
            minimumCenterY,
            canvas.maxY - halfHeight
        )
        let safeCenterY = safeBottom - halfHeight
        let centerY = min(
            max(frame.midY, minimumCenterY),
            max(minimumCenterY, min(maximumScreenCenterY, safeCenterY))
        )
        return CGRect(
            x: centerX - frame.width / 2,
            y: centerY - frame.height / 2,
            width: frame.width,
            height: frame.height
        )
    }

    private static func smoothstep(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }

    private static func halfPeekReveal(at progress: Double) -> CGFloat {
        let phase = CGFloat(min(max(progress, 0), 1))
        let riseEnd: CGFloat = 0.20
        let holdEnd: CGFloat = 0.74
        if phase < riseEnd {
            return 0.5 * smoothstep(CGFloat(phase / riseEnd))
        }
        if phase <= holdEnd {
            return 0.5
        }
        let retractProgress = (phase - holdEnd) / (1 - holdEnd)
        return 0.5 * (1 - smoothstep(CGFloat(retractProgress)))
    }

    private static func nodOffset(progress: Double,
                                  height: CGFloat) -> CGFloat {
        let amplitude = min(8, max(4, height * 0.12))
        return amplitude * CGFloat(sin(Double.pi * min(max(progress, 0), 1)))
    }

    private static func clampedDelay(_ delay: Double) -> TimeInterval {
        min(
            max(delay, MotionSettings.delayRange.lowerBound),
            MotionSettings.delayRange.upperBound
        )
    }

    private static func effectiveDuration(of layer: MotionLayer,
                                          part: MotionPart,
                                          gentle: Bool) -> TimeInterval {
        let duration = max(0, layer.playbackDuration)
        guard layer.frames.isEmpty, part == .paw, gentle, layer.effect == .classic else {
            return duration
        }
        return duration * gentleClassicDurationScale
    }

    private static func sequenceBoundary(bornAt: TimeInterval,
                                         delay: TimeInterval,
                                         seconds: TimeInterval) -> TimeInterval {
        // Runtime clocks use positive uptime. In the studio, the composition
        // is reconstructed at negative bornAt and sampled at zero; sum the
        // offsets first and absorb only cancellation noise at that origin.
        if bornAt < 0 {
            let offset = delay + seconds
            let boundary = bornAt + offset
            return abs(boundary) <= 2 * max(bornAt.ulp, offset.ulp) ? 0 : boundary
        }
        return (bornAt + delay) + seconds
    }

    private mutating func retireStaticHeads(at now: TimeInterval,
                                            keeping eventID: UInt64? = nil) {
        compositions = compositions.compactMap { composition in
            guard composition.part == .head, now < composition.endAt,
                  eventID == nil || composition.headEventID != eventID else {
                return composition
            }
            let remaining = composition.layers.filter {
                !$0.sequence.isEmpty && now < $0.endsAt
            }
            guard let endAt = remaining.map(\.endsAt).max() else { return nil }
            return HeiziComposition(
                part: composition.part, bornAt: composition.bornAt, endAt: endAt,
                caret: composition.caret, canvas: composition.canvas,
                gentle: composition.gentle, layers: remaining,
                phraseGesture: composition.phraseGesture, headEventID: composition.headEventID
            )
        }
    }

    private static func effectivePawSize(_ size: Double,
                                         gentle: Bool) -> Double {
        gentle ? size * gentlePawSizeScale : size
    }

    private mutating func trimCompositions(for part: MotionPart) {
        var excess = compositions.filter { $0.part == part }.count
            - maximumCompositionCountPerPart
        guard excess > 0 else { return }
        compositions.removeAll { composition in
            guard composition.part == part, excess > 0 else { return false }
            excess -= 1
            return true
        }
    }

    private func activePhraseCompositionIndex(at now: TimeInterval) -> Int? {
        compositions.indices.reversed().first { index in
            let composition = compositions[index]
            return composition.part == .head
                && composition.phraseGesture != nil
                && now < composition.endAt
        }
    }

    private mutating func upgradeHeadComposition(
        eventID: UInt64,
        phraseGesture: PianoPhraseGesture?,
        now: TimeInterval
    ) {
        guard let index = compositions.firstIndex(where: {
            $0.part == .head
                && $0.headEventID == eventID
                && now < $0.endAt
        }) else {
            return
        }

        let existing = compositions[index].phraseGesture
        let merged: PianoPhraseGesture?
        switch (existing, phraseGesture) {
        case (nil, let next):
            merged = next
        case (.halfPeek, .nod):
            merged = .nod
        case (let current, _):
            merged = current
        }
        if merged != nil {
            // Retire other static heads, but keep independent sequences.
            // Apply the merged gesture in place without restarting this event.
            retireStaticHeads(at: now, keeping: eventID)
        }
        guard let currentIndex = compositions.firstIndex(where: {
            $0.part == .head
                && $0.headEventID == eventID
                && now < $0.endAt
        }) else {
            return
        }
        compositions[currentIndex].phraseGesture = merged
    }

    private mutating func rememberHeadEvent(
        _ eventID: UInt64,
        bornAt: TimeInterval
    ) {
        headEventBornAt[eventID] = bornAt
        guard headEventBornAt.count > maximumRememberedHeadEventCount,
              let oldest = headEventBornAt.min(by: { $0.value < $1.value }) else {
            return
        }
        headEventBornAt.removeValue(forKey: oldest.key)
    }
}

enum HeiziArtworkGeometry {
    /// Moves the paw slightly above the caret so it does not cover the text or
    /// an IME candidate row, while keeping the complete mark on screen.
    static func pawPoint(above caret: CGPoint,
                         in canvas: CGRect,
                         gentle: Bool,
                         settings: MotionSettings = MotionSettings()) -> CGPoint {
        pawPoint(
            above: caret,
            in: canvas,
            gentle: gentle,
            size: settings.pawSize
        )
    }

    static func pawPoint(above caret: CGPoint,
                         in canvas: CGRect,
                         gentle: Bool,
                         size: Double) -> CGPoint {
        let configuredSize = CGFloat(
            min(
                max(size, MotionSettings.pawSizeRange.lowerBound),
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
