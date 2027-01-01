import AppKit
import Core
import KelpKit
import Network
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser

/// A second of silence, small enough to be written as text.
private let sound: String = {
    func bytes(_ number: Int, _ count: Int) -> String {
        String(String.UnicodeScalarView((0..<count).compactMap { UnicodeScalar(UInt8(number >> (8 * $0) & 0x7F)) }))
    }
    let format = "fmt " + bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(8000, 4) + bytes(8000, 4) + bytes(1, 2)
    return "RIFF" + bytes(100, 4) + "WAVE" + format + bytes(8, 2) + "data" + bytes(64, 4)
        + String(repeating: "@", count: 64)
}()

extension OneAtATime {
    /// What a page hands to the Mac: paper, files, links to other apps.
    @MainActor @Suite(.serialized) struct PageHandsOverTests {
        private func folder(_ rig: AskRig) -> URL {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("over-\(UUID().uuidString)")
            rig.app.settings.set(SettingKeys.downloads, folder.path)
            return folder
        }

        /// The page goes on once the printing is done, not before: many a receipt closes its window next.
        @Test(.timeLimit(minutes: 1), arguments: ["print()", "frames[0].print()"])
        func aPagesOwnPrintButtonPrints(_ script: String) async throws {
            let (server, address) = try await serving { _ in
                http("<title>Receipt</title><iframe srcdoc='<p>Ticket'></iframe>")
            }
            let rig = try AskRig(), tab = rig.tab, sheet = BrowserTab.runPrint
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserTab.runPrint = sheet
            }
            var jobs: [NSPrintOperation] = []
            BrowserTab.runPrint = { job, _, _ in jobs.append(job) }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Receipt" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript(
                "setTimeout(() => { \(script); document.title = 'Printed' }, 0); 0")
            #expect(try await waitFor { jobs.count == 1 })
            #expect(tab.page.title == "Receipt" && tab.asked.printed != nil)
            tab.printed(try #require(jobs.first), went: false, context: nil)
            #expect(try await waitFor { tab.page.title == "Printed" })
            #expect(jobs.count == 1 && tab.asked.printed == nil)
        }

        /// A tab closed while its print sheet is up stays until that is answered, as the sheet doesn't hold it. One print
        /// at a time: the end of the first is no word about another.
        @Test(.timeLimit(minutes: 1)) func aClosedTabWaitsForItsPrintSheet() async throws {
            let (server, address) = try await serving { _ in http("<title>Receipt</title>") }
            let rig = try AskRig(), place = rig.place, sheet = BrowserTab.runPrint
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserTab.runPrint = sheet
            }
            var job: NSPrintOperation?, jobs = 0
            BrowserTab.runPrint = { made, _, _ in (job, jobs) = (made, jobs + 1) }
            let id = place.tabs.open(address)
            #expect(try await waitFor { place.live[id]?.page.title == "Receipt" })
            weak let page = place.live[id]
            page?.printPage()
            page?.printPage()
            #expect(jobs == 1)
            place.finish(id)
            #expect(try await waitFor { place.tabs[id] == nil && place.live[id] == nil })
            #expect(page != nil)
            page?.printed(try #require(job), went: false, context: nil)
            #expect(page?.asked.printed == nil)
        }

        /// The menu's Download items are the user's own word: nothing is asked.
        @Test(.timeLimit(minutes: 1)) func theMenuDownloadsWhatIsUnderIt() async throws {
            let (server, address) = try await serving { _ in
                http("picture").replacing("text/html", with: "image/png")
            }
            let rig = try AskRig(), tab = rig.tab, folder = folder(rig), all = Downloads.of(rig.app)
            BrowserTab.downloadsAllowed.remove("localhost")
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            #expect(tab.responds(to: NSSelectorFromString("_webView:contextMenuDidCreateDownload:")))   // WebKit's name for it
            let url = try #require(URL(string: address + "/tide.png"))
            // WebKit asks where the file goes right after this: a word that comes a turn later is too late.
            func begin() { tab.web.startDownload(using: URLRequest(url: url)) { tab.webView(tab.web, menuBegan: $0) } }
            begin()
            #expect(try await waitFor { all.items.first?.state == .done })
            #expect(rig.window.attachedSheet == nil && all.items.first?.source == url)
            #expect(try String(contentsOf: folder.appendingPathComponent("tide.png"), encoding: .utf8) == "picture")
        }

        /// A PDF's Save puts it with the other downloads, beside one of the same name, and marked as from the web.
        @Test func aPDFsSaveButtonSavesIt() throws {
            let rig = try AskRig(), tab = rig.tab, folder = folder(rig), all = Downloads.of(rig.app)
            defer {
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            #expect(
                tab.responds(
                    to: NSSelectorFromString("_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:")))
            let from = URL(string: "https://a.example/tide.pdf")
            for text in ["one", "two"] {
                tab.webView(tab.web, saves: Data(text.utf8), as: "tide.pdf", type: "application/pdf", from: from)
            }
            #expect(all.items.map(\.file.lastPathComponent) == ["tide-2.pdf", "tide.pdf"])
            #expect(all.items.allSatisfy { $0.state == .done && $0.size == 3 && $0.source == from })
            #expect(try String(contentsOf: folder.appendingPathComponent("tide-2.pdf"), encoding: .utf8) == "two")
            let marks = try folder.appendingPathComponent("tide.pdf").resourceValues(forKeys: [.quarantinePropertiesKey]
            )
            #expect(marks.quarantineProperties?[kLSQuarantineAgentNameKey as String] as? String == "Kelp")
        }

        /// A link that opens a window and turns out to be a file leaves no empty tab behind.
        @Test(.timeLimit(minutes: 1)) func aFileOpensNoTab() async throws {
            let (server, address) = try await serving { request in
                request.contains("GET /a.zip")
                    ? http("zip").replacing("text/html", with: "application/zip")
                    : http("<title>Shop</title><a id=a target=_blank href='/a.zip'>File</a>")
            }
            let rig = try AskRig(), tab = rig.tab, folder = folder(rig), all = Downloads.of(rig.app)
            BrowserTab.downloadsAllowed.insert("localhost")
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                try? FileManager.default.removeItem(at: folder)
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("a.click(); 0")
            #expect(try await waitFor { all.items.first?.state == .done })
            #expect(try await waitFor { rig.place.tabs.pages.count == 1 && rig.place.frontPage === tab })

            // A window that the page wrote in is one, though it has no address.
            _ = try await tab.web.evaluateJavaScript(
                "w = open(''); w.document.body.innerHTML = '<textarea>Tide</textarea>Table'; 0")
            #expect(try await waitFor { rig.place.tabs.pages.count == 2 })
            let table = try #require(rig.place.live.values.first { $0 !== tab })
            _ = try await tab.web.evaluateJavaScript("w.location = '/a.zip'; 0")
            #expect(try await waitFor { all.items.count == 2 && all.items.allSatisfy { $0.state == .done } })
            #expect(try await table.web.evaluateJavaScript("document.body.innerText") as? String != "")
            #expect(rig.place.tabs.pages.count == 2 && rig.place.id(of: table) != nil)
        }

        /// WebKit reports a film or a song at an address of its own as a load that failed.
        @Test(.timeLimit(minutes: 1)) func aSongsAddressPlaysIt() async throws {
            let (server, address) = try await serving { _ in http(sound).replacing("text/html", with: "audio/wav") }
            let rig = try AskRig(), tab = rig.tab, song = address + "/tide.wav"
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(song)
            }
            tab.load(song)
            #expect(try await waitFor { BrowserHistory.urls.contains(song) })
            #expect(tab.failed == nil && tab.loadError == nil && tab.meter.cover.trouble == nil)
            #expect(try await rig.read("document.querySelector('video, audio').localName").isEmpty == false)
        }

        /// A page may go to another app by itself, once: the user is asked each time. An advert in it may not.
        @Test(
            .timeLimit(minutes: 1),
            arguments: [
                ("<script>location = 'tide-call://join'</script>", ["tide-call://join"]),
                ("<a id=a href='mailto:ada@a.example'>Mail</a><script>a.click()</script>", ["mailto:ada@a.example"]),
                (
                    "<script>location = 'tide-call://1'; setTimeout(() => { location = 'tide-call://2' }, 50)</script>",
                    ["tide-call://1"]
                ),
                (
                    """
                    <script>location = 'tide-call://1'; setTimeout(() => { location = 'mailto:ada@a.example' }, 50)
                    </script>
                    """, ["tide-call://1"]
                ), ("<iframe srcdoc=\"<script>location = 'tide-call://ad'</script>\"></iframe>", [])
            ])
        func aPageGoesToAnotherAppOnce(_ script: String, _ goes: [String]) async throws {
            let (server, address) = try await serving { _ in
                // What stands after a script that goes elsewhere is never read.
                http("<title>Call</title><script>setTimeout(() => { document.title = 'Late' }, 400)</script>\(script)")
            }
            let rig = try AskRig(), tab = rig.tab, opens = BrowserTab.openInApp
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserTab.openInApp = opens
            }
            var opened: [String] = [], byPage: Set<Bool> = []
            BrowserTab.openInApp = { url, _, itself in
                opened.append(url.absoluteString)
                byPage.insert(itself)
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Late" })
            #expect(opened == goes && byPage == (goes.isEmpty ? [] : [true]))
            #expect(tab.failed == nil && tab.page.url?.host == "localhost")

            _ = try await tab.web.evaluateJavaScript("location = 'tide-call://mine'; 0")   // counts as the user's click
            #expect(try await waitFor { opened.last == "tide-call://mine" })
            #expect(byPage.contains(false))
        }

        /// However many links a click begins, the user has one question at a time.
        @Test(.timeLimit(minutes: 1)) func aPageAsksForOneAppAtATime() async throws {
            let (server, address) = try await serving { _ in http("<title>Call</title>") }
            let rig = try AskRig(), tab = rig.tab, opens = BrowserTab.openInApp
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserTab.openInApp = opens
            }
            var asked: [String] = [], answer: CheckedContinuation<Void, Never>?
            BrowserTab.openInApp = { url, _, _ in
                asked.append(url.host ?? "")
                await withCheckedContinuation { answer = $0 }
            }
            func go(_ place: String) async throws {
                _ = try await tab.web.evaluateJavaScript("location = 'tide-call://\(place)'; 0")
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Call" && !tab.web.isLoading })
            try await go("one")
            #expect(try await waitFor { answer != nil })
            try await go("two")
            _ = try await tab.web.evaluateJavaScript("history.replaceState(null, '', '/after'); 0")
            #expect(try await waitFor { tab.web.url?.path == "/after" })
            #expect(asked == ["one"])
            answer?.resume()
            #expect(try await waitFor { !tab.asked.opensApp })
            try await go("three")
            #expect(try await waitFor { asked == ["one", "three"] })
            answer?.resume()
        }
    }
}
