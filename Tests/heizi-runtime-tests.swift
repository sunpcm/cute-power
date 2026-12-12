import CoreGraphics
import Foundation
import ImageIO

@main
enum HeiziRuntimeTests {
    static func main() {
        testEightPulsesPeekOnce()
        testMergeAndBackspace()
        testTimeoutAndReset()
        testPeekBoundsAndLifecycle()
        testConfiguredMotionBounds()
        testHeadImageFullAspectAndOrientation()
        testCompositionDelayPathAndEffects()
        testCompositionProbabilityAndFade()
        testCompositionCustomCurvesAndEasing()
        testHeadCompositionLifecycleAndBounds()
        testCompositionRetriggerAndMemoryBounds()
        do {
            try testPNGSequencePlayback()
        } catch {
            fail("PNG sequence playback: \(error)")
        }
        do {
            try testPianoPhraseRendering()
        } catch {
            fail("piano phrase rendering: \(error)")
        }
        testPianoPhraseOverlap()
        testSecureSubtreeTraversal()
        testIdleOverlayFramePolicy()
        print("heizi-runtime-tests: PASS")
    }

    private static func testEightPulsesPeekOnce() {
        let rhythm = HeiziRhythmState()
        var decision = rhythm.pulse(.text, at: 0)

        for index in 1..<8 {
            decision = rhythm.pulse(.text, at: Double(index) * 0.3)
        }

        require(decision.accepted, "eighth text pulse must be accepted")
        require(decision.count == 8, "eighth text pulse must reach eight")
        require(decision.didPeek, "eighth text pulse must peek")
        require(decision.startedPeek, "only the eighth pulse starts the peek")

        let continued = rhythm.pulse(.text, at: 2.2)
        require(continued.didPeek, "continued input keeps the completed streak visible")
        require(!continued.startedPeek, "one run must only peek once")
    }

    private static func testMergeAndBackspace() {
        let rhythm = HeiziRhythmState()
        require(rhythm.pulse(.text, at: 10).accepted, "first pulse accepted")
        require(!rhythm.pulse(.text, at: 10.01).accepted, "very short duplicate is merged")
        require(rhythm.pulse(.text, at: 10.04).accepted, "later physical key is accepted")

        let beforeBackspace = rhythm.count
        let backspace = rhythm.pulse(.backspace, at: 10.2)
        require(backspace.accepted && backspace.gentle, "backspace is accepted and gentle")
        require(backspace.count == beforeBackspace, "backspace does not increase streak")
        require(!rhythm.pulse(.backspace, at: 10.3).accepted, "held backspace is throttled")
        require(rhythm.pulse(.backspace, at: 10.45).accepted, "backspace retries after throttle")
        require(rhythm.count == beforeBackspace, "backspace never increases streak")
    }

    private static func testTimeoutAndReset() {
        let rhythm = HeiziRhythmState()
        for index in 0..<8 {
            _ = rhythm.pulse(.text, at: Double(index) * 0.25)
        }
        require(rhythm.didPeek, "sequence reaches peek")

        let afterPause = rhythm.pulse(.text, at: 4.0)
        require(afterPause.count == 1, "more than two seconds starts a new run")
        require(!afterPause.didPeek && !afterPause.startedPeek, "pause clears the old peek")

        rhythm.reset()
        require(rhythm.count == 0 && !rhythm.didPeek, "manual reset clears rhythm")
        require(rhythm.resetDeadline() == nil, "reset clears expiry")
    }

    private static func testPeekBoundsAndLifecycle() {
        var visual = HeiziVisualState()
        visual.addPaw(at: CGPoint(x: 40, y: 40), gentle: false, now: 1)
        require(visual.isAnimating(at: 1.1), "paw animates after insertion")
        require(!visual.isAnimating(at: 2), "paw stops after its bounded lifecycle")

        let canvas = CGRect(x: 0, y: 0, width: 320, height: 240)
        let offsetPaw = HeiziArtworkGeometry.pawPoint(
            above: CGPoint(x: 60, y: 80),
            in: canvas,
            gentle: false
        )
        require(offsetPaw.y == 68, "paw is lifted above the caret")
        let clampedPaw = HeiziArtworkGeometry.pawPoint(
            above: CGPoint(x: -10, y: 1),
            in: canvas,
            gentle: false
        )
        require(canvas.insetBy(dx: 12, dy: 12).contains(clampedPaw), "paw stays on screen")

        visual.addPeek(above: CGPoint(x: 4, y: 80), in: canvas, now: 5)
        let nearEdgeRect = visual.peek?.rect
        require(nearEdgeRect != nil, "peek is created near screen edge")
        require(canvas.contains(nearEdgeRect!), "peek remains inside screen bounds")
        require(
            nearEdgeRect?.width == 96 && nearEdgeRect?.height == 60,
            "legacy peek keeps the 96 x 60 default aspect"
        )
        require(visual.isAnimating(at: 5.5), "peek remains animated through lifecycle")
        require(!visual.isAnimating(at: 8), "peek stops after bounded lifecycle")

        visual.prune(at: 8)
        require(visual.paws.isEmpty && visual.peek == nil, "expired artwork is pruned")

        visual.addPeek(above: CGPoint(x: 20, y: 4), in: canvas, now: 9)
        require(visual.peek == nil, "peek stays suppressed when there is no room above")
    }

    private static func testConfiguredMotionBounds() {
        var settings = MotionSettings()
        settings.pawSize = 64
        settings.headSize = 160
        settings.pawDuration = 2
        settings.headDuration = 5

        let canvas = CGRect(x: 0, y: 0, width: 320, height: 240)
        var visual = HeiziVisualState()
        visual.addPaw(
            at: CGPoint(x: 100, y: 100),
            gentle: false,
            now: 10,
            settings: settings
        )
        require(
            abs((visual.paws.first?.size(at: 10.2) ?? 0) - 64) < 0.01,
            "configured paw reaches its requested size"
        )
        require(visual.isAnimating(at: 11.9), "configured paw uses its duration")
        require(!visual.isAnimating(at: 12.01), "configured paw expires on time")

        visual.addPeek(
            above: CGPoint(x: 0, y: 230),
            in: canvas,
            now: 20,
            settings: settings
        )
        guard let rect = visual.peek?.rect else {
            require(false, "configured peek is created with enough room")
            return
        }
        require(rect.width == 160, "configured head width is applied")
        require(abs(rect.height - 100) < 0.01, "head area preserves the 60 / 96 ratio")
        require(canvas.contains(rect), "configured peek stays on screen")
        require(visual.isAnimating(at: 24.9), "configured peek uses its duration")
        require(!visual.isAnimating(at: 25.01), "configured peek expires on time")

        let clamped = HeiziArtworkGeometry.pawPoint(
            above: CGPoint(x: -10, y: 1),
            in: canvas,
            gentle: false,
            settings: settings
        )
        require(clamped.x == 34 && clamped.y == 34, "large paw remains inside its visual bounds")
    }

    private static func testHeadImageFullAspectAndOrientation() {
        let redTopBlueBottom: [UInt8] = [
            255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255,
            0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255,
        ]
        guard let provider = CGDataProvider(data: Data(redTopBlueBottom) as CFData),
              let image = CGImage(
                width: 4,
                height: 2,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            require(false, "head image fixture can be created")
            return
        }

        let width = 160
        let height = 120
        let bytesPerRow = width * 4
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            require(false, "head image destination can be created")
            return
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        HeiziArtwork.drawPeek(
            in: context,
            rect: CGRect(x: 20, y: 20, width: 96, height: 60),
            progress: 0.70,
            opacity: 1,
            image: image
        )

        guard let data = context.data else {
            require(false, "head image capture exposes pixels")
            return
        }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        func pixel(_ x: Int, _ y: Int) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
            let offset = y * bytesPerRow + x * 4
            return (
                bytes[offset],
                bytes[offset + 1],
                bytes[offset + 2],
                bytes[offset + 3]
            )
        }

        let topInside = pixel(22, 30)
        let bottomInside = pixel(114, 70)
        let topMargin = pixel(22, 22)
        require(
            topInside.red > 240 && topInside.alpha > 240,
            "wide head image reaches the complete left edge while fully visible"
        )
        require(
            bottomInside.blue > 240 && bottomInside.alpha > 240,
            "wide head image reaches the complete right edge while fully visible"
        )
        require(topMargin.alpha == 0, "head image preserves its source aspect ratio")
        require(
            topInside.red > topInside.blue && bottomInside.blue > bottomInside.red,
            "head image top and bottom rows keep their intended y direction"
        )
    }

    private static func testCompositionProbabilityAndFade() {
        let canvas = CGRect(x: 0, y: 0, width: 360, height: 260)
        let caret = CGPoint(x: 180, y: 210)
        var settings = MotionSettings()
        var first = MotionLayer(part: .head)
        require(first.appearanceProbability == 1
                && first.fadeInFraction == 0.22
                && first.fadeOutFraction == 0.32, "legacy layer defaults")
        first.duration = 2
        first.effect = .fade
        first.appearanceProbability = 0.5
        var second = MotionLayer(part: .head)
        second.appearanceProbability = 0.5
        var never = MotionLayer(part: .head)
        never.appearanceProbability = 0
        let always = MotionLayer(part: .head)
        settings.setLayers([first, second, never, always], for: .head)
        var state = HeiziVisualState()
        var rolls: [UUID] = []
        let roll: (UUID) -> Double = { id in
            rolls.append(id)
            return id == first.id ? 0 : 0.5
        }
        state.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                             now: 10, settings: settings, headEventID: 1,
                             probabilityRoll: roll)
        require(rolls == [first.id, second.id], "independent rolls; endpoints skip RNG")
        require(state.renderedLayers(at: 10.5).map(\.layerID) == [first.id, always.id],
                "strict probability threshold and guaranteed layer")
        if let context = makeRenderContext(width: 360, height: 260) {
            state.draw(in: context, now: 10.5)
            state.draw(in: context, now: 10.6)
        } else {
            fail("probability render context")
        }
        state.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                             now: 10.7, settings: settings, phraseGesture: .halfPeek,
                             headEventID: 1, probabilityRoll: roll)
        require(rolls.count == 2 && state.compositions.first?.phraseGesture == .halfPeek
                && state.compositions.first?.layers.count == 2,
                "draw and same-key upgrade preserve sampled snapshots")

        settings.setLayers([first, never], for: .head)
        for phraseFirst in [false, true] {
            var missed = HeiziVisualState()
            var count = 0
            let miss: (UUID) -> Double = { _ in count += 1; return 0.9 }
            let hit: (UUID) -> Double = { _ in count += 1; return 0 }
            missed.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                                  now: 20, settings: settings,
                                  phraseGesture: phraseFirst ? .halfPeek : nil,
                                  headEventID: 2, probabilityRoll: miss)
            missed.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                                  now: 20.1, settings: settings,
                                  phraseGesture: phraseFirst ? nil : .halfPeek,
                                  headEventID: 2, probabilityRoll: hit)
            require(count == 1 && !missed.hasArtwork && !missed.isAnimating(at: 20.1),
                    "all-miss head event cannot reroll or revive in either source order")
            missed.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                                  now: 20.2, settings: settings, headEventID: 3,
                                  probabilityRoll: hit)
            require(count == 2 && missed.hasArtwork, "different key samples independently")
        }
        settings.setLayers([never], for: .head)
        var zero = HeiziVisualState()
        zero.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                            now: 30, settings: settings, headEventID: 4,
                            probabilityRoll: { _ in fail("zero probability RNG") })
        settings.setLayers([always], for: .head)
        zero.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                            now: 30.1, settings: settings, phraseGesture: .nod,
                            headEventID: 4, probabilityRoll: { _ in fail("duplicate RNG") })
        require(!zero.hasArtwork, "zero-only group remembers key even if settings change")

        var paw = MotionLayer(part: .paw)
        paw.duration = 1
        paw.delay = 0.5
        paw.effect = .fade
        func opacity(_ effect: MotionEffect, _ enter: Double, _ exit: Double,
                     _ progress: Double, gentle: Bool = false) -> CGFloat {
            var layer = paw
            layer.effect = effect
            layer.fadeInFraction = enter
            layer.fadeOutFraction = exit
            var local = MotionSettings()
            local.setLayers([layer], for: .paw)
            var visual = HeiziVisualState()
            visual.addComposition(for: .paw, at: caret, in: canvas, gentle: gentle,
                                  now: 0, settings: local,
                                  probabilityRoll: { _ in fail("default probability RNG") })
            guard let frame = visual.renderedLayers(at: 0.5 + progress).first else {
                fail("fade frame at \(progress)")
            }
            return frame.opacity
        }
        require(abs(opacity(.fade, 0.22, 0.32, 0.11) - 0.5) < 0.001,
                "default fade-in midpoint")
        require(abs(opacity(.fade, 0.22, 0.32, 0.84) - 0.5) < 0.001,
                "default fade-out midpoint")
        require(abs(opacity(.fade, 0.4, 0.6, 0.2) - 0.5) < 0.001
                && abs(opacity(.fade, 0.4, 0.6, 0.7) - 0.5) < 0.001,
                "custom fade segments meet at full opacity")
        require(opacity(.fade, 0, 0, 0) == 1
                && opacity(.fade, 0, 0, 0.999) == 1
                && opacity(.fade, 0, 1, 0) == 1
                && opacity(.fade, 1, 0, 0) == 0,
                "zero-length phases are instantaneous; fraction one is valid")
        require(abs(opacity(.fade, 0, 0, 0.5, gentle: true) - 0.55) < 0.001,
                "gentle fade multiplier remains unchanged")
        for effect in [MotionEffect.classic, .pop] {
            require(opacity(effect, 0, 0, 0.03) == opacity(effect, 0.4, 0.6, 0.03)
                    && opacity(effect, 0, 0, 0.95) == opacity(effect, 0.4, 0.6, 0.95),
                    "non-fade actions ignore custom fade ratios")
        }
    }

    private static func testCompositionCustomCurvesAndEasing() {
        let canvas = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let caret = CGPoint(x: 500, y: 650)
        let curve = MotionPath(start: MotionPoint(x: -48, y: -40),
                               control: MotionPoint(x: 16, y: -100),
                               end: MotionPoint(x: 64, y: -20))
        let opacity = [
            MotionKeyframe(time: 0, value: 0.2),
            MotionKeyframe(time: 0.25, value: 0.8),
            MotionKeyframe(time: 0.625, value: 0.35),
            MotionKeyframe(time: 1, value: 0.95),
        ]
        let scale = [
            MotionKeyframe(time: 0, value: 0),
            MotionKeyframe(time: 0.125, value: 1.5),
            MotionKeyframe(time: 0.75, value: 0.5),
            MotionKeyframe(time: 1, value: 2),
        ]

        func state(_ layer: MotionLayer, part: MotionPart, gentle: Bool = false,
                   gesture: PianoPhraseGesture? = nil, in bounds: CGRect? = nil,
                   at point: CGPoint? = nil) -> HeiziVisualState {
            var settings = MotionSettings()
            settings.setLayers([layer], for: part)
            var visual = HeiziVisualState()
            visual.addComposition(for: part, at: point ?? caret, in: bounds ?? canvas,
                                  gentle: gentle, now: 0, settings: settings,
                                  phraseGesture: gesture)
            return visual
        }
        func frame(_ state: HeiziVisualState, at time: Double) -> HeiziRenderedLayer {
            guard let result = state.renderedLayers(at: time).first else {
                fail("custom curve frame at \(time)")
            }
            return result
        }
        func close(_ actual: CGFloat, _ expected: Double, _ label: String) {
            require(abs(Double(actual) - expected) < 1e-8,
                    "\(label): expected \(expected), got \(actual)")
        }

        // Each interpolation region has a different length and slope. These
        // explicit values are not computed by the production curve sampler.
        let samples: [(Double, Double, Double)] = [
            (0.0625, 0.35, 0.75), (0.125, 0.5, 1.5),
            (0.25, 0.8, 1.3), (0.5, 0.5, 0.9),
            (0.625, 0.35, 0.7), (0.75, 0.55, 0.5),
            (0.875, 0.75, 1.25), (0.9375, 0.85, 1.625)
        ]
        for part in MotionPart.allCases {
            for effect in MotionEffect.allCases {
                var layer = MotionLayer(part: part)
                layer.duration = 1
                layer.delay = 0.5
                layer.effect = effect
                layer.path = curve
                let legacy = state(layer, part: part)
                layer.opacityKeyframes = opacity
                let opacityOnly = state(layer, part: part)
                layer.opacityKeyframes = nil
                layer.scaleKeyframes = scale
                let scaleOnly = state(layer, part: part)
                layer.opacityKeyframes = opacity
                let both = state(layer, part: part)
                require(both.renderedLayers(at: 0.4999).isEmpty
                        && both.isAnimating(at: 0.4999), "whole-layer delay precedes every channel")
                let start = frame(both, at: 0.5)
                close(start.opacity, 0.2, "nonzero first opacity")
                close(start.scale, 0, "zero first scale")
                for (t, alpha, size) in samples {
                    let time = 0.5 + t
                    let old = frame(legacy, at: time)
                    let a = frame(opacityOnly, at: time)
                    let b = frame(scaleOnly, at: time)
                    let c = frame(both, at: time)
                    close(a.opacity, alpha, "\(part)/\(effect) opacity-only at \(t)")
                    close(a.scale, Double(old.scale), "opacity override preserves legacy scale")
                    close(b.scale, size, "\(part)/\(effect) scale-only at \(t)")
                    close(b.opacity, Double(old.opacity), "scale override preserves legacy opacity")
                    close(c.opacity, alpha, "both channels preserve independent opacity")
                    close(c.scale, size, "both channels preserve independent scale")
                    close(c.progress, t, "keyframe time is layer-local, not scene-local")
                    require(c.effect == old.effect && c.displayPhase == old.displayPhase
                            && c.reveal == old.reveal, "custom channels retain legacy effect/display semantics")
                }
                require(both.renderedLayers(at: 1.5).isEmpty,
                        "nonzero endpoint curves cannot extend layer lifetime")
                require(!both.isAnimating(at: 1.5), "delayed layer expires exactly once")
            }

            // Quadratic ease modifies only the path's parameter, never opacity,
            // scale, progress, or legacy head reveal. Hard-coded Bézier positions
            // are relative to the unclamped composition anchor.
            let expected: [(MotionPositionEasing, Double, Double, Double, Double)] = [
                (.linear, -17, -61.25, 39, -51.25),
                (.easeIn, -40.0625, -46.953125, 18.9375, -63.203125),
                (.easeOut, 4.9375, -65.703125, 57.9375, -29.453125),
                (.easeInOut, -32.25, -52.8125, 51.75, -37.8125),
            ]
            for (easing, x1, y1, x2, y2) in expected {
                var layer = MotionLayer(part: part)
                layer.duration = 1
                layer.delay = 0.5
                layer.effect = .fade
                layer.path = curve
                layer.positionEasing = easing
                layer.opacityKeyframes = opacity
                layer.scaleKeyframes = scale
                let visual = state(layer, part: part)
                guard let anchor = visual.compositions.first?.layers.first?.baseFrame else {
                    fail("path anchor")
                }
                for (t, x, y, alpha, size) in [(0.25, x1, y1, 0.8, 1.3),
                                               (0.75, x2, y2, 0.55, 0.5)] {
                    let rendered = frame(visual, at: 0.5 + t)
                    close(rendered.frame.midX - anchor.midX, x, "\(part)/\(easing) Bézier x at \(t)")
                    close(rendered.frame.midY - anchor.midY, y, "\(part)/\(easing) Bézier y at \(t)")
                    close(rendered.progress, t, "easing does not change reported progress")
                    close(rendered.opacity, alpha, "easing does not warp opacity time")
                    close(rendered.scale, size, "easing does not warp scale time")
                }
            }
        }

        // Preserve gentle paw attenuation, small base size, and the classic
        // shortened lifetime even when both curves and easing are active.
        for effect in MotionEffect.allCases {
            var layer = MotionLayer(part: .paw)
            layer.duration = effect == .classic ? 0.62 : 1
            layer.delay = 0.5
            layer.size = 38
            layer.effect = effect
            layer.opacityKeyframes = opacity
            layer.scaleKeyframes = scale
            layer.positionEasing = .easeIn
            let visual = state(layer, part: .paw, gentle: true)
            let duration = effect == .classic ? 0.42 : 1.0
            let half = frame(visual, at: 0.5 + duration * 0.5)
            let attenuation = effect == .classic ? 0.38 / 0.82 : 0.55
            close(half.opacity, 0.5 * attenuation, "gentle custom opacity keeps relative attenuation")
            close(half.scale, 0.9, "gentle uses its actual duration for normalized scale")
            close(half.frame.width, 26, "gentle base geometry remains 13/19 of configured size")
            require(visual.renderedLayers(at: 0.5 + duration + 0.0001).isEmpty,
                    "gentle lifetime matches legacy effect")
        }

        // Phrase reveal/nod use real progress independently of path easing.
        for gesture in [PianoPhraseGesture.halfPeek, .nod] {
            var layer = MotionLayer(part: .head)
            layer.duration = 1
            layer.delay = 0.5
            layer.path = curve
            layer.effect = .classic
            let baseline = state(layer, part: .head, gesture: gesture)
            layer.opacityKeyframes = opacity
            layer.scaleKeyframes = scale
            layer.positionEasing = .easeOut
            let custom = state(layer, part: .head, gesture: gesture)
            let noGesture = state(layer, part: .head)
            for t in [0.125, 0.5, 0.875] {
                let old = frame(baseline, at: 0.5 + t)
                let new = frame(custom, at: 0.5 + t)
                require(new.phraseGesture == gesture && new.reveal == old.reveal
                        && new.displayPhase == old.displayPhase,
                        "custom head channels preserve phrase reveal and display phase")
                close(new.progress, t, "phrase progress is not eased")
                if gesture == .nod {
                    // Default 60pt head height -> 7.2pt nod amplitude;
                    // at t=0.5 the full amplitude is reached, not at the
                    // eased path parameter 0.75.
                    let plain = frame(noGesture, at: 0.5 + t)
                    close(new.frame.midY - plain.frame.midY, 7.2 * sin(.pi * t),
                          "nod geometry uses original phrase time")
                }
            }
        }

        // Boundary: a 200% keyframe must clamp the visible footprint, not
        // merely its unscaled frame, with large positive path coordinates.
        for part in MotionPart.allCases {
            var layer = MotionLayer(part: part)
            layer.size = part == .paw ? 64 : 96
            layer.duration = 1
            layer.path = MotionPath(start: MotionPoint(x: 160, y: 160),
                                    control: MotionPoint(x: 160, y: 160),
                                    end: MotionPoint(x: 160, y: 160))
            layer.scaleKeyframes = [0.0, 0.2, 0.75, 1].map { MotionKeyframe(time: $0, value: 2) }
            layer.opacityKeyframes = opacity
            let bounds = CGRect(x: 0, y: 0, width: 320, height: 300)
            let visual = state(layer, part: part, in: bounds, at: CGPoint(x: 311, y: 275))
            let rendered = frame(visual, at: 0.5)
            close(rendered.scale, 2, "200% supported when there is sufficient space")
            let halfWidth = rendered.frame.width * rendered.scale / 2
            let halfHeight = rendered.frame.height * rendered.scale / 2
            let footprint = CGRect(x: rendered.frame.midX - halfWidth,
                                   y: rendered.frame.midY - halfHeight,
                                   width: halfWidth * 2, height: halfHeight * 2)
            require(bounds.contains(footprint), "scaled \(part) remains in the canvas")
            guard let context = makeRenderContext(width: 320, height: 300) else {
                fail("custom curve rendering context")
            }
            visual.draw(in: context, now: 0.5)

            let narrow = CGRect(x: 0, y: 0, width: 80, height: 300)
            let constrained = state(layer, part: part, in: narrow, at: CGPoint(x: 40, y: 275))
            let fitted = frame(constrained, at: 0.5)
            require(fitted.scale > 0 && fitted.scale < 2,
                    "200% request is fitted rather than clipped in a narrow canvas")
            let fittedWidth = fitted.frame.width * fitted.scale
            let fittedHeight = fitted.frame.height * fitted.scale
            require(fitted.frame.midX - fittedWidth / 2 >= narrow.minX - 1e-8
                    && fitted.frame.midX + fittedWidth / 2 <= narrow.maxX + 1e-8
                    && fitted.frame.midY - fittedHeight / 2 >= narrow.minY - 1e-8
                    && fitted.frame.midY + fittedHeight / 2 <= narrow.maxY + 1e-8,
                    "fitted custom scale stays within narrow canvas")
        }

        // There is no rendered frame at exactly t=1; test the exact last
        // keyframe and clamping directly as well as the production lifetime.
        require(MotionKeyframe.value(at: 1, in: opacity) == 0.95
                && MotionKeyframe.value(at: 1, in: scale) == 2,
                "endpoints retain exact custom values")
        require(MotionKeyframe.value(at: -0.1, in: opacity) == 0.2
                && MotionKeyframe.value(at: 1.1, in: scale) == 2,
                "finite out-of-range normalized samples clamp to endpoints")
        for easing in MotionPositionEasing.allCases {
            require(easing.parameter(at: 0) == 0 && easing.parameter(at: 1) == 1,
                    "all path easings preserve endpoints")
        }
    }

    private static func testCompositionDelayPathAndEffects() {
        let canvas = CGRect(x: 0, y: 0, width: 360, height: 260)
        let caret = CGPoint(x: 180, y: 210)
        var stationarySettings = MotionSettings()
        var stationary = MotionLayer(part: .paw)
        stationary.size = 32
        stationary.duration = 1
        stationary.delay = 0.5
        stationary.path = .stationary
        stationary.effect = .fade
        stationarySettings.setLayers([stationary], for: .paw)

        var stationaryState = HeiziVisualState()
        stationaryState.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10,
            settings: stationarySettings
        )
        require(
            stationaryState.renderedLayers(at: 10.49).isEmpty,
            "a delayed layer must not render before its start time"
        )
        require(
            stationaryState.isAnimating(at: 10.49),
            "a waiting delayed layer keeps the composition animating"
        )
        guard let stationaryFrame = stationaryState.renderedLayers(at: 11).first else {
            require(false, "a delayed layer appears at its start time")
            return
        }
        require(
            abs(stationaryFrame.progress - 0.5) < 0.001,
            "delay is excluded from a layer's animation progress"
        )
        require(
            stationaryFrame.opacity > 0.95,
            "fade reaches a stable fully visible phase"
        )

        var curved = stationary
        curved.path = MotionPath(
            start: MotionPoint(x: -40, y: 20),
            control: MotionPoint(x: 0, y: -30),
            end: MotionPoint(x: 40, y: 20)
        )
        var curvedSettings = MotionSettings()
        curvedSettings.setLayers([curved], for: .paw)
        var curvedState = HeiziVisualState()
        curvedState.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10,
            settings: curvedSettings
        )
        guard let curvedFrame = curvedState.renderedLayers(at: 11).first else {
            require(false, "a curved paw layer renders")
            return
        }
        let midpointOffset = curved.path.offset(at: 0.5)
        require(
            abs(curvedFrame.frame.midX - stationaryFrame.frame.midX - midpointOffset.x) < 0.01,
            "quadratic path x offset reaches the rendered paw"
        )
        require(
            abs(curvedFrame.frame.midY - stationaryFrame.frame.midY - midpointOffset.y) < 0.01,
            "quadratic path y offset reaches the rendered paw"
        )

        var pop = stationary
        pop.effect = .pop
        var popSettings = MotionSettings()
        popSettings.setLayers([pop], for: .paw)
        var popState = HeiziVisualState()
        popState.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10,
            settings: popSettings
        )
        guard let popFrame = popState.renderedLayers(at: 10.68).first else {
            require(false, "pop paw layer renders near its scale peak")
            return
        }
        require(popFrame.scale > 1.1, "pop has a distinct fast enlargement phase")

        let expired = popState.advanceFrame(at: 11.5)
        require(
            expired.redraw && !expired.animating,
            "a delayed composition requests one final clear at its end"
        )

        var classicSettings = MotionSettings()
        var classic = MotionLayer(part: .paw)
        classic.duration = 0.62
        classic.delay = 0
        classic.path = .stationary
        classic.effect = .classic
        classicSettings.setLayers([classic], for: .paw)
        var classicState = HeiziVisualState()
        classicState.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: true,
            now: 20,
            settings: classicSettings
        )
        guard let gentleFrame = classicState.renderedLayers(at: 20.35).first else {
            require(false, "gentle classic paw renders through its shortened duration")
            return
        }
        require(
            abs(gentleFrame.frame.width - 19 * (13.0 / 19.0)) < 0.01,
            "gentle classic paw keeps the legacy 13 / 19 visual size"
        )
        require(
            classicState.renderedLayers(at: 20.4201).isEmpty,
            "gentle classic paw keeps the legacy 0.42 / 0.62 duration"
        )

        let stationaryPoint = HeiziArtworkGeometry.pawPoint(
            above: caret,
            in: canvas,
            gentle: false,
            size: 19
        )
        var legacy = HeiziVisualState()
        legacy.addPaw(
            at: stationaryPoint,
            gentle: false,
            now: 30
        )
        guard let legacyPaw = legacy.paws.first else {
            require(false, "legacy paw fixture exists")
            return
        }
        var paritySettings = MotionSettings()
        var parityLayer = MotionLayer(part: .paw)
        parityLayer.duration = 1
        parityLayer.delay = 0
        parityLayer.path = .stationary
        parityLayer.effect = .classic
        paritySettings.setLayers([parityLayer], for: .paw)
        var parity = HeiziVisualState()
        parity.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30,
            settings: paritySettings
        )
        guard let parityFrame = parity.renderedLayers(at: 30.1).first else {
            require(false, "classic stationary composition renders")
            return
        }
        require(
            abs(parityFrame.frame.midX - legacyPaw.center.x) < 0.01
                && abs(parityFrame.frame.midY - legacyPaw.center.y) < 0.01,
            "classic stationary paw keeps the 0.2.0 caret-relative geometry"
        )
        require(
            abs(parityFrame.frame.width * parityFrame.scale - legacyPaw.size(at: 30.1)) < 0.01,
            "classic stationary paw keeps the 0.2.0 entrance size"
        )
        require(
            abs(parityFrame.opacity - legacyPaw.opacity(at: 30.1)) < 0.001,
            "classic stationary paw keeps the 0.2.0 opacity"
        )

        var moving = parityLayer
        moving.size = 19
        moving.effect = .fade
        moving.path = MotionPath(
            start: MotionPoint(x: 0, y: -80),
            control: MotionPoint(x: 0, y: -20),
            end: MotionPoint(x: 0, y: 80)
        )
        paritySettings.setLayers([moving], for: .paw)
        var movingState = HeiziVisualState()
        movingState.addComposition(
            for: .paw,
            at: caret,
            in: canvas,
            gentle: false,
            now: 40,
            settings: paritySettings
        )
        guard let movingEarly = movingState.renderedLayers(at: 40.1).first,
              let movingMiddle = movingState.renderedLayers(at: 40.5).first,
              let movingLate = movingState.renderedLayers(at: 40.9).first else {
            require(false, "downward paw path renders through its timeline")
            return
        }
        require(
            movingEarly.frame.midY < movingMiddle.frame.midY,
            "custom paw paths retain visible downward movement"
        )
        require(
            abs(movingLate.frame.midY - stationaryPoint.y) < 0.01,
            "downward artwork is capped at the caret-safe base geometry"
        )
    }

    private static func testHeadCompositionLifecycleAndBounds() {
        let canvas = CGRect(x: 0, y: 0, width: 360, height: 260)
        let caret = CGPoint(x: 180, y: 220)
        var classic = MotionLayer(part: .head)
        classic.size = 96
        classic.duration = 1
        classic.delay = 0
        classic.path = .stationary
        classic.effect = .classic
        var pop = MotionLayer(part: .head)
        pop.size = 80
        pop.duration = 1
        pop.delay = 0.25
        pop.path = .stationary
        pop.effect = .pop
        var settings = MotionSettings()
        settings.setLayers([classic, pop], for: .head)

        var state = HeiziVisualState()
        state.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20,
            settings: settings
        )
        let early = state.renderedLayers(at: 20.2)
        require(early.count == 1, "the second head layer waits for its delay")
        require(
            abs(early[0].displayPhase - 0.20) < 0.01,
            "classic head keeps the original probe trajectory"
        )

        let both = state.renderedLayers(at: 20.5)
        require(both.count == 2, "multiple head layers render independently")
        guard let popFrame = both.first(where: { $0.effect == .pop }) else {
            require(false, "pop head layer is present")
            return
        }
        require(
            abs(popFrame.displayPhase - 0.70) < 0.001,
            "pop uses the complete head phase instead of the old probe trajectory"
        )
        require(popFrame.scale > 1, "pop head scale is applied independently")

        var outOfBounds = pop
        outOfBounds.id = UUID()
        outOfBounds.delay = 0
        outOfBounds.path = MotionPath(
            start: MotionPoint(x: 160, y: -160),
            control: MotionPoint(x: 160, y: 160),
            end: MotionPoint(x: -160, y: 160)
        )
        settings.setLayers([outOfBounds], for: .head)
        var bounded = HeiziVisualState()
        bounded.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30,
            settings: settings
        )
        guard let boundedFrame = bounded.renderedLayers(at: 30.2).first else {
            require(false, "bounded head layer renders")
            return
        }
        let scaledBounds = CGRect(
            x: boundedFrame.frame.midX - boundedFrame.frame.width * boundedFrame.scale / 2,
            y: boundedFrame.frame.midY - boundedFrame.frame.height * boundedFrame.scale / 2,
            width: boundedFrame.frame.width * boundedFrame.scale,
            height: boundedFrame.frame.height * boundedFrame.scale
        )
        require(
            canvas.insetBy(dx: -0.01, dy: -0.01).contains(scaledBounds),
            "path and pop scale remain inside the screen boundary"
        )
        require(
            boundedFrame.frame.maxY < caret.y,
            "head artwork remains above the caret and IME candidate area"
        )
    }

    private static func testCompositionRetriggerAndMemoryBounds() {
        let canvas = CGRect(x: 0, y: 0, width: 320, height: 240)
        let caret = CGPoint(x: 160, y: 190)
        var settings = MotionSettings()
        var head = MotionLayer(part: .head)
        head.duration = 2
        head.delay = 1
        settings.setLayers([head], for: .head)
        require(
            abs(settings.sceneDuration(for: .head) - 3) < 0.001,
            "scene duration includes the largest layer delay"
        )

        var state = HeiziVisualState()
        for index in 0..<40 {
            state.addComposition(
                for: .head,
                at: caret,
                in: canvas,
                gentle: false,
                now: 100 + Double(index) * 0.01,
                settings: settings
            )
        }
        require(
            state.compositions.count == 32,
            "repeated heads keep independent items with a bounded memory count"
        )
        require(
            state.renderedLayers(at: 101.5).count == 32,
            "bounded retriggers still expose all independent delayed heads"
        )

        state.clear()
        require(
            state.compositions.isEmpty && !state.hasArtwork,
            "clear removes every composition"
        )
    }

    private static func testPianoPhraseRendering() throws {
        let canvas = CGRect(x: 0, y: 0, width: 360, height: 260)
        let caret = CGPoint(x: 180, y: 220)
        var settings = MotionSettings()
        var head = MotionLayer(part: .head)
        head.size = 96
        head.duration = 2.4
        head.delay = 0
        head.path = .stationary
        head.effect = .classic
        settings.setLayers([head], for: .head)

        var halfPeek = HeiziVisualState()
        halfPeek.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 7
        )
        guard let early = halfPeek.renderedLayers(at: 10.01).first,
              let half = halfPeek.renderedLayers(at: 10.5).first,
              let retracting = halfPeek.renderedLayers(at: 12.18).first else {
            fail("half peek should render through its complete phrase")
        }
        require(
            (early.reveal ?? 0) < 0.1,
            "half peek begins from the edge instead of fading the complete face"
        )
        require(
            abs((half.reveal ?? -1) - 0.5) < 0.001,
            "half peek settles at exactly half of the head silhouette"
        )
        require(
            (retracting.reveal ?? 1) < 0.5,
            "half peek visibly retracts instead of disappearing at full opacity"
        )
        require(
            abs(half.displayPhase - 0.70) < 0.001 && half.opacity > 0.99,
            "half peek uses artwork position rather than transparency"
        )
        require(
            halfPeek.paws.isEmpty && halfPeek.compositions.count == 1,
            "half peek creates only one head group and no supplemental paw"
        )

        guard let halfContext = makeRenderContext(width: 360, height: 260) else {
            fail("half-peek render context should be created")
        }
        halfPeek.draw(in: halfContext, now: 10.5)
        let halfStats = pixelStats(in: halfContext)

        guard let fullContext = makeRenderContext(width: 360, height: 260) else {
            fail("full-peek render context should be created")
        }
        HeiziArtwork.drawPeek(
            in: fullContext,
            rect: half.frame,
            progress: 0.70,
            opacity: 1,
            reveal: 1
        )
        let fullStats = pixelStats(in: fullContext)
        let builtInRatio = Double(halfStats.count) / Double(max(1, fullStats.count))
        require(
            halfStats.count > 0 && fullStats.count > 0
                && builtInRatio > 0.20 && builtInRatio < 0.80,
            "built-in half peek visibly exposes part of the complete face"
        )
        require(
            halfStats.maximumAlpha > 240,
            "built-in half peek is opaque where the face is exposed"
        )

        var nod = HeiziVisualState()
        nod.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20,
            settings: settings,
            phraseGesture: .nod,
            headEventID: 14
        )
        guard let nodStart = nod.renderedLayers(at: 20).first,
              let nodMiddle = nod.renderedLayers(at: 21.2).first,
              let nodReturn = nod.renderedLayers(at: 22.3976).first else {
            fail("nod should render at the start, middle and return phases")
        }
        require(
            nodMiddle.frame.midY > nodStart.frame.midY + 4,
            "nod has a clearly visible downward movement"
        )
        require(
            abs(nodReturn.frame.midY - nodStart.frame.midY) < 1,
            "nod returns to its original vertical position"
        )
        require(
            abs((nodMiddle.reveal ?? 0) - 1) < 0.001,
            "nod keeps the complete face visible"
        )
        let nodBounds = scaledBounds(of: nodMiddle)
        require(
            canvas.insetBy(dx: -0.05, dy: -0.05).contains(nodBounds),
            "nod remains inside the screen"
        )
        require(
            nodBounds.maxY < caret.y - 5.9,
            "nod keeps a clear gap above the caret"
        )

        let custom = try makePhraseImageTheme()
        defer {
            try? FileManager.default.removeItem(at: custom.directory)
        }
        var imageHalfPeek = HeiziVisualState()
        imageHalfPeek.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20,
            settings: custom.settings,
            theme: custom.store,
            phraseGesture: .halfPeek,
            headEventID: 107
        )
        guard let imageLayer = imageHalfPeek.renderedLayers(at: 20.5).first else {
            fail("image-theme half peek should render")
        }
        require(imageLayer.image != nil, "imported head image reaches the phrase pose")
        require(
            abs((imageLayer.reveal ?? -1) - 0.5) < 0.001,
            "image theme uses the same half reveal"
        )
        guard let imageContext = makeRenderContext(width: 360, height: 260) else {
            fail("image-theme render context should be created")
        }
        imageHalfPeek.draw(
            in: imageContext,
            now: 20.5,
            theme: custom.store
        )
        let imageStats = pixelStats(in: imageContext, redOnly: true)
        let expectedHalfWidth = Int((imageLayer.frame.width * 0.5).rounded())
        require(
            imageStats.count > 0 && imageStats.maximumAlpha > 250,
            "image-theme half peek is visible and fully opaque"
        )
        require(
            abs(imageStats.width - expectedHalfWidth) <= 2,
            "image-theme half peek clips the bitmap to half its visible width"
        )

        var customSettings = custom.settings
        var extreme = MotionLayer(part: .head)
        extreme.id = UUID()
        extreme.size = 160
        extreme.duration = 1
        extreme.delay = 0.4
        extreme.path = MotionPath(
            start: MotionPoint(x: 140, y: 160),
            control: MotionPoint(x: -140, y: 160),
            end: MotionPoint(x: -140, y: -160)
        )
        extreme.effect = .pop
        customSettings.setLayers([extreme], for: .head)
        let smallCanvas = CGRect(x: 0, y: 0, width: 220, height: 160)
        let edgeCaret = CGPoint(x: 210, y: 150)
        var bounded = HeiziVisualState()
        bounded.addComposition(
            for: .head,
            at: edgeCaret,
            in: smallCanvas,
            gentle: false,
            now: 30,
            settings: customSettings,
            phraseGesture: .nod,
            headEventID: 214
        )
        require(
            bounded.renderedLayers(at: 30.39).isEmpty
                && bounded.isAnimating(at: 30.39),
            "phrase pose preserves the configured layer delay"
        )
        for offset in [0.1, 0.25, 0.5, 0.75, 0.99] {
            guard let layer = bounded.renderedLayers(at: 30.4 + offset).first else {
                fail("bounded phrase layer should render after its delay")
            }
            let bounds = scaledBounds(of: layer)
            require(
                smallCanvas.insetBy(dx: -0.05, dy: -0.05).contains(bounds),
                "custom-size phrase path and scale stay inside a small screen"
            )
            require(
                bounds.maxY < edgeCaret.y - 5.9,
                "custom-size phrase path never covers the caret"
            )
        }
    }

    private static func testPianoPhraseOverlap() {
        let canvas = CGRect(x: 0, y: 0, width: 360, height: 260)
        let caret = CGPoint(x: 180, y: 220)
        var settings = MotionSettings()
        var head = MotionLayer(part: .head)
        head.size = 96
        head.duration = 5
        head.delay = 0
        head.path = .stationary
        head.effect = .classic
        settings.setLayers([head], for: .head)

        var upgraded = HeiziVisualState()
        upgraded.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10,
            settings: settings,
            headEventID: 42
        )
        upgraded.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 10.25,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 42
        )
        require(
            upgraded.compositions.count == 1,
            "same-ID ordinary-then-phrase upgrades one head group"
        )
        require(
            upgraded.compositions.first?.bornAt == 10
                && upgraded.compositions.first?.phraseGesture == .halfPeek,
            "same-ID upgrade preserves the original bornAt"
        )
        guard let upgradedLayer = upgraded.renderedLayers(at: 10.5).first else {
            fail("upgraded same-ID phrase should keep rendering")
        }
        require(
            abs(upgradedLayer.progress - 0.10) < 0.001,
            "same-ID upgrade does not replay the phrase timeline"
        )

        var reverse = HeiziVisualState()
        reverse.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 43
        )
        reverse.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20.25,
            settings: settings,
            headEventID: 43
        )
        reverse.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 20.5,
            settings: settings,
            phraseGesture: .nod,
            headEventID: 43
        )
        require(
            reverse.compositions.count == 1,
            "same-ID phrase-then-ordinary never adds a second group"
        )
        require(
            reverse.compositions.first?.bornAt == 20
                && reverse.compositions.first?.phraseGesture == .nod,
            "same-ID reverse interleaving keeps time and upgrades in place"
        )

        var interleaved = HeiziVisualState()
        interleaved.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30,
            settings: settings,
            headEventID: 50
        )
        interleaved.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30.2,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 51
        )
        require(
            interleaved.compositions.count == 1
                && interleaved.compositions.first?.phraseGesture == .halfPeek,
            "different-ID phrase replaces an active ordinary head"
        )

        interleaved.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30.5,
            settings: settings,
            headEventID: 52
        )
        require(
            interleaved.compositions.count == 1,
            "immediate eighth-note ordinary head does not duplicate the seventh-note phrase"
        )

        interleaved.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 30.8,
            settings: settings,
            phraseGesture: .nod,
            headEventID: 14
        )
        require(
            interleaved.compositions.count == 1
                && interleaved.compositions.first?.phraseGesture == .nod
                && interleaved.compositions.first?.bornAt == 30.8,
            "fourteenth-note nod replaces an older seventh-note phrase"
        )
        require(
            interleaved.paws.isEmpty,
            "phrase overlap handling never leaves an extra paw"
        )

        var crossRound = HeiziVisualState()
        crossRound.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 34,
            settings: settings,
            phraseGesture: .nod,
            headEventID: 14
        )
        crossRound.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 36,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 7
        )
        require(
            crossRound.compositions.count == 1
                && crossRound.compositions.first?.phraseGesture == .halfPeek
                && crossRound.compositions.first?.headEventID == 7
                && crossRound.compositions.first?.bornAt == 36,
            "a later round's halfPeek replaces an active nod from the previous round"
        )

        var upgradedWithOtherHeads = HeiziVisualState()
        upgradedWithOtherHeads.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 45,
            settings: settings,
            headEventID: 70
        )
        upgradedWithOtherHeads.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 45.1,
            settings: settings,
            headEventID: 71
        )
        upgradedWithOtherHeads.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 45.2,
            settings: settings,
            phraseGesture: .halfPeek,
            headEventID: 70
        )
        require(
            upgradedWithOtherHeads.compositions.count == 1
                && upgradedWithOtherHeads.compositions.first?.headEventID == 70
                && upgradedWithOtherHeads.compositions.first?.bornAt == 45
                && upgradedWithOtherHeads.compositions.first?.phraseGesture == .halfPeek,
            "same-ID upgrade removes other ordinary heads without restarting its timeline"
        )

        var ordinary = HeiziVisualState()
        ordinary.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 40,
            settings: settings,
            headEventID: 60
        )
        ordinary.addComposition(
            for: .head,
            at: caret,
            in: canvas,
            gentle: false,
            now: 40.1,
            settings: settings,
            headEventID: 61
        )
        require(
            ordinary.compositions.count == 2
                && ordinary.compositions.allSatisfy { $0.phraseGesture == nil },
            "ordinary mode keeps its original independent composition behavior"
        )
    }

    private static func testSecureSubtreeTraversal() {
        require(
            secureSubtreeTraversal(isSecure: true, isFocused: false) == .skipSubtree,
            "unfocused secure control must skip only its subtree"
        )
        require(
            secureSubtreeTraversal(isSecure: true, isFocused: true) == .match,
            "focused secure control must stop without exposing a caret"
        )
        require(
            secureSubtreeTraversal(isSecure: false, isFocused: false) == .inspect,
            "ordinary controls remain traversable"
        )
    }

    private static func testIdleOverlayFramePolicy() {
        var visual = HeiziVisualState()
        let idle = visual.advanceFrame(at: 0)
        require(!idle.redraw && !idle.animating, "an idle screen must not request a frame")

        visual.addPaw(
            at: CGPoint(x: 40, y: 40),
            gentle: false,
            now: 1
        )
        let active = visual.advanceFrame(at: 1.1)
        require(active.redraw && active.animating, "an active screen requests a frame")

        let expired = visual.advanceFrame(at: 2)
        require(expired.redraw && !expired.animating, "expiry requests one final clearing frame")

        let cleared = visual.advanceFrame(at: 2.1)
        require(!cleared.redraw && !cleared.animating, "a cleared screen is not redrawn again")
    }

    private static func testPNGSequencePlayback() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-sequence-runtime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = MotionThemeStore(directory: root.appendingPathComponent("store"))
        let canvas = CGRect(x: 0, y: 0, width: 800, height: 600)
        let caret = CGPoint(x: 300, y: 300)
        var settings = store.settings
        var paw = settings.layers(for: .paw)[0]
        paw.duration = 1.25 // Deliberately different from the frame total.
        paw.delay = 0.25
        paw.effect = .fade
        paw.fadeInFraction = 0.2
        paw.fadeOutFraction = 0.5
        paw.path = MotionPath(start: MotionPoint(x: 0, y: 0),
                              control: MotionPoint(x: 20, y: -10),
                              end: MotionPoint(x: 40, y: -20))
        paw.scaleKeyframes = [MotionKeyframe(time: 0, value: 0.6),
                              MotionKeyframe(time: 0.25, value: 0.75),
                              MotionKeyframe(time: 0.75, value: 1.05),
                              MotionKeyframe(time: 1, value: 1.2)]
        settings.setLayers([paw], for: .paw)
        try store.update(settings)
        let urls = [0, 1, 2].map { root.appendingPathComponent("frame-\($0).png") }
        for (index, url) in urls.enumerated() {
            var rgba: [UInt8] = [0, 0, 0, 180]
            rgba[index] = 160
            try writeSolidPNG(width: 24, height: 24, to: url, rgba: rgba)
        }
        try store.replaceSequence(for: paw.id, with: urls)
        let headID = store.settings.layers(for: .head)[0].id
        try store.replaceSequence(for: headID, with: urls)
        settings = store.settings
        var layers = settings.layers(for: .paw)
        require(layers[0].frames.count == 3, "runtime fixture has three frames")
        layers[0].frames[1].holdMilliseconds = 200
        settings.setLayers(layers, for: .paw)
        var heads = settings.layers(for: .head)
        heads[0].frames[1].holdMilliseconds = 200
        heads[0].delay = paw.delay
        heads[0].effect = .classic
        settings.setLayers(heads, for: .head)
        try store.update(settings)
        for url in urls { try FileManager.default.removeItem(at: url) }

        func sequenceState(gentle: Bool, bornAt: Double = 0) -> HeiziVisualState {
            var state = HeiziVisualState()
            state.addComposition(for: .paw, at: caret, in: canvas, gentle: gentle,
                                 now: bornAt, settings: store.settings, theme: store)
            return state
        }
        func frame(_ state: HeiziVisualState, at time: Double) -> HeiziRenderedLayer {
            let rendered = state.renderedLayers(at: time)
            require(rendered.count == 1, "expected exactly one visible sequence at \(time), got \(rendered.count)")
            return rendered[0]
        }
        func color(_ rendered: HeiziRenderedLayer, expected: Int, _ label: String) {
            guard let image = rendered.image,
                  let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                          bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue |
                                              CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = context.data else { fail("\(label): missing drawable sequence image") }
            context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let pixel = data.assumingMemoryBound(to: UInt8.self)
            require(pixel[expected] > 120 && (170...190).contains(Int(pixel[3])),
                    "\(label): expected frame channel \(expected), got \(Array(UnsafeBufferPointer(start: pixel, count: 4)))")
            for index in 0..<3 where index != expected {
                require(pixel[index] < 20, "\(label): unexpected channel \(index)")
            }
        }
        func close(_ actual: CGFloat, _ expected: CGFloat, _ label: String) {
            require(abs(actual - expected) < 1e-7, "\(label): expected \(expected), got \(actual)")
        }

        let start = paw.delay
        let duration = 0.4
        // Explicit half-open frame intervals, including exact transitions.
        let samples: [(Double, Int)] = [
            (0, 0), (0.050, 0), (0.099999, 0), (0.100, 1), (0.100001, 1),
            (0.200, 1), (0.299999, 1), (0.300, 2), (0.300001, 2),
            (0.350, 2), (0.399999, 2)
        ]
        for gentle in [false, true] {
            var state = sequenceState(gentle: gentle)
            // A static layer with an equal duration is an independent runtime
            // control for full-segment opacity, scale and position.
            var referenceSettings = store.settings
            var referencePaw = referenceSettings.layers(for: .paw)[0]
            referencePaw.frames = []
            referencePaw.duration = duration
            referenceSettings.setLayers([referencePaw], for: .paw)
            var reference = HeiziVisualState()
            reference.addComposition(for: .paw, at: caret, in: canvas, gentle: gentle,
                                     now: 0, settings: referenceSettings)
            require(state.renderedLayers(at: start - 0.000001).isEmpty &&
                    state.isAnimating(at: start - 0.000001), "delay precedes first frame")
            for (elapsed, expected) in samples {
                let actual = frame(state, at: start + elapsed)
                let baseline = frame(reference, at: start + elapsed)
                color(actual, expected: expected, "gentle=\(gentle) elapsed=\(elapsed)")
                close(actual.progress, CGFloat(elapsed / duration), "sequence progress")
                close(actual.opacity, baseline.opacity, "full-duration fade envelope")
                close(actual.scale, baseline.scale, "full-duration scale track")
                close(actual.frame.midX, baseline.frame.midX, "continuous path X")
                close(actual.frame.midY, baseline.frame.midY, "continuous path Y")
            }
            guard let context = makeRenderContext(width: 800, height: 600),
                  let data = context.data else { fail("sequence render context") }
            state.draw(in: context, now: start + 0.2, theme: store)
            let pixels = data.assumingMemoryBound(to: UInt8.self)
            var visibleGreenPixels = 0
            for y in 0..<context.height {
                for x in 0..<context.width {
                    let offset = y * context.bytesPerRow + x * 4
                    if pixels[offset + 3] > 20 && pixels[offset + 1] > 20 &&
                        pixels[offset + 1] > pixels[offset] &&
                        pixels[offset + 1] > pixels[offset + 2] {
                        visibleGreenPixels += 1
                    }
                }
            }
            require(visibleGreenPixels > 10, "draw uses green frame, not the thumbnail")
            // Verify fade and movement actually change, not merely match an
            // accidentally constant control.
            let early = frame(state, at: start + 0.1)
            let late = frame(state, at: start + 0.35)
            require(early.opacity > late.opacity && early.scale < late.scale &&
                    early.frame.midX < late.frame.midX, "whole-segment fade, scale and path evolve")
            require(state.renderedLayers(at: start + duration).isEmpty &&
                    !state.isAnimating(at: start + duration), "sequence ends at total frame time")
            require(state.renderedLayers(at: start + duration + 0.11).isEmpty, "sequence does not loop")
            let final = state.advanceFrame(at: start + duration)
            require(final.redraw && !final.animating && !state.hasArtwork,
                    "expired sequence requests a single clear")
            require(!state.advanceFrame(at: start + duration + 0.01).redraw, "idle after clear")
        }

        // Actual concurrent triggers must have independent clocks, and the
        // second should begin with frame zero even while the first is active.
        var overlap = sequenceState(gentle: false)
        let second = 0.2
        overlap.addComposition(for: .paw, at: caret, in: canvas, gentle: false,
                               now: second, settings: store.settings, theme: store)
        let both = overlap.renderedLayers(at: 0.49).sorted { $0.progress > $1.progress }
        require(both.count == 2, "two overlapping triggers")
        color(both[0], expected: 1, "older trigger")
        color(both[1], expected: 0, "new trigger begins at frame zero")
        color(frame(overlap, at: 0.68), expected: 1, "second continues after first expires")
        color(frame(overlap, at: 0.80), expected: 2, "second final frame")
        require(overlap.renderedLayers(at: second + start + duration).isEmpty,
                "both triggers expire independently")

        // Classic gentle paw behavior historically shortens static duration;
        // explicit frame holds must remain 100/200/100 ms.
        var classic = store.settings
        var classicPaws = classic.layers(for: .paw)
        classicPaws[0].effect = .classic
        classic.setLayers(classicPaws, for: .paw)
        try store.update(classic)
        let gentleClassic = sequenceState(gentle: true)
        for (elapsed, expected) in samples {
            color(frame(gentleClassic, at: start + elapsed), expected: expected,
                  "gentle classic preserves frame holds at \(elapsed)")
        }
        require(gentleClassic.renderedLayers(at: start + duration).isEmpty,
                "gentle classic sequence expires at frame total")

        // The pre-existing static classic shortening must still apply.
        try store.restoreImage(for: paw.id)
        require(store.settings.layers(for: .paw)[0].frames.isEmpty, "runtime static restore")
        let staticGentle = sequenceState(gentle: true)
        let staticFull = sequenceState(gentle: false)
        require(staticGentle.renderedLayers(at: start + 0.7).count == 1 &&
                staticGentle.renderedLayers(at: start + 0.9).isEmpty,
                "gentle static classic keeps original shortened lifetime")
        require(staticFull.renderedLayers(at: start + 1.24).count == 1 &&
                staticFull.renderedLayers(at: start + 1.25).isEmpty,
                "normal static classic keeps configured duration")
        // Head sequences must preserve the established reveal/display-phase
        // contract. Compare the actual head renderer against the equivalent
        // static classic effect or halfPeek gesture, changing only the image
        // source and replacing the configured duration by the frame total.
        var headReferenceSettings = store.settings
        var headReference = headReferenceSettings.layers(for: .head)[0]
        headReference.frames = []
        headReference.duration = duration
        headReferenceSettings.setLayers([headReference], for: .head)
        for gesture: PianoPhraseGesture? in [nil, .halfPeek] {
            var animatedHead = HeiziVisualState()
            animatedHead.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                                        now: 0, settings: store.settings, theme: store,
                                        phraseGesture: gesture)
            var staticHead = HeiziVisualState()
            staticHead.addComposition(for: .head, at: caret, in: canvas, gentle: false,
                                      now: 0, settings: headReferenceSettings,
                                      phraseGesture: gesture)
            for (elapsed, expected) in samples {
                let actual = frame(animatedHead, at: start + elapsed)
                let baseline = frame(staticHead, at: start + elapsed)
                color(actual, expected: expected, "head \(String(describing: gesture)) at \(elapsed)")
                close(actual.displayPhase, baseline.displayPhase, "head keeps classic/halfPeek phase")
                require(actual.reveal == baseline.reveal,
                        "head keeps classic/halfPeek reveal at \(elapsed): expected \(String(describing: baseline.reveal)), got \(String(describing: actual.reveal))")
                close(actual.opacity, baseline.opacity, "head keeps classic opacity")
            }
            require(animatedHead.renderedLayers(at: start + duration).isEmpty,
                    "head sequence ends at frame total")
        }
        print("heizi-runtime-tests: PNG sequence playback PASS")
    }

    private struct PhraseImageTheme {
        let store: MotionThemeStore
        let settings: MotionSettings
        let directory: URL
    }

    private struct PixelStats {
        let count: Int
        let minimumX: Int
        let maximumX: Int
        let maximumAlpha: UInt8

        var width: Int {
            count == 0 ? 0 : maximumX - minimumX + 1
        }
    }

    private static func makePhraseImageTheme() throws -> PhraseImageTheme {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cute-power-phrase-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )

        var settings = MotionSettings()
        var head = MotionLayer(part: .head)
        head.size = 96
        head.duration = 2
        head.delay = 0
        head.path = .stationary
        head.effect = .classic
        settings.setLayers([head], for: .head)

        let store = MotionThemeStore(directory: directory)
        try store.update(settings)
        let sourceURL = directory.appendingPathComponent("phrase-head.png")
        try writeSolidPNG(width: 96, height: 60, to: sourceURL)
        try store.replaceImage(for: head.id, with: sourceURL)
        return PhraseImageTheme(
            store: store,
            settings: settings,
            directory: directory
        )
    }

    private static func writeSolidPNG(
        width: Int,
        height: Int,
        to url: URL,
        rgba: [UInt8] = [255, 0, 0, 255]
    ) throws {
        var pixels = [UInt8]()
        pixels.reserveCapacity(width * height * 4)
        for _ in 0..<(width * height) {
            pixels.append(contentsOf: rgba)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(
                    rawValue: CGImageAlphaInfo.premultipliedLast.rawValue
                ),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ),
              let destination = CGImageDestinationCreateWithURL(
                url as CFURL,
                "public.png" as CFString,
                1,
                nil
              ) else {
            throw TestImageError("create solid RGBA PNG")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw TestImageError("finalize solid RGBA PNG")
        }
    }

    private static func makeRenderContext(
        width: Int,
        height: Int
    ) -> CGContext? {
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        return context
    }

    private static func pixelStats(
        in context: CGContext,
        redOnly: Bool = false
    ) -> PixelStats {
        guard let data = context.data else {
            fail("render context should expose pixels")
        }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = context.bytesPerRow
        var count = 0
        var minimumX = Int.max
        var maximumX = Int.min
        var maximumAlpha: UInt8 = 0
        for y in 0..<context.height {
            for x in 0..<context.width {
                let offset = y * bytesPerRow + x * 4
                let red = bytes[offset]
                let green = bytes[offset + 1]
                let blue = bytes[offset + 2]
                let alpha = bytes[offset + 3]
                let matchesColor = !redOnly
                    || (red > 200 && green < 20 && blue < 20)
                guard alpha > 16, matchesColor else { continue }
                count += 1
                minimumX = min(minimumX, x)
                maximumX = max(maximumX, x)
                maximumAlpha = max(maximumAlpha, alpha)
            }
        }
        return PixelStats(
            count: count,
            minimumX: count == 0 ? 0 : minimumX,
            maximumX: count == 0 ? 0 : maximumX,
            maximumAlpha: maximumAlpha
        )
    }

    private static func scaledBounds(of layer: HeiziRenderedLayer) -> CGRect {
        CGRect(
            x: layer.frame.midX - layer.frame.width * layer.scale / 2,
            y: layer.frame.midY - layer.frame.height * layer.scale / 2,
            width: layer.frame.width * layer.scale,
            height: layer.frame.height * layer.scale
        )
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fail(message)
        }
    }

    private static func fail(_ message: String) -> Never {
        fputs("heizi-runtime-tests: FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private struct TestImageError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}
