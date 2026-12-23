import AppKit

/// A table of data (History, a server's processes, the pages, Usage): the system's inset table with its selection, one
/// row height that follows Text size, and stripes only while it has rows, because stripes with nothing on them read as
/// a list still to come.
@MainActor
extension NSTableView {
    /// Sets the table up as a table of data. `autosave` keeps the column widths someone dragged, a view preference of
    /// this Mac. A table whose first column takes the spare room (`.firstColumnOnlyAutoresizingStyle`, set before this,
    /// in its scroll view) always shows its last one.
    public func dataTable(rowHeight: CGFloat = Metrics.row, autosave: String? = nil) {
        style = .inset
        rowSizeStyle = .custom
        self.rowHeight = TextSize.of(rowHeight)
        if let autosave {
            autosaveName = autosave
            autosaveTableColumns = true
        }
        guard columnAutoresizingStyle == .firstColumnOnlyAutoresizingStyle else { return }
        // AppKit gives the first column the room a wider view brings, but never takes back what it doesn't have: the
        // widths kept from a wider window, or a column dragged wider, pushed the last columns out of sight.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(fitColumns), name: Self.columnDidResizeNotification, object: self)
        if let clip = enclosingScrollView?.contentView {
            center.addObserver(
                self, selector: #selector(fitColumns), name: NSView.frameDidChangeNotification, object: clip)
        }
    }

    /// Gives the first column the room the others leave, down to its least width.
    @objc private func fitColumns() {
        // Before the table is laid out there is no room to share. (`sizeToFit` would narrow every column.)
        guard let width = enclosingScrollView?.contentView.bounds.width, width > 0, let first = tableColumns.first
        else { return }
        let margin = rect(ofColumn: 0).minX   // the inset style's, the same at both ends
        let over = rect(ofColumn: numberOfColumns - 1).maxX + margin - width
        let fitting = max(first.minWidth, first.width - over)
        if abs(fitting - first.width) >= 1 { first.width = fitting }
    }

    /// Reloads the rows, striped while there are any.
    public func reloadRows() {
        reloadData()
        usesAlternatingRowBackgroundColors = numberOfRows > 0
    }
}

/// A data table's row whose choice is drawn in the quiet grey whether or not the table has the keys, for cells that are
/// SwiftUI's, whose words don't turn white on the accent as a text field's do. It draws no hover. Every other row
/// (`striped`) rests on a control's grey: the system's stripes are near black on a dark page.
public final class QuietRow: NSTableRowView {
    private let striped: Bool
    public init(striped: Bool) {
        self.striped = striped
        super.init(frame: .zero)
    }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }
    /// The inset style's margin at a row's sides, where its selection ends too.
    private static let margin: CGFloat = 10
    override public func drawBackground(in dirtyRect: NSRect) {
        guard striped, !isSelected else { return }
        NSColor.fillRest.setFill()
        let plate = bounds.insetBy(dx: Self.margin, dy: 0)
        NSBezierPath(roundedRect: plate, xRadius: Metrics.radiusSM, yRadius: Metrics.radiusSM).fill()
    }
    override public var isEmphasized: Bool {
        get { false }
        set {}
    }
}
