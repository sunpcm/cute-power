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
