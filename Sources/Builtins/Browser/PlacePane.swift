// Where the browser shows its page, or two side by side, each on a card of its own.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlacePane: NSView {
    /// The half the user clicked in, and how much of the width the left page takes as the gap between them is dragged.
    var onPick: (BrowserTab) -> Void = { _ in }, onShare: (Double) -> Void = { _ in }
    private(set) var pages: [BrowserTab] = []
    private var share = 0.5, front = 0
    private let cards: [NSView], edge = SideGrip(), drop = FillStack()
    private var clicks: Any?
    private static let gap = Metrics.gapWide

    /// `cards`: two, for the pages to stand on.
    init(on cards: [NSView]) {
        self.cards = cards
        super.init(frame: .zero)
        drop.fill = .fillPressed
        drop.layer?.cornerCurve = .continuous
        for part in cards + [edge, drop] {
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

    /// A page stays on the card it is on: moved to another, it would draw itself anew.
    func show(_ pages: [BrowserTab], front: BrowserTab, share: Double) {
        for old in self.pages where !pages.contains(where: { $0 === old }) && card(of: old) != nil {
            old.view.removeFromSuperview()
            old.stands(aside: false, half: false)
        }
        for page in pages where card(of: page) == nil {
            guard let free = cards.first(where: { card in !pages.contains { self.card(of: $0) === card } }) else {
                break
            }
            page.view.translatesAutoresizingMaskIntoConstraints = true
            free.addSubview(page.view)
        }
        self.pages = pages
        (self.share, self.front) = (share, pages.firstIndex { $0 === front } ?? 0)
        for card in cards { card.isHidden = !pages.contains { self.card(of: $0) === card } }
        for page in pages { page.stands(aside: pages.count > 1 && page !== front, half: pages.count > 1) }
        edge.isHidden = pages.count < 2
        watchClicks(pages.count > 1)
        needsLayout = true
    }
    private func card(of page: BrowserTab) -> NSView? { cards.first { $0 === page.view.superview } }

    /// Whether a place across the page is in its right half, or over the page that is there.
    func isRight(_ x: CGFloat) -> Bool { x > (pages.count > 1 ? halves[1].minX : bounds.midX) }
    /// The half a dragged tab would take, lit; nil when it isn't over the page.
    func light(_ right: Bool?) {
        drop.isHidden = right == nil
        guard let right else { return }
        drop.layer?.cornerRadius = cards[0].layer?.cornerRadius ?? 0
        drop.frame = halves[right ? 1 : 0]
    }

    private var halves: [NSRect] {
        let room = bounds.width - Self.gap, left = (room * (pages.count > 1 ? share : 0.5)).rounded()
        return [(0, left), (left + Self.gap, room - left)].map { x, width in
            NSRect(x: x, y: 0, width: max(width, 0), height: bounds.height)
        }
    }

    override func layout() {
        super.layout()
        for (page, place) in zip(pages, pages.count > 1 ? halves : [bounds]) {
            guard let card = card(of: page) else { continue }
            card.frame = place
            page.view.frame = card.bounds
        }
        edge.frame = NSRect(x: halves[0].maxX, y: 0, width: Self.gap, height: bounds.height)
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
                    if let page = zip(pages, halves).first(where: { $1.contains(at) })?.0, pages[front] !== page {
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

extension BrowserTab {
    /// How it stands among the pages on screen: one of two, and the one of them that isn't in front.
    fileprivate func stands(aside: Bool, half: Bool) {
        (placeBar.isDimmed, placeBar.isHalf) = (aside, half)
    }
}
