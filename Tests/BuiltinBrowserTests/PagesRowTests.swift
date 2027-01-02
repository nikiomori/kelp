import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

// Beside a web page the tabs over the chats are chats and files, and a row under them has the pages of the chat in
// front.

private let first = TabURI.session("s1"), second = TabURI.session("s2")
private let ones = TabURI.agentPage("about:blank#one", session: "s1")
private let newer = TabURI.agentPage("about:blank#newer", session: "s1")
private let twos = TabURI.agentPage("about:blank#two", session: "s2")

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PagesUnderAChat {
        private func file(_ name: String) throws -> String {
            let path = NSTemporaryDirectory() + "pages-\(name).txt"
            try name.write(toFile: path, atomically: true, encoding: .utf8)
            return TabURI.file(path)
        }

        /// A file is no chat, so there is no row under it. With the chats alone, the pages are tabs in a pane.
        @Test func eachChatListsItsOwn() async throws {
            let rig = try ChatPagesRig(), plan = try file("plan")
            defer { rig.end() }
            #expect(rig.strip == [first, second] && rig.pane?.pages.isHidden == true)
            for page in [ones, twos, newer] { try rig.shows(page) }
            #expect(rig.strip == [first, second] && rig.pages == [ones, newer])
            rig.bench.open(second)
            #expect(rig.strip == [first, second] && rig.pages == [twos])
            rig.bench.open(plan)
            #expect(rig.strip == [first, second, plan] && rig.pages.isEmpty)
            rig.bench.closeTab(uri: plan)
            rig.halves.see(.chats)
            rig.bench.open(ones)
            #expect(try await waitFor { Set(rig.strip) == [ones, twos, newer] && rig.pages.isEmpty })
        }

        /// The keys that go from tab to tab stay among the chats, and ⌘2 is the second of them.
        @Test func theTabKeysPassThePagesBy() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            for page in [ones, twos] { try rig.shows(page) }
            let gid = try #require(rig.area.layout.focusedGroup?.id)
            rig.area.layout.groups[gid]?.tabs.swapAt(1, 2)   // a page between the chats, as one opened earlier is
            #expect(rig.area.layout.groups[gid]?.tabs.map(\.uri) == [first, ones, second, twos])
            rig.area.cycleTab(1)
            #expect(rig.chats == [second])
            rig.area.cycleTab(1)
            #expect(rig.chats == [first])
            rig.area.selectTab(index: 1)
            #expect(rig.chats == [second] && rig.beside == rig.own)
        }

        /// A tab is dropped between those in sight, whatever pages are among them, and a page of the row under them has
        /// no place there.
        @Test func aTabIsDroppedBetweenTheTabsInSight() throws {
            let rig = try ChatPagesRig(), plan = try file("dropped")
            defer { rig.end() }
            for page in [ones, newer] { try rig.shows(page) }
            rig.bench.open(plan)
            rig.bench.open(first)
            let gid = try #require(rig.area.layout.focusedGroup?.id), strip = try #require(rig.pane?.strip)
            let tabs = rig.area.layout.groups[gid]?.tabs ?? [], isPage = rig.bench.isPage
            rig.area.layout.groups[gid]?.tabs = tabs.filter { isPage($0.uri) } + tabs.filter { !isPage($0.uri) }
            #expect(rig.strip == [first, second, plan] && rig.pages.count == 2)
            strip.onDropTab?(try rig.tab(plan).id, 1)
            #expect(rig.strip == [first, plan, second])
            strip.onDropTab?(try rig.tab(first).id, 3)
            #expect(rig.strip == [plan, second, first])
            strip.onDropTab?(try rig.tab(ones).id, 1)
            #expect(rig.strip == [plan, second, first] && rig.chats == [first] && rig.pages.count == 2)
        }

        /// Close Other Tabs takes the pages of the chats it closes along. On a page it takes the others of its row.
        @Test func aClosedChatTakesItsPagesAlong() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            for page in [ones, twos, newer] { try rig.shows(page) }
            func others(_ uri: String, toRight: Bool = false) throws -> Set<String> {
                Set(rig.area.tabs(beside: try rig.tab(uri).id, toRight: toRight).map(\.uri))
            }
            #expect(try others(second) == [first, ones, newer])
            #expect(try others(first, toRight: true) == [second, twos])
            #expect(try others(ones) == [newer] && others(newer, toRight: true).isEmpty)
        }

        /// A page chosen in the list stays when the chats go out of sight at once, before its chat was seen.
        @Test func onlyThePageIsTheOneChosen() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            for page in [ones, twos] { try rig.opens(page) }
            try rig.press(ones)
            #expect(try await waitFor { rig.bench.lastSession == "s1" })
            rig.bench.showPage(try rig.tab(twos).id, workspace: "a")
            rig.halves.see(.web)
            for _ in 0..<20 { await Task.yield() }   // what follows the focus runs
            #expect(rig.beside == twos)
        }

        /// What the user clicks in a chat comes in front of it. A chat started meanwhile waits in the row of tabs, and
        /// has a pane of its own once the page is gone.
        @Test func whatComesBesideAPage() throws {
            let rig = try ChatPagesRig(), plan = try file("clicked"), new = TabURI.session("s4")
            defer { rig.end() }
            _ = rig.bench.openBeside(plan, in: "a")
            #expect(rig.chats == [plan])
            rig.bench.open(first)
            rig.halves.app.sessions.append(
                Session(id: "s4", worktreeId: "a", cwd: "/tmp", command: "claude", agent: "claude"))
            rig.area.reconcile()
            #expect(rig.chats == [first] && rig.strip.contains(new))
            rig.halves.see(.chats)
            #expect(rig.chats == [first, new, second, plan])
        }

        /// Panes the user made keep their pages among their tabs. One chosen there shows beside them all the same.
        @Test func panesMadeByHandHaveThePagesAsTabs() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.area.arrangedByHand()
            try rig.shows(ones)
            #expect(rig.strip == [first, second, ones] && rig.pages.isEmpty && rig.beside == rig.own)
            try rig.press(ones)
            #expect(rig.chats == [first] && rig.beside == ones)
        }

        /// The row over the page is the page's own toolbar, which is back over it in its pane.
        @Test func theRowOverThePageIsItsToolbar() async throws {
            let rig = try ChatPagesRig(), address = "https://shop.invalid/cart"
            let page = TabURI.agentPage(address, session: "s1")
            defer { rig.end() }
            try rig.shows(page)
            try rig.press(page)
            let web = try #require(rig.place.guest), slot = web.toolbar.slot
            #expect(try await waitFor { web.address.isPlain && web.address.stringValue.hasPrefix("shop.invalid") })
            rig.halves.lay()
            #expect(slot.frame.height == 0 && !web.address.isDescendant(of: slot))
            #expect(web.address.isDescendant(of: rig.place.half) && web.address.frame.width > 0)

            rig.halves.see(.chats)
            #expect(try await waitFor { web.address.isDescendant(of: slot) && slot.window != nil })
            rig.halves.lay()
            #expect(slot.frame.height > 0 && !web.address.isPlain)
            #expect(web.address.stringValue == address)
        }

        /// The strip that says an agent has the page: its two lines have one place, one under the other. Left open,
        /// they drifted apart to its edges now and then.
        @Test func theStripsLinesHaveOnePlace() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            try rig.opens(ones)
            try rig.press(ones)
            let lines = try #require(rig.place.guest?.agentLabel.superview)
            #expect(!lines.hasAmbiguousLayout && lines.frame.height == lines.fittingSize.height)
        }

        /// In the list the solid line is where the keys are: under the page, or under its chat. The other's is dotted.
        @Test func theListsLineIsWhereTheKeysAre() async throws {
            let rig = try ChatPagesRig(), list = rig.halves.main.sidebar
            defer { rig.end() }
            rig.halves.main.open(rig.halves.main.left)   // by hand: it would leave the page its room, its rows undrawn
            #expect(try await waitFor { !list.outline.visibleRect.isEmpty })
            try rig.opens(ones)
            let id = try rig.tab(ones).id
            func isSolid(_ key: String) -> Bool? {
                let row = (list.node(key) as SidebarController.Node?).map(list.outline.row(forItem:)) ?? -1
                let cell =
                    row < 0 ? nil : list.outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarCell
                guard let line = cell?.underline, !line.isHidden else { return nil }
                return line.lineDashPattern == nil
            }
            #expect(try await waitFor { (list.node("b:a") as SidebarController.Node?) != nil })
            list.outline.expandItem(list.node("b:a") as SidebarController.Node?)
            #expect(try await waitFor { isSolid("a:s1") == true && isSolid("t:a|" + id) == nil })
            try rig.press(ones)
            #expect(try await waitFor { isSolid("a:s1") == false && isSolid("t:a|" + id) == true })
            // Only the keys move now, as when the chat is clicked, and then the page.
            for there in [false, true] {
                rig.bench.webHasKeys = there
                #expect(try await waitFor { isSolid("a:s1") == !there && isSolid("t:a|" + id) == there })
            }
        }
    }
}
