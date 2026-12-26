import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinAgents
@testable import BuiltinBrowser
@testable import KelpApp
@testable import KelpKit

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

        /// A page the chat has open itself shows, not a tab of the user's; another chat's doesn't.
        @Test func theChatsOwnPageShowsIt() throws {
            let rig = try ChatPagesRig(), address = "https://shop.invalid/cart"
            defer { rig.end() }
            try rig.opens(TabURI.agentPage(address, session: "s1"))
            rig.bench.follow(link: address + Self.words, of: "s2")
            #expect(rig.place.guest == nil && rig.place.tabs.pages.count == 1)
            rig.bench.follow(link: address + Self.words, of: "s1")
            #expect(rig.place.guest?.uri == TabURI.agentPage(address, session: "s1"))
            #expect(rig.place.tabs.pages.count == 1 && rig.chats == [first])
        }
    }
}

private let first = TabURI.session("s1")
