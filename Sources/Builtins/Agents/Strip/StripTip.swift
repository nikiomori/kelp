import AppKit
import Core
import DesignKit
import KelpKit

/// The tip for the tile under the pointer, with its workspace and the state of each of its agents. It shows above the
/// strip, or below it when the strip is at the top of a screen. It takes no clicks, so the pointer goes through to the
/// strip.
@MainActor
final class StripTip {
    private static let fieldWidest: CGFloat = 280   // the most a line runs before it truncates
    /// How many agents the tip lists by name. Past them, it says how many more there are.
    static let listed = 5
    private let name = NSTextField(labelWithString: ""), agents = NSTextField(labelWithString: "")
    private lazy var panel: StripPanel = {
        name.font = .ui(TextSize.row)
        agents.font = .ui(TextSize.caption)
        agents.textColor = .secondaryLabelColor
        for field in [name, agents] {
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = field === agents ? Self.listed + 1 : 1
            field.widthAnchor.constraint(lessThanOrEqualToConstant: Self.fieldWidest).isActive = true
        }
        let stack = NSStackView.column([name, agents], spacing: 2)
        stack.edgeInsets = NSEdgeInsets(
            top: Metrics.gap, left: Metrics.gapWide + 2, bottom: Metrics.gap, right: Metrics.gapWide + 2)
        let made = StripPanel.floating(stack, radius: Metrics.radiusMD, fullScreen: true)
        made.ignoresMouseEvents = true
        return made
    }()

    var isShowing: Bool { panel.isVisible }

    func show(_ item: StripItem, over tile: NSRect, below: Bool) {
        name.stringValue = item.name
        agents.stringValue = ([Self.lines(item.agents)] + [item.ci?.tip].compactMap { $0 }).joined(separator: "\n")
        let content = panel.contentView
        content?.layoutSubtreeIfNeeded()
        let size = content?.fittingSize ?? .zero
        var frame = NSRect(
            x: tile.midX - size.width / 2, y: below ? tile.minY - 12 - size.height : tile.maxY + 12, width: size.width,
            height: size.height)
        if let area = NSScreen.screens.first(where: { $0.frame.intersects(tile) })?.visibleFrame {
            frame.origin.x = min(max(frame.minX, area.minX + 4), area.maxX - size.width - 4)
        }
        panel.setFrame(frame, display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }

    static func lines(_ agents: [String]) -> String {
        let more = agents.count - listed
        return (agents.prefix(listed) + (more > 0 ? [String(localized: "and \(more) more")] : [])).joined(
            separator: "\n")
    }
}
