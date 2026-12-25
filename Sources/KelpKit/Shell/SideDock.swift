// Where the docked sidebar stands: on its column, but over the window's middle, for the list cut to its icons to come
// out over what is beside it.
import AppKit
import DesignKit

@MainActor
final class SideDock: NSView {
    /// The edge beside the editor area: the column's, or for a time its own.
    private var tie: NSLayoutConstraint?
    private lazy var wide = widthAnchor.constraint(equalToConstant: 0)
    /// What the sidebar is pinned to. The least room its parts take never holds the column open, or the window.
    let slot = NSView()

    /// Lies over `edge`'s left in `root`, at full height, and shows `panel`.
    func attach(_ panel: NSView, to root: NSView, edge: NSLayoutXAxisAnchor) {
        translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(self)
        let tie = trailingAnchor.constraint(equalTo: edge)
        self.tie = tie
        slot.translatesAutoresizingMaskIntoConstraints = false
        addSubview(slot)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: root.leadingAnchor), topAnchor.constraint(equalTo: root.topAnchor),
            bottomAnchor.constraint(equalTo: root.bottomAnchor), tie,
            slot.leadingAnchor.constraint(equalTo: leadingAnchor), slot.topAnchor.constraint(equalTo: topAnchor),
            slot.bottomAnchor.constraint(equalTo: bottomAnchor),
            slot.trailingAnchor.constraint(equalTo: trailingAnchor).withPriority(999)   // its parts' least is firmer
        ])
        slot.pin(panel)
    }

    /// Stands `width` wide over what is beside it, or on its column again. What is there keeps its place.
    func reach(_ width: CGFloat?) {
        wide.isActive = false
        tie?.isActive = width == nil
        wide.constant = width ?? 0
        wide.isActive = width != nil
    }

    /// As a closed column's panel, it is out of sight.
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        isHidden = size.width <= 0
    }
    /// What it shows nothing in is the window's, and so is the end that a pull on the column's divider starts from.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if tie?.isActive == true, point.x > frame.maxX - Metrics.gapTight { return nil }
        let hit = super.hitTest(point)
        return hit === self || hit === slot || hit === slot.subviews.first ? nil : hit
    }
}
