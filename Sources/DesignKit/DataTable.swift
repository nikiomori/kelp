import AppKit

/// A table of data (History, a server's processes, the pages, Usage): the system's inset table with its selection, one
/// row height that follows Text size, and stripes only while it has rows, because stripes with nothing on them read as
/// a list still to come.
@MainActor
extension NSTableView {
    /// Sets the table up as a table of data. `autosave` keeps the column widths someone dragged, a view preference of
    /// this Mac.
    public func dataTable(rowHeight: CGFloat = Metrics.row, autosave: String? = nil) {
        style = .inset
        rowSizeStyle = .custom
        self.rowHeight = TextSize.of(rowHeight)
        if let autosave {
            autosaveName = autosave
            autosaveTableColumns = true
        }
    }

    /// Reloads the rows, striped while there are any.
    public func reloadRows() {
        reloadData()
        usesAlternatingRowBackgroundColors = numberOfRows > 0
    }
}

/// A data table's row whose choice is drawn in the quiet grey whether or not the table has the keys, for cells that are
/// SwiftUI's, whose words don't turn white on the accent as a text field's do. It draws no hover.
public final class QuietRow: NSTableRowView {
    override public var isEmphasized: Bool {
        get { false }
        set {}
    }
}
