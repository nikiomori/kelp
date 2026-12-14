import AppKit
import SwiftUI

/// A cell that shows something while the pointer is over its row (VS Code's inline actions).
@MainActor
public protocol Hoverable: AnyObject { func setHover(_ on: Bool) }

/// A row of an inspector list. It draws the system's selection colour on a rounded rect (continuous corners, as its
/// hover's) inset 6 from the sides and 1 from its neighbours, and passes the pointer on to a `Hoverable` cell. The
/// selection pill is the sidebar's alone.
/// A palette's row (Spotlight's) asks for its own inset and corner, a fixed selection colour that stays emphasised in a
/// panel that isn't key, the pointer even while another window has the keyboard, and which rows light up at all.
/// Rows that belong together sit on a `Card`, the sidebar's look for a project: one quiet shape under all of them.
@MainActor
public final class ListRowView: NSTableRowView {
    /// The row's part of a card: the first row rounds its top and the last its bottom, and `fill` is the card's colour.
    public struct Card: Equatable {
        public var first: Bool, last: Bool, fill: NSColor
        public init(first: Bool, last: Bool, fill: NSColor = .fillRest) {
            self.first = first
            self.last = last
            self.fill = fill
        }
    }
    /// The extra room a card's first row takes above its content, and its last row below. The card's edge sits 2 pt
    /// from the row's edge, and the selection 4 pt inside the card (the sidebar's spacing). A list adds it to those
    /// rows' heights and cells.
    public static let cardPad: CGFloat = 6
    public var card: Card? {
        didSet {
            guard card != oldValue else { return }
            needsDisplay = true
            needsLayout = true
        }
    }
    private let inset: CGFloat, radius: CGFloat, selection: NSColor?, tracking: NSTrackingArea.Options
    private let lights: (ListRowView) -> Bool

    public init(
        inset: CGFloat = Metrics.rowPlateInset, radius: CGFloat = Metrics.radiusSM, selection: NSColor? = nil,
        tracking: NSTrackingArea.Options = .activeInKeyWindow, lights: @escaping (ListRowView) -> Bool = { _ in true }
    ) {
        self.inset = inset
        self.radius = radius
        self.selection = selection
        self.tracking = tracking
        self.lights = lights
        super.init(frame: .zero)
        trackPointer(tracking)
    }
    public required init?(coder: NSCoder) { fatalError() }

    override public var isEmphasized: Bool {
        get { selection != nil || super.isEmphasized }
        set { super.isEmphasized = newValue }
    }
    /// The selection's shape in the hover grey under the pointer, faded in and out. It is a layer, not a view, because
    /// a row view's subviews are its cells (`view(atColumn:)` counts them).
    private let hoverFill = CALayer()
    private var hovering = false { didSet { showHover() } }
    override public var isSelected: Bool {
        didSet {
            // The selection goes and comes with a fade, as the hover does.
            if isSelected != oldValue, window != nil { crossfade() }
            showHover()
        }
    }

    /// Lights the chosen row for a moment, so the eye finds a row the app picked (a folder an agent named): its
    /// selection comes in the accent, then fades over `Motion.flash` to the list's own (grey while the focus is
    /// elsewhere), as light goes out slower than it comes on. Nothing moves under Reduce Motion.
    public func light() {
        guard isSelected, !Motion.reduced else { return }
        let was = super.isEmphasized
        super.isEmphasized = true
        // The accent is drawn first, then fades: in one turn the fade would start from what was there before.
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.fast) { [weak self] in
            self?.crossfade(Motion.flash)
            self?.isEmphasized = was
        }
    }

    /// Lights a row the list went to by itself (the other end of a line followed), in the pointer's grey, so the eye
    /// finds it without the row being chosen: on at once, then out over `Motion.flash` unless the pointer is on it.
    /// Under Reduce Motion it stays lit that long and goes out at once.
    public func flash() {
        flashing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (Motion.reduced ? Motion.flash : Motion.fast)) { [weak self] in
            guard let self, flashing else { return }
            flashing = false
            showHover(over: Motion.flash)
        }
    }
    /// Whether the row shows the pointer's grey: under the pointer, or lit for a moment by `flash`.
    var lit: Bool { (hovering || flashing) && !isSelected && lights(self) }
    private var flashing = false { didSet { if flashing { showHover() } } }

    override public func mouseEntered(with event: NSEvent) { setHovering(true) }
    override public func mouseExited(with event: NSEvent) { setHovering(false) }
    private func setHovering(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        (subviews.first { $0 is Hoverable } as? Hoverable)?.setHover(on)
    }

    /// When a list scrolled under a still pointer, rows coming under it got an "entered" but the rows leaving often no
    /// "exited", so several stayed lit at once. So each scroll asks again where the pointer is, and a reused row starts
    /// unlit.
    private var scrollWatch: NSObjectProtocol?
    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let scrollWatch { NotificationCenter.default.removeObserver(scrollWatch) }
        scrollWatch = window == nil ? nil : watchScroll { [weak self] in self?.recheckPointer() }
        if scrollWatch == nil { setHovering(false) }
    }
    override public func prepareForReuse() {
        super.prepareForReuse()
        alphaValue = 1   // the row may have faded on its way out before it was set aside and came back
        flashing = false
        setHovering(false)
    }
    private func recheckPointer() {
        guard let window else { return }
        setHovering((tracking.contains(.activeAlways) || window.isKeyWindow) && pointerInside)
    }

    private func showHover(over duration: TimeInterval = Motion.fast) {
        wantsLayer = true
        guard let layer else { return }
        if hoverFill.superlayer == nil {
            hoverFill.cornerRadius = radius
            hoverFill.cornerCurve = .continuous
            layer.insertSublayer(hoverFill, at: 0)
        }
        hoverFill.frame = pill
        var color: CGColor?
        effectiveAppearance.performAsCurrentDrawingAppearance { color = lit ? NSColor.fillHover.cgColor : nil }
        hoverFill.animate("backgroundColor", to: color, duration: duration)
    }
    override public func layout() {
        super.layout()
        CATransaction.still { hoverFill.frame = pill }   // the fill follows the row's size rather than sliding there
        // On a card's first or last row the cell keeps clear of the pad, so its text sits in the middle of its pill.
        guard let card else { return }
        let top = card.first ? Self.cardPad - 1 : 0, bottom = card.last ? Self.cardPad - 1 : 0
        for cell in subviews {
            cell.frame = NSRect(
                x: cell.frame.minX, y: top, width: cell.frame.width, height: bounds.height - top - bottom)
        }
    }
    override public func drawSelection(in rect: NSRect) {
        (selection
            ?? (isEmphasized ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor))
            .setFill()
        // On the hover's continuous corners, so a chosen row and the one under the pointer are one shape.
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.addPath(RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: pill).cgPath)
        context.fillPath()
    }

    /// The shape of the selection and of the pointer's highlight; on a card, it sits 4 pt inside the card.
    private var pill: NSRect {
        guard let card else { return bounds.insetBy(dx: inset, dy: 1) }
        let top = card.first ? Self.cardPad : 1, bottom = card.last ? Self.cardPad : 1
        return NSRect(
            x: inset + 4, y: top, width: bounds.width - 2 * (inset + 4), height: bounds.height - top - bottom)
    }

    /// Draws the row's slice of the card: a rounded rect running past the row's edge where the card goes on.
    override public func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard let card else { return }
        let radius = Metrics.radiusLG
        var shape = bounds.insetBy(dx: inset, dy: 0)
        shape.origin.y = card.first ? Self.cardPad - 4 : -2 * radius
        shape.size.height = (card.last ? bounds.height - Self.cardPad + 4 : bounds.height + 2 * radius) - shape.minY
        card.fill.setFill()
        NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius).fill()
    }
}

extension NSTableView {
    private static let listRowId = NSUserInterfaceItemIdentifier("list.row")
    /// A plain `ListRowView` for `rowViewForRow`: one the table set aside when its row went, or else a new one. A new
    /// one per row made each row scrolled in (and each reload) a new view and a scroll watch.
    public func listRowView() -> ListRowView {
        if let row = makeView(withIdentifier: Self.listRowId, owner: nil) as? ListRowView { return row }
        let row = ListRowView()
        row.identifier = Self.listRowId
        return row
    }
}

/// An inspector list that is an outline. The plain style puts a top-level row's disclosure triangle 2 pt from the
/// edge (the source-list style had an inset of its own), so the rows move in until the triangle starts at a panel's
/// inset, under the header's first item, where Source Control's chevrons are.
@MainActor
open class ListOutlineView: NSOutlineView {
    public static let leading: CGFloat = Metrics.inset - 2

    override open func frameOfOutlineCell(atRow row: Int) -> NSRect {
        super.frameOfOutlineCell(atRow: row).offsetBy(dx: Self.leading, dy: 0)
    }

    override open func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        frame.origin.x += Self.leading
        frame.size.width -= Self.leading
        return frame
    }
}
