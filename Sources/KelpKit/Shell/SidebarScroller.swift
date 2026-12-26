import AppKit
import DesignKit

/// The scroll view of the sidebar's list, with a thin knob and no track, because the system's wide, light overlay knob
/// lay across the right edge of the project cards. The knob stands in the room to the right of the cards when the
/// sidebar has some (`SidebarController.gutter`), or else on the cards' own right margin, clear of their text.
package final class SidebarScrollView: NSScrollView {
    package override init(frame: NSRect) {
        super.init(frame: frame)
        verticalScroller = SidebarScroller()
        hasVerticalScroller = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Told 1 (the next) or -1 (the one before) once a two-finger swipe went far enough sideways, as Arc's sidebar
    /// goes to another space: the fingers going left bring the next. Up and down still scroll the list.
    package var swiped: ((Int) -> Void)?
    /// How far the swipe under way went sideways, in the fingers' direction. nil once it was told, or once the
    /// gesture drifted up or down.
    private var sideways: CGFloat?
    /// Whether the gesture under way set off sideways, which makes it a swipe that the list doesn't get.
    private var swiping = false
    /// How far sideways a swipe goes before it counts: about a two-line row, so a scroll that drifts doesn't.
    private static let swipeTravel = Metrics.rowTwoLine
    /// Watches the scrolls over the list for a swipe. The swipe isn't read in an override of `scrollWheel`, because
    /// AppKit scrolls a scroll view that overrides it on the main thread, event by event, so the list stuttered
    /// whenever the main thread was busy. A monitor leaves the scrolling to AppKit's own thread.
    private var swipeWatch: Any?

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        swipeWatch.map(NSEvent.removeMonitor)
        swipeWatch = window.flatMap { _ in
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let held = MainActor.assumeIsolated {   // AppKit calls local monitors on the main thread
                    guard let self, event.window === self.window,
                        self.bounds.contains(self.convert(event.locationInWindow, from: nil))
                    else { return false }
                    return self.holds(event)
                }
                return held ? nil : event
            }
        }
    }

    /// Whether a scroll over the list is part of a swipe, which is kept from the list. The list's scroll view takes
    /// the rest of a gesture from the first event it gets, on AppKit's own thread where no monitor sees it, so a
    /// swipe must not reach it at all: neither the fingers coming to rest, before a gesture goes either way, nor the
    /// start of one that goes sideways. Each time the fingers went far enough sideways, `swiped` is told once. The
    /// coasting after a gesture isn't a swipe, and neither are a mouse wheel's clicks.
    func holds(_ event: NSEvent) -> Bool {
        guard let swiped, event.hasPreciseScrollingDeltas, event.momentumPhase == [] else { return false }
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        switch event.phase {
        case .mayBegin: return true
        case .began:
            swiping = abs(dx) > abs(dy)
            sideways = 0
        case .ended, .cancelled:
            defer { swiping = false }
            return swiping
        default: break
        }
        guard swiping else { return false }
        if abs(dy) > abs(dx) { sideways = nil }   // it drifted up or down: no swipe this time
        guard let before = sideways else { return true }
        // The content follows the fingers with natural scrolling, so its delta is theirs only then.
        let travel = before + (event.isDirectionInvertedFromDevice ? dx : -dx)
        sideways = abs(travel) < Self.swipeTravel ? travel : nil
        if sideways == nil { swiped(travel < 0 ? 1 : -1) }
        return true
    }

    /// Always overlay, because with "Always show scroll bars" a legacy scroller took 15 pt from the cards and drew an
    /// empty track.
    package override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = newValue == .legacy ? .overlay : newValue }
    }
}

final class SidebarScroller: NSScroller {
    override static var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    /// Draws the knob as a 4 pt capsule centred half a wide gap in from the edge. That puts it in the middle of the
    /// 8 pt gap between the cards and the floating sidebar's border, or of the cards' right margin when docked.
    override func drawKnob() {
        let knob = rect(for: .knob).insetBy(dx: 0, dy: 2), width: CGFloat = 4
        let capsule = NSRect(
            x: bounds.maxX - Metrics.gapWide / 2 - width / 2, y: knob.minY, width: width, height: knob.height)
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: capsule, xRadius: width / 2, yRadius: width / 2).fill()
    }
}
