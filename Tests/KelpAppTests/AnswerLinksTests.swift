import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinAgents
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// A web link in a chat's answer: beside the chat, at the words it leads to.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct AnswerLinks {
        /// A long page on this Mac, with the words far down.
        private static func site() async throws -> (server: NWListener, address: String) {
            let body =
                "<!doctype html><title>Tides</title><p style='height:4000px'>Top</p><p id=there>A raised card is lighter</p>"
                + "<p style='height:4000px'>End</p>"
            let server = try NWListener(using: .tcp, on: .any)
            server.newConnectionHandler = { came in
                came.start(queue: .global())
                came.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { _, _, _, _ in
                    let head = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n"
                    came.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in came.cancel() })
                }
            }
            server.start(queue: .global())
            #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
            return (server, "http://localhost:\(try #require(server.port).rawValue)/")
        }
        private static let words = "#:~:text=A%20raised%20card"

        private func top(_ page: BrowserTab?) async -> Double {
            (try? await page?.web.evaluateJavaScript("scrollY") as? Double) ?? -1
        }
        private func isAtWords(_ page: BrowserTab?) async throws -> Bool {
            try await waitFor(20) { await top(page) > 3000 }
        }

        @Test(arguments: [
            ("https://a.example/x#:~:text=b%20c", "https://a.example/x"),
            ("https://a.example/x#part:~:text=b", "https://a.example/x#part"),
            ("https://a.example/x#part", "https://a.example/x#part"),
            ("https://a.example/x?q=1", "https://a.example/x?q=1")
        ])
        func wordsArentPartOfTheAddress(link: String, page: String) { #expect(link.withoutWords == page) }

        /// Any link of a chat's opens beside it, whatever was in sight: with only the chats there it brings the page.
        @Test(arguments: [Sight.chats, .both, .web]) func aLinkOpensBesideTheChat(sight: Sight) throws {
            let rig = try ChatPagesRig(), link = try #require(URL(string: "https://harbour.invalid/format"))
            defer { rig.end() }
            rig.halves.see(sight)
            #expect(rig.bench.takesLinks)
            PaneView.openLink(link, cwd: "/tmp", elsewhere: [], workspace: "a", session: "s1", in: rig.halves.app)
            #expect(rig.bench.sight == (sight == .web ? .web : .both) && rig.chats == [first])
            #expect(rig.place.frontPage?.address.stringValue == link.absoluteString)
        }

        /// A link clicked in a terminal opens once the click is over. Ghostty tells of it with its surface locked, and
        /// the page takes the focus from the terminal, which waits for that lock: opened at once, Kelp stood still.
        @Test func aTerminalsLinkOpensAfterTheClick() async throws {
            let rig = try ChatPagesRig(), link = try #require(URL(string: "https://harbour.invalid/format"))
            defer { rig.end() }
            rig.halves.see(.chats)
            let session = try #require(rig.halves.app.session("s1"))
            let pane = PaneView(session: session, app: rig.halves.app)
            let terminal = try #require(pane.ghostty)
            terminal.onOpenURL?(link)
            #expect(rig.bench.sight == .chats)
            #expect(try await waitFor { rig.bench.sight == .both })
            #expect(rig.place.frontPage?.address.stringValue == link.absoluteString)
        }

        /// It comes beside the chat, in a tab of the user's own, at the words. The second time the tab that has the page
        /// goes there, without loading it again.
        @Test(.timeLimit(minutes: 1)) func itShowsTheWordsBesideTheChat() async throws {
            let rig = try ChatPagesRig(), site = try await Self.site()
            defer {
                site.server.cancel()
                rig.end()
            }
            rig.halves.see(.chats)
            rig.bench.follow(link: site.address + Self.words, of: "s1")
            rig.halves.lay()
            #expect(rig.bench.sight == .both && rig.bench.webHasKeys && rig.chats == [first])
            let page = try #require(rig.place.frontPage), id = try #require(rig.place.tabs.front)
            #expect(try await isAtWords(page))
            #expect(try await waitFor { rig.place.tabs[id]?.address == site.address })   // without the words
            _ = try await page.web.evaluateJavaScript("window.stays = 1; scrollTo(0, 0)")

            let other = rig.place.tabs.open(PlaceTabs.blank)
            rig.place.come(other)
            rig.bench.follow(link: site.address + Self.words, of: "s1")
            #expect(rig.place.tabs.front == id && rig.place.frontPage === page)
            #expect(try await isAtWords(page))
            #expect(try await page.web.evaluateJavaScript("window.stays") as? Int == 1)
        }

        /// Closed, a page that a chat's link opened gives way to the chat, not to another of the user's tabs.
        @Test(arguments: [Sight.chats, .both, .web]) func closedItLeavesTheChat(from sight: Sight) async throws {
            let rig = try ChatPagesRig(), link = "https://tides.invalid/a"
            defer { rig.end() }
            let own = rig.place.tabs.open("https://own.invalid")
            let next = rig.place.tabs.open("https://next.invalid", inFront: false)
            rig.place.come(own)
            rig.halves.see(sight == .chats ? .chats : .both)
            rig.bench.follow(link: link, of: "s1")
            if sight == .web { rig.halves.see(.web) }
            let page = try #require(rig.place.tabs.front)
            #expect(rig.place.tabs[page]?.address == link && rig.bench.webHasKeys)
            rig.place.finish(page)
            #expect(try await waitFor { rig.place.tabs[page] == nil && !rig.bench.webHasKeys })
            #expect(rig.bench.sight == (sight == .both ? .both : .chats))
            #expect(try await waitFor { rig.bench.lastSession == "s1" })
            if sight == .both { #expect(rig.place.tabs.front == own) }   // it was beside the chat before
            #expect(rig.place.live[next] == nil)   // it loaded nothing on the way

            rig.place.reopen()   // and so again
            #expect(rig.place.tabs.front == page && rig.bench.webHasKeys)
        }

        /// It stays where the user is when the page isn't in front of them, stands beside another, or its chat is gone.
        @Test(arguments: ["behind", "away", "beside", "gone"]) func closedElsewhereItStays(how: String) async throws {
            let rig = try ChatPagesRig(), link = "https://tides.invalid/a"
            defer { rig.end() }
            let own = rig.place.tabs.open("https://own.invalid")
            rig.bench.focus(session: "s1")
            #expect(try await waitFor { rig.bench.lastSession == "s1" })
            rig.bench.follow(link: link, of: "s1")
            let page = try #require(rig.place.tabs.front)
            switch how {
            case "behind": rig.place.come(own)
            case "away":
                rig.halves.see(.chats)
                rig.bench.focus(session: "s2")
                #expect(try await waitFor { rig.bench.lastSession == "s2" })
            case "beside": rig.place.tabs.split(page, with: own)
            default:
                rig.halves.app.sessions.removeAll { $0.id == "s1" }
                #expect(try await waitFor { rig.area.layout.tab(uri: first) == nil })   // its tab goes with it
            }
            let sight = rig.bench.sight, hadKeys = rig.bench.webHasKeys,
                chat = rig.area.layout.focusedGroup?.selectedTab
            rig.place.finish(page)
            #expect(try await waitFor { rig.place.tabs[page] == nil })
            #expect(
                rig.bench.sight == sight && rig.bench.webHasKeys == hadKeys
                    && rig.area.layout.focusedGroup?.selectedTab == chat)
        }

        /// A page the chat has open itself shows, not a tab of the user's; another chat's doesn't.
        @Test func theChatsOwnPageShowsIt() async throws {
            let rig = try ChatPagesRig(), address = "https://shop.invalid/cart"
            defer { rig.end() }
            try rig.opens(TabURI.agentPage(address, session: "s1"))
            rig.bench.follow(link: address + Self.words, of: "s2")
            #expect(rig.place.guest == nil && rig.place.tabs.pages.count == 1)
            rig.bench.follow(link: address + Self.words, of: "s1")
            #expect(rig.place.guest?.uri == TabURI.agentPage(address, session: "s1"))
            #expect(rig.place.tabs.pages.count == 1 && rig.chats == [first])

            // Closed by ⌘W, it leaves what was there: the chat with the user's tab, or the chat alone.
            rig.place.run("editor.closeTab")
            #expect(try await waitFor { rig.place.guest == nil } && rig.bench.sight == .both)
            try rig.opens(TabURI.agentPage(address, session: "s1"))
            rig.halves.see(.chats)
            rig.bench.follow(link: address, of: "s1")
            #expect(rig.place.guest != nil && rig.bench.sight == .both)
            rig.place.run("editor.closeTab")
            #expect(try await waitFor { rig.place.guest == nil } && rig.bench.sight == .chats)
            let page = TabURI.agentPage(address, session: "s1")
            #expect(try await waitFor { rig.area.layout.tab(uri: page) == nil })
            #expect(rig.area.layout.focusedGroup?.selectedTab?.uri == first)
        }
    }
}

private let first = TabURI.session("s1")
