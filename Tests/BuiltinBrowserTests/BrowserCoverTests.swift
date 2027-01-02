import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit
import os

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import DesignKit
@_spi(Window) @testable import KelpKit

extension OneAtATime {
    /// WebKit's white of a page that hasn't drawn yet never shows: the card's own colour is over it till then.
    @MainActor @Suite(.serialized) struct BrowserCover {
        /// The parts of a page that come when the test says so, on one connection.
        private struct Site {
            let server: NWListener, address: String
            let connection: OSAllocatedUnfairLock<NWConnection?>

            func send(_ part: String, last: Bool = false) {
                let connection = connection.withLock { $0 }
                connection?.send(
                    content: Data(part.utf8), completion: .contentProcessed { _ in if last { connection?.cancel() } })
            }
        }
        private func site() async throws -> Site {
            let connection = OSAllocatedUnfairLock<NWConnection?>(initialState: nil)
            let server = try NWListener(using: .tcp, on: .any)
            server.newConnectionHandler = { came in
                came.start(queue: .global())
                came.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { data, _, _, _ in
                    guard String(decoding: data ?? Data(), as: UTF8.self).contains("GET / ") else {
                        return came.cancel()
                    }
                    connection.withLock { $0 = came }
                }
            }
            server.start(queue: .global())
            #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
            return Site(
                server: server, address: "http://localhost:\(try #require(server.port).rawValue)/",
                connection: connection)
        }
        private static let head =
            "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n<!doctype html><title>Dark</title>"
            + String(repeating: " ", count: 2000)

        /// The start page stays until the site answers; the page shows as soon as it draws, though it still loads.
        @Test(.timeLimit(minutes: 1)) func aPageShowsOnceItDraws() async throws {
            let rig = try AskRig(), tab = rig.tab, cover = tab.meter.cover, site = try await site()
            defer {
                site.server.cancel()
                rig.window.orderOut(nil)
            }
            cover.longest = 1000   // the drawing uncovers it, not the clock
            #expect(!tab.ports.isHidden && cover.plate.isHidden)
            tab.load(site.address)
            #expect(try await waitFor { site.connection.withLock { $0 != nil } })
            #expect(!tab.ports.isHidden)
            site.send(Self.head)
            #expect(try await waitFor { tab.ports.isHidden })
            #expect(!cover.plate.isHidden)
            // WebKit draws first once there is something to read, not at a word or two.
            site.send("<body style='background:#0d1117;color:#fff'><p>" + String(repeating: "Words. ", count: 300))
            #expect(try await waitFor { cover.plate.isHidden })
            #expect(tab.web.isLoading && tab.ports.isHidden)
            site.send("</p></body>", last: true)
            #expect(try await waitFor { !tab.web.isLoading })
            // The next page takes this one's place by itself: WebKit keeps the old one till then.
            tab.web.loadHTMLString("<title>Next</title>", baseURL: URL(string: "https://next.example"))
            #expect(try await waitFor { tab.page.title == "Next" })
            #expect(cover.plate.isHidden)
        }

        /// A page with nothing to draw is uncovered when it is all there, or by the clock.
        @Test(.timeLimit(minutes: 1), arguments: [true, false])
        func aPageThatDrawsNothingIsUncovered(ends: Bool) async throws {
            let rig = try AskRig(), tab = rig.tab, cover = tab.meter.cover, site = try await site()
            defer {
                site.server.cancel()
                rig.window.orderOut(nil)
            }
            cover.longest = ends ? 1000 : 0.2
            tab.load(site.address)
            #expect(try await waitFor { site.connection.withLock { $0 != nil } })
            site.send(Self.head, last: ends)
            #expect(try await waitFor { tab.ports.isHidden && cover.plate.isHidden })
            #expect(tab.web.isLoading == !ends)
        }

        /// A download the user stops is over for its tab too: it may sleep, and the file's name is free again.
        @Test(.timeLimit(minutes: 1)) func aStoppedDownloadIsOver() async throws {
            let rig = try AskRig(), tab = rig.tab, site = try await site(), folder = tmp()
            let allowed = BrowserTab.downloadsAllowed
            BrowserTab.downloadsAllowed.insert("localhost")
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            defer {
                BrowserTab.downloadsAllowed = allowed
                rig.app.settings.set(SettingKeys.downloads, "")
                site.server.cancel()
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            tab.load(site.address)
            #expect(try await waitFor { site.connection.withLock { $0 != nil } })
            site.send(
                "HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nContent-Length: 90000\r\n"
                    + "Content-Disposition: attachment; filename=tides.zip\r\n\r\n"
                    + String(repeating: "x", count: 9000))
            let downloads = Downloads.of(rig.app)
            #expect(try await waitFor(20) { downloads.items.count == 1 && !tab.downloading.isEmpty })
            downloads.stop(try #require(downloads.items.first))
            #expect(tab.downloading.isEmpty)
            #expect(try await waitFor { !FileManager.default.fileExists(atPath: folder.path + "/tides.zip") })
        }

        /// A tab a link opened has no start page to show; when only a file comes of it, it does.
        @Test(.timeLimit(minutes: 1)) func aLinksTabIsCoveredFromTheStart() async throws {
            let rig = try AskRig(), site = try await site()
            defer {
                site.server.cancel()
                rig.window.orderOut(nil)
            }
            rig.place.open(site.address, from: rig.tab)
            #expect(try await waitFor { rig.place.frontPage.map { $0 !== rig.tab } == true })
            let tab = try #require(rig.place.frontPage), cover = tab.meter.cover
            #expect(tab.ports.isHidden && !cover.plate.isHidden)
            #expect(try await waitFor { site.connection.withLock { $0 != nil } })
            tab.web.stopLoading()
            #expect(try await waitFor { !tab.ports.isHidden && cover.plate.isHidden })
        }
    }
}
