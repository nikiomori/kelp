import AppKit
import SwiftUI
import TestSupport
import Testing

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit

// What a page asks for as it is scrolled, and where it stays.

extension OneAtATime {
    /// A swipe asks at its start for all it will come by, which a slow move doesn't. On its way to a message the page
    /// asks for nothing until it has rested there, and in a tab that isn't shown not at all. A closed one doesn't live
    /// on in what waits for the page to rest.
    @Test func aSwipeAsksForAllItComesBy() async throws {
        let rows = Rows(), handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(rows, handle)
        let page = scroll.contentView
        func move(to place: CGFloat) {
            page.scroll(to: NSPoint(x: 0, y: place))
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        }
        move(to: 1500)
        #expect(rows.asked.isEmpty)
        // One move right after another, though not each time on a busy Mac.
        for turn in 1...20 where rows.asked.isEmpty { move(to: 1500 - CGFloat(turn) * 40) }
        #expect(rows.asked.first.map { $0 > 0 } == true && page.bounds.minY > 2 * page.bounds.height)
        // The way of a jump isn't the swipe's that comes right after it, and End jumps by hand.
        rows.asked = []
        page.scroll(to: NSPoint(x: 0, y: 4500))
        move(to: 4495)
        #expect(rows.asked.isEmpty)
        move(to: 500)
        #expect(rows.asked.allSatisfy { $0 < 2 })

        var asked: Int?
        rows.asked = []
        handle.goes { asked = rows.asked.count }
        page.scroll(to: NSPoint(x: 0, y: 500))
        #expect(try await waitFor(5) { !rows.asked.isEmpty })
        #expect(asked == 0)

        var chat: Rows? = Rows()
        weak let kept = chat
        handle.goes { [chat] in _ = chat }
        chat = nil
        #expect(kept != nil)
        window.contentView = nil   // another tab is shown, or this one is closed
        #expect(kept == nil)
        rows.asked = []
        let hidden = ContinuousClock.now
        #expect(try await waitFor(5) { hidden.duration(to: .now) > .seconds(1) })
        #expect(rows.asked.isEmpty)
    }

    /// A page that is laid out anew, which can take two steps, shows all there was before: it isn't at its end for that.
    @Test func aPageInChangeIsNotAtItsEnd() throws {
        let handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(Rows(), handle), page = scroll.contentView
        page.scroll(to: NSPoint(x: 0, y: page.documentRect.maxY - page.bounds.height))
        #expect(handle.isAtEnd)
        handle.stays()
        #expect(!handle.isAtEnd)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(handle.isAtEnd)
    }

    /// A page 6000 high in a window nobody sees, drawn.
    private func pageOfRows(_ rows: Rows, _ handle: ChatScroll.Handle) throws -> (NSWindow, NSScrollView) {
        let window = NSWindow(
            contentRect: .init(x: 0, y: 0, width: 300, height: 200), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: RowsView(rows: rows, handle: handle))
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return (window, try #require(view.allSubviews(of: NSScrollView.self).first))
    }

    /// A text at the page's top stays there as the chat changes over it, also one that had no height yet.
    @Test(arguments: [CGFloat(0), 20]) func theTextAtTheTopStays(height: CGFloat) throws {
        let handle = ChatScroll.Handle(), (window, scroll) = try pageOfRows(Rows(), handle), page = scroll.contentView
        let inside = try #require(scroll.allSubviews(of: ChatScroll.Inside.self).first),
            text = NSTextField(labelWithString: "Line")
        text.frame = NSRect(x: 0, y: 1500, width: 100, height: height)
        inside.superview?.superview?.addSubview(text)
        page.scroll(to: NSPoint(x: 0, y: 1500))
        handle.stays()
        text.frame = NSRect(x: 0, y: 1700, width: 100, height: 20)
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(page.bounds.minY == 1700)
    }
}

/// What was asked for, in parts of what is drawn.
@MainActor private final class Rows { var asked: [CGFloat] = [] }

private struct RowsView: View {
    let rows: Rows, handle: ChatScroll.Handle

    var body: some View {
        ScrollView {
            Color.clear.frame(width: 100, height: 6000)
                .background { ChatScroll(handle: handle, away: true) { rows.asked.append($1) } }
        }
    }
}
