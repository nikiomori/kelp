import AppKit
import DesignKit
import SwiftUI
import Testing

/// A hover card copies its selected words on ⌘C (and stays) but closes on any other key: only ⌘C alone is a copy.
@MainActor @Test func onlyCommandCIsACardsCopy() {
    func key(_ chars: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: 8)!
    }
    #expect(key("c", .command).isCopy)
    #expect(!key("c", []).isCopy)
    #expect(!key("c", [.command, .shift]).isCopy)
    #expect(!key("v", .command).isCopy)
}

/// A card that isn't up stops looking for the pointer, even with the pointer over where its view is: it used to look
/// again every 0.2 s for as long as the pointer rested there.
@MainActor @Test func aCardNotUpStopsLookingForThePointer() {
    let card = HoverPopover(), content = NSViewController()
    content.view = NSView()
    let at = NSEvent.mouseLocation
    let window = NSWindow(
        contentRect: NSRect(x: at.x - 50, y: at.y - 50, width: 100, height: 100), styleMask: [.borderless],
        backing: .buffered, defer: true)
    window.contentView = content.view
    card.popover.contentViewController = content
    var closed = false
    card.onClose = { closed = true }
    card.closeUnlessInside()
    #expect(closed)
    #expect(!card.isShown)
}

/// What a hover card holds: SwiftUI that sizes itself (the sidebar's cards), or views sized by their constraints alone
/// (a page's, the work map's).
enum CardContent: CaseIterable {
    case swiftUI, constraints

    @MainActor func make(height: CGFloat) -> NSViewController {
        switch self {
        case .swiftUI:
            let host = NSHostingController(rootView: Color.clear.frame(width: 200, height: height))
            host.sizingOptions = .preferredContentSize
            return host
        case .constraints:
            let view = NSView()
            NSLayoutConstraint.activate([
                view.widthAnchor.constraint(equalToConstant: 200), view.heightAnchor.constraint(equalToConstant: height)
            ])
            let controller = NSViewController()
            controller.view = view
            return controller
        }
    }
}

/// A card that moves to the next row is there at once at that row's size: it used to come at the last row's size (a
/// SwiftUI card at a size of its own) and then grow or shrink to it, at every row the pointer passed.
@MainActor @Test(arguments: CardContent.allCases)
func aCardMovesToTheNextRowAtItsOwnSize(_ content: CardContent) async throws {
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 300, height: 400), styleMask: [.borderless], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    let list = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    window.contentView = list
    window.orderFront(nil)
    let card = HoverPopover()
    defer {
        card.close()
        window.close()
    }
    card.show(
        content.make(height: 300), relativeTo: NSRect(x: 0, y: 300, width: 300, height: 24), of: list, edge: .maxX)
    let row = NSRect(x: 0, y: 100, width: 300, height: 24)
    card.show(content.make(height: 100), relativeTo: row, of: list, edge: .maxX)
    let moved = try #require(card.popover.contentViewController?.view.window?.frame)
    await mainActorTurns()
    #expect(card.popover.contentSize.height == 100)
    #expect(card.popover.contentViewController?.view.window?.frame == moved)   // nothing grows or shrinks after
    // Its top in line with the new row's.
    #expect(abs(moved.maxY - window.convertToScreen(list.convert(row, to: nil)).maxY) < 1)
}

/// A card's content goes in at the card's size: it went in at none and was laid out there, its middle on the card's top
/// edge, and showed there for a frame before it dropped into place.
@MainActor @Test(arguments: CardContent.allCases)
func aCardsContentNeverStandsAtNoSize(_ content: CardContent) throws {
    let window = NSWindow(
        contentRect: NSRect(x: 100, y: 100, width: 300, height: 400), styleMask: [.borderless], backing: .buffered,
        defer: false)
    window.isReleasedWhenClosed = false
    let list = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    window.contentView = list
    window.orderFront(nil)
    let card = HoverPopover(), shown = content.make(height: 150)
    defer {
        card.close()
        window.close()
    }
    var sizes: [NSSize] = []
    let watch = shown.view.observe(\.frame) { view, _ in MainActor.assumeIsolated { sizes.append(view.frame.size) } }   // set on the main thread
    card.show(shown, relativeTo: NSRect(x: 0, y: 300, width: 300, height: 24), of: list, edge: .maxX)
    watch.invalidate()
    #expect(sizes.allSatisfy { $0 == NSSize(width: 200, height: 150) })
}
