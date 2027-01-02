import AppKit
import DesignKit
@_spi(Window) import KelpKit

/// The blocks under the sidebar's list: the machines, the profiles and the plan limits. A line over a block sets it off
/// from what is above it (`lined`), in the block's own room at its top; the others go on from the block before them.
final class SidebarFoot: NSStackView {
    /// The blocks with a line over them, while they have anything to show.
    var lined: [NSView] = [] { didSet { needsDisplay = true } }
    override init(frame: NSRect) {
        super.init(frame: frame)
        orientation = .vertical
        spacing = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    /// The lines now, each at the top of its block.
    var lines: [NSRect] {
        lined.filter { $0.superview != nil && !$0.isHidden && $0.frame.height >= Metrics.hairline }.map { block in
            // Over a block the stack holds off its top (`edgeInsets`), the line is in that room.
            let top = isFlipped ? block.frame.minY - edgeInsets.top : block.frame.maxY + edgeInsets.top
            return NSRect(
                x: bounds.minX, y: isFlipped ? top : top - Metrics.hairline, width: bounds.width,
                height: Metrics.hairline)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        lines.forEach { $0.fill() }
    }
    override func layout() {
        super.layout()
        needsDisplay = true
    }
}
