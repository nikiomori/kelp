// Where the browser shows its page, or several at once, each on a card of its own.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlacePane: NSView {
    typealias Split = PlaceTabs.Split
    /// Where a dragged tab would go: to a side of one of the pages, or with no side in its place.
    struct Drop: Equatable { let page: Int, side: PlaceTabs.Side? }

    /// The page the user clicked in, and where an edge between two is dragged, as a part of the whole.
    var onPick: (BrowserTab) -> Void = { _ in }, onResize: (Split.Edge, Double) -> Void = { _, _ in }
    private(set) var pages: [BrowserTab] = []
    private var split: Split?, front = 0
    private let makeCard: () -> NSView, lit = FillStack()
    private var cards: [NSView] = [], grips: [Split.Edge: SideGrip] = [:], clicks: Any?

    init(card: @escaping () -> NSView) {
        makeCard = card
        super.init(frame: .zero)
        lit.fill = .fillPressed
        lit.layer?.cornerCurve = .continuous
        lit.isHidden = true
        addSubview(lit)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { clicks.map(NSEvent.removeMonitor) }
    override var isFlipped: Bool { true }

    /// `split` has the pages in their order; none for one page. A page stays on the card it is on: moved to another,
    /// it would draw itself anew.
    func show(_ pages: [BrowserTab], in split: Split?, front: BrowserTab) {
        for old in self.pages where !pages.contains(where: { $0 === old }) && card(of: old) != nil {
            old.view.removeFromSuperview()
            old.stands(aside: false, half: false)
        }
        for page in pages where card(of: page) == nil {
            page.view.translatesAutoresizingMaskIntoConstraints = true
            freeCard(for: pages).addSubview(page.view)
        }
        (self.pages, self.split) = (pages, pages.count > 1 ? split : nil)
        self.front = pages.firstIndex { $0 === front } ?? 0
        for card in cards { card.isHidden = !pages.contains { self.card(of: $0) === card } }
        let half = (self.split?.columns.count ?? 1) > 1
        for page in pages { page.stands(aside: pages.count > 1 && page !== front, half: half) }
        putGrips()
        watchClicks(pages.count > 1)
        needsLayout = true
    }
    private func card(of page: BrowserTab) -> NSView? { cards.first { $0 === page.view.superview } }
    private func freeCard(for pages: [BrowserTab]) -> NSView {
        if let free = cards.first(where: { card in !pages.contains { self.card(of: $0) === card } }) { return free }
        let card = makeCard()
        cards.append(card)
        addSubview(card, positioned: .below, relativeTo: lit)
        return card
    }

    private var frames: (pages: [NSRect], edges: [Split.Edge: NSRect]) {
        split?.frames(in: bounds, gap: Metrics.gapWide) ?? ([bounds], [:])
    }

    private func putGrips() {
        let edges = frames.edges
        for (edge, grip) in grips where edges[edge] == nil {
            grip.removeFromSuperview()
            grips[edge] = nil
        }
        for edge in edges.keys where grips[edge] == nil {
            let grip = SideGrip()
            var isLevel = false
            if case .cell = edge { isLevel = true }
            grip.isLevel = isLevel
            grip.onDrag = { [weak self, isLevel] at in
                guard let self, bounds.width > 0, bounds.height > 0 else { return }
                onResize(edge, Double(isLevel ? at.y / bounds.height : at.x / bounds.width))
            }
            grips[edge] = grip
            addSubview(grip, positioned: .below, relativeTo: lit)
        }
    }

    // MARK: dragging a tab here

    /// What a tab let go at `point` does: near an edge of a page it stands there, in the middle of one of several it
    /// takes its place. One page alone has the two sides it would share the room with, and its top and bottom.
    func drop(at point: NSPoint) -> Drop? {
        let frames = frames.pages
        let near = frames.indices.min { frames[$0].distance(to: point) < frames[$1].distance(to: point) }
        guard let page = near, frames[page].width > 0, frames[page].height > 0 else { return nil }
        let across = (point.x - frames[page].minX) / frames[page].width
        let down = (point.y - frames[page].minY) / frames[page].height
        let isMiddle = frames.count > 1 && (0.3...0.7).contains(across) && (0.3...0.7).contains(down)
        if isMiddle || frames.count >= Split.most { return Drop(page: page, side: nil) }
        let level = min(across, 1 - across), upright = min(down, 1 - down)
        if upright < 0.25, upright < level { return Drop(page: page, side: down < 0.5 ? .top : .bottom) }
        return Drop(page: page, side: across < 0.5 ? .left : .right)
    }
    /// Lights the part of the page a dragged tab would take; nil when it isn't over the page.
    func light(_ drop: Drop?) {
        lit.isHidden = drop == nil
        guard let drop, frames.pages.indices.contains(drop.page) else { return }
        lit.layer?.cornerRadius = cards.first?.layer?.cornerRadius ?? 0
        let page = frames.pages[drop.page]
        guard let side = drop.side else { return lit.frame = page }
        let halves = Split("", with: "", at: side).frames(in: page, gap: Metrics.gapWide).pages
        lit.frame = halves[side == .left || side == .top ? 0 : 1]
    }

    override func layout() {
        super.layout()
        let frames = frames
        for (page, place) in zip(pages, frames.pages) {
            guard let card = card(of: page) else { continue }
            card.frame = place
            page.view.frame = card.bounds
        }
        for (edge, grip) in grips {
            grip.frame = frames.edges[edge] ?? .zero
            window?.invalidateCursorRects(for: grip)
        }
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
                    if let page = zip(pages, frames.pages).first(where: { $1.contains(at) })?.0, pages[front] !== page {
                        onPick(page)
                    }
                }
                return event
            }
    }
}

extension NSRect {
    fileprivate func distance(to point: NSPoint) -> CGFloat {
        hypot(max(minX - point.x, 0, point.x - maxX), max(minY - point.y, 0, point.y - maxY))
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

/// An edge dragged to make what is beside it wider or narrower, or a level one, taller or lower.
final class SideGrip: NSView {
    /// Where the pointer is, in the view the edge is on.
    var onDrag: (NSPoint) -> Void = { _ in }, isLevel = false
    override func resetCursorRects() { addCursorRect(bounds, cursor: isLevel ? .resizeUpDown : .resizeLeftRight) }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDragged(with event: NSEvent) {
        if let superview { onDrag(superview.convert(event.locationInWindow, from: nil)) }
    }
}

extension BrowserTab {
    /// How it stands among the pages on screen: not the one in front, and with less than the whole width.
    fileprivate func stands(aside: Bool, half: Bool) {
        (placeBar.isDimmed, placeBar.isHalf) = (aside, half)
    }
}
