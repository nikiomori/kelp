import AppKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A link that wants a new tab, on one of several pages shown together, opens in that page's place, and Back brings the
// page back there.

/// Tabs w, a to d and z, with a beside b, and c beside d at the top of the list, pinned.
private func list() -> PlaceTabs {
    var tabs = PlaceTabs()
    tabs.pages = "wabz".map { .init(id: .init($0), address: "https://\($0).example/", seen: .now) }
    tabs.pages += "cd".map {
        .init(id: .init($0), address: "https://\($0).example/", pinnedAt: "https://\($0).example/")
    }
    tabs.splits = [.init(left: "a", right: "b", share: 0.7), .init(left: "c", right: "d")]
    tabs.front = "a"
    tabs.tidy()
    return tabs
}
/// Opens a link of `id`, named, in front and in its place.
private func link(_ tabs: inout PlaceTabs, from id: String) -> String {
    let new = tabs.open("https://new.example/", from: id)
    tabs.swap(id, for: new)
    return new
}

/// The new tab has the place and the room of its page, which stands next to them in the list. It is back once the new
/// one closes, also after a second link.
@Test func aLinksTabStandsInForItsPage() {
    var tabs = list()
    let was = tabs.split("a"), one = link(&tabs, from: "a")
    #expect(tabs.unit("b") == [one, "b"] && tabs.front == one && tabs.unit("a") == ["a"])
    #expect(tabs.split(one)?.columns.map(\.part) == was?.columns.map(\.part))
    #expect(tabs.pages.filter(\.loose).map(\.id).firstIndex(of: "a").map { [1, 3].contains($0) } == true)
    let two = link(&tabs, from: one)
    #expect(tabs.unit("b") == [two, "b"] && tabs.waiting(for: two) == one)
    tabs.close(two)
    #expect(tabs.unit("b") == [one, "b"] && tabs.front == one && tabs.waiting(for: one) == "a")
    tabs.close(one)
    #expect(tabs.split("a") == was && tabs.front == "a")
}

/// Its page doesn't come back once it is somewhere else, or once the new one was taken from its place. Kept tabs aren't
/// taken apart by a link: its tab stands alone.
@Test func aPageComesBackOnlyToItsPlace() {
    var closed = list(), moved = list(), out = list(), kept = list()
    let one = link(&closed, from: "a")
    closed.close("a")
    closed.close(one)
    #expect(closed.unit("b") == ["b"] && closed.front == "b")

    let two = link(&moved, from: "a")
    moved.split("z", with: "a")
    moved.close(two)
    #expect(moved.unit("b") == ["b"] && moved.unit("z") == ["z", "a"])

    let three = link(&out, from: "a")
    out.unsplit(three)
    out.split("z", with: three)
    out.close(three)
    #expect(out.unit("z") == ["z"] && out.unit("b") == ["b"])

    kept.front = "c"
    let four = link(&kept, from: "c")
    #expect(kept.unit("c") == ["c", "d"] && kept.unit(four) == [four])
    kept.close(four)
    #expect(kept.front == "c")
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct LinksInPlace {
        typealias Rig = ManyPages.Rig

        /// Nothing else moves, and the page is as it was: its Back brings it back, and so does closing the new one.
        @Test(arguments: ["back", "close"]) func aLinkKeepsTheOtherPages(by way: String) async throws {
            let many = try Rig("a b c"), place = many.place, page = try #require(place.live["b"])
            defer { many.end() }
            place.come("b")
            many.rig.lay()
            let wall = many.rig.wall, b = many.page("b")
            #expect(many.words == "a b (c)" && !page.back.isEnabled)
            let tab = try #require(place.open("about:blank#next", from: page)), new = try #require(place.id(of: tab))
            many.rig.lay()
            #expect(many.words == "a \(new) (c)" && many.page(new) == b && many.rig.wall == wall)
            #expect(place.live["b"] === page && tab.back.isEnabled)
            if way == "back" { place.run("view.previousPane") } else { place.run("editor.closeTab") }
            #expect(try await waitFor { place.tabs[new] == nil })
            many.rig.lay()
            #expect(many.words == "a b (c)" && place.tabs.front == "b" && place.live["b"] === page)
            #expect(many.page("b") == b && !page.back.isEnabled)
        }

        /// From a page alone in the window the new one is alone too, and so is the page when it's back.
        @Test(arguments: ["a b", "a"]) func aLinkOfAPageAloneStaysAlone(_ words: String) async throws {
            let many = try Rig(words), place = many.place, bench = many.rig.bench
            defer { many.end() }
            let page = try #require(place.live["a"])
            place.toggleZoom(page)
            let new = try #require(place.open("about:blank#next", from: page).flatMap(place.id))
            #expect(many.words == new && bench.isZoomed)
            place.run("view.previousPane")
            #expect(try await waitFor { place.tabs[new] == nil })
            #expect(many.words == "a" && bench.isZoomed)
            place.run("view.maximizePane")
            many.rig.lay()
            #expect(many.words == words && !bench.isZoomed)
        }

        /// A link to a window that its page opened before (`target=help`) shows that tab again.
        @Test(.timeLimit(minutes: 1)) func aLinkToAnOpenWindowShowsIt() async throws {
            let (server, address) = try await serving {
                http(
                    $0.contains("GET /help")
                        ? "<title>Help</title>" : "<title>Shop</title><a id=a href=/help target=help>Help</a>")
            }
            let rig = try AskRig(), tab = rig.tab, place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
            let shop = try #require(place.tabs.front)
            func click() async throws { _ = try await tab.web.evaluateJavaScript("a.click(); 0") }
            try await click()
            #expect(try await waitFor { place.tabs.front != shop && place.frontPage?.page.title == "Help" })
            let help = place.tabs.front
            place.tabs.front = shop
            #expect(place.frontPage === tab)
            try await click()
            #expect(try await waitFor { place.tabs.front == help })
            #expect(place.tabs.pages.count == 2)

            // A site that sends the window on later, and an agent's click, leave the user where they are.
            let page = try #require(help.flatMap { place.live[$0] }), frame = try #require(await tab.frameNow())
            for (isRedirect, isAgents) in [(true, false), (false, true), (false, false)] {
                place.tabs.front = shop
                tab.watch().drivenAt = isAgents ? Date() : .distantPast
                place.comesToFront(page, for: WindowLink(frame, isRedirect: isRedirect))
                #expect(place.tabs.front == (isRedirect || isAgents ? shop : help))
            }
        }

        /// A link looked at over a page and then opened as a tab stands in for that page as well. One opened beside
        /// has no way back: its page is there.
        @Test func aLookedAtPageStandsInToo() throws {
            let many = try Rig("a b"), place = many.place
            defer { many.end() }
            place.look(at: "about:blank#look")
            place.glance(goes: .tab)
            let new = try #require(place.tabs.front)
            #expect(place.tabs.unit("b") == [new, "b"] && place.live[new]?.back.isEnabled == true)
            place.look(at: "about:blank#more")
            place.glance(goes: .split)
            let beside = try #require(place.tabs.front)
            #expect(place.tabs.unit("b") == [new, beside, "b"] && place.live[beside]?.back.isEnabled == false)
        }
    }
}

/// A link in `frame` that leads to a window which is open.
private final class WindowLink: WKNavigationAction {
    private let frame: WKFrameInfo, goesOn: Bool
    init(_ frame: WKFrameInfo, isRedirect: Bool) {
        (self.frame, goesOn) = (frame, isRedirect)
        super.init()
    }
    override func value(forKey key: String) -> Any? {
        switch key {
        case "sourceFrame": frame
        case "_isRedirect": goesOn
        default: super.value(forKey: key)
        }
    }
}
