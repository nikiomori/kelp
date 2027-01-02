// The window's middle: the chats' half, and beside it the half of a web page (`WindowPlace`), with the wall between.
import AppKit
import DesignKit

@MainActor
@_spi(Window) public final class Halves: NSViewController {
    let editors: EditorHost
    /// The wall, in the gap between the two cards.
    package let grip = SideGrip()
    package private(set) var sight = Sight.chats
    /// The rules of the room, and what came of them when they were asked last (`MainWindowController.followWall`).
    package private(set) var rules = Wall(window: 0), stand = Wall.Stand()
    /// The side column the user opened last, and whether it stays (`Wall`).
    package var last = Wall.Edge.panel, isHeld = false
    /// Whether the panels stepped aside, icons and all.
    package var isAside = false
    /// Set while one half has the window to itself for a time (`Workbench.toggleZoom`): what was in sight before, and
    /// which side column was held open.
    package private(set) var zoom: (sight: Sight, last: Wall.Edge, isHeld: Bool)?
    /// How wide the user made the chats, by how many columns of pages stood open, and how wide they are pulled now.
    package var own: [Int: CGFloat] = [:], pulled: CGFloat?
    /// Waits for a pulled wall to rest.
    package let rest = Debounce()
    package private(set) var page: NSView?
    /// Runs once the halves have their places.
    package var onLayout: () -> Void = {}
    /// The window's own buttons, which stay over the halves as these change.
    package var buttons: [NSView] = []
    /// How things stood in the window before this turn's change: the edge beside the list, where each card started, and
    /// how the half looked that goes. The turn's last layout says where they go.
    private struct Before {
        let edge: CGFloat, cards: [(card: NSView, x: CGFloat)]
        var gone: (look: NSImage, place: NSRect, buttons: [NSRect], isPage: Bool)?
    }
    private var before: Before?
    /// While one half takes the other's place: the picture of the one that goes, and the card's ground under both.
    private var ghost: Ghost?, ground: Card?
    private let settled = Debounce()
    /// How far one goes out of the other's way as they swap.
    private static let aside: CGFloat = 14

    package init(_ editors: EditorHost) {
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

    public override func loadView() {
        let root = Root()
        root.clipsToBounds = true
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
    package func show(_ sight: Sight, page: NSView?) {
        if sight != self.sight { noteStarts(leaving: sight == .web ? editors.view : sight == .chats ? self.page : nil) }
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

    package func follow(_ rules: Wall, _ stand: Wall.Stand) {
        if stand != self.stand { noteStarts() }
        (self.rules, self.stand) = (rules, stand)
        view.needsLayout = true
    }
    /// How wide the chats' card is in a middle so wide: pulled so, or put so, or by the rules.
    func chats(in middle: CGFloat) -> CGFloat {
        rules.chat(in: middle, pages: stand.pages, own: pulled ?? own[stand.pages])
    }
    /// Where the wall stands in a middle so wide.
    package func wall(in middle: CGFloat) -> CGFloat {
        sight == .chats ? middle : min(chats(in: middle) + 2 * Card.gap, max(middle - Card.gap, 0))
    }
    /// How far it stands from its place by the rules.
    package var pull: CGFloat {
        let middle = view.bounds.width
        return sight == .both ? chats(in: middle) - rules.widths(in: middle, pages: stand.pages).chat : 0
    }

    /// The two cards, and where each starts in the window.
    var starts: [(card: NSView, x: CGFloat)] {
        [editors.view, page].compactMap(\.self).filter { !$0.isHidden }.map {
            ($0, $0.convert($0.bounds, to: nil).minX)
        }
    }
    /// Where the middle starts in the window: the edge beside the list.
    var edge: CGFloat { view.convert(view.bounds, to: nil).minX }
    private func noteStarts(leaving half: NSView? = nil) {
        guard before == nil, pulled == nil, view.window?.isVisible == true, !Motion.reduced else { return }
        before = Before(edge: edge, cards: starts)
        if let half, let picture = half.pictureForSwitch() {
            let look = NSImage(cgImage: picture, size: half.bounds.size)
            let place = half.convert(half.bounds, to: nil), over = buttons.filter { !$0.isHiddenOrHasHiddenAncestor }
            before?.gone = (
                look, place, over.map { $0.convert($0.bounds, to: nil).intersection(place) }.filter { !$0.isEmpty },
                half !== editors.view
            )
        }
        DispatchQueue.main.async { [weak self] in
            self?.view.window?.layoutIfNeeded()
            self?.before = nil
        }
    }
    /// Shows the cards going to where they stand now, each at its new size from the first. One that comes fades in.
    /// When it takes the other's place, it comes on the edge beside the list, and a picture of the other fades.
    private func travel() {
        guard let before else { return }
        let shift = before.edge - edge
        for now in starts {
            let was = before.cards.first { $0.card === now.card }?.x
            let away = now.card === editors.view ? -Self.aside : Self.aside
            let from = was ?? now.x + away + (before.gone == nil ? 0 : shift)
            let place = now.card.placeInWindow
            now.card.slide(from: NSPoint(x: place.x + from - now.x, y: place.y))
            if was == nil { now.card.fadeIn(Motion.base, anew: true) }
        }
        if let gone = before.gone {
            if !grip.isHidden {
                let place = grip.placeInWindow
                grip.slide(from: NSPoint(x: place.x + shift, y: place.y))
                grip.fadeIn(Motion.base, anew: true)
            }
            leave(gone.look, gone.place, without: gone.buttons, by: (gone.isPage ? Self.aside : -Self.aside) - shift)
            lay(groundFrom: shift)
        }
        cutEnd()
    }
    private func leave(_ look: NSImage, _ place: NSRect, without buttons: [NSRect], by way: CGFloat) {
        ghost?.removeFromSuperview()
        let ghost = Ghost(image: look)
        self.ghost = ghost
        ghost.imageScaling = .scaleAxesIndependently
        ghost.frame = view.convert(place, from: nil).offsetBy(dx: way, dy: 0)
        view.addSubview(ghost)
        ghost.slide(from: NSPoint(x: place.midX, y: place.midY))
        let kept = CAShapeLayer(), whole = CGMutablePath()
        whole.addRect(ghost.bounds)
        for button in buttons.map({ $0.offsetBy(dx: -place.minX, dy: -place.minY) }) { whole.addRect(button) }
        (kept.path, kept.fillRule) = (whole, .evenOdd)
        ghost.layer?.mask = kept   // the window's own buttons over it are there still
        ghost.fadeOut(Motion.hoverOut) { false }
    }
    /// The card itself stays as they swap: its ground lies under both, and only its edge beside the list goes.
    private func lay(groundFrom shift: CGFloat) {
        ground?.removeFromSuperview()
        let ground = Card()
        self.ground = ground
        ground.look = editors.app.themes.look
        ground.frame = NSRect(
            x: Card.gap, y: WindowBar.height, width: max(view.bounds.width - 2 * Card.gap, 0),
            height: max(view.bounds.height - WindowBar.height - Card.gap, 0))
        view.addSubview(ground, positioned: .below, relativeTo: nil)
        for (key, from) in [
            ("position.x", ground.frame.minX + shift), ("bounds.size.width", ground.frame.width - shift)
        ] {
            let edge = CABasicAnimation(keyPath: key)
            (edge.fromValue, edge.duration, edge.timingFunction) = (from, Motion.appear, Motion.soft)
            ground.layer?.add(edge, forKey: key)
        }
    }
    /// On their way the cards go past the edge beside the list, which moves too, but not past the panels'.
    private func cutEnd() {
        let end = CALayer(), far: CGFloat = 10_000
        end.backgroundColor = .black
        end.frame = CGRect(x: -far, y: -far, width: far + view.bounds.width - Card.gap, height: 2 * far)
        view.wantsLayer = true
        for part in [view, view.superview] { part?.clipsToBounds = false }   // the column around it cuts too
        view.layer?.mask = end
        settled.after(Motion.appear) { [weak self] in
            guard let self else { return }
            view.layer?.mask = nil
            for part in [view, view.superview] { part?.clipsToBounds = true }
            for part in [ghost, ground] as [NSView?] { part?.removeFromSuperview() }
            (ghost, ground) = (nil, nil)
        }
    }
    /// A click goes through it, to what is there.
    private final class Ghost: NSImageView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }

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
