import AppKit
import DesignKit

/// A foreign key's arrow, which follows it to the row it names, shows on the row under the pointer and the rows
/// selected; the column's header says where it leads. 80 arrows on a screen of rows read as noise.
extension ResultGrid {
    func arrowShown(_ row: Int) -> Bool { row == table.hoveredRow || table.selectedRowIndexes.contains(row) }

    /// Shows or hides the arrows of these rows, or of every row on screen.
    func showArrows(rows: [Int]? = nil) {
        let range = table.rows(in: table.visibleRect)
        let all = range.location..<(range.location + range.length)
        for row in rows ?? Array(all) where row >= 0 && row < table.numberOfRows {
            for column in 0..<table.numberOfColumns {
                guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: false) as? NSStackView,
                    cell.identifier == Self.keyCellId
                else { continue }
                cell.arrangedSubviews.last?.isHidden = !arrowShown(row)
            }
        }
    }
}
