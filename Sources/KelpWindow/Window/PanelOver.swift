// A panel folded to its icons for want of room comes over the page from them, as the chats' list does from the other
// side. Nothing beside it moves, and it goes once the pointer leaves it.
import AppKit
import DesignKit
@_spi(Window) import KelpKit

/// Holds the inspector over the page, its icons where they stand in their column.
@MainActor
final class PanelOver: NSView {
    private let inspector: InspectorController
    /// Where the inspector goes back to.
    private weak var home: NSView?
    private lazy var wide = widthAnchor.constraint(equalToConstant: 0)
    /// Whether the panel is over the page, and not on its way back.
    private(set) var isUp = false
    private let gone = Debounce()

    init(_ inspector: InspectorController) {
        self.inspector = inspector
        super.init(frame: .zero)
        wantsLayer = true
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Lies at the window's right edge, at full height, as the chats' `dock` does at the left.
    func attach(beside dock: NSView) {
        guard let root = dock.superview else { return }
        translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(self, positioned: .above, relativeTo: dock)
        NSLayoutConstraint.activate([
            trailingAnchor.constraint(equalTo: root.trailingAnchor), topAnchor.constraint(equalTo: root.topAnchor),
            bottomAnchor.constraint(equalTo: root.bottomAnchor), wide
        ])
    }

    /// Brings the panel, which is `width` wide with its icons beside the page.
    func come(from column: NSView, width: CGFloat) {
        guard !isUp else { return }
        isUp = true
        gone.cancel()
        wide.constant = width + Card.gap   // it ends where the page does
        if inspector.view.superview !== self {
            home = column
            pin(inspector.view)
        }
        isHidden = false
        shadow = .floating
        inspector.isOver = true
        superview?.layoutSubtreeIfNeeded()
        let card = inspector.card, at = card.placeInWindow
        card.fadeIn(anew: true)
        card.slide(from: NSPoint(x: at.x + 3 * Metrics.gapWide, y: at.y))
    }
    /// Takes the panel off the page. Its icons are in their column again once it is out of sight.
    func go(animated: Bool = true) {
        guard isUp else { return animated ? () : land() }
        isUp = false
        if (window?.firstResponder as? NSView)?.isDescendant(of: self) == true {
            window?.makeFirstResponder(nil)   // also where no page can take them
            inspector.app.workbench.focusTab()
        }
        shadow = nil
        guard animated, !Motion.reduced else { return land() }
        inspector.card.fadeOut { [weak self] in self?.isUp != false }
        gone.after(Motion.fast) { [weak self] in self?.land() }
    }
    private func land() {
        gone.cancel()
        guard let home, inspector.view.superview === self else { return }
        inspector.isOver = false
        home.pin(inspector.view)
        isHidden = true
    }

    override func layout() {
        super.layout()
        let card = inspector.card
        guard card.isDescendant(of: self) else { return }
        layer?.shadowPath = CGPath(
            roundedRect: convert(card.bounds, from: card), cornerWidth: card.look.radius,
            cornerHeight: card.look.radius, transform: nil)
    }
    /// The bar over the panel is the window's and the page's.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return !isUp || hit === self || hit === inspector.view ? nil : hit
    }
}

extension MainWindowController {
    /// Whether the panels have only their icons for want of room, which a panel then comes over the page from.
    var panelComesOver: Bool { right.folded != nil && !hides(right) && app.workbench.panelGivesWay }

    /// The user chose a panel by its icon, a key or a command. One that has no room beside the page comes over it.
    func panelChosen() {
        followWall()
        if panelComesOver { peek(right) }
    }
}
