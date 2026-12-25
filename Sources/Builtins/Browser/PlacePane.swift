// Where the browser shows its page, or several at once, each under its own bar.
import AppKit
import DesignKit
import KelpKit

@MainActor
final class PlacePane: NSView {
    typealias Split = PlaceTabs.Split
    /// Where a dragged tab would go: to a side of one of the pages, or with no side in its place.
    struct Drop: Equatable { let page: Int, side: PlaceTabs.Side? }

    /// The page the user clicked in, and where an edge between two was put, as a part of the whole.
    var onPick: (BrowserTab) -> Void = { _ in }, onResize: (Split.Edge, Double) -> Void = { _, _ in }
    private(set) var pages: [BrowserTab] = []
    /// How much of the first row the window's own buttons stand over, at its start and its end.
    var clear: (start: CGFloat, end: CGFloat) = (0, 0) { didSet { if clear != oldValue { needsLayout = true } } }
    /// Whether what the keys do is for the page. Without them its bar is dimmed, as a pane's tabs are.
    var hasKeys = true { didSet { if hasKeys != oldValue { dim() } } }
    private var split: Split?, front = 0
    /// Where an edge is pulled to now. It is kept once it's let go: that takes longer than the pointer's next move.
    private var pulled: (edge: Split.Edge, to: Double)?
    private let lit = FillStack()
    private var grips: [Split.Edge: SideGrip] = [:], clicks: Any?

    init() {
        super.init(frame: .zero)
        lit.fill = .fillPressed
        lit.layer?.cornerCurve = .continuous
        lit.isHidden = true
        addSubview(lit)
    }
    required init?(coder: NSCoder) { fatalError() }
    isolated deinit { clicks.map(NSEvent.removeMonitor) }
    override var isFlipped: Bool { true }

    /// `split` has the pages in their order; none for one page.
    func show(_ pages: [BrowserTab], in split: Split?, front: BrowserTab?) {
        for old in self.pages where !pages.contains(where: { $0 === old }) && old.view.superview === self {
            old.view.removeFromSuperview()
            old.placeBar.isDimmed = false
        }
        for page in pages where page.view.superview !== self {
            page.view.translatesAutoresizingMaskIntoConstraints = true
            addSubview(page.view, positioned: .below, relativeTo: lit)
        }
        let split = pages.count > 1 ? split : nil
        if split != self.split { pulled = nil }
        (self.pages, self.split) = (pages, split)
        self.front = pages.firstIndex { $0 === front } ?? 0
        dim()
        putGrips()
        watchClicks(pages.count > 1)
        needsLayout = true
    }

    private func dim() {
        for (index, page) in pages.enumerated() { page.placeBar.isDimmed = !hasKeys || index != front }
    }

    private var frames: (pages: [NSRect], edges: [Split.Edge: NSRect]) {
        var split = split
        if let pulled { split?.move(pulled.edge, to: pulled.to) }
        return split?.frames(in: bounds, gap: Metrics.gapWide) ?? ([bounds], [:])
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
                pulled = (edge, Double(isLevel ? at.y / bounds.height : at.x / bounds.width))
                needsLayout = true
            }
            grip.onEnd = { [weak self] in
                guard let self, let pulled else { return }
                self.pulled = nil
                onResize(pulled.edge, pulled.to)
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
        lit.layer?.cornerRadius = pages.first?.placeBar.card?.layer?.cornerRadius ?? 0
        let page = frames.pages[drop.page]
        guard let side = drop.side else { return lit.frame = page }
        let halves = Split("", with: "", at: side).frames(in: page, gap: Metrics.gapWide).pages
        lit.frame = halves[side == .left || side == .top ? 0 : 1]
    }

    override func layout() {
        super.layout()
        let frames = frames
        for (page, place) in zip(pages, frames.pages) {
            page.view.frame = place
            page.placeBar.fit(place, in: bounds, clear: clear)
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
