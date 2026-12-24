// Where the browser shows its page, or two side by side.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlacePane: NSView {
    /// The half the user clicked in, and how much of the width the left page takes as its edge is dragged.
    var onPick: (BrowserTab) -> Void = { _ in }, onShare: (Double) -> Void = { _ in }
    private(set) var pages: [BrowserTab] = []
    private var share = 0.5, front = 0
    private let edge = SideGrip(), line = FillStack(), mark = FillStack(), drop = FillStack()
    private var clicks: Any?

    override init(frame: NSRect) {
        super.init(frame: frame)
        line.fill = .separatorColor
        mark.fill = .themeAccent
        drop.fill = .fillSelected
        for part in [line, mark, edge, drop] as [NSView] {
            part.isHidden = true
            addSubview(part)
        }
        edge.onDrag = { [weak self] x in
            if let self, bounds.width > 0 { onShare(Double(x / bounds.width)) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { clicks.map(NSEvent.removeMonitor) }
    override var isFlipped: Bool { true }

    func show(_ pages: [BrowserTab], front: BrowserTab, share: Double) {
        for old in self.pages where !pages.contains(where: { $0 === old }) && old.view.superview === self {
            old.view.removeFromSuperview()
        }
        for page in pages where page.view.superview !== self {
            page.view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(page.view, positioned: .below, relativeTo: line)
        }
        self.pages = pages
        (self.share, self.front) = (share, pages.firstIndex { $0 === front } ?? 0)
        for part in [line, mark, edge] as [NSView] { part.isHidden = pages.count < 2 }
        watchClicks(pages.count > 1)
        needsLayout = true
    }

    /// The half a dragged tab would take, lit; nil when it isn't over the page.
    func light(_ right: Bool?) {
        drop.isHidden = right == nil
        drop.frame = NSRect(x: right == true ? bounds.midX : 0, y: 0, width: bounds.width / 2, height: bounds.height)
    }

    override func layout() {
        super.layout()
        guard pages.count > 1 else {
            pages.first?.view.frame = bounds
            return
        }
        let left = (bounds.width * share).rounded(), top = Metrics.strokeBold
        let halves = [
            NSRect(x: 0, y: top, width: left, height: bounds.height - top),
            NSRect(x: left + 1, y: top, width: bounds.width - left - 1, height: bounds.height - top)
        ]
        for (page, half) in zip(pages, halves) { page.view.frame = half }
        line.frame = NSRect(x: left, y: 0, width: 1, height: bounds.height)
        mark.frame = NSRect(x: halves[front].minX, y: 0, width: halves[front].width, height: top)
        edge.frame = NSRect(x: left - Metrics.gapTight, y: 0, width: Metrics.gapWide, height: bounds.height)
        window?.invalidateCursorRects(for: edge)
    }

    /// A web page takes its own clicks, so they are seen on their way to it.
    private func watchClicks(_ on: Bool) {
        guard on != (clicks != nil) else { return }
        clicks.map(NSEvent.removeMonitor)
        clicks =
            !on
            ? nil
            : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
                if let self, event.window === window {
                    let at = convert(event.locationInWindow, from: nil)
                    if let page = pages.first(where: { $0.view.frame.contains(at) }), pages[front] !== page {
                        onPick(page)
                    }
                }
                return event
            }
    }
}

/// The window's edge while the side is hidden: the pointer there brings the side out, and leaving it takes it back.
final class EdgeWatch: NSView {
    var onEnter: () -> Void = {}, onLeave: () -> Void = {}
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self))
        super.updateTrackingAreas()
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) { onEnter() }
    /// Its area is made anew as the side comes out, so the pointer is asked where it is.
    override func mouseExited(with event: NSEvent) {
        if let superview, !frame.contains(superview.convert(event.locationInWindow, from: nil)) { onLeave() }
    }
}

/// An edge dragged to make what is beside it wider or narrower.
final class SideGrip: NSView {
    var onDrag: (CGFloat) -> Void = { _ in }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDragged(with event: NSEvent) {
        if let superview { onDrag(superview.convert(event.locationInWindow, from: nil).x) }
    }
}
