import AppKit

/// A column's title that starts where the words of the rows under it start, `indent` into the column: a plain header
/// cell puts it at the column's edge.
public final class IndentedHeaderCell: NSTableHeaderCell {
    public var indent: CGFloat = 0
    override public func drawInterior(withFrame frame: NSRect, in view: NSView) {
        super.drawInterior(
            withFrame: NSRect(
                x: frame.minX + indent, y: frame.minY, width: max(0, frame.width - indent), height: frame.height),
            in: view)
    }
}
