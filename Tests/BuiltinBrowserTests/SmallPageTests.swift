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

// The page an agent works in stands small over its chat: no pane moves for it, and it opens only when the user says so.

private let first = TabURI.session("s1"), second = TabURI.session("s2")
private let ones = TabURI.agentPage("about:blank#one", session: "s1")
private let newer = TabURI.agentPage("about:blank#newer", session: "s1")
private let twos = TabURI.agentPage("about:blank#two", session: "s2")

extension OneAtATime {
    @MainActor @Suite(.serialized) struct SmallPagesOfChats {
        /// No pane is made for it, one that fills the window stays so, and the keys stay where they are.
        @Test(arguments: [Sight.chats, .both]) func openingOneMovesNothing(sight: Sight) throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.halves.see(sight)
            if sight == .chats { rig.area.zoomed = rig.area.layout.focusedGroup?.id }
            let zoomed = rig.area.zoomed, root = rig.area.layout.root, groups = rig.area.layout.groups
            #expect((zoomed != nil) == (sight == .chats))
            let page = try rig.opens(ones)
            #expect(rig.area.zoomed == zoomed && rig.area.layout.root == root && rig.area.layout.groups == groups)
            #expect(rig.bench.sight == sight && !rig.bench.webHasKeys && rig.beside != ones)
            #expect(rig.bench.smallPages(of: "s1") == [page] && rig.bench.smallPages(of: "s2").isEmpty)
            #expect(!rig.strip.contains(ones) && rig.pages.isEmpty)
            #expect(rig.bench.loadedTabs("a")?.contains(page) == true)   // the agent's next command finds it
        }

        /// A click on the picture opens the page beside the chat, and the picture is back once that half is closed.
        @Test func theUserOpensItBesideItsChat() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.halves.see(.chats)
            let page = try rig.opens(ones), other = try rig.opens(newer)
            rig.bench.showSmallPage(page.id, workspace: "a")
            rig.halves.lay()
            #expect(rig.bench.sight == .both && rig.beside == ones && rig.bench.webHasKeys)
            #expect(rig.bench.smallPages(of: "s1").isEmpty)
            #expect(try await waitFor { rig.pages == [ones, newer] })   // the way to the other one

            rig.halves.see(.chats)
            #expect(rig.bench.smallPages(of: "s1") == [page, other] && !rig.chats.contains(ones))
            #expect(try await waitFor { rig.pages.isEmpty })
        }

        /// The page goes with its chat, another chat's stays, and ⇧⌘T brings the chat back with it.
        @Test func itGoesAndComesBackWithItsChat() async throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.halves.see(.chats)
            let page = try rig.opens(ones), others = try rig.opens(twos)
            #expect(await rig.area.closeTabAsking(try rig.tab(first).id))
            #expect(rig.area.layout.allTabs.map(\.uri) == [second, twos])
            rig.bench.reopenClosedTab()
            #expect(try await waitFor { rig.area.layout.tab(uri: first) != nil })
            #expect(rig.bench.smallPages(of: "s1") == [page] && rig.bench.smallPages(of: "s2") == [others])
            #expect(rig.bench.closedTabs.all.isEmpty)
        }

        /// A chat closed from its row while its group was never on screen takes its page along too.
        @Test func aChatOffScreenTakesItsPageAlong() async throws {
            let rig = try ChatPagesRig(), app = rig.halves.app
            defer { rig.end() }
            app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "more", path: "/tmp/atlas"))
            app.sessions.append(Session(id: "s3", worktreeId: "b", cwd: "/tmp", command: "claude", agent: "claude"))
            var layout = WorkspaceLayout()
            layout.add(TabURI.session("s3"))
            _ = layout.addSmall("about:blank#three", by: "s3")
            rig.bench.layouts["b"] = layout
            rig.halves.main.editors.closeChat("s3", workspace: "b")
            #expect(try await waitFor { rig.bench.layouts["b"].allTabs.isEmpty })
            let gone = rig.bench.closedTabs.all.filter { $0.workspace == "b" }
            #expect(gone.count == 2 && gone.first?.uri == TabURI.session("s3") && Set(gone.map(\.together)).count == 1)
        }

        /// It goes along to another group with its chat, still small.
        @Test func itMovesWithItsChat() throws {
            let rig = try ChatPagesRig()
            defer { rig.end() }
            rig.halves.app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "main", path: "/tmp/atlas"))
            let page = try rig.opens(ones), chat = try rig.tab(first)
            let move = try #require(ChatMove.plan(["s1"], to: "b", in: rig.halves.app).first)
            #expect(Set(move.tabs) == [chat.id, page.id])
            rig.halves.main.editors.hand(move.tabs, from: "a", to: "b")
            #expect(rig.bench.layouts["b"].smallPages(of: "s1").map(\.id) == [page.id])
            #expect(rig.bench.layouts["b"].paneTabs.map(\.id) == [chat.id] && !rig.area.layout.isSmall(page.id))
        }

        /// Moved from elsewhere (`kelp session move`, another window), a chat has its page after it; deleted, it takes
        /// the page along, and another chat's stays.
        @Test func itFollowsWhatHappensToItsChatElsewhere() throws {
            let rig = try ChatPagesRig(), app = rig.halves.app
            defer { rig.end() }
            app.worktrees.append(Worktree(id: "b", repoId: "r1", branch: "more", path: "/tmp/atlas"))
            let page = try rig.opens(ones)
            try rig.opens(twos)
            app.sessions = app.sessions.map { session in
                var session = session
                if session.id == "s1" { session.worktreeId = "b" }
                return session
            }
            rig.area.reconcile()
            #expect(rig.bench.layouts["b"].smallPages(of: "s1").map(\.id) == [page.id])
            #expect(rig.area.layout.allTabs.map(\.uri) == [second, twos])
            app.sessions.removeAll { $0.id == "s2" }
            rig.area.reconcile()
            #expect(rig.area.layout.allTabs.isEmpty)
        }

        /// A page that no chat here opened (a terminal's, a script's) has no picture, so it comes in a pane.
        @Test func withoutAChatItHasAPane() throws {
            let rig = try ChatPagesRig(), page = TabURI.agentPage("about:blank#script", session: "user")
            defer { rig.end() }
            rig.halves.see(.chats)
            let tab = try #require(rig.bench.openPage(page, for: nil, in: "a"))
            #expect(!rig.area.layout.isSmall(tab.id) && rig.chats.contains(page))
        }

        /// What the picture says: a page that asks comes first, then the one used last. Put down to a name, it stays so
        /// for that chat.
        @Test func thePictureIsOfThePageThatMatters() throws {
            let rig = try ChatPagesRig(), app = rig.halves.app, pages = AgentPages.of(app)
            defer { rig.end() }
            rig.halves.see(.chats)
            let small = SmallPages(app: app, session: "s1"), tabs = [try rig.opens(ones), try rig.opens(newer)]
            #expect(small.entries.map(\.id) == [nil, nil])   // not loaded yet, as after a restart: only names
            for (id, tab) in zip(["p1", "p2"], tabs) {
                var page = AgentPages.Page(session: "s1", subagent: nil, workspace: "a", tab: tab.id)
                page.title = id
                pages.drives(id, page, handle: try #require(rig.bench.content(tab, in: "a") as? BrowserTab))
                pages.acted(id, "clicks")
            }
            #expect(small.entries.map(\.name) == ["p2", "p1"] && small.entries.allSatisfy { $0.question == nil })
            // A card about the chat elsewhere has the picture of the one used last.
            #expect(PageFace.last("s1", pages) == "p2" && PageFace.last("s2", pages) == nil)
            #expect(app.extensions.all.chatPicture?("s1") != nil && app.extensions.all.chatPicture?("s2") == nil)
            pages.acted("p1", "clicks")
            #expect(PageFace.last("s1", pages) == "p1")
            pages.acted("p2", "clicks")
            pages.change("p1") { $0.holder = .asked("Sign in for me?") }
            #expect(small.entries.map(\.question) == ["Sign in for me?", nil])
            #expect(small.entries.map { $0.words(pointedAt: false) } == ["Sign in for me?", "p2"])
            #expect(small.entries.map { $0.words(pointedAt: true) } == ["Sign in for me?", "Clicks"])

            let other = SmallPages(app: app, session: "s2")
            nonisolated(unsafe) var told = false   // set on main, where the picture is folded
            withObservationTracking {
                #expect(!small.isFolded)
            } onChange: {
                told = true
            }
            small.isFolded = true
            #expect(small.isFolded && !other.isFolded && told)   // the picture in sight goes at once
            small.isFolded = false
            #expect(!small.isFolded)
        }

        /// Nothing stands over the chat until there is a picture of the page; then the page before stays until the next
        /// one has its own. One that is late, asks or is only a name doesn't wait.
        @Test func itComesOnceWithThePageInIt() throws {
            let rig = try ChatPagesRig(), app = rig.halves.app, pages = AgentPages.of(app)
            defer { rig.end() }
            rig.halves.see(.chats)
            let small = SmallPages(app: app, session: "s1")
            func shown(late: String? = nil, hasRoom: Bool = true) -> String? {
                small.shown(hasRoom: hasRoom, late: late).map { $0.id ?? "a name" }
            }
            func works(_ id: String, in uri: String) throws {
                let tab = try rig.opens(uri),
                    page = AgentPages.Page(session: "s1", subagent: nil, workspace: "a", tab: tab.id)
                pages.drives(id, page, handle: try #require(rig.bench.content(tab, in: "a") as? BrowserTab))
                pages.acted(id, "clicks")
            }
            func pictured(_ id: String) {
                pages.pictures[id] = .init(image: NSImage(size: .init(width: 16, height: 10)), pointer: nil)
            }

            try rig.opens(ones)
            #expect(shown() == "a name")   // not loaded since Kelp started
            try works("p1", in: ones)
            #expect(shown() == nil && shown(late: "p1") == "p1" && shown(hasRoom: false) == "p1")
            small.isFolded = true
            #expect(shown() == "p1")
            small.isFolded = false
            pictured("p1")
            #expect(shown() == "p1")
            try works("p2", in: newer)
            #expect(shown() == "p1" && shown(late: "p1") == "p1" && shown(late: "p2") == "p2")
            pages.change("p2") { $0.holder = .asked("Sign in for me?") }
            #expect(shown() == "p2")
            pages.change("p2") { $0.holder = .agent }
            pictured("p2")
            #expect(shown() == "p2")
            pages.closed("p2")
            #expect(pages.pictures["p2"] == nil && shown() == "p1")
        }

        /// A page that hasn't drawn has no picture, which would be white, and is pictured once it draws.
        @Test func aPageIsPicturedOnceItHasDrawn() async throws {
            let rig = try ChatPagesRig(), pages = AgentPages.of(rig.halves.app)
            defer { rig.end() }
            let tab = try rig.opens(ones), page = try #require(rig.bench.content(tab, in: "a") as? BrowserTab)
            page.watch()
            pages.drives(page.pageId, .init(session: "s1", subagent: nil, workspace: "a", tab: tab.id), handle: page)
            page.hideUndrawn()
            #expect(await page.picture() == nil)
            #expect(pages.pages[page.pageId]?.seen == nil)
            page.showDrawn()
            #expect(page.hasDrawn && pages.pages[page.pageId]?.seen != nil)
        }

        /// An agent's command on a small page works as on one in sight, and its picture has the agent's pointer.
        @Test func theAgentWorksInIt() async throws {
            let rig = try ChatPagesRig(), app = rig.halves.app, requests = BrowserRequests(app: app)
            defer { rig.end() }
            rig.halves.see(.chats)
            @discardableResult func run(_ action: BrowserAction, _ extra: [String: JSONValue]) async throws -> JSONValue
            {
                let args = ["session": JSONValue.string("s1")].merging(extra) { $1 }
                return try await requests.run(
                    UIBrowserEvent(UIBrowser(action: action, args: .object(args), worktreeId: "a"), request: "small"))
            }
            try await run(.open, ["url": "about:blank"])
            let tab = try #require(rig.bench.smallPages(of: "s1").first)
            let page = try #require(rig.bench.content(tab, in: "a") as? BrowserTab)
            #expect(page.web.frame.width == BrowserTab.laptop.width)
            page.web.loadHTMLString(
                "<button id=b style='margin:300px' onclick='document.title=\"Paid\"'>Pay</button>",
                baseURL: URL(string: "https://shop.test/"))
            #expect(try await waitFor { try await page.run("return !!document.querySelector('#b')") as? Bool == true })
            try await run(.click, ["ref": "#b"])
            #expect(try await waitFor { SmallPages(app: app, session: "s1").entries.first?.name == "Paid" })
            let entry = try #require(SmallPages(app: app, session: "s1").entries.first)
            #expect(entry.page?.seen != nil && entry.tab == tab.id)
            let picture = try #require(await page.picture()), pointer = try #require(picture.pointer)
            #expect(picture.image.size.width > 0)
            #expect((0.2..<0.5).contains(pointer.x) && (0.3..<0.6).contains(pointer.y), "\(pointer)")
            #expect(rig.chats == [first, second] && rig.bench.sight == .chats)
        }
    }
}

/// The picture needs room beside the chat's words, else it is a name.
@MainActor
@Test(arguments: [
    (CGSize(width: 700, height: 800), true), (.init(width: 375, height: 276), true),
    (.init(width: 370, height: 800), false), (.init(width: 700, height: 200), false)
])
func aSmallPaneHasOnlyTheName(room: CGSize, fits: Bool) { #expect(SmallPages.fits(room) == fits) }
