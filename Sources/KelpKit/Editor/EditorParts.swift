import AppKit
import Core
import DesignKit

/// A tab whose provider is missing (its extension is disabled or uninstalled).
@MainActor
final class UnavailableTab: TabContent {
    let uri: String
    let view: NSView
    var title: String { String(localized: "Turned Off") }
    var icon: NSImage? { .symbol("questionmark.square.dashed") }
    init(uri: String, app: AppModel) {
        self.uri = uri
        let empty = EmptyStateView()
        empty.show(
            String(localized: "Extension Turned Off"), symbol: "puzzlepiece.extension",
            text: String(localized: "The extension that shows “\(uri)” is turned off or was removed."),
            buttons: [
                ClosureButton(title: String(localized: "Extensions…")) {
                    SettingsWindow.show(app, section: "extensions")
                }
            ])
        view = empty
    }
    func focus() {}
}

/// A double-click on a divider makes that split's panes equal (as in Terminal's and Ghostty's splits). Dragged near the
/// middle of the two panes it parts, a divider snaps there, with a tick on a Force Touch trackpad.
final class EqualizingSplitView: NSSplitView {
    /// How near the middle a dragged divider snaps to it.
    static let snapDistance: CGFloat = 8
    /// What plays the tick.
    var haptics: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer
    /// Whether the divider being dragged is at the middle (nil before the drag's first move).
    private var snapped: Bool?

    /// Holds each pane a little stronger than what is in it hugs its content (both are 250 by default), so nothing that
    /// comes into a pane moves the dividers: a hidden card with an empty label made its pane the narrowest.
    override func addArrangedSubview(_ view: NSView) {
        super.addArrangedSubview(view)
        setHoldingPriority(.defaultLow + 1, forSubviewAt: arrangedSubviews.count - 1)
    }

    /// Returns where a dragged divider goes (the split view's delegate asks): to the middle of the two panes beside it
    /// once it comes within `snapDistance`, with one tick as it gets there.
    func snap(_ proposed: CGFloat, ofDividerAt index: Int) -> CGFloat {
        guard index + 1 < arrangedSubviews.count else { return proposed }
        let before = arrangedSubviews[index].frame, after = arrangedSubviews[index + 1].frame
        let middle = ((isVertical ? before.minX + after.maxX : before.minY + after.maxY) - dividerThickness) / 2
        let near = abs(proposed - middle) <= Self.snapDistance
        if near, snapped == false { haptics.perform(.alignment, performanceTime: .now) }
        snapped = near
        return near ? middle : proposed
    }

    override func mouseDown(with event: NSEvent) {
        snapped = nil   // a drag that starts at the middle hasn't snapped there
        guard event.clickCount == 2, arrangedSubviews.count > 1 else { return super.mouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        let onDivider = arrangedSubviews.dropLast().contains { pane in
            let paneFrame = pane.frame
            return isVertical
                ? abs(point.x - paneFrame.maxX) <= dividerThickness + 3
                : abs(point.y - paneFrame.maxY) <= dividerThickness + 3
        }
        guard onDivider else { return super.mouseDown(with: event) }
        let total = (isVertical ? bounds.width : bounds.height) - dividerThickness * CGFloat(arrangedSubviews.count - 1)
        let share = total / CGFloat(arrangedSubviews.count)
        for index in 0..<(arrangedSubviews.count - 1) {
            setPosition(share * CGFloat(index + 1) + dividerThickness * CGFloat(index), ofDividerAt: index)
        }
    }
}
