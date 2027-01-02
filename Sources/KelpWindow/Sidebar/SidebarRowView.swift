import AppKit
import Core
import DesignKit
@_spi(Window) import KelpKit

/// A sidebar row. It is plain: it draws no fill of its own, under the pointer a grey name comes up to full ink and the
/// row's controls come in, and the row you're on has a line under its name (SidebarCell). A project sits on a card only
/// in the Filled Card look. A machine's heading after the first has a line over it (`rule`).
@MainActor
final class SidebarRowView: NSTableRowView {
    /// Room above and below the row's content: where its card opens and closes, and half the step to the next card
    /// (`SidebarController.pads`). The pill covers no more of it than the row's card would.
    var pads: (top: CGFloat, bottom: CGFloat) = (0, 0) { didSet { if pads != oldValue { needsDisplay = true } } }
    /// How far in from the sidebar's sides the card under the row is (`band`), or nil for a row on its own.
    var cardInset: CGFloat? {
        didSet {
            guard cardInset != oldValue else { return }
            needsDisplay = true
            resizeSubviews(withOldSize: bounds.size)   // its content ends further in on a card
        }
    }
    /// Whether the line between two machines stands in the room over the row (a machine's heading after the first).
    var rule = false { didSet { if rule != oldValue { needsDisplay = true } } }
    /// The row's own height, without the room its card's ends take: what the pill stands in. 0 while it isn't known.
    var content: CGFloat = 0 { didSet { if content != oldValue { needsDisplay = true } } }
    private var keyWatch: ActiveWatch?
    /// True while the pointer is over the row, which then raises its name (`SidebarCell.raised`).
    private var hovering = false { didSet { if hovering != oldValue { showHover() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = true   // a row that is closing up (SidebarController.toggle) hides what no longer fits
        trackPointer(.activeInActiveApp)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// A row whose height is on its way (its project folds or opens under it) draws its pill again at each step. Left
    /// to AppKit, the picture drawn at the first step was stretched to the row's new height until the next drawing.
    override func setFrameSize(_ newSize: NSSize) {
        if newSize.height != frame.height { needsDisplay = true }
        super.setFrameSize(newSize)
    }

    /// True while the row's right-click menu is open, so the row says what the menu is about (`menu(for:)`).
    var menuTarget = false { didSet { if menuTarget != oldValue { showHover() } } }
    /// True when the summary above the list points at this row (its count is hovered), so the row comes up as under the
    /// pointer.
    var lit = false { didSet { if lit != oldValue { showHover() } } }

    /// Whether the row's chat takes what is dragged now (`Workbench.takers`): the row lights up, more under the pointer.
    var takesGift = false { didSet { if takesGift != oldValue { showDrop() } } }
    override var isTargetForDropOperation: Bool { didSet { if takesGift { showDrop() } } }
    private lazy var dropHint = DropHint()
    private func showDrop() {
        guard takesGift else { return dropHint.hide() }
        if dropHint.superview == nil { addSubview(dropHint) }
        dropHint.layer?.cornerRadius = Self.pillRadius(inCard: cardInset != nil)
        dropHint.show(pillRect, as: isTargetForDropOperation ? .over : .wash)
    }
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        if !takesGift, faint == nil { super.drawDraggingDestinationFeedback(in: dirtyRect) }
    }

    /// Set while chats are dragged to another group (`SidebarController.dim`): whether the row steps back.
    var faint: Bool? { didSet { if faint != oldValue { fade() } } }
    private func fade() {
        let alpha = faint == true ? InkShade.other.rawValue : 1
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Motion.duration(Motion.fast)
            for case let cell as SidebarCell in subviews { cell.animator().alphaValue = alpha }
        }
    }

    private func showHover() {
        for case let cell as SidebarCell in subviews { cell.raised = hovering || menuTarget || lit }
    }

    /// The room over a ruled row: a gap's air, the line, a gap's air.
    static let ruled = Metrics.gap * 2 + 1
    /// The one step between two cards, anywhere in the list.
    static let step: CGFloat = 8
    /// How far a card reaches past its rows' content, above and below.
    static let rim: CGFloat = 2
    /// The room a card's row keeps above the card's first row and below its last: half the step outside the card, the
    /// rim inside it.
    static let pad = step / 2 + rim
    /// A card's inset (`band`): 8 pt in from each of the sidebar's edges.
    static let cardBand: CGFloat = 6
    /// How far a pill sits inside its card, on every side: as far as from the next pill.
    static let pillInset: CGFloat = 4

    /// The row's pill: where the flash that finds the row you're on lights (`CurrentRow`).
    var pillRect: NSRect { Self.pill(in: bounds, pads: pads, card: cardInset, content: content) }

    /// The row draws no fill: the card under it is `ProjectCard`'s. A ruled row draws the line between machines, as
    /// wide as a card, with a gap's air on each side of it.
    override func drawBackground(in dirtyRect: NSRect) {
        guard rule else { return }
        NSColor.separatorColor.setFill()
        let left = Self.band(bounds, Self.cardBand).minX   // where a card's edge is, and as far in from the cells' end
        NSRect(x: left, y: pads.top - Metrics.gap - 1, width: bounds.width - SidebarOutline.trail - left, height: 1)
            .fill()
    }
    /// The pill of a row that fills `bounds`. In a card (`card` is its inset), the pill is 4 pt inside the card on
    /// every side, as far as from the next pill, and its corners follow the card's (radiusLG − 4). A row on its own
    /// gets a pill where its card would be, the rim past its content, or 1 pt inside the row where it has no pad for
    /// that (a parked chat between others). The pill hangs from the card's top at the row's own height (`content`), so
    /// it keeps its height while a project folds or opens: the room under its row changes at once and the row takes a
    /// third of a second to follow, in which a pill cut from what the pads left shrank by that room and grew back. With
    /// less room than its height (a row arriving from nothing), it has what there is.
    static func pill(
        in bounds: NSRect, pads: (top: CGFloat, bottom: CGFloat), card: CGFloat?, content: CGFloat
    ) -> NSRect {
        func edge(_ pad: CGFloat) -> CGFloat { card != nil ? rim : pad > 0 ? -rim : 1 }   // from the content
        let top = edge(pads.top), bottom = edge(pads.bottom)
        var pill = card.map { band(bounds, $0 + pillInset) } ?? bounds.insetBy(dx: Metrics.gapTight, dy: 0)
        pill.origin.y += pads.top + top
        let room = bounds.height - pads.top - top - bottom
        pill.size.height = max(0, content > 0 ? min(content - top - bottom, room) : room - pads.bottom)
        return pill
    }
    /// Returns the pill's corner radius: 4 pt less than a card's (radiusSM), in a card and out of one.
    static func pillRadius(inCard: Bool) -> CGFloat { Metrics.radiusLG - pillInset }
    /// The row, `inset` and 2 pt in from each side.
    private func band(_ inset: CGFloat) -> NSRect { Self.band(bounds, inset) }
    static func band(_ rect: NSRect, _ inset: CGFloat) -> NSRect {
        NSRect(x: rect.minX + inset + 2, y: rect.minY, width: rect.width - 2 * (inset + 2), height: rect.height)
    }
    /// The outline sizes a row's cell once, so when the row's height changes (a project's last row gains or loses the
    /// card foot), the cell would only stretch and its text drift off the chevron. This puts the cell where the outline
    /// says, except in a closing row, whose cell stays put, cut off by its edge. The cell's width is the row's less its
    /// end (`frameOfCell`), as a wider sidebar's old width let a long name run past the card, cut, not truncated.
    override func resizeSubviews(withOldSize old: NSSize) {
        super.resizeSubviews(withOldSize: old)
        guard bounds.height > 1, let outline = superview as? NSOutlineView, case let row = outline.row(for: self),
            row >= 0,
            let cell = subviews.first(where: { $0 is NSTableCellView })
        else { return }
        // Only the cell frame's height is used, because mid-update a project's row comes back narrower.
        let cellFrame = outline.frameOfCell(atColumn: 0, row: row)
        cell.frame = NSRect(
            x: cell.frame.minX, y: cellFrame.minY - outline.rect(ofRow: row).minY,
            width: max(0, bounds.width - SidebarOutline.trail(inCard: cardInset != nil) - cell.frame.minX),
            height: cellFrame.height)
    }
    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            for case let cell as SidebarCell in subviews { cell.selected = isSelected }
        }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func prepareForReuse() {
        super.prepareForReuse()
        clipsToBounds = true   // a project's row lets the glow of its icon out (SidebarController.glow)
        layer?.removeAnimation(forKey: "cascade")   // the row may have scrolled away while it was coming in
        hovering = false
        menuTarget = false
        takesGift = false
        faint = nil
    }
    /// Rows scrolled under a still pointer often missed "exited" events and stayed lit, so each scroll rechecks it.
    private var scrollWatch: NSObjectProtocol?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scrollWatch { NotificationCenter.default.removeObserver(scrollWatch) }
        scrollWatch = window == nil ? nil : watchScroll { [weak self] in self?.recheckPointer() }
        if scrollWatch == nil { hovering = false }
    }
    /// The row's hover follows the pointer whichever window is key, as its tracking area does (`activeInActiveApp`),
    /// and the cell's "+" and slot follow the row, so only the row under the pointer shows them.
    func recheckPointer() {
        guard window != nil else { return }
        hovering = pointerInside
        for case let cell as SidebarCell in subviews where cell.hovering != hovering {
            cell.showHoverControls(hovering)
        }
    }
    /// The line under the name goes faint while another window is in front.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        keyWatch = newWindow?.watchActive { [weak self] in
            for case let cell as SidebarCell in self?.subviews ?? [] { cell.showUnderline() }
        }
    }
    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        guard let cell = subview as? SidebarCell else { return }
        cell.selected = isSelected   // for a cell made for a row that was already selected
        cell.raised = hovering || menuTarget || lit
        if cell.alphaValue != 1 || faint == true { fade() }
    }
    /// The cards are drawn as they are, not lightened by the material.
    override var allowsVibrancy: Bool { false }
    /// No accent fill under the row you're on, so the cell draws as unselected.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// A project's card: one shape under all its rows, growing and shrinking with them as the project opens or folds
/// (SidebarController.placeCards). It reaches the rim past its rows' content and 4 pt past their pills.
@MainActor
final class ProjectCard: NSView {
    /// The project's colour, which tints the card, or nil for the quiet grey.
    var color: ProjectColor? {
        didSet {
            guard color != oldValue else { return }
            fadeBackground(to: fill)
            needsDisplay = true
            showGlow()
        }
    }
    /// True while the pointer is over the project's group. A card with a colour then glows brighter, with a soft rim
    /// of its colour round it (Card style), the way the Icon style's halo glows round an icon.
    var glowing = false { didSet { if glowing != oldValue { showGlow() } } }
    private static let glowOpacity: Float = 0.6
    private static let glowRadius = Metrics.iconGlow   // the rim stays inside the list's 8 pt edges
    private var fill: NSColor {
        color.map { .fillTint($0.color) } ?? .fillRest
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    /// Shows or hides the glow under the card. The card's translucent fill lets the glow through, so the card lights up
    /// and its edge goes soft.
    private func showGlow() {
        guard let layer else { return }
        let to: Float = glowing && color != nil ? Self.glowOpacity : 0
        layer.animate(
            "shadowOpacity", to: to, duration: to > 0 ? Motion.glowIn : Motion.glowOut, timing: .easeInEaseOut)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {   // the appearance is current here, so the fill follows light and dark
        layer?.cornerRadius = Metrics.radiusLG
        layer?.backgroundColor = fill.cgColor
        layer?.shadowColor = color?.color.cgColor
        layer?.shadowOffset = .zero
        layer?.shadowRadius = Self.glowRadius
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Metrics.radiusLG, cornerHeight: Metrics.radiusLG, transform: nil)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        layer?.shadowPath = CGPath(
            roundedRect: bounds, cornerWidth: Metrics.radiusLG, cornerHeight: Metrics.radiusLG, transform: nil)
    }

    /// In the sidebar's vibrant material a dark fill would come out lighter; the card is drawn as it is.
    override var allowsVibrancy: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // the rows over it take the clicks
}
