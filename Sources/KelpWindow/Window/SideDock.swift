// Where the docked sidebar stands: on its column. Beside a page its column closes, and it goes out of the window's side
// and comes back over the page, as wide as it was.
import AppKit
import DesignKit
@_spi(Window) import KelpKit

@MainActor
final class SideDock: NSView {
    /// The edge beside the editor area: the column's, or its own while the column is closed.
    private var tie: NSLayoutConstraint?
    private lazy var wide = widthAnchor.constraint(equalToConstant: 0)
    /// What the sidebar is pinned to. The least room its parts take never holds the column open, or the window.
    let slot = NSView()
    /// The list's card, which has a ground of its own over a page.
    weak var card: SidebarCard?
    /// Whether it is off its column, and whether it is out of the window, or on its way there.
    private(set) var isAside = false, isOut = false
    private let settled = Debounce()

    /// Lies over `edge`'s left in `root`, at full height, and shows `panel`.
    func attach(_ panel: NSView, to root: NSView, edge: NSLayoutXAxisAnchor) {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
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

    /// Leaves its column, `width` wide, or without one stands on it again. What is beside it doesn't move.
    func stepAside(_ width: CGFloat?) {
        isAside = width != nil
        wide.isActive = false
        tie?.isActive = width == nil
        wide.constant = width ?? 0
        wide.isActive = width != nil
    }

    /// Goes out of the window past its side, or comes back in. It is laid out where it shows, and only its picture
    /// travels, on the timing of the cards beside it.
    func slide(out: Bool, animated: Bool = true) {
        let key = "transform.translation.x", away = -frame.width, end = out ? away : 0
        let now = isHidden ? away : layer?.presentation()?.value(forKeyPath: key) as? CGFloat ?? 0
        isOut = out
        settled.cancel()
        layer?.removeAnimation(forKey: "slide")
        guard animated, !Motion.reduced else { return settle() }
        if isAside, !out { cover(true) }
        isHidden = false
        if now != end {
            let move = CABasicAnimation(keyPath: key)
            (move.fromValue, move.toValue) = (now, end)
            (move.duration, move.timingFunction) = (Motion.appear, Motion.soft)
            (move.fillMode, move.isRemovedOnCompletion) = (.forwards, false)   // out until it's hidden
            layer?.add(move, forKey: "slide")
        }
        // Also for one that comes to stay: what it lay over takes as long to go out from under it.
        settled.after(Motion.appear) { [weak self] in self?.settle() }
    }
    private func settle() {
        layer?.removeAnimation(forKey: "slide")
        isHidden = isOut || frame.width <= 0
        cover(isAside && !isOut)
    }
    /// Over a page, the list has a ground of its own and a shadow.
    private func cover(_ on: Bool) {
        card?.isOver = on
        shadow = on ? .floating : nil
    }

    /// As a closed column's panel, it is out of sight.
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if size.width <= 0 || !isOut { isHidden = size.width <= 0 }
    }
    /// What it shows nothing in is the window's, and so is the end that a pull on the column's divider starts from.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if isOut || !isAside && point.x > frame.maxX - Metrics.gapTight { return nil }
        let hit = super.hitTest(point)
        return hit === self || hit === slot || hit === slot.subviews.first ? nil : hit
    }
}
