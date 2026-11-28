import AppKit

/// One transparent canvas per screen. Keeping one window per NSScreen avoids
/// cross-display scaling artifacts when display arrangements use mixed scales.
final class HeiziOverlayView: NSView {
    var visualState = HeiziVisualState()
    var theme: MotionThemeStore? = MotionThemeStore.shared

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.clear(bounds)
        visualState.draw(
            in: ctx,
            now: ProcessInfo.processInfo.systemUptime,
            theme: theme
        )
    }

    /// Advances the screen only while it owns artwork and marks one final clear
    /// frame after the lifecycle ends. Idle screens are never invalidated.
    func advanceArtwork(at now: TimeInterval) -> Bool {
        let update = visualState.advanceFrame(at: now)
        if update.redraw {
            needsDisplay = true
        }
        return update.animating
    }
}

/// A mouse-transparent, nonactivating overlay window.
final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
