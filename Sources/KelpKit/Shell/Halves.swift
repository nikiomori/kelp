// The window's middle: the chats' half, and beside it the half of a web page (`WindowPlace`), with the wall between.
import AppKit
import DesignKit

@MainActor
final class Halves: NSViewController {
    let editors: EditorHost
    /// The wall, in the gap between the two cards.
    let grip = SideGrip()
    private(set) var sight = Sight.chats
    /// The rules of the room, and what came of them when they were asked last (`MainWindowController.followWall`).
    private(set) var rules = Wall(window: 0), stand = Wall.Stand()
    /// The side column the user opened last, and whether it stays (`Wall`).
    var last = Wall.Edge.panel, isHeld = false
    /// Whether the panels stepped aside, icons and all.
    var isAside = false
    /// Set while one half has the window to itself for a time (`Workbench.toggleZoom`): what was in sight before, and
    /// which side column was held open.
    private(set) var zoom: (sight: Sight, last: Wall.Edge, isHeld: Bool)?
    /// How wide the user made the chats, by how many columns of pages stood open, and how wide they are pulled now.
    var own: [Int: CGFloat] = [:], pulled: CGFloat?
    /// Waits for a pulled wall to rest.
    let rest = Debounce()
    private(set) var page: NSView?
    /// Runs once the halves have their places.
    var onLayout: () -> Void = {}
    /// Where the cards started in the window before the change of this turn. The turn's last layout says where they go.
    private var before: [(card: NSView, x: CGFloat)]?

    init(_ editors: EditorHost) {
        self.editors = editors
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    private final class Root: NSView {
        var onLayout: () -> Void = {}
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            onLayout()
        }
    }

    override func loadView() {
        let root = Root()
        root.clipsToBounds = true   // a card on its way (`travel`) goes under the columns beside it
        root.onLayout = { [weak self] in self?.lay() }
        view = root
        addChild(editors)
        let corner = NSView()
        corner.identifier = Banner.anchor   // banners sit in the corner of what shows, whichever half it is
        root.pin(
            corner, inset: NSEdgeInsets(top: WindowBar.height, left: Card.gap, bottom: Card.gap, right: Card.gap))
        [editors.view, grip].forEach(root.addSubview)
        grip.isHidden = true
        grip.showHandle()
        grip.setAccessibilityElement(true)
        grip.setAccessibilityRole(.splitter)
        grip.setAccessibilityLabel(String(localized: "Wall between the chats and the page"))
    }

    /// Leaves a half alone from now on, with nothing at its sides held open, until `endZoom`.
    func startZoom() {
        zoom = (sight, last, isHeld)
        isHeld = false
    }
    func endZoom() {
        if let zoom { (last, isHeld, self.zoom) = (zoom.last, zoom.isHeld, nil) }
    }

    /// Shows one half, the other, or both.
    func show(_ sight: Sight, page: NSView?) {
        if sight != self.sight { if sight == .both || self.sight == .both { noteStarts() } else { before = nil } }
        self.sight = sight
        editors.view.isHidden = sight == .web
        grip.isHidden = sight == .chats
        let next = sight == .chats ? nil : page
        if self.page !== next {
            self.page?.removeFromSuperview()
            if let next { view.addSubview(next, positioned: .below, relativeTo: grip) }
            self.page = next
        }
        view.needsLayout = true
    }

    /// With `travels` false nothing slides: one half takes the other's place.
    func follow(_ rules: Wall, _ stand: Wall.Stand, travels: Bool) {
        if travels, stand != self.stand { noteStarts() }
        (self.rules, self.stand) = (rules, stand)
        view.needsLayout = true
    }
    /// How wide the chats' card is in a middle so wide: pulled so, or put so, or by the rules.
    func chats(in middle: CGFloat) -> CGFloat {
        rules.chat(in: middle, pages: stand.pages, own: pulled ?? own[stand.pages])
    }
    /// Where the wall stands in a middle so wide.
    func wall(in middle: CGFloat) -> CGFloat {
        sight == .chats ? middle : min(chats(in: middle) + 2 * Card.gap, max(middle - Card.gap, 0))
    }
    /// How far it stands from its place by the rules.
    var pull: CGFloat {
        let middle = view.bounds.width
        return sight == .both ? chats(in: middle) - rules.widths(in: middle, pages: stand.pages).chat : 0
    }

    /// The two cards, and where each starts in the window.
    var starts: [(card: NSView, x: CGFloat)] {
        [editors.view, page].compactMap(\.self).filter { !$0.isHidden }.map {
            ($0, $0.convert($0.bounds, to: nil).minX)
        }
    }
    private func noteStarts() {
        guard before == nil, pulled == nil, view.window?.isVisible == true else { return }
        before = starts
        DispatchQueue.main.async { [weak self] in
            self?.view.window?.layoutIfNeeded()
            self?.before = nil
        }
    }
    /// Shows the cards going to where they stand now, each at its new size from the first.
    private func travel() {
        guard let before else { return }
        for now in starts {
            guard let was = before.first(where: { $0.card === now.card }) else { continue }
            let place = now.card.placeInWindow
            now.card.slide(from: NSPoint(x: place.x + was.x - now.x, y: place.y), duration: Motion.base)
        }
    }

    /// Gives the halves their places. These are frames, not constraints: nothing inside a half pushes the wall, and the
    /// wall takes no room from the panels beside it.
    private func lay() {
        let room = view.bounds, end = max(room.width - Card.gap, 0), edge = wall(in: room.width)
        // Out of sight the chats' half keeps its size, so nothing in it is drawn anew.
        if sight != .web || editors.view.frame.isEmpty {
            editors.view.frame = NSRect(x: 0, y: 0, width: edge, height: room.height)
        }
        let left = sight == .web ? Card.gap : edge
        page?.frame = NSRect(x: left, y: 0, width: max(end - left, 0), height: max(room.height - Card.gap, 0))
        grip.frame = NSRect(
            x: left - Card.gap, y: WindowBar.height, width: Card.gap, height: max(room.height - WindowBar.height, 0))
        view.window?.invalidateCursorRects(for: grip)
        travel()
        onLayout()
    }
}
