// Where the browser shows its page, or several at once, each under its own bar. Those there is no room for are strips
// in their places.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlacePane: NSView {
    typealias Split = PlaceTabs.Split
    /// Where a dragged tab would go: to a side of one of the pages, or with no side in its place.
    struct Drop: Equatable { let page: Int, side: PlaceTabs.Side? }

    /// The page the user clicked in, one of several they used as it stands, and how those share the room since an edge
    /// was put elsewhere.
    var onPick: (BrowserTab) -> Void = { _ in }, onUse: (BrowserTab) -> Void = { _ in }
    var onShare: (Split) -> Void = { _ in }
    /// Makes what stands in a folded page's place.
    var strip: (BrowserTab) -> NSView = { _ in NSView() }
    private(set) var pages: [BrowserTab] = []
    /// How much of the first row the window's own buttons stand over, at its start and its end.
    var clear: (start: CGFloat, end: CGFloat) = (0, 0) { didSet { if clear != oldValue { needsLayout = true } } }
    /// Whether what the keys do is for the page. Without them its bar is dimmed, as a pane's tabs are.
    var hasKeys = true { didSet { if hasKeys != oldValue { dim() } } }
    /// The columns of pages that stand open, nil for all of them, and how far the wall is pulled into the first.
    var open: Set<Int>? { didSet { if open != oldValue { putParts() } } }
    var pull: CGFloat = 0 { didSet { if pull != oldValue { needsLayout = true } } }
    private var split: Split?, front = 0
    /// The same with an edge where it's pulled to now. It is kept once it's let go: that takes longer than the
    /// pointer's next move.
    private var pulled: Split?
    private let lit = FillStack()
    private(set) var strips: [ObjectIdentifier: NSView] = [:]
    private var grips: [Split.Edge: SideGrip] = [:], events: Any?, turns = 0

    init() {
        super.init(frame: .zero)
        clipsToBounds = true   // what slides goes under its ends
        lit.fill = .fillPressed
        lit.layer?.cornerCurve = .continuous
        lit.isHidden = true
        addSubview(lit)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { events.map(NSEvent.removeMonitor) }
    override var isFlipped: Bool { true }

    /// `split` has the pages in their order; none for one page. `open` are the columns of it that stand open.
    func show(_ pages: [BrowserTab], in split: Split?, open: Set<Int>? = nil, front: BrowserTab?) {
        for old in self.pages where !pages.contains(where: { $0 === old }) && old.view.superview === self {
            old.view.removeFromSuperview()
            old.view.isHidden = false
            old.view.layer?.zPosition = 0
            old.placeBar.isDimmed = false
        }
        for page in pages where page.view.superview !== self {
            page.view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(page.view, positioned: .below, relativeTo: lit)
        }
        let split = pages.count > 1 ? split : nil
        if split != self.split { pulled = nil }
        let isSame = split == self.split && pages.elementsEqual(self.pages, by: ===)
        (self.pages, self.split) = (pages, split)
        self.front = pages.firstIndex { $0 === front } ?? 0
        dim()
        if self.open == open { putParts() } else if isSame { turn(to: open) } else { self.open = open }
        watchUse(pages.count > 1)
    }

    private func dim() {
        for (index, page) in pages.enumerated() { page.placeBar.isDimmed = !hasKeys || index != front }
    }

    private var room: Split.Room { .init(frame: bounds, gap: Metrics.gapWide, open: open, pull: pull) }
    private var places: Split.Places {
        (pulled ?? split)?.places(in: room) ?? .init(pages: [bounds], open: [true])
    }
    /// The pages that stand open.
    var inSight: [BrowserTab] { zip(pages, places.open).filter(\.1).map(\.0) }

    /// Puts a strip in the place of each folded page, and a grip on each edge that can be pulled. A folded page keeps
    /// its size, so it is there at once when it opens again.
    private func putParts() {
        let places = places
        for (page, isOpen) in zip(pages, places.open) where page.view.isHidden == isOpen {
            page.view.isHidden = !isOpen
        }
        let folded = zip(pages, places.open).filter { !$1 }.map(\.0)
        for (page, strip) in strips where !folded.contains(where: { ObjectIdentifier($0) == page }) {
            strip.removeFromSuperview()
            strips[page] = nil
        }
        for page in folded where strips[ObjectIdentifier(page)] == nil {
            let strip = strip(page)
            strip.translatesAutoresizingMaskIntoConstraints = true
            strips[ObjectIdentifier(page)] = strip
            addSubview(strip, positioned: .below, relativeTo: lit)
        }
        for (edge, grip) in grips where places.edges[edge] == nil {
            grip.removeFromSuperview()
            grips[edge] = nil
        }
        for edge in places.edges.keys where grips[edge] == nil {
            let grip = grip(on: edge)
            grips[edge] = grip
            addSubview(grip, positioned: .below, relativeTo: lit)
        }
        // What is further on in the row slides over what is before it.
        let rows = pages.map(\.view) + pages.compactMap { strips[ObjectIdentifier($0)] } + Array(grips.values) + [lit]
        for (at, part) in rows.enumerated() {
            part.wantsLayer = true
            part.layer?.zPosition = CGFloat(at + 1)
        }
        needsLayout = true
    }
    /// Others of the same pages stand open from now on. What moves slides to its new place as it is, at its full width,
    /// so nothing is laid out on the way. A page that folds stays under it until it's covered.
    private func turn(to next: Set<Int>?) {
        let was = places.pages, leaving = inSight
        open = next
        guard !Motion.reduced, window?.isVisible == true else { return }
        layoutSubtreeIfNeeded()
        turns += 1
        let now = places.pages, turn = turns
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated { if self?.turns == turn { self?.putParts() } }   // on the main thread
        }
        for (at, page) in pages.enumerated() {
            if page.view.isHidden, leaving.contains(where: { $0 === page }) {
                page.view.isHidden = false
                page.view.setFrameOrigin(now[at].origin)
            }
            for part in [page.view, strips[ObjectIdentifier(page)]].compactMap(\.self) where !part.isHidden {
                let place = part.placeInWindow
                part.slide(from: NSPoint(x: place.x + was[at].minX - now[at].minX, y: place.y), duration: Motion.base)
            }
        }
        CATransaction.commit()
    }
    private func grip(on edge: Split.Edge) -> SideGrip {
        let grip = SideGrip()
        if case .cell = edge { grip.isLevel = true } else { grip.showHandle() }
        grip.onDrag = { [weak self] at in
            guard let self, var split else { return }
            split.move(edge, to: at, in: room)
            pulled = split
            needsLayout = true
        }
        grip.onEnd = { [weak self] in
            guard let self, let pulled else { return }
            self.pulled = nil
            onShare(pulled)
        }
        grip.onDouble = { [weak self] in
            guard let self, var split else { return }
            split.even(edge, in: room)
            onShare(split)
        }
        return grip
    }

    // MARK: dragging a tab here

    /// What a tab let go at `point` does: near an edge of a page it stands there, in the middle of one of several it
    /// takes its place. One page alone has the two sides it would share the room with, and its top and bottom.
    func drop(at point: NSPoint) -> Drop? {
        let frames = places.pages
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
        let places = places
        guard let drop, places.pages.indices.contains(drop.page) else { return }
        lit.layer?.cornerRadius = pages.first?.placeBar.card?.layer?.cornerRadius ?? 0
        let page = places.open[drop.page] ? places.pages[drop.page] : Self.strip(in: places.pages[drop.page])
        guard let side = drop.side else { return lit.frame = page }
        let halves = Split("", with: "", at: side).places(in: .init(frame: page, gap: Metrics.gapWide)).pages
        lit.frame = halves[side == .left || side == .top ? 0 : 1]
    }

    /// A strip stands under the row of the pages' bars.
    private static func strip(in place: NSRect) -> NSRect {
        let bar = min(Metrics.titleBar, place.height)
        return NSRect(x: place.minX, y: place.minY + bar, width: place.width, height: place.height - bar)
    }

    override func layout() {
        super.layout()
        let places = places
        let last = places.pages.indices.last { places.open[$0] && places.pages[$0].minY <= bounds.minY }
        for (at, page) in pages.enumerated() {
            if places.open[at] {
                page.view.frame = places.pages[at]
                page.placeBar.fit(places.pages[at], in: bounds, clear: clear, isLast: at == last)
            } else {
                strips[ObjectIdentifier(page)]?.frame = Self.strip(in: places.pages[at])
            }
        }
        for (edge, grip) in grips {
            grip.frame = places.edges[edge] ?? .zero
            window?.invalidateCursorRects(for: grip)
        }
    }

    /// Notes what the user does in the open pages. A web page takes its own clicks, keys and scrolling, so they are
    /// seen on their way to it. A page that glides on after it was scrolled isn't used any more.
    private func watchUse(_ on: Bool) {
        guard on != (events != nil) else { return }
        events.map(NSEvent.removeMonitor)
        events =
            !on
            ? nil
            : NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown, .scrollWheel]) {
                [weak self] event in
                if let self, event.window === window { noteUse(event) }
                return event
            }
    }
    func noteUse(_ event: NSEvent) {
        if event.type == .scrollWheel, !event.momentumPhase.isEmpty { return }
        let page: BrowserTab?
        if event.type == .keyDown {
            let keys = window?.firstResponder as? NSView
            page = pages.first { keys?.isDescendant(of: $0.view) == true }
        } else {
            let at = convert(event.locationInWindow, from: nil), places = places
            page = pages.indices.first { places.open[$0] && places.pages[$0].contains(at) }.map { pages[$0] }
        }
        guard let page else { return }
        if event.type == .leftMouseDown, pages[front] !== page { onPick(page) } else { onUse(page) }
    }
}

extension NSRect {
    fileprivate func distance(to point: NSPoint) -> CGFloat {
        hypot(max(minX - point.x, 0, point.x - maxX), max(minY - point.y, 0, point.y - maxY))
    }
}
