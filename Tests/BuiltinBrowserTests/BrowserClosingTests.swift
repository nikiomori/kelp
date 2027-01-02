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
    /// What goes with a page, and what a page can't do on its own.
    @MainActor @Suite(.serialized) struct BrowserClosing {
        /// A space's last tab goes with its page, though a new empty one takes its place at once.
        @Test(.timeLimit(minutes: 1)) func theLastTabTakesItsPageWithIt() async throws {
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            func load(_ tab: BrowserTab) async throws {
                tab.web.loadHTMLString("<title>Song</title>", baseURL: URL(string: "https://song.example"))
                #expect(try await waitFor { tab.page.title == "Song" && !tab.web.isLoading })
            }
            try await load(rig.tab)
            place.tabs.front.map(place.finish)
            #expect(try await waitFor { place.live.count == 1 && place.tabs.pages.first?.address == PlaceTabs.blank })
            #expect(place.live.keys.first == place.tabs.front)

            place.newPrivateTab()
            try await load(try #require(place.frontPage))
            place.tabs.front.map(place.finish)
            #expect(try await waitFor { !place.all.isPrivate && place.live.count == 1 })
        }

        /// A window a page opens by itself doesn't come; one from a click does.
        @Test(.timeLimit(minutes: 1)) func onlyAClickOpensAWindow() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /ad")
                    ? http("<title>Ad</title>")
                    : http("<title>Site</title><script>setTimeout(() => { window.got = !!open('/ad') }, 50)</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address)
            #expect(try await waitFor { try await rig.read("String(window.got)") == "false" })
            let button = rig.tab.placeBar.blocked
            #expect(rig.place.tabs.pages.count == 1 && !button.isHidden)
            let menu = try #require(rig.tab.blockedMenu())
            let host = try #require(URL(string: address)?.port.map { "localhost:\($0)" })
            #expect(menu.items.map(\.title) == ["Open \(host)", "Always Allow from \(host)"])
            menu.performActionForItem(at: 0)
            #expect(rig.tab.answer(.popups) == .ask)   // this once
            #expect(try await waitFor { rig.place.frontPage?.page.title == "Ad" && button.isHidden })
            _ = try await rig.tab.web.evaluateJavaScript("open('/ad'); 0")   // counts as the user's own act
            #expect(try await waitFor { rig.place.tabs.pages.count == 3 })
            rig.tab.reloadPage()
            #expect(try await waitFor { !button.isHidden })
            rig.tab.web.loadHTMLString("<title>Else</title>", baseURL: URL(string: "https://else.example"))
            #expect(try await waitFor { rig.tab.page.title == "Else" && button.isHidden })
        }

        /// Always Allow opens the window that was blocked, and the site's next ones by themselves. Not for the site the
        /// page went to while the menu was up.
        @Test(.timeLimit(minutes: 1)) func alwaysAllowIsForTheSiteThatWasBlocked() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /ad")
                    ? http("<title>Ad</title>")
                    : http("<title>Site</title><script>setTimeout(() => { window.got = !!open('/ad') }, 50)</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), button = rig.tab.placeBar.blocked
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address)
            #expect(try await waitFor { !button.isHidden })
            let late = try #require(rig.tab.blockedMenu())
            rig.tab.web.loadHTMLString("<title>Else</title>", baseURL: URL(string: "https://else.example"))
            #expect(try await waitFor { rig.tab.page.title == "Else" && !rig.tab.web.isLoading })
            #expect(rig.tab.blockedMenu() == nil)
            late.performActionForItem(at: 1)
            #expect(rig.tab.answer(.popups) == .ask && rig.place.tabs.pages.count == 1)

            rig.tab.load(address)
            #expect(try await waitFor { !button.isHidden })
            try #require(rig.tab.blockedMenu()).performActionForItem(at: 1)
            #expect(rig.tab.answer(.popups) == .allow && button.isHidden && rig.place.tabs.pages.count == 2)
            rig.tab.reloadPage()
            #expect(try await waitFor { rig.place.tabs.pages.count == 3 })
        }

        /// A site whose pop-ups are allowed opens them, and one that may never isn't even offered.
        @Test(.timeLimit(minutes: 1), arguments: SiteAnswer.allCases)
        func aSitesPopUpsGoByTheAnswer(_ answer: SiteAnswer) async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /ad")
                    ? http("<title>Ad</title>")
                    : request.contains("GET /first")
                        ? http("<title>First</title>")
                        : http(
                            "<title>Site</title><script>setTimeout(() => { window.got = !!open('/ad') }, 50)</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), button = rig.tab.placeBar.blocked
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address + "/first")
            #expect(try await waitFor { rig.tab.page.title == "First" && !rig.tab.web.isLoading })
            rig.tab.set(.popups, answer)
            #expect(rig.tab.answer(.popups) == answer && rig.tab.answer(.capture) == .ask)
            rig.tab.load(address)
            #expect(try await waitFor { try await rig.read("String(window.got)") == "\(answer == .allow)" })
            #expect(rig.place.tabs.pages.count == (answer == .allow ? 2 : 1) && button.isHidden == (answer != .ask))
        }

        /// A file the user clicked for comes at once. One a page sends by itself is asked about.
        @Test(.timeLimit(minutes: 1)) func onlyAFileNobodyClickedForIsAskedAbout() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /file")
                    ? http("words", more: "Content-Disposition: attachment; filename=words.txt\r\n")
                    : http("<title>Files</title><script>window.send = () => { location = '/file' }</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), all = Downloads.of(rig.app), allowed = BrowserTab.downloadsAllowed
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("down-\(UUID().uuidString)")
            defer {
                rig.window.orderOut(nil)
                BrowserTab.downloadsAllowed = allowed
                try? FileManager.default.removeItem(at: folder)
            }
            BrowserTab.downloadsAllowed = []
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            rig.tab.load(address)
            #expect(try await waitFor { rig.tab.page.title == "Files" && !rig.tab.web.isLoading })
            _ = try await rig.tab.web.evaluateJavaScript("send(); 0")   // counts as the user's own act
            #expect(try await waitFor { all.items.first?.state == .done })
            _ = try await rig.tab.web.evaluateJavaScript("setTimeout(send, 2000); 0")   // the act is over by then
            #expect(try await rig.answer(false).contains { $0.contains("Allow downloads from") })
            #expect(all.items.count == 1)

            // So is one of a page of no site, each time.
            rig.tab.web.loadHTMLString("<title>Bare</title><a download='a.txt'></a>", baseURL: nil)
            #expect(try await waitFor { rig.tab.web.title == "Bare" && !rig.tab.web.isLoading })
            let sends = """
                document.querySelector('a').href = URL.createObjectURL(new Blob(['words']));
                setTimeout(() => document.querySelector('a').click(), 2000); 0
                """
            for _ in 0..<2 {
                _ = try await rig.tab.web.evaluateJavaScript(sends)
                #expect(try await rig.answer(false).contains("Allow downloads from this page?"))
            }
            #expect(all.items.count == 1)
        }

        /// What a page looked at over another sends is with the downloads of the space it is looked at in.
        @Test(.timeLimit(minutes: 1)) func aDownloadOfAPageLookedAtIsInItsSpace() async throws {
            let (server, address) = try await serving { _ in
                http("words", more: "Content-Disposition: attachment; filename=words.txt\r\n")
            }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place, all = Downloads.of(rig.app)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("down-\(UUID().uuidString)")
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            BrowserTab.downloadsAllowed.insert("localhost")
            place.look(at: address)
            #expect(try await waitFor { all.items.first?.state == .done })
            #expect(all.shown([place.all.current]).isEmpty)   // shut, the space hides it
        }

        /// A sign-in opens its window with no address and gives it one after. It knows the page that opened it.
        @Test(.timeLimit(minutes: 1)) func aWindowGetsItsAddressLater() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /in")
                    ? http("<title>In</title><script>opener.postMessage('done', '*')</script>")
                    : http("<title>Shop</title><script>onmessage = e => { document.title = e.data }</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig()
            defer { rig.window.orderOut(nil) }
            rig.tab.load(address)
            #expect(try await waitFor { rig.tab.page.title == "Shop" && !rig.tab.web.isLoading })
            _ = try await rig.tab.web.evaluateJavaScript("var w = open('', 'login'); w.location = '/in'; 0")
            #expect(try await waitFor { rig.tab.page.title == "done" && rig.place.frontPage?.page.title == "In" })
        }

        /// The private space's downloads leave the list with it; the files stay.
        @Test(.timeLimit(minutes: 1)) func aPrivateDownloadIsForgotten() async throws {
            let sent = OSAllocatedUnfairLock<NWConnection?>(initialState: nil)
            let (server, address) = try await servingHalf { half in sent.withLock { $0 = half } }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place, all = Downloads.of(rig.app)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("down-\(UUID().uuidString)")
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            BrowserTab.downloadsAllowed.insert("localhost")
            place.newPrivateTab()
            place.open(address)
            #expect(try await waitFor { all.items.first?.state == .coming })
            sent.withLock { $0 }?.send(
                content: Data("def".utf8), isComplete: true, completion: .contentProcessed { _ in })
            #expect(try await waitFor { all.items.first?.state == .done })
            let file = try #require(all.items.first?.file)
            place.all.remove(place.all.current)
            #expect(try await waitFor { all.items.isEmpty && !place.all.isPrivate })
            #expect(FileManager.default.fileExists(atPath: file.path))
        }

        /// The page looked at over another becomes a tab when it opens a window: a sign-in there tells it how it went.
        @Test(.timeLimit(minutes: 1)) func aPageLookedAtOutlivesTheWindowItOpens() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /in")
                    ? http("<title>In</title><script>opener.postMessage('done', '*'); close()</script>")
                    : http("<title>Shop</title><script>onmessage = e => { document.title = e.data }</script>")
            }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place
            defer { rig.window.orderOut(nil) }
            place.look(at: address)
            let page = try #require(place.glance?.page)
            #expect(try await waitFor { page.page.title == "Shop" && !page.web.isLoading })
            _ = try await page.web.evaluateJavaScript("open('/in'); 0")
            #expect(try await waitFor { page.page.title == "done" })
            #expect(try await waitFor { place.frontPage === page && place.glance == nil })
        }

        /// A download goes on without the tab it began in, and its end is heard.
        @Test(.timeLimit(minutes: 1)) func aDownloadOutlivesItsTab() async throws {
            let sent = OSAllocatedUnfairLock<NWConnection?>(initialState: nil)
            let (server, address) = try await servingHalf { half in sent.withLock { $0 = half } }
            defer { server.cancel() }
            let rig = try AskRig(), place = rig.place,
                folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("down-\(UUID().uuidString)")
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            BrowserTab.downloadsAllowed.insert("localhost")
            place.open(address)
            let all = Downloads.of(rig.app)
            #expect(try await waitFor { all.items.first?.state == .coming })
            place.tabs.front.map(place.finish)
            #expect(try await waitFor { place.live.count == 1 })
            sent.withLock { $0 }?.send(
                content: Data("def".utf8), isComplete: true, completion: .contentProcessed { _ in })
            #expect(try await waitFor { all.items.first?.state == .done })
            #expect(try Data(contentsOf: try #require(all.items.first?.file)).count == 6)
        }

        /// Pausing the camera holds when the tab's sound is turned off and on.
        @Test(.timeLimit(minutes: 1)) func aPausedCameraStaysPaused() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.configuration.preferences.setValue(true, forKey: "mockCaptureDevicesEnabled")   // not the Mac's
            tab.web.loadHTMLString("<title>Call</title>", baseURL: URL(string: "https://talk.example"))
            #expect(try await waitFor { tab.page.title == "Call" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript(
                "navigator.mediaDevices.getUserMedia({ video: true, audio: true }).then(s => { window.stream = s }); 0")
            _ = try await rig.answer(true)
            #expect(try await waitFor { tab.web.cameraCaptureState == .active })
            tab.placeBar.capture.onClick?()
            #expect(
                try await waitFor { tab.web.cameraCaptureState == .muted && tab.web.microphoneCaptureState == .muted })
            for _ in 0..<2 {
                tab.toggleSound()
                for _ in 0..<2 { _ = try await rig.read("document.title") }   // the page has heard, and answered
                #expect(tab.web.cameraCaptureState == .muted && tab.web.microphoneCaptureState == .muted)
            }
        }
    }
}

/// A server that sends the first half of a file, and gives the connection for the rest.
private func servingHalf(_ sent: @escaping @Sendable (NWConnection) -> Void) async throws -> (NWListener, String) {
    let server = try NWListener(using: .tcp, on: .any)
    server.newConnectionHandler = { connection in
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 10_000) { _, _, _, _ in
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/zip\r\nContent-Length: 6\r\n\r\nabc"
            connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in sent(connection) })
        }
    }
    server.start(queue: .global())
    #expect(try await waitFor { server.port.map { $0.rawValue != 0 } == true })
    return (server, "http://localhost:\(try #require(server.port).rawValue)/a.zip")
}
