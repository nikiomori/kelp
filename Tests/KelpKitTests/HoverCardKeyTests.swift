import AppKit
import DesignKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit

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
            return Popover.host(Color.clear.frame(width: 200, height: height))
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

/// The height a test's SwiftUI card asks for, changed while the card is up.
@MainActor @Observable private final class Tall {
    var height: CGFloat
    init(_ height: CGFloat) { self.height = height }
}

private struct TallView: View {
    let tall: Tall
    var body: some View { Color.clear.frame(width: 200, height: tall.height) }
}

extension CardContent {
    /// Content `height` tall, and what makes it another height while it's in a card.
    @MainActor func resizable(height: CGFloat) -> (NSViewController, (CGFloat) -> Void) {
        switch self {
        case .swiftUI:
            let tall = Tall(height)
            return (Popover.host(TallView(tall: tall)), { tall.height = $0 })
        case .constraints:
            let controller = make(height: height)
            let constraint = controller.view.constraints.first { $0.firstAttribute == .height }
            return (controller, { constraint?.constant = $0 })
        }
    }
}

/// `check`, with a hover card holding `content` beside a row, `y` up from the bottom of the screen's visible part.
@MainActor private func cardBeside(
    _ content: NSViewController, y: CGFloat, _ check: () async throws -> Void
) async throws {
    let visible = try #require(NSScreen.main?.visibleFrame)
    let window = NSWindow(
        contentRect: NSRect(x: visible.minX + 100, y: visible.minY + y, width: 300, height: 400),
        styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let list = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
    window.contentView = list
    window.orderFront(nil)
    let card = HoverPopover()
    defer {
        card.close()
        window.close()
    }
    card.show(content, relativeTo: NSRect(x: 0, y: 200, width: 300, height: 24), of: list, edge: .maxX)
    try await check()
}

extension OneAtATime {
    /// A card follows its content to a new size, its edge moving over the content as the system's popover's did: the
    /// content is at its new size at once, held to the card's top, and the card's top stays. It used to jump. One at a
    /// time, because whether things move is the process's to say (`Motion.pinned`).
    @Test(arguments: CardContent.allCases)
    func aCardGrowsToItsContentsNewSize(_ content: CardContent) async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let (shown, resize) = content.resizable(height: 150)
        try await cardBeside(shown, y: 300) {
            let window = try #require(shown.view.window)
            let top = window.frame.maxY
            var between = false, held = true, height: CGFloat = 150
            // There and back until a size between is seen: a busy runner may not look once in the 0.18 s a move takes.
            for _ in 0..<20 where !between {
                height = 450 - height
                resize(height)
                try await waitFor {
                    between = between || window.frame.height > 150 && window.frame.height < 300
                    held = held && shown.view.frame.maxY == window.contentView?.bounds.maxY
                    return window.frame.height == height
                }
                #expect(window.frame.maxY == top)
            }
            #expect(between)   // it went through the sizes between
            #expect(held)
        }
    }
}

/// A card's words (`mark` stands for them) over a part that comes and goes animated, as what filled the context does.
private struct WordsOverAPart: View {
    struct Mark: NSViewRepresentable {
        let view: NSView
        func makeNSView(context: Context) -> NSView { view }
        func updateNSView(_ view: NSView, context: Context) {}
    }
    let tall: Tall, mark: NSView
    var body: some View {
        VStack(spacing: 0) {
            Mark(view: mark).frame(width: 200, height: 150)
            if tall.height > 150 { Color.clear.frame(width: 200, height: tall.height - 150).transition(.opacity) }
        }
    }
}

extension OneAtATime {
    /// The words stay where they are while a part comes in under them or goes: they jumped to the middle of the card's
    /// new size and slid back up.
    @Test(arguments: [(CGFloat(150), CGFloat(450)), (450, 150)])
    func aCardsWordsStayWhileAPartComesAndGoes(_ from: CGFloat, _ to: CGFloat) async throws {
        Motion.pinned = false
        defer { Motion.pinned = nil }
        let tall = Tall(from), mark = NSView()
        let shown = Popover.host(WordsOverAPart(tall: tall, mark: mark))
        try await cardBeside(shown, y: 500) {
            let window = try #require(shown.view.window)
            let top = { window.convertToScreen(mark.convert(mark.bounds, to: nil)).maxY }
            try await waitFor { top() == window.frame.maxY }
            let stood = top()
            var strayed: CGFloat = 0, frames = 0
            withAnimation(.easeOut(duration: Motion.appear)) { tall.height = to }
            try await waitFor {
                strayed = max(strayed, abs(top() - stood))
                frames += 1
                return window.frame.height == to
            }
            #expect(frames > 2)   // it was watched on the way
            #expect(strayed < 1)
        }
    }
}

/// A card that grows past the bottom of the screen goes up, as one opened at that size would.
@MainActor @Test(arguments: CardContent.allCases)
func aCardThatGrowsStaysOnTheScreen(_ content: CardContent) async throws {
    let (shown, resize) = content.resizable(height: 150)
    try await cardBeside(shown, y: 10) {
        let window = try #require(shown.view.window)
        resize(300)
        try await waitFor { window.frame.height == 300 }
        let visible = try #require(window.screen?.visibleFrame)
        #expect(visible.contains(window.frame), "\(window.frame) off \(visible)")
    }
}
