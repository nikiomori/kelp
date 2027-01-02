import AppKit
import Testing

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// A mouse wheel's turn over a tab strip that overflows moves its tabs sideways: down to the right, up to the left,
/// never past either end. A strip whose tabs all fit doesn't move.
@MainActor
@Test(
    arguments: [
        (tabs: 12, from: "start", lines: Int32(-3), moves: "right"), (12, "start", 3, "nowhere"),
        (12, "end", 3, "left"), (12, "end", -3, "nowhere"), (2, "start", -3, "nowhere")
    ])
func aMouseWheelScrollsAnOverflowingStripSideways(tabs: Int, from: String, lines: Int32, moves: String) throws {
    let strip = TabStrip()
    strip.set(
        (1...tabs).map { TabStrip.Item(id: "\($0)", title: "A tab with a long name \($0)", toolTip: nil) },
        selected: "1")
    strip.frame = NSRect(x: 0, y: 0, width: 400, height: 40)
    strip.layoutSubtreeIfNeeded()
    let scroll = try #require(strip.buttons.first?.enclosingScrollView as? StripScroll)
    let clip = scroll.contentView, room = max((scroll.documentView?.frame.width ?? 0) - clip.bounds.width, 0)
    clip.scroll(to: NSPoint(x: from == "end" ? room : 0, y: 0))
    let before = clip.bounds.minX
    let turn = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
            .flatMap(NSEvent.init(cgEvent:)))
    _ = scroll.turnSideways(turn)
    let after = clip.bounds.minX
    #expect(after >= 0 && after <= room)
    #expect((after > before ? "right" : after < before ? "left" : "nowhere") == moves)
}

/// The tabs scroll on AppKit's own thread: a scroll view that overrides `scrollWheel` loses it.
@MainActor @Test func theTabsScrollOffTheMainThread() {
    #expect(StripScroll.isCompatibleWithResponsiveScrolling)
}
