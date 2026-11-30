import AppKit
import GhosttyKit

/// A trackpad scrolls the scrollback by the pixel: Ghostty draws the part of a row past its whole rows
/// (scripts/ghostty-patches/0003). While it moves, the top and bottom rows fade, which hides the line that comes in
/// only once a whole row has passed. When the gesture ends the view eases onto the nearest row, so a click lands on
/// the line it shows. A wheel's clicks, and programs that take the mouse (Codex, tmux), step as before.
@MainActor
final class ScrollGlide: NSObject {
    /// Ghostty's scroll flags: bit 0 precise deltas, bit 4 pixels as given (no `mouse-scroll-multiplier`).
    nonisolated static let preciseFlag: Int32 = 1, pixelsFlag: Int32 = 1 << 4
    /// Seconds: easing onto a row, the edges fading in and out (TerminalKit has no DesignKit `Motion`).
    nonisolated static let settleTime = 0.12, fadeIn = 0.06, fadeOut = 0.3
    /// Seconds after a lifted finger before settling: momentum, if any, starts sooner.
    nonisolated static let momentumWait = 0.05
    /// Seconds without an event before settling, for a device that sends no gesture phases.
    nonisolated static let restWait = 0.12

    private weak var view: GhosttyTerminalView?
    private var wait: Timer?
    private var link: CADisplayLink?
    private var settle: (from: Double, to: Double, start: CFTimeInterval)?
    private var mask: CAGradientLayer?
    private var edgesOn = false

    init(_ view: GhosttyTerminalView) { self.view = view }

    /// The row to ease onto from `offset` pixels past one: the nearer of the two around it.
    nonisolated static func target(offset: Double, cell: Double) -> Double {
        offset >= cell / 2 ? cell : offset <= -cell / 2 ? -cell : 0
    }

    /// Where an ease from `from` to `to` is at `t` (0…1): fast first, slowing onto the row.
    nonisolated static func eased(from: Double, to: Double, at t: Double) -> Double {
        let p = min(max(t, 0), 1)
        return from + (to - from) * (1 - pow(1 - p, 3))
    }

    /// How long after `phase` / `momentum` to settle: nil mid-gesture, soon when it ends, later for a device that says
    /// nothing about phases.
    nonisolated static func settleDelay(phase: NSEvent.Phase, momentum: NSEvent.Phase) -> TimeInterval? {
        if phase.isEmpty && momentum.isEmpty { return restWait }
        if momentum.contains(.ended) || momentum.contains(.cancelled) { return 0 }
        if momentum.isEmpty && (phase.contains(.ended) || phase.contains(.cancelled)) { return momentumWait }
        return nil
    }

    /// A trackpad event Ghostty has just scrolled by.
    func scrolled(_ event: NSEvent, surface: ghostty_surface_t, glides: Bool) {
        stop()
        guard glides else { return showEdges(false) }
        if event.scrollingDeltaY != 0 { showEdges(true) }   // fingers at rest on the trackpad move nothing
        guard let delay = Self.settleDelay(phase: event.phase, momentum: event.momentumPhase) else { return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.begin() }   // a main run loop timer
        }
        RunLoop.main.add(timer, forMode: .common)
        wait = timer
    }

    /// Ends a settle or its wait (another scroll, the view leaving its window) where it is.
    func stop() {
        wait?.invalidate()
        wait = nil
        link?.invalidate()
        link = nil
        settle = nil
    }

    func layout() {
        guard let mask, let view else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = view.bounds
        mask.locations = edgeStops(view)
        CATransaction.commit()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func begin() {
        wait = nil
        showEdges(false)
        guard let view, let surface = view.surface else { return }
        let from = ghostty_surface_scroll_offset(surface)
        guard from != 0 else { return }
        let to = Self.target(offset: from, cell: Double(ghostty_surface_size(surface).cell_height_px))
        guard !reduceMotion else { return scroll(surface, by: to - from) }
        settle = (from, to, CACurrentMediaTime())
        let link = view.displayLink(target: self, selector: #selector(step))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        guard let settle, let surface = view?.surface else { return stop() }
        let now = ghostty_surface_scroll_offset(surface)
        guard now != 0 else { return stop() }   // an end of the scrollback took the rest
        let t = (link.targetTimestamp - settle.start) / Self.settleTime
        // The last step goes from where Ghostty is to the row itself, so it lands on it exactly and steps there.
        scroll(surface, by: t >= 1 ? settle.to - now : Self.eased(from: settle.from, to: settle.to, at: t) - now)
        if t >= 1 { stop() }
    }

    private func scroll(_ surface: ghostty_surface_t, by pixels: Double) {
        ghostty_surface_mouse_scroll(surface, 0, pixels, Self.preciseFlag | Self.pixelsFlag)
    }

    // MARK: soft edges

    /// The top and bottom row, padding included, fade out while scrolling; at rest the mask goes.
    private func showEdges(_ on: Bool) {
        guard let view, let layer = view.layer, on != edgesOn else { return }
        edgesOn = on
        if on, mask == nil {
            let mask = CAGradientLayer()
            mask.colors = Array(repeating: NSColor.black.cgColor, count: 4)
            mask.frame = view.bounds
            mask.locations = edgeStops(view)
            layer.mask = mask
            self.mask = mask
        }
        guard let mask else { return }
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setAnimationDuration(reduceMotion ? 0 : on ? Self.fadeIn : Self.fadeOut)
        if !on {
            CATransaction.setCompletionBlock { [weak self, weak mask] in
                MainActor.assumeIsolated {   // Core Animation calls it on the main thread
                    // Not when the edges were shown again since.
                    guard let self, let mask, self.mask === mask, !self.edgesOn else { return }
                    if view.layer?.mask === mask { view.layer?.mask = nil }
                    self.mask = nil
                }
            }
        }
        mask.colors = on ? [clear, solid, solid, clear] : [solid, solid, solid, solid]
        CATransaction.commit()
    }

    private func edgeStops(_ view: GhosttyTerminalView) -> [NSNumber] {
        let scale = Double(view.window?.backingScaleFactor ?? 2)
        var row = 17.0
        if let surface = view.surface { row = Double(ghostty_surface_size(surface).cell_height_px) / scale }
        let edge = min(0.5, (GhosttyTerminalView.padY + row) / max(1, view.bounds.height))
        return [0, edge, 1 - edge, 1].map { NSNumber(value: $0) }
    }
}
