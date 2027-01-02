import AppKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// Hears the ticks a split plays.
private final class Ticks: NSObject, NSHapticFeedbackPerformer {
    var played: [NSHapticFeedbackManager.FeedbackPattern] = []
    func perform(
        _ pattern: NSHapticFeedbackManager.FeedbackPattern,
        performanceTime: NSHapticFeedbackManager.PerformanceTime
    ) { played.append(pattern) }
}

/// A divider dragged within 8 pt of the middle of its two panes snaps there, with one tick each time it gets there; a
/// drag that starts at the middle doesn't tick until it leaves and comes back. Side by side and stacked alike.
@MainActor
@Test(
    arguments: [
        (vertical: true, path: [230.0, 205, 196, 215, 192], landed: [230.0, 200, 200, 215, 200], ticks: 2),
        (true, [200, 203, 220, 199], [200, 200, 220, 200], 1),
        (false, [150, 120, 100, 70], [150, 120, 100, 70], 0),
        (false, [60, 46, 54, 49], [60, 50, 50, 50], 1)
    ])
func aDividerDraggedNearTheMiddleSnapsThere(vertical: Bool, path: [Double], landed: [Double], ticks: Int) {
    let split = EqualizingSplitView(frame: NSRect(x: 0, y: 0, width: 401, height: 101))
    split.isVertical = vertical
    split.dividerStyle = .thin
    let ticker = Ticks()
    split.haptics = ticker
    // Two panes of 200 by 101 (or 401 by 50) with the 1-pt divider between them: the middle is at 200 (or 50).
    let panes =
        vertical
        ? [NSRect(x: 0, y: 0, width: 200, height: 101), NSRect(x: 201, y: 0, width: 200, height: 101)]
        : [NSRect(x: 0, y: 0, width: 401, height: 50), NSRect(x: 0, y: 51, width: 401, height: 50)]
    for frame in panes { split.addArrangedSubview(NSView(frame: frame)) }
    for (pane, frame) in zip(split.arrangedSubviews, panes) { pane.frame = frame }
    let shown = path.map { Double(split.snap(CGFloat($0), ofDividerAt: 0)) }
    #expect(shown == landed)
    #expect(ticker.played == Array(repeating: .alignment, count: ticks))
}
