import AppKit
import Core
import DesignKit

/// The sidebar's outline: a project, then its screens and chats a step further in at each level, with a hairline
/// down from each parent's icon to its last row (`placeGuides`).
final class SidebarOutline: NSOutlineView {
    /// Where a project's icon starts (with the cell's own `SidebarCell.lead`), how much further in each level is, and
    /// where a row's content ends before the sidebar's right edge. The blocks under the list (Machines, the plan
    /// limits) stand on the same columns.
    static let lead: CGFloat = 14, step = Metrics.indentStep, trail: CGFloat = 8
    /// A card's own edge is at `trail`, so what is in a card ends as far in from that edge again.
    static func trail(inCard: Bool) -> CGFloat { inCard ? trail * 2 : trail }
    /// Whether the row is in a card (`SidebarController.cardInset`).
    var inCard: (Int) -> Bool = { _ in false }
    /// The cells made for the rows, by node key, kept while their rows are scrolled out of the list
    /// (`SidebarController.roots` lets them go with the tree they were made for).
    var kept: [String: SidebarCell] = [:]
    /// Extra indent steps beyond a row's level, for a group under the chat that made it and for that group's chats.
    var steps: (Int) -> Int = { _ in 0 }
    /// Room above and below a row's content, where its card opens and closes (SidebarRowView.pads).
    var pads: (Int) -> (top: CGFloat, bottom: CGFloat) = { _ in (0, 0) }
    /// A row's own height, without that room (`SidebarRowView.content`). 0 while it isn't known.
    var rests: (Int) -> CGFloat = { _ in 0 }
    /// Called for → on the selected row, before the outline's own expand; true when it unfolded something. A folded
    /// project folds in the tree, so the outline itself has nothing to expand there.
    var onRight: (Int) -> Bool = { _ in false }
    /// Whether a file held over row `row` opens it: an agent's row.
    var springs: (Int) -> Bool = { _ in false }
    /// Called when what is dragged leaves the list.
    var dragLeft: () -> Void = {}
    override func draggingExited(_ sender: NSDraggingInfo?) {
        super.draggingExited(sender)
        dragLeft()
    }
    /// The row a file is held over now, which it would open.
    fileprivate var springing: Int?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 124, selectedRowIndexes.count == 1, onRight(selectedRow) { return }   // →
        super.keyDown(with: event)
    }
    /// No disclosure triangles: projects and groups fold from the chevron their slot shows on hover (SidebarCell).
    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var cellFrame = padded(super.frameOfCell(atColumn: column, row: row), row)
        // Content ends inside the hover wash's edge by the content's own margin.
        let left = Self.lead + Self.step * CGFloat(level(forRow: row) + steps(row))
        cellFrame.origin.x = left
        cellFrame.size.width = bounds.width - Self.trail(inCard: inCard(row)) - left
        return cellFrame
    }
    /// The row a right-click opened the menu for. `clickedRow` stays -1, see `menu(for:)`.
    private(set) var menuRow = -1
    /// Returns the menu without the outline NSTableView draws around the clicked row, which matched neither the pill
    /// nor the card. Instead the row keeps its hover pill until the menu closes (`menuClosed`).
    override func menu(for event: NSEvent) -> NSMenu? {
        menu(forRow: row(at: convert(event.locationInWindow, from: nil)))
    }
    func menu(forRow row: Int) -> NSMenu? {
        menuRow = row
        (rowView(atRow: row, makeIfNecessary: false) as? SidebarRowView)?.menuTarget = true
        return menu
    }
    func menuClosed() {
        let row = rowView(atRow: menuRow, makeIfNecessary: false) as? SidebarRowView
        row?.menuTarget = false
        row?.recheckPointer()   // the pointer may have left the row while the menu was open
        menuRow = -1
    }

    private func padded(_ cellFrame: NSRect, _ row: Int) -> NSRect {
        let pad = pads(row)
        return NSRect(
            x: cellFrame.minX, y: cellFrame.minY + pad.top, width: cellFrame.width,
            height: Self.rest(in: cellFrame.height, pad: pad, rest: rests(row)))
    }

    /// The height a row's content takes in a row `height` tall. It is the row's own height, hung from the card's top,
    /// while there is room for it: a project that folds or opens changes the room under its row at once, and the row
    /// takes a third of a second to follow, in which its name would ride down and back. A row with less room than
    /// that (one arriving from nothing) gets what its pads leave, as before.
    static func rest(in height: CGFloat, pad: (top: CGFloat, bottom: CGFloat), rest: CGFloat) -> CGFloat {
        rest > 0 && height - pad.top >= rest ? rest : height - pad.top - pad.bottom
    }

    /// Whether the list ends at its last row's card, without the air a source list keeps under its last row (as much
    /// as it keeps over its first). The profiles' row under the list keeps its own room, so the room over the avatars
    /// matches the room under them. A list shorter than its scroll view still fills it, so a folder dropped anywhere
    /// under the rows lands on it.
    var endsAtLastRow = false { didSet { if endsAtLastRow != oldValue { tile() } } }
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if endsAtLastRow, numberOfRows > 0, let clip = enclosingScrollView?.contentView.bounds.height {
            size.height = max(clip, size.height - rect(ofRow: 0).minY)
        }
        super.setFrameSize(size)
    }
}

/// A file held over an agent's row opens the agent, as Finder's folders spring open: macOS's own spring-loading, its
/// delay as the Mac is set, a Force Touch at once. The drop then goes into the agent (`SidebarController.agentDrop`).
extension SidebarOutline: NSSpringLoadingDestination {
    private func springRow(_ drag: NSDraggingInfo) -> Int? {
        // Not a row moved among its own, nor a page, which the row takes as it is.
        guard drag.draggingSource as? NSOutlineView !== self,
            drag.draggingPasteboard.types?.contains(.fileURL) == true
        else { return nil }
        let row = row(at: convert(drag.draggingLocation, from: nil))
        return springs(row) ? row : nil
    }
    func springLoadingEntered(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions {
        springLoadingUpdated(draggingInfo)
    }
    func springLoadingUpdated(_ draggingInfo: NSDraggingInfo) -> NSSpringLoadingOptions {
        let row = springRow(draggingInfo)
        if row != springing {   // each row waits its own moment
            springing = row
            draggingInfo.resetSpringLoading()
        }
        return row == nil ? .disabled : .enabled
    }
    func springLoadingActivated(_ activated: Bool, draggingInfo: NSDraggingInfo) {
        guard activated, let row = springRow(draggingInfo) else { return }
        selectRowIndexes([row], byExtendingSelection: false)   // opens it, as a click does
    }
    /// Nothing is drawn for the system's blink before the row opens: it would be a flicker.
    func springLoadingHighlightChanged(_ draggingInfo: NSDraggingInfo) {}
    func springLoadingExited(_ draggingInfo: NSDraggingInfo) { springing = nil }
}
