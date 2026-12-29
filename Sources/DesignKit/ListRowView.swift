import AppKit
import SwiftUI

/// A cell that shows something while the pointer is over its row (VS Code's inline actions).
@MainActor
public protocol Hoverable: AnyObject { func setHover(_ on: Bool) }

/// A row of an inspector list. It draws the system's selection colour on a rounded rect (continuous corners, as its
/// hover's) inset 6 from the sides and 1 from its neighbours, and passes the pointer on to a `Hoverable` cell. The
/// selection pill is the sidebar's alone.
/// The row of a list that floats (Quick Open, code suggestions) asks for its own inset and corner, the chosen grey
/// (`selection`), which is the same with the keyboard elsewhere and leaves the words and marks on it their
/// colours, the pointer even while another window has the keyboard, and which rows light up at all.
@MainActor
public final class ListRowView: NSTableRowView {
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
        get { selection == nil && super.isEmphasized }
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
        tellCell()
    }
    private func tellCell() { (subviews.first { $0 is Hoverable } as? Hoverable)?.setHover(hovering) }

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
    /// The row got other cells (`refillRows`): a heading under the pointer isn't lit as the item before it was, and a
    /// cell shows there what the one before it showed.
    fileprivate func refilled() {
        guard hovering else { return }
        showHover()
        tellCell()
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

    /// The shape of the selection and of the pointer's highlight. A section's title stands low in its row, near
    /// the rows it heads, so there the plate is a control's height round the title, not the row's.
    var pill: NSRect {
        let plate = bounds.insetBy(dx: inset, dy: 1)
        let cells = subviews + subviews.flatMap(\.subviews)
        guard let heading = cells.lazy.compactMap({ $0 as? SectionHeading }).first else { return plate }
        let middle = convert(NSPoint(x: 0, y: heading.titleMiddle), from: heading).y
        let height = TextSize.of(Metrics.control)
        return NSRect(x: plate.minX, y: middle - height / 2, width: plate.width, height: height)
            .intersection(bounds)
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

    /// Fills the rows on screen with what the list holds now, for one that changes with each letter typed. `reloadData`
    /// takes every one of them down and makes new ones, which took longer than two frames. With `some`, only those rows
    /// changed.
    public func refillRows(_ some: IndexSet? = nil) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0   // else a row slides to its new height
            if some == nil { noteNumberOfRowsChanged() }
            let rows = some ?? IndexSet(integersIn: 0..<numberOfRows)
            noteHeightOfRows(withIndexesChanged: rows)
            reloadData(forRowIndexes: rows, columnIndexes: IndexSet(integersIn: 0..<numberOfColumns))
        }
        enumerateAvailableRowViews { row, _ in (row as? ListRowView)?.refilled() }
    }

    /// `refillRows` for a list with headings, whose rows differ in kind: `was` and `now` name the rows, and those
    /// between the ones that stayed at its start and at its end are put in anew, their views used again.
    public func refillRows(was: [String], now: [String]) {
        let start = zip(was, now).prefix { $0 == $1 }.count
        let end = zip(was.dropFirst(start).reversed(), now.dropFirst(start).reversed()).prefix { $0 == $1 }.count
        beginUpdates()
        removeRows(at: IndexSet(integersIn: start..<was.count - end), withAnimation: [])
        insertRows(at: IndexSet(integersIn: start..<now.count - end), withAnimation: [])
        endUpdates()
        refillRows()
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
