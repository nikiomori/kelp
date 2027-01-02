import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// A tab of the user's given to a chat, by a drag from the list or from its menu.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct GivenTabs {
        /// Over the page a dragged tab would stand beside another. Over the chats it is a gift, which they light up for,
        /// and the page in front is the one from before.
        @Test func aTabDraggedToTheChatsIsAGift() async throws {
            let rig = try ChatPagesRig(), place = rig.place, begin = Workbench.begin
            var drags = 0
            defer {
                Workbench.begin = begin
                rig.end()
            }
            Workbench.begin = { _, _, _, _ in drags += 1 }
            rig.bench.inspectorPanel = BrowserPlace.panel
            let other = place.tabs.open("http://127.0.0.1:9/tides"), side = place.side
            place.come(other)
            rig.bench.showPanel(BrowserPlace.panel)   // over the page
            #expect(try await waitFor { side.tabs[other]?.window != nil })
            rig.halves.lay()
            let row = try #require(side.tabs[other]), hand = rig.halves.hand
            let half = place.half.convert(place.half.bounds, to: nil)
            func move(_ x: CGFloat) {
                row.mouseDragged(with: hand.event(.leftMouseDragged, NSPoint(x: x, y: half.midY)))
            }

            row.mouseDown(with: hand.event(.leftMouseDown, row.spot()))
            move(half.midX)
            #expect(side.lift != nil && drags == 0 && place.tabs.front == rig.own)
            move(half.minX - 40)
            #expect(drags == 1 && side.lift == nil && rig.bench.gift is PageGift)
            #expect(rig.bench.takers == ["s1", "s2"] && place.tabs.front == other)

            // The system's drag took the mouse-up. The next press is a click again.
            row.mouseDown(with: hand.event(.leftMouseDown, row.spot()))
            row.mouseUp(with: hand.event(.leftMouseUp, row.spot()))
            #expect(side.lift == nil && drags == 1)
        }

        @Test func whoTakesATab() throws {
            let rig = try ChatPagesRig(), app = rig.halves.delegate.app
            defer { rig.end() }
            let gift = PageGift(rig.place, rig.own), at = try #require(app.sessions.firstIndex { $0.id == "s1" })
            #expect(gift.goes(to: "s1") && !gift.goes(to: "gone"))
            app.sessions[at].status = .waiting
            #expect(!gift.goes(to: "s1") && gift.goes(to: "s2"))
        }

        /// Add to Chat brings the tab in front and asks what about it, as ⌘J does. An empty tab has nothing to add.
        @Test func aTabIsAddedToAChat() throws {
            let rig = try ChatPagesRig(), place = rig.place
            defer { rig.end() }
            func add(_ id: String) -> NSMenuItem? { place.side.menu(for: id)?.item(withTitle: "Add to Chat…") }
            #expect(add(rig.own)?.isEnabled == false)
            let page = place.tabs.open("http://127.0.0.1:9/tides", inFront: false)
            let menu = try #require(place.side.menu(for: page))
            menu.performActionForItem(at: menu.indexOfItem(withTitle: "Add to Chat…"))
            #expect(place.tabs.front == page && place.asking?.isShown == true)
            place.asking?.close()
        }

        /// The file says whose words are in it, and only this user can read it.
        @Test(.timeLimit(minutes: 1)) func thePagesTextIsInAFile() async throws {
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            // A chat's project has a folder of its own, which its agents alone may read unasked.
            let texts = try #require(AskChoices.Target.new("r1", title: "").texts(rig.app))
            #expect(texts == GivenPages.toChats("r1") && texts != GivenPages.toChats("r2"))
            #expect(await rig.tab.savedText(from: "", in: texts) == nil)
            rig.tab.web.loadHTMLString("<p>High tide at six</p>", baseURL: URL(string: "https://tides.example/"))
            #expect(try await waitFor(20) { rig.tab.page.url?.host == "tides.example" && !rig.tab.web.isLoading })
            let file = try #require(await rig.tab.savedText(from: "https://tides.example/", in: texts))
            let text = try String(contentsOfFile: file, encoding: .utf8)
            #expect(text.hasPrefix("The text of https://tides.example/") && text.hasSuffix("High tide at six"))
            #expect(text.contains(BrowserTab.sitesWords))
            let mode = try FileManager.default.attributesOfItem(atPath: file)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            try FileManager.default.removeItem(atPath: file)
        }
    }
}

@Test func aGivenPageIsNamedByItsAddress() {
    #expect(BrowserPlace.gift("https://a.example/", file: nil) == "About the page https://a.example/: ")
    #expect(
        BrowserPlace.gift("https://a.example/", file: "/tmp/a.txt")
            == "About the page https://a.example/ (its text is in /tmp/a.txt): ")
}
