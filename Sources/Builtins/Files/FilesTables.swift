import AppKit
import DesignKit

/// Styles the tree like the inspector's other lists: 24-point rows that grow with the text size, the rounded selection
/// of DesignKit's ListRowView, and no background of its own over the panel. The results (`SearchResults`) are styled
/// the same way.
extension FilesPanel {
    func styleLists() {
        outline.rowSizeStyle = .custom
        outline.rowHeight = TextSize.of(Metrics.row)
        outline.indentationPerLevel = 12
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        outlineView.listRowView()
    }
}
