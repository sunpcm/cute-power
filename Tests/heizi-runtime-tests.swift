import CoreGraphics
import Foundation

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
        testHeadCompositionLifecycleAndBounds()
        testCompositionRetriggerAndMemoryBounds()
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

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            fputs("heizi-runtime-tests: FAIL: \(message)\n", stderr)
            exit(1)
        }
    }
}
