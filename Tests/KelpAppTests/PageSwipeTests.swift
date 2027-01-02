import AppKit
import Core
import DesignKit
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// Two fingers to the left over a chat that has the window to itself: the way back to the page.

private let first = TabURI.session("s1")

extension OneAtATime {
    @MainActor @Suite(.serialized) struct BackToThePage {
        /// The first chat alone in the window, with a page of the user's own out of sight.
        @MainActor private struct Rig {
            let chats: ChatPagesRig, taps = Taps()
            var bench: Workbench { chats.bench }
            var swipe: PageSwipe { chats.halves.main.pageSwipe }
            var sign: PullSign { swipe.sign }

            init(_ sight: Sight = .chats, address: String = "https://tides.example/") async throws {
                let chats = try ChatPagesRig()
                self.chats = chats
                chats.halves.see(.chats)   // first: out of sight the page doesn't load
                chats.place.tabs.pages = [PlaceTabs.Page(id: "own", address: address, title: "Tides")]
                chats.place.tabs.front = "own"
                chats.bench.focus(session: "s1")
                #expect(try await waitFor { chats.bench.lastSession == "s1" })
                chats.halves.see(sight)
                chats.halves.lay()
                swipe.sign.haptics = taps
            }
            var spot: NSPoint { chats.pane.map { $0.container.convert($0.container.bounds, to: nil).spot } ?? .zero }
            /// Whether each move was kept from the chat.
            @discardableResult func move(
                _ steps: [(NSEvent.Phase, Int32)], up: Int32 = 0, coasts: Bool = false, at place: NSPoint? = nil
            ) throws -> [Bool] {
                try steps.map { swipe.holds(try wheel($0, $1, up: up, coasts: coasts), at: place ?? spot) }
            }
        }

        /// Far enough, letting go shows the page; sooner, or pulled back, nothing happened. The trackpad clicks once.
        @Test(
            arguments: [
                ([(.began, -20), (.changed, -200)], false, 0), ([(.began, -20), (.changed, -310)], true, 1),
                ([(.began, -20), (.changed, -310), (.changed, 200)], false, 1),
                ([(.mayBegin, 0), (.began, -20), (.changed, -310), (.changed, 200), (.changed, -200)], true, 1)
            ] as [([(NSEvent.Phase, Int32)], Bool, Int)])
        func pulledFarEnoughItShowsThePage(steps: [(NSEvent.Phase, Int32)], goes: Bool, taps: Int) async throws {
            let rig = try await Rig()
            defer { rig.chats.end() }
            #expect(rig.sign.isHidden)
            #expect(try rig.move(steps).allSatisfy(\.self))   // the chat hears none of it
            #expect(!rig.sign.isHidden && rig.sign.isReady == goes && rig.taps.count == taps)
            // It stands in from the chat's right edge.
            let body = rig.sign.convert(rig.sign.body, to: nil), wall = rig.chats.halves.wall - Card.gap
            #expect(body.maxX < wall && body.maxX > wall - 80)
            #expect(try rig.move([(.ended, 0)]) == [true])
            #expect(rig.bench.sight == (goes ? .web : .chats) && rig.sign.isHidden && rig.swipe.travel == nil)
            #expect(rig.chats.place.tabs.front == "own")
            #expect(try rig.move([(.changed, -310)]) == [false])
        }

        /// Only two fingers set off to the left pull it, over a chat alone in the window.
        @Test func otherMovesAreTheChats() async throws {
            let rig = try await Rig()
            defer { rig.chats.end() }
            for (first, up) in [(20, 0), (-20, 40), (0, 0)] as [(Int32, Int32)] {
                #expect(try rig.move([(.began, first), (.changed, -400), (.ended, 0)], up: up) == [false, false, false])
            }
            #expect(try rig.move([(.began, -20), (.changed, -400)], coasts: true) == [false, false])
            let strip = try #require(rig.chats.pane?.strip)
            for view in [strip, rig.chats.halves.main.sidebar.view] {   // the tabs, and the chats' list
                #expect(try rig.move([(.began, -20)], at: view.convert(view.bounds, to: nil).spot) == [false])
            }
            rig.chats.halves.see(.both)
            #expect(try rig.move([(.mayBegin, 0), (.began, -20)]) == [false, false])
            #expect(rig.sign.isHidden)
        }

        /// It names the page that comes: the user's own tab, or that of the chat in use. A new tab is no page yet.
        @Test func itNamesThePageThatComes() async throws {
            let blank = try await Rig(address: PlaceTabs.blank)
            #expect(blank.bench.pageToCome == nil)
            #expect(try blank.move([(.mayBegin, 0), (.began, -20)]) == [false, false])
            blank.chats.end()

            let rig = try await Rig()
            defer { rig.chats.end() }
            #expect(rig.bench.pageToCome?.name == "Tides")
            let uri = TabURI.agentPage("about:blank#one", session: "s1"), tab = try rig.chats.opens(uri)
            #expect(rig.bench.pageToCome?.name == "Tides")   // its page doesn't come by itself
            rig.bench.show(page: tab, in: "a", keys: true)
            #expect(rig.chats.beside == uri)
            rig.chats.halves.see(.chats)
            #expect(rig.bench.pageToCome?.name != "Tides")
            try rig.move([(.began, -20), (.changed, -400), (.ended, 0)])
            #expect(rig.bench.sight == .web && rig.chats.beside == uri)
        }

        /// Wide code and a wide table in the chat keep their own sideways scroll. Beside them the swipe is there.
        @Test func wideCodeKeepsItsScroll() async throws {
            let rig = try await Rig()
            defer { rig.chats.end() }
            let area = rig.chats.area, tab = try rig.chats.tab(first)
            let pane = try #require((area.content(tab) as? SessionTab)?.pane)
            pane.showChat(true)
            let wide = String(repeating: "let tide = 1; ", count: 60)
            let cells = String(repeating: "| a long name of a column ", count: 24) + "|"
            let table = [cells, String(repeating: "|---", count: 24) + "|", cells].joined(separator: "\n")
            typealias Turn = SessionConversation.Turn
            pane.chat?.model.show(
                .init(
                    turns: [
                        Turn(id: "1", role: .user, text: "Show it"),
                        Turn(id: "2", role: .agent, text: "Here:\n\n```swift\n\(wide)\n```\n\n\(table)")
                    ], more: false, known: true))
            /// Those in the chat's own scroll view, from the top.
            func wides(in view: NSView) -> [NSScrollView] {
                let own = (view as? NSScrollView).flatMap { scroll in
                    (scroll.documentView?.frame.width ?? 0) > scroll.contentView.bounds.width + 1 ? scroll : nil
                }
                return (own.map { [$0] } ?? []) + view.subviews.flatMap(wides)
            }
            #expect(
                try await waitFor(20) {
                    rig.chats.halves.lay()
                    return wides(in: pane).count == 2
                })
            let places = wides(in: pane).map { $0.convert($0.bounds, to: nil) }
            for place in places {
                #expect(try rig.move([(.mayBegin, 0), (.began, -20)], at: place.spot) == [false, false])
            }
            let under = NSPoint(x: rig.spot.x, y: (places.map(\.minY).min() ?? 0) - 40)
            #expect(try rig.move([(.mayBegin, 0), (.began, -20), (.ended, 0)], at: under) == [true, true, true])

            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 120, height: 40))   // a page in the chat
            pane.addSubview(web)
            #expect(
                try rig.move([(.mayBegin, 0), (.began, -20)], at: web.convert(web.bounds, to: nil).spot) == [
                    false, false
                ])
            #expect(try rig.move([(.mayBegin, 0), (.began, -20), (.ended, 0)], at: under) == [true, true, true])
        }
    }
}
