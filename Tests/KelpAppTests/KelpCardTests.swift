import AppKit
import DesignKit
import Testing

private let screen = NSRect(x: 0, y: 0, width: 1000, height: 800)
private let card = NSSize(width: 300, height: 200)

/// Where a card goes against what opened it: under the branch chip with its text starting where the chip does, beside
/// a sidebar row with its top in line (its bottom, for a row near the screen's foot), on the other side when its own
/// has no room, and always on the screen.
@Test(
    arguments: [
        // under the chip: its text (`popoverInset` in) starts at the chip's left edge, `gap` under it
        (NSRect(x: 200, y: 700, width: 60, height: 20), KelpCard.Side.below, NSPoint(x: 188, y: 494)),
        // no room under it: over it
        (NSRect(x: 200, y: 100, width: 60, height: 20), .below, NSPoint(x: 188, y: 126)),
        // beside a row: top in line with the row's
        (NSRect(x: 0, y: 500, width: 240, height: 24), .after, NSPoint(x: 246, y: 324)),
        // beside a row in the foot: bottom in line with the row's
        (NSRect(x: 0, y: 20, width: 240, height: 24), .after, NSPoint(x: 246, y: 20)),
        // no room on the right: on the left
        (NSRect(x: 900, y: 500, width: 90, height: 24), .after, NSPoint(x: 594, y: 324)),
        // at the screen's left edge: kept on it
        (NSRect(x: 4, y: 700, width: 60, height: 20), .below, NSPoint(x: 0, y: 494))
    ])
func aCardSitsByWhatOpenedIt(anchor: NSRect, side: KelpCard.Side, origin: NSPoint) {
    #expect(KelpCard.frame(card, at: anchor, side, in: screen) == NSRect(origin: origin, size: card))
}

/// A system popover's `preferredEdge` keeps its meaning in a flipped view and an unflipped one.
@Test(
    arguments: [
        (NSRectEdge.minY, false, KelpCard.Side.below), (.minY, true, .above), (.maxY, false, .above),
        (.maxY, true, .below), (.minX, false, .before), (.maxX, true, .after)
    ])
func aPopoversEdgeIsTheCardsSide(edge: NSRectEdge, flipped: Bool, side: KelpCard.Side) {
    #expect(KelpCard.side(edge, flipped: flipped) == side)
}

@MainActor final class ClosedCards: NSObject, NSPopoverDelegate {
    var count = 0
    func popoverDidClose(_ notification: Notification) { count += 1 }
}

/// A card is a window of Kelp's own over the one it was opened from, on the window's ground with the cards' corners;
/// a click's card takes the keys and a hover's never does; closing it tells its delegate, as the system's popover did.
@MainActor @Test(arguments: [(NSPopover.Behavior.transient, true), (.applicationDefined, false)])
func aCardIsKelpsOwnWindow(behavior: NSPopover.Behavior, keys: Bool) throws {
    let window = NSWindow(
        contentRect: NSRect(x: 200, y: 200, width: 400, height: 300), styleMask: [.borderless], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    window.orderFront(nil)   // drawn at alpha 0 in a test run (unseen.c)
    defer { window.close() }
    let chip = NSView(frame: NSRect(x: 100, y: 250, width: 60, height: 20))
    window.contentView?.addSubview(chip)
    let popover = Popover.make(NSTextField(labelWithString: "Up to date with origin/main"), behavior: behavior)
    let closed = ClosedCards()
    popover.delegate = closed
    popover.show(relativeTo: chip.bounds, of: chip, preferredEdge: .minY)
    #expect(popover.isShown)
    let panel = try #require(popover.contentViewController?.view.window)
    #expect(panel !== window && panel.parent === window && panel.canBecomeKey == keys)
    panel.displayIfNeeded()
    let ground = try #require(panel.contentView?.layer)
    #expect(ground.cornerRadius == Metrics.radiusLG && ground.backgroundColor != nil)
    let chipOnScreen = window.convertToScreen(chip.convert(chip.bounds, to: nil))
    #expect(panel.frame.minX == chipOnScreen.minX - Metrics.popoverInset)
    #expect(panel.frame.maxY == chipOnScreen.minY - Metrics.gap)
    popover.close()
    #expect(!popover.isShown)
    #expect(panel.parent == nil)
    #expect(closed.count == 1, "closed \(closed.count) times")
}

/// A click in the card, or in a window the card opened over itself, keeps it; a click anywhere else closes it.
@MainActor @Test func aClickOutsideTheCardIsOutside() {
    let make = { NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true) }
    let card = make(), over = make(), elsewhere = make()
    card.addChildWindow(over, ordered: .above)
    #expect(!KelpCard.outside(card, of: card) && !KelpCard.outside(over, of: card))
    #expect(KelpCard.outside(elsewhere, of: card) && KelpCard.outside(nil, of: card))
}
