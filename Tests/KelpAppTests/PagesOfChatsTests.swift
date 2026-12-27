import AppKit
import Core
import TestSupport
import Testing
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

// Each chat keeps the pages it opened, as tabs beside it. One of them shows in the pages' half once it's chosen, and
// that half goes along with the chats from then on. The user's own tabs are in a list of their own.

private let first = TabURI.session("s1"), second = TabURI.session("s2")
private let ones = TabURI.agentPage("about:blank#one", session: "s1")
private let twos = TabURI.agentPage("about:blank#two", session: "s2")

/// Two chats beside one of the user's own tabs, the first chat in use.
@MainActor struct ChatPagesRig {
    let halves: HalvesRig, area: EditorArea, place: BrowserPlace, own: String
    var bench: Workbench { halves.bench }

    init() throws {
        halves = try HalvesRig()
        area = try #require(halves.main.editors.current)
        area.open(first)
        halves.see(.both)
        place = try #require(halves.bench.place as? BrowserPlace)
        place.restore()
        own = try #require(place.tabs.front)
    }
    func end() {
        halves.see(.chats)
        halves.end()
    }
    /// What the panes on screen show, in reading order.
    var chats: [String] {
        (area.layout.root?.sessions ?? []).filter { area.groupViews[$0]?.window != nil }
            .compactMap { area.layout.groups[$0]?.selectedTab?.uri }
    }
    /// What stands in the pages' half: a chat's page by its address, or the user's own tab.
    var beside: String? {
        let shown = place.pages.pages.first
        guard shown?.view.isDescendant(of: place.half) == true else { return nil }
        return shown === place.guest ? shown?.uri : shown.flatMap(place.id(of:))
    }
    func tab(_ uri: String) throws -> TabRef { try #require(area.layout.tab(uri: uri)) }
    /// A page an agent opens to work in.
    @discardableResult func opens(_ uri: String) throws -> TabRef {
        try #require(bench.openPage(uri, for: TabURI.agentPageSession(uri), in: "a"))
    }
    /// A page an agent opened in a pane for the user (`kelp open`).
    @discardableResult func shows(_ uri: String) throws -> TabRef {
        try #require(area.showAside(uri, split: .right))
    }
    func button(_ uri: String) throws -> TabButton {
        let tab = try tab(uri), gid = try #require(area.layout.group(of: tab.id))
        return try #require(area.groupViews[gid]?.strips.flatMap(\.buttons).first { $0.item?.id == tab.id })
    }
    /// The pane the user is in, as it is on screen.
    var pane: GroupView? { area.layout.focusedGroup.flatMap { area.groupViews[$0.id] } }
    private func uris(_ strip: TabStrip?) -> [String] {
        (strip?.buttons ?? []).compactMap { button in
            area.layout.allTabs.first { $0.id == button.item?.id }?.uri
        }
    }
    /// The tabs over the chat in use, and its pages in the row under them.
    var strip: [String] { uris(pane?.strip) }
    var pages: [String] { pane?.pages.isHidden == true ? [] : uris(pane?.pages.strip) }
    /// The user presses a tab over the chats, or the small picture of a chat's page.
    func press(_ uri: String) throws {
        halves.lay()
        let tab = try tab(uri)
        guard !area.layout.isSmall(tab.id) || pages.contains(uri) else {
            bench.showSmallPage(tab.id, workspace: "a")
            return halves.lay()
        }
        let button = try button(uri),
            at = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        button.mouseDown(with: halves.hand.event(.leftMouseDown, at))
        button.mouseUp(with: halves.hand.event(.leftMouseUp, at))
        halves.lay()
    }
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PagesOfChats {
        /// It waits as a tab until the user presses it. Then it stands beside the chat, with the keys, and a line under
        /// its tab says so.
        @Test func aChatsPageShowsBesideItOnceItIsChosen() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            try rig.shows(ones)
            #expect(rig.chats == [first] && rig.beside == rig.own && !rig.bench.webHasKeys)
            #expect(try rig.button(ones).item?.line == TabButton.Line.none)

            try rig.press(ones)
            #expect(rig.chats == [first] && rig.beside == ones && rig.bench.webHasKeys)
            #expect(try await waitFor { try rig.button(ones).item?.line == .solid })
            #expect(try rig.button(ones).accessibilityValue() as? Bool == true)
            let id = try rig.tab(ones).id, list = rig.halves.main.sidebar
            #expect(try await waitFor { list.onScreen == [id] })
            rig.bench.showChats()
            #expect(try await waitFor { try rig.button(ones).item?.line == .dotted })
            #expect(rig.beside == ones)
        }

        /// A chat brings the page seen last with it, one without a page leaves the user's own tab there, and a page of
        /// another chat brings that chat.
        @Test func thePageGoesAlongWithTheChat() async throws {
            let rig = try ChatPagesRig(), newer = TabURI.agentPage("about:blank#newer", session: "s1")
            defer { rig.end() }
            for page in [ones, newer] { try rig.opens(page) }
            try rig.press(ones)
            rig.bench.open(second)
            #expect(try await waitFor { rig.beside == rig.own })
            try rig.opens(twos)
            #expect(rig.beside == rig.own)
            rig.bench.open(first)
            #expect(try await waitFor { rig.beside == ones })
            rig.bench.open(second)
            #expect(try await waitFor { rig.beside == twos })

            rig.bench.showPage(try rig.tab(newer).id, workspace: "a")   // in the list, whichever chat is in front
            #expect(rig.beside == newer && rig.chats == [first])
        }

        /// A tab of the user's own stays, whichever chat they use, also when it is the one that stood there before.
        @Test func aTabOfYoursStays() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            try rig.opens(ones)
            try rig.press(ones)
            #expect(rig.place.sites(9).allSatisfy { !$0.isOn })
            rig.place.choose(rig.own)
            #expect(rig.beside == rig.own && rig.bench.webHasKeys)
            rig.halves.see(.both)
            rig.bench.open(second)
            rig.bench.open(first)
            await settle()
            #expect(rig.beside == rig.own)

            try rig.press(ones)
            let other = try #require(rig.place.all.spaces[0].tabs.open(PlaceTabs.blank) as String?)
            #expect(rig.beside == other)
        }
        /// Lets what follows the focus run.
        private func settle() async { for _ in 0..<20 { await Task.yield() } }

        /// An agent's page never takes the place of what the user has there: a page to work in waits, and one opened
        /// for the user shows only beside its own chat, and not while they are busy in another.
        @Test func whatAgentsOpenTakesNoOnesPlace() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            func opened(_ uri: String, by chat: String?) {
                rig.bench.showAside(uri, workspace: "a")
                rig.bench.noteOpened(uri, by: chat, in: "a")
                rig.bench.showOpened(uri, in: "a")
            }
            opened("about:blank#1", by: "s1")
            #expect(rig.beside == rig.own && rig.chats == [first])
            try rig.press("about:blank#1")
            opened("about:blank#2", by: "s1")
            #expect(rig.beside == "about:blank#1")   // the keys are in it
            rig.bench.showChats()
            opened("about:blank#3", by: "s2")
            #expect(rig.beside == "about:blank#1" && rig.chats == [first])
            opened("about:blank#4", by: "s1")
            #expect(rig.beside == "about:blank#4" && !rig.bench.webHasKeys)
            opened("about:blank#5", by: nil)   // the user's own `kelp open`
            #expect(rig.beside == "about:blank#5" && rig.chats == [first])
        }

        /// With only the chats in sight a page stands in a pane beside its chat, and is back there after it stood in
        /// the pages' half.
        @Test func onlyTheChatsGivesThePagesTheirPane() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.halves.see(.chats)
            let page = try rig.shows(ones), web = try #require(rig.area.contents[page.id] as? BrowserTab)
            #expect(rig.chats == [first, second, ones])
            rig.halves.see(.both)
            #expect(rig.chats == [first] && rig.beside == rig.own)
            try rig.press(ones)
            #expect(rig.place.guest === web && web.view.isDescendant(of: rig.place.half))
            rig.halves.see(.chats)
            #expect(rig.chats == [first, second, ones] && rig.place.guest == nil)
            #expect(try await waitFor { web.view.isDescendant(of: rig.area.view) && web.placeBar.card == nil })
            rig.halves.see(.both)
            #expect(rig.beside == ones)   // the half still goes along with the chats
        }

        /// ⌘W in the half closes the page's tab. The chat's next page takes its place, or the user's own tab, and the
        /// keys stay there.
        @Test func closingItBringsTheNext() async throws {
            let rig = try ChatPagesRig(), other = TabURI.agentPage("about:blank#other", session: "s1")
            defer { rig.end() }
            for page in [other, ones] { try rig.opens(page) }
            try rig.press(ones)
            rig.place.run("editor.closeTab")
            #expect(try await waitFor { rig.beside == other })
            rig.place.run("editor.closeTab")
            #expect(try await waitFor { rig.beside == rig.own })
            #expect(rig.area.layout.allTabs.map(\.uri) == [first, second] && rig.bench.webHasKeys)
        }

        /// The user's own tab gets the page's address, and the chat keeps its page.
        @Test func keptItIsATabOfYours() async throws {
            let rig = try ChatPagesRig(), page = TabURI.agentPage("https://shop.invalid/cart", session: "s1")
            defer { rig.end() }
            try rig.opens(page)
            try rig.press(page)
            let guest = try #require(rig.place.guest)
            #expect(rig.place.name(of: "terminal.splitBeside") == "Keep in My Tabs")
            click(guest.placeBar.keep)
            #expect(rig.place.guest == nil)
            #expect(try await waitFor { rig.place.tabs[rig.place.tabs.front]?.address == "https://shop.invalid/cart" })
            #expect(rig.area.layout.tab(uri: page) != nil && rig.chats == [first])
        }

        /// The keys that go from tab to tab leave a chat's page for the user's own tab in front, and ⌃Tab lists the
        /// page first.
        @Test(arguments: ["editor.nextTab", "editor.previousTab", "editor.tab.1"])
        func theTabKeysGoBackToYourOwn(command: String) throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            try rig.opens(ones)
            try rig.press(ones)
            #expect(rig.place.recent.map(\.id) == ["", rig.own])
            rig.place.run(command)
            #expect(rig.beside == rig.own && rig.place.recent.map(\.id) == [rig.own])
        }

        /// What is kept is the page on show: a helper's in place of its chat's, or a file's preview, for which an empty
        /// tab goes.
        @Test func whatShowsIsKept() async throws {
            let rig = try ChatPagesRig(), app = rig.halves.app, page = TabURI.agentPage("about:blank", session: "s1")
            defer { rig.end() }
            (app.sessions[0].status, app.sessions[0].subagents) = (.working, ["h1": "general-purpose"])
            try rig.opens(page)
            try rig.press(page)
            let guest = try #require(rig.place.guest)
            #expect(!guest.canKeep)
            _ = try await guest.browse(
                .open, .object(["session": "s1", "subagent": "h1", "url": "https://shop.invalid/cart"]))
            guest.pageSet.pages.first?.tab.bringForward()
            #expect(guest.shownPage !== guest && guest.canKeep)
            rig.place.run("terminal.splitBeside")
            #expect(try await waitFor { rig.place.tabs[rig.place.tabs.front]?.address == "https://shop.invalid/cart" })

            let file = NSTemporaryDirectory() + "pages-kept.html", preview = "preview:" + file
            try "<title>Kept</title>".write(toFile: file, atomically: true, encoding: .utf8)
            rig.place.tabs.open(PlaceTabs.blank)
            let shown = BrowserTab(uri: preview, app: app)
            rig.place.keep(shown)
            let front = try #require(rig.place.tabs[rig.place.tabs.front])
            #expect(front.address == preview && rig.place.frontPage?.previewFile == file)
            #expect(!rig.place.tabs.pages.contains { $0.address == PlaceTabs.blank })
        }

        /// A paused chat isn't woken for its page, which stands beside the chat in use then.
        @Test func aPausedChatStaysAsItIs() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            try rig.opens(twos)
            rig.halves.app.sessions[1].status = .paused
            #expect(try await waitFor { rig.bench.lastSession == "s1" })
            rig.bench.showPage(try rig.tab(twos).id, workspace: "a")
            await settle()
            #expect(rig.beside == twos && rig.chats == [first])
        }

        /// A group that isn't on screen keeps its pages to itself. Chosen in the list, one brings its group and chat
        /// along, and has the keys.
        @Test func aPageOfAnotherGroupComesWithIt() async throws {
            let rig = try ChatPagesRig(), threes = TabURI.agentPage("about:blank#three", session: "s3")
            defer { rig.end() }
            try rig.opens(ones)
            try rig.press(ones)
            let behind = other(in: rig), page = try #require(rig.bench.openPage(threes, for: "s3", in: "b"))
            #expect(rig.beside == ones && behind.layout.focusedGroup?.selectedTab?.uri == TabURI.session("s3"))

            rig.bench.showPage(page.id, workspace: "b")
            #expect(rig.beside == threes && rig.bench.workspaceId == "b")
            await settle()
            #expect(rig.beside == threes && rig.bench.webHasKeys)
            rig.halves.see(.both)
            rig.bench.show(workspace: "a")
            #expect(try await waitFor { rig.beside == ones })
        }

        /// Its row in the list gives a chat's page the window, or with both in sight its own side, and ⌘J brings its
        /// chat beside it. One that is all its pane has to show stays there, so the chats come.
        @Test(arguments: [Sight.both, .web]) func itsRowGivesItTheWindow(sight: Sight) async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            let page = try rig.shows(ones)
            rig.halves.see(sight)
            rig.bench.showPage(page.id, workspace: "a")
            #expect(rig.bench.sight == sight && rig.beside == ones && rig.bench.webHasKeys)
            rig.place.ask()
            #expect(rig.bench.sight == .both && rig.beside == ones && !rig.bench.webHasKeys)

            rig.halves.see(sight)
            for chat in [first, second] { rig.area.drop(try rig.tab(chat).id) }
            rig.bench.showPage(page.id, workspace: "a")
            #expect(rig.bench.sight == (sight == .both ? .both : .chats) && rig.chats == [ones])
        }

        /// The chat's name and the words of the buttons make way for the address, at every width of the window.
        @Test func aChatsPageAlwaysSaysWhereItIs() async throws {
            let rig = try ChatPagesRig(), address = TabURI.agentPage("https://shop.invalid/cart", session: "s1")
            defer { rig.end() }
            rig.halves.app.sessions[0].title = "Compare the tide tables of the whole coast"
            try rig.opens(address)
            try rig.press(address)
            #expect(try await waitFor { rig.beside == address })
            let id = try rig.tab(address).id, page = try #require(rig.area.contents[id] as? BrowserTab)
            #expect(page.address.currentEditor() == nil)   // the keys are the page's, which has an address
            var narrow: [CGFloat: CGFloat] = [:]
            for width in stride(from: CGFloat(1000), through: 2000, by: 50) {
                rig.halves.window.setContentSize(NSSize(width: width, height: 900))
                rig.halves.lay()
                let field = page.address.frame.width
                if field < page.address.attributedStringValue.size().width {
                    narrow[rig.place.half.frame.width] = field
                }
            }
            #expect(narrow == [:])
        }

        /// A window of its own has no half for pages, so one the user opens there gets a pane beside its chat.
        @Test func inItsGroupsOwnWindowAPageOpensInAPane() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            _ = other(in: rig)
            let page = try rig.opens(ones)
            rig.bench.moveToOwnWindow("a")
            #expect(try await waitFor { rig.bench.inOwnWindow("a") })
            #expect(rig.bench.smallPages(of: "s1") == [page])
            rig.bench.showSmallPage(page.id, workspace: "a")
            let layout = try #require(rig.halves.main.editors.area("a")?.layout)
            #expect(!layout.isSmall(page.id) && layout.group(of: page.id) != nil)
            #expect(rig.beside != ones && rig.bench.smallPages(of: "s1").isEmpty)
        }

        /// A group takes its pages along to a window of its own, and they are back with it.
        @Test func aGroupsOwnWindowHasItsPages() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            _ = other(in: rig)
            try rig.opens(ones)
            try rig.press(ones)
            rig.bench.showChats()
            rig.bench.moveToOwnWindow("a")
            #expect(try await waitFor { rig.beside == rig.own })
            try rig.press(ones)
            let page = try rig.tab(ones).id
            #expect(rig.beside == rig.own && rig.area.contents[page]?.view.isDescendant(of: rig.area.view) == true)
            rig.bench.returnToMain("a")
            #expect(try await waitFor { rig.beside == ones })
        }

        /// A second group with a chat of its own, loaded and not on screen.
        private func other(in rig: ChatPagesRig) -> EditorArea {
            rig.halves.app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "b", path: "/tmp/atlas/b"))
            var chat = Session(id: "s3", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude")
            (chat.title, chat.titleManual) = ("Chat s3", true)
            rig.halves.app.sessions.append(chat)
            let area = rig.halves.main.editors.loadedBehind("b")
            area.reconcile()
            return area
        }
    }
}
