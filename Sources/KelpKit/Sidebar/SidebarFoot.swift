import AppKit
import DesignKit

/// The blocks under the sidebar's list: the profiles, the machines and the plan limits. One line over the first parts
/// them from the list, in that block's own room at its top, and only air parts them from each other. With every block
/// empty there is no line.
final class SidebarFoot: NSStackView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        spacing = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The line at the top, or nil while no block has anything to show.
    var line: NSRect? {
        guard bounds.height >= Metrics.hairline else { return nil }
        let top = isFlipped ? bounds.minY : bounds.maxY - Metrics.hairline
        return NSRect(x: bounds.minX, y: top, width: bounds.width, height: Metrics.hairline)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        line?.fill()
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }
}
