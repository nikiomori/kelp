import AppKit

/// A panel beside the window's middle (the sidebar or the inspector), with its column, the floater it hides in, the
/// edge strip that brings it in, and what keeps it away.
@MainActor
final class Side {
    let item: NSSplitViewItem, controller: NSViewController, floater: Floater
    let edge = EdgeTrigger()
    /// The panel's edge next to the editor area, which lets go while its column slides.
    let inner: NSLayoutConstraint.Attribute
    /// Switched by the panel's button (⌘S / ⌘E). When on, the panel stays away at its edge as in focus mode.
    var autoHide = false
    /// True when the column was closed (or the panel hid) before focus mode, so leaving focus mode puts that back.
    var closedBefore = false
    /// How narrow and how wide the open column goes.
    var widths: (least: CGFloat, most: CGFloat) = (0, 0) {
        didSet { if widths != oldValue, folded == nil { limit(widths.least, widths.most) } }
    }
    /// How wide the column is while its panel is folded: the chats' list as a strip, the panels as their icons alone.
    private(set) var folded: CGFloat?
    /// The panel's width when its column was last open (or its floater's, coming from there).
    var openWidth: CGFloat = 0
    /// The width its column opens at: as it last stood open, else as its floater.
    private var lastOpenWidth: CGFloat { openWidth >= widths.least ? openWidth : floater.width }
    /// How wide the column stands, or will once it's open.
    var wide: CGFloat { folded ?? lastOpenWidth }
    /// How wide the open column is, or was before it was folded, or will be once it has slid open.
    var unfolded: CGFloat { folded == nil && held == nil && !item.isCollapsed ? column.frame.width : lastOpenWidth }
    private var held: WidthHold?

    init(
        _ item: NSSplitViewItem, _ controller: NSViewController, _ floater: Floater, inner: NSLayoutConstraint.Attribute
    ) {
        self.item = item
        self.controller = controller
        self.floater = floater
        self.inner = inner
        edge.isHidden = true
    }
    var panel: NSView { controller.view }
    var column: NSView { item.viewController.view }

    /// While its column slides, the panel keeps the width it has when open, and the column uncovers or covers it. When
    /// it was laid out for every width on the way, the sidebar's rows dropped and took back their badges, and a panel's
    /// lines rewrapped.
    func holdWidth(closing: Bool) {
        guard panel.superview === column, held == nil else { return }
        let wide = closing ? panel.frame.width : wide
        if closing, folded == nil { openWidth = wide }
        // The edge beside the editor area lets go, and the edge on the window's side keeps the panel in place.
        guard wide > 0, let hold = WidthHold(panel, in: column, edge: inner, width: wide) else { return }
        column.clipsToBounds = true
        held = hold
    }
    /// Folds the column to a strip, or opens it as wide as it stood before. `hiding` puts the panel out of sight in it,
    /// as wide as it is, so nothing in it is laid out anew.
    func fold(to strip: CGFloat?, hiding: Bool = false) {
        guard strip != folded else { return }
        if folded == nil, !item.isCollapsed, column.frame.width >= widths.least {
            openWidth = column.frame.width
            floater.width = openWidth   // kept between launches
        }
        if strip != nil, hiding { holdWidth(closing: !item.isCollapsed) }
        folded = strip
        UserDefaults.standard.set(strip != nil, forKey: foldedKey)
        if hiding { panel.isHidden = strip != nil }
        if let strip { return limit(strip, strip) }
        letWidthGo()
        stand(lastOpenWidth)
    }
    /// The split saves a folded column's width as if the user had made it that narrow, so an open one gets back the
    /// width it had, whether it folds again or not.
    func comeBack() {
        guard folded == nil, UserDefaults.standard.bool(forKey: foldedKey) else { return }
        UserDefaults.standard.removeObject(forKey: foldedKey)
        openWidth = floater.width
        if !item.isCollapsed { stand(openWidth) }
    }
    private var foldedKey: String { floater.autosave + ".folded" }
    private func stand(_ width: CGFloat) {
        limit(width, width)
        column.window?.contentView?.layoutSubtreeIfNeeded()   // left to the split, the width would be its own choice
        limit(widths.least, widths.most)
        // Once a column has slid, the split goes back to the width it slid to, unless it is told this one.
        guard !item.isCollapsed, let split = (item.viewController.parent as? NSSplitViewController)?.splitView else {
            return
        }
        let isLeft = inner == .trailing, last = split.arrangedSubviews.count - 2
        split.setPosition(isLeft ? width : split.bounds.width - width, ofDividerAt: isLeft ? 0 : last)
    }
    /// The least can't pass the most, not even on the way to other limits.
    private func limit(_ least: CGFloat, _ most: CGFloat) {
        item.maximumThickness = max(most, item.minimumThickness)
        item.minimumThickness = least
        item.maximumThickness = most
    }

    func letWidthGo() {
        guard let held, !panel.isHidden else { return }
        held.release()
        column.clipsToBounds = false
        self.held = nil
    }
}
