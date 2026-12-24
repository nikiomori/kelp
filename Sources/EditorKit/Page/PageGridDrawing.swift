import AppKit
import DesignKit
import Markdown

/// The lines of the open table, the ring around the cell being typed in, and the strips that add to it.
extension EditorTextView {
    func drawGrid() {
        guard let frame = gridFrame, let grid = page.grid else { return }
        page.look.border.setFill()
        let line = PageGrid.line, x = textContainerOrigin.x
        for edge in grid.edges {
            NSRect(x: x + edge, y: frame.minY - line, width: line, height: frame.height + line).fill()
        }
        var y = frame.minY - line
        for height in [0] + grid.heights {
            y += height
            NSRect(x: frame.minX, y: y, width: frame.width + line, height: line).fill()
        }
    }

    /// Around the cell the caret or the selection is in, while keys go there.
    func drawCellRing() {
        let range = selectedRange()
        guard window?.firstResponder === self, let table = page.map.table, let place = table.place(at: range.location),
            let cell = table[place],
            NSMaxRange(range) <= NSMaxRange(cell.words), var frame = cellFrame(place)
        else { return }
        frame.origin.y -= PageGrid.line
        frame.size.width += PageGrid.line
        frame.size.height += PageGrid.line
        let ring = NSBezierPath(rect: frame.insetBy(dx: 1, dy: 1))
        ring.lineWidth = 2
        NSColor.themeAccent.setStroke()
        ring.stroke()
    }

    /// Shows the two strips while the pointer is on the open table or beside it, where they are.
    func pointStrips(at point: NSPoint?) {
        guard isEditable, let point, let frame = gridFrame,
            frame.insetBy(dx: -1, dy: -1).union(
                NSRect(x: frame.maxX, y: frame.maxY, width: PageStrip.room, height: PageStrip.room)
            ).contains(point)
        else { return strips.forEach { $0.isHidden = true } }
        if strips.isEmpty { strips = [PageStrip(self, .addColumn), PageStrip(self, .addRow)] }
        for strip in strips {
            strip.stand(beside: frame)
            if strip.isHidden { strip.fadeIn() }
        }
    }
}

/// A "+" as long as the open table, at its right or under it: a column or a row more at a click.
@MainActor
final class PageStrip: PointerControl {
    static let gap: CGFloat = 6, thickness: CGFloat = 20
    /// What a strip takes beside the table.
    static let room = gap + thickness
    private weak var text: EditorTextView?
    private let adds: PageTable.Change
    private let plus = NSImageView(image: .symbol("plus"))

    init(_ text: EditorTextView, _ adds: PageTable.Change) {
        self.text = text
        self.adds = adds
        super.init(frame: .zero)
        layer?.cornerRadius = Metrics.radiusSM
        restFill = .fillRest
        isHidden = true
        plus.contentTintColor = .secondaryLabelColor
        plus.imageScaling = .scaleNone
        addSubview(plus)
        let name = adds == .addRow ? String(localized: "Add Row") : String(localized: "Add Column")
        toolTip = name
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    func stand(beside table: NSRect) {
        guard let text else { return }
        let line = PageGrid.line
        frame =
            adds == .addRow
            ? NSRect(
                x: table.minX, y: table.maxY + Self.gap, width: table.width + line, height: Self.thickness)
            : NSRect(
                x: table.maxX + line + Self.gap, y: table.minY - line, width: Self.thickness,
                height: table.height + line)
        plus.frame = bounds
        if superview !== text { text.addSubview(self) }
    }

    /// Both strips stay, beside the table as it is now.
    override func clicked() {
        guard let text else { return }
        text.change(table: adds)
        guard let frame = text.gridFrame else { return }
        for strip in text.strips {
            strip.stand(beside: frame)
            strip.isHidden = false
        }
    }
}
