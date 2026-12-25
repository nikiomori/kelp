// The window's middle: the chats' half, and beside it the half of a web page (`WindowPlace`), with the wall between.
import AppKit
import DesignKit

@MainActor
final class Halves: NSViewController {
    let editors: EditorHost
    /// The wall, in the gap between the two cards.
    let grip = SideGrip()
    private(set) var sight = Sight.chats
    /// Where the wall was put, and where it is pulled to now, from the window's left edge. nil: in the middle.
    var place: CGFloat?, pulled: CGFloat?
    /// Waits for a pulled wall to rest.
    let rest = Debounce()
    private(set) var page: NSView?
    /// Where the wall stands, from the window's left edge. Asked as the halves are laid out, when the columns beside
    /// them stand already.
    var wall: () -> CGFloat = { 0 }
    /// Runs once the halves have their places.
    var onLayout: () -> Void = {}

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

    /// Shows one half, the other, or both.
    func show(_ sight: Sight, page: NSView?) {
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

    /// Gives the halves their places. These are frames, not constraints: nothing inside a half pushes the wall, and the
    /// wall takes no room from the panels beside it.
    private func lay() {
        let room = view.bounds, start = view.convert(NSPoint.zero, to: nil).x, end = max(room.width - Card.gap, 0)
        let edge = sight == .chats ? room.width : min(max(wall() - start, 0), end)
        // Out of sight the chats' half keeps its size, so nothing in it is drawn anew.
        if sight != .web || editors.view.frame.isEmpty {
            editors.view.frame = NSRect(x: 0, y: 0, width: edge, height: room.height)
        }
        let left = sight == .web ? Card.gap : edge
        page?.frame = NSRect(x: left, y: 0, width: max(end - left, 0), height: max(room.height - Card.gap, 0))
        grip.frame = NSRect(
            x: left - Card.gap, y: WindowBar.height, width: Card.gap, height: max(room.height - WindowBar.height, 0))
        view.window?.invalidateCursorRects(for: grip)
        onLayout()
    }
}
