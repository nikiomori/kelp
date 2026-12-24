import AppKit
import DesignKit
import EditorKit
import KelpKit
import Markdown

/// What floats over a Markdown selection (as in Notion or Bear): on the page, the kind of paragraph it's in and what
/// that can be turned into; then bold, italic, code, link.
@MainActor
final class MarkdownSelectionBar: NSView {
    private static let dividerHeight: CGFloat = 14
    private let row = NSStackView()
    private let shapes = PointerPopUpButton(frame: .zero, pullsDown: true), divider = NSBox()
    private let card: FloatingCard
    private let onTurn: (PageWriter.Shape) -> Void

    init(
        target: AnyObject, items: [(symbol: String, tip: String, action: Selector)],
        onTurn: @escaping (PageWriter.Shape) -> Void
    ) {
        self.onTurn = onTurn
        card = FloatingCard(row, radius: Metrics.radiusMD)   // popover material, like the other floating bars
        super.init(frame: .zero)
        shapes.isStandard = true
        shapes.toolTip = String(localized: "Turn Into")
        divider.boxType = .separator
        divider.heightAnchor.constraint(equalToConstant: Self.dividerHeight).isActive = true
        row.setViews([shapes, divider], in: .leading)
        for item in items {
            row.addArrangedSubview(IconButton(.symbol(item.symbol), tip: item.tip, target: target, action: item.action))
        }
        row.spacing = Metrics.iconGap
        // The buttons stand as far from the card's edge as from each other, as a segmented capsule's do.
        row.edgeInsets = NSEdgeInsets(
            top: Metrics.iconGap, left: Metrics.iconGap, bottom: Metrics.iconGap, right: Metrics.iconGap)
        card.autoresizingMask = [.width, .height]
        addSubview(card)
        isHidden = true
        setAccessibilityRole(.toolbar)
        setAccessibilityLabel(String(localized: "Format"))
    }

    required init?(coder: NSCoder) { nil }

    /// Shows the bar over `selection` (in `container`'s coordinates), or under it when there's no room above. The bar
    /// is kept inside the container's width. `shape` is the kind of paragraph selected; nil when it isn't turned into
    /// another (Markdown as it's written, a table).
    func show(over selection: NSRect, in container: NSView, shape: PageWriter.Shape?) {
        offer(shape)
        let size = frame.size, gap = Metrics.gap
        let above = container.isFlipped ? selection.minY - gap - size.height : selection.maxY + gap
        let fits = container.isFlipped ? above >= 0 : above + size.height <= container.bounds.height
        let originY = fits ? above : container.isFlipped ? selection.maxY + gap : selection.minY - gap - size.height
        let originX = min(max(selection.minX, 4), container.bounds.width - size.width - 4)
        setFrameOrigin(NSPoint(x: originX, y: originY))
        if isHidden { fadeIn() }   // it fades in over the text rather than popping up
    }

    /// "Text ▾": the kind the paragraph is, and in its menu those it can be.
    private func offer(_ shape: PageWriter.Shape?) {
        for view in [shapes, divider] { view.isHidden = shape == nil }
        if let shape {
            let menu = NSMenu()
            menu.addItem(withTitle: shape.title, action: nil, keyEquivalent: "")   // the button's face
            for other in PageWriter.Shape.offered {
                menu.add(other.title) { [weak self] in self?.onTurn(other) }.state = other == shape ? .on : .off
            }
            shapes.menu = menu
        }
        setFrameSize(card.fittingSize)
        card.frame = bounds
    }
}
