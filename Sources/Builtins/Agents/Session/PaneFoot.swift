import AppKit
import DesignKit

/// What stands at a pane's bottom, one above another. The room around its cards belongs to what lies under them, so a
/// click there goes to the terminal.
final class PaneFoot: NSStackView {
    init() {
        super.init(frame: .zero)
        (orientation, distribution, spacing) = (.vertical, .fill, Metrics.gapWide * 1.5)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point).flatMap { $0 === self ? nil : $0 } }
}

extension PaneView {
    /// Places a card over the bottom of the terminal, inset from its edges, above the ended bar.
    func overlay(_ card: NSView) {
        foot.insertArrangedSubview(card, at: 0)
        card.widthAnchor.constraint(equalTo: foot.widthAnchor, constant: -foot.spacing * 2).isActive = true
    }
}
