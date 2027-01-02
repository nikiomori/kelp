import AppKit
import Core
import Network
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@testable import DesignKit
@_spi(Window) @testable import KelpKit

/// A page with a text not saved: it asks before it goes, once the user did something on it.
private let draft = """
    <title>Draft</title><textarea id=t></textarea>
    <script>addEventListener('beforeunload', e => { if (t.value) e.preventDefault() })</script>
    """

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageLeavingTests {
        /// Types on the page as WebKit counts it for the user's own, and lets Kelp know as the page's script would.
        private func type(on tab: BrowserTab) async throws {
            _ = try await tab.web.evaluateJavaScript("t.focus(); document.execCommand('insertText', false, 'Tide'); 0")
            if tab.holds.typed.isEmpty {
                tab.holds.typed = [try #require(await tab.frameNow())]
            }
        }
        private func drafted() async throws -> (AskRig, NWListener, String) {
            let (server, address) = try await serving {
                $0.contains("GET /next")
                    ? http("<title>Next</title>")
                    : http($0.contains("GET /asksnot") ? "<title>Draft</title><textarea id=t></textarea>" : draft)
            }
            let rig = try AskRig()
            rig.tab.load(address)
            #expect(try await waitFor { rig.tab.page.title == "Draft" && !rig.tab.web.isLoading })
            return (rig, server, address)
        }

        @Test(.timeLimit(minutes: 1)) func aTabWithATextNotSavedAsksBeforeItCloses() async throws {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            place.finish(id)
            #expect(try await rig.answer(false).contains("Leave “Draft”?"))
            #expect(try await waitFor { !tab.asked.leaving.decides && rig.window.attachedSheet == nil })
            tab.webViewDidClose(tab.web)   // as WebKit says when the page needs over 50 ms to hear that it stays
            let stays = place.live[id] === tab && place.tabs[id] != nil
            #expect(stays)
            #expect(try await rig.read("t.value") == "Tide")

            place.finish(id)
            _ = try await rig.answer(true)
            #expect(try await waitFor { place.tabs[id] == nil && place.live[id] == nil })
            #expect(rig.window.attachedSheet == nil)   // what Kelp loads in its place asks nothing again
        }

        /// Going to another tab closes a quick look. With a text in it, it stays as a tab behind that one, unasked.
        @Test(.timeLimit(minutes: 1)) func aTextInAQuickLookStaysInATab() async throws {
            let (rig, server, address) = try await drafted(), place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            let first = try #require(place.tabs.front), other = place.tabs.open(PlaceTabs.blank, inFront: false)
            func look() async throws -> BrowserTab {
                place.look(at: address)
                let page = try #require(place.glance?.page)
                #expect(try await waitFor { page.page.title == "Draft" && !page.web.isLoading })
                return page
            }
            let empty = try await look()
            place.tabs.front = other
            #expect(place.glance == nil && place.id(of: empty) == nil && place.tabs.pages.count == 2)

            place.tabs.front = first
            let page = try await look()
            try await type(on: page)
            place.tabs.front = other
            let id = try #require(place.id(of: page))
            #expect(place.glance == nil && place.tabs.front == other && place.tabs[id]?.opener == first)
            #expect(rig.window.attachedSheet == nil && !page.asked.leaving.agreed)   // it asks as it's closed
            #expect(try await page.web.evaluateJavaScript("t.value") as? String == "Tide")
        }

        /// One where nothing is left to save closes as ever, and so does one that hangs.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aTabWithNothingToSaveJustCloses(hangs: Bool)
            async throws
        {
            let (rig, server, _) = try await drafted(), place = rig.place, id = try #require(rig.place.tabs.front)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if hangs, let pid = rig.tab.webProcess { kill(pid, SIGKILL) }
            }
            place.tabs.open(PlaceTabs.blank, inFront: false)
            if hangs {   // longer than the test may take
                _ = try await rig.tab.web.evaluateJavaScript(
                    "setTimeout(() => { const end = Date.now() + 90000; while (Date.now() < end); }, 0); 0")
            }
            place.finish(id)
            #expect(try await waitFor { place.tabs[id] == nil })
            #expect(rig.window.attachedSheet == nil)
        }

        /// WebKit waits 50 ms for the page's word and then closes it. On a busy Mac it takes longer, or never comes.
        @Test(.timeLimit(minutes: 1), arguments: [300, 90_000]) func aSlowPageWithATextNotSavedAsksToo(ms: Int)
            async throws
        {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            let takes = "{ const end = Date.now() + \(ms); while (Date.now() < end); }"
            _ = try await tab.web.evaluateJavaScript(
                ms > 1000
                    ? "setTimeout(() => \(takes), 0); 0"
                    : "addEventListener('beforeunload', () => \(takes), true); 0")
            place.finish(id)
            #expect(try await rig.answer(false).contains("Leave “Draft”?"))
            #expect(try await waitFor { !tab.asked.leaving.decides && rig.window.attachedSheet == nil })
            #expect(place.tabs[id] != nil && !tab.asked.leaving.agreed)

            place.finish(id)
            _ = try await rig.answer(true)
            #expect(try await waitFor { place.tabs[id] == nil && rig.window.attachedSheet == nil })
        }

        /// Reload ends the process of a page that hangs, and all that was typed there goes: in its window's opener too.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aPageThatHangsAsksBeforeItIsReloaded(
            inItsWindow: Bool
        ) async throws {
            let (rig, server, _) = try await drafted(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
            }
            try await type(on: tab)
            var page = tab
            if inItsWindow {
                _ = try await tab.web.evaluateJavaScript("window.open('/next'); 0")
                #expect(try await waitFor { rig.place.frontPage?.page.title == "Next" })
                page = try #require(rig.place.frontPage)
            }
            let process = try #require(tab.webProcess)
            #expect(page.webProcess == process)
            _ = try await tab.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 0")
            for one in [tab, page] { one.asked.hangs = true }   // as WebKit says after three seconds
            page.reloadPage()
            #expect(try await rig.answer(false).contains("Leave “Draft”?"))
            #expect(try await waitFor { !tab.asked.leaving.decides && rig.window.attachedSheet == nil })
            #expect(page.webProcess == process && page.asked.hangs)

            page.reloadPage()
            _ = try await rig.answer(true)
            let title = inItsWindow ? "Next" : "Draft"
            #expect(
                try await waitFor {
                    page.webProcess.map { $0 != process } == true && page.page.title == title && !page.web.isLoading
                })
            #expect(!page.asked.hangs && rig.window.attachedSheet == nil)
        }

        /// Closed again right after Stay, it asks again. WebKit's word that the page took too long comes while the user is
        /// asked, and Kelp's look whether the page answers comes back in the second time; or the word itself does (`late`).
        /// Either was taken for the second time's answer.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aPageClosedAgainAfterStayAsksAgain(late: Bool)
            async throws
        {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab, leaving = tab.asked.leaving
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            place.finish(id)
            #expect(try await waitFor { rig.window.attachedSheet != nil })
            if !late {   // the page does this first once it heard Stay
                tab.web.evaluateJavaScript("{ const end = Date.now() + 300; while (Date.now() < end); }") { _, _ in }
                tab.webViewDidClose(tab.web)
            }
            _ = try await rig.answer(false)
            while leaving.decides { await Task.yield() }
            place.finish(id)
            while !leaving.decides { await Task.yield() }
            if late { tab.webViewDidClose(tab.web) }
            #expect(try await rig.answer(false).contains("Leave “Draft”?"))
            #expect(place.live[id] === tab)
        }

        /// A page that hangs once the user said Leave can't keep its tab.
        @Test(.timeLimit(minutes: 1)) func aPageThatHangsOnItsWayOutGoes() async throws {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            _ = try await tab.web.evaluateJavaScript(
                "addEventListener('beforeunload', () => { setTimeout(() => { for (;;); }, 0) }); 0")
            place.finish(id)
            _ = try await rig.answer(true)
            #expect(try await waitFor { place.tabs[id] == nil })
        }

        /// A page that says nothing is asked about after three seconds. If its tab has gone by then, nobody is asked.
        @Test(.timeLimit(minutes: 1)) func aTabThatHasGoneAsksNothing() async throws {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            _ = try await tab.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 0")
            place.finish(id)
            #expect(try await waitFor { tab.asked.leaving.decides })
            place.drop(id)
            #expect(try await waitFor { !tab.asked.leaving.decides })
            #expect(rig.window.attachedSheet == nil)
        }

        /// Nor is anyone once the page has said that it may go: at once, as one that WebKit closed does, before Kelp waits
        /// for its word (`closed`); or just as the wait is over.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aPageThatMayGoIsntAskedAboutLater(closed: Bool)
            async throws
        {
            let (rig, server, _) = try await drafted(), tab = rig.tab, leaving = tab.asked.leaving
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
            }
            try await type(on: tab)
            if closed {
                tab.web.perform(Selector(("_close")))
            } else {
                _ = try await tab.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 0")
            }
            let leaves = Task { await tab.mayLeave() }
            if closed {
                #expect(await leaves.value)
                leaving.clock.flush()
            } else {
                #expect(try await waitFor { leaving.decides })
                leaving.clock.flush()
                leaving.answer(true)
                #expect(await leaves.value)
            }
            await mainActorTurns()
            #expect(rig.window.attachedSheet == nil)
        }

        /// One that was silent for long, so that the user is asked for it, waits for them also once it answers.
        @Test(.timeLimit(minutes: 1)) func aPageThatWakesMeanwhileWaitsForTheAnswer() async throws {
            let (rig, server, address) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            tab.load(address + "/asksnot")
            #expect(try await waitFor { tab.web.url?.path == "/asksnot" && !tab.web.isLoading })
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            _ = try await tab.web.evaluateJavaScript(
                "setTimeout(() => { const end = Date.now() + 5000; while (Date.now() < end); }, 0); 0")
            place.finish(id)
            #expect(try await waitFor { rig.window.attachedSheet != nil })
            #expect(try await rig.read("t.value") == "Tide")   // it answers again
            #expect(place.tabs[id] != nil && rig.window.attachedSheet != nil)
            _ = try await rig.answer(false)
            #expect(try await waitFor { !tab.asked.leaving.decides })
            #expect(place.tabs[id] != nil)
        }

        @Test(.timeLimit(minutes: 1)) func aPageWithATextNotSavedAsksBeforeTheNextOne() async throws {
            let (rig, server, address) = try await drafted(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            try await type(on: tab)
            tab.load(address + "/next")
            _ = try await rig.answer(false)
            #expect(try await waitFor { !tab.web.isLoading })
            #expect(try await rig.read("t.value") == "Tide" && tab.loadError == nil)
            #expect(tab.page.url?.path != "/next")   // the field shows where the user still is
            tab.load(address + "/next")
            _ = try await rig.answer(true)
            #expect(try await waitFor { tab.page.title == "Next" })
        }

        /// With several tabs closing, one that stays keeps the others too.
        @Test(.timeLimit(minutes: 1)) func allTabsStayWithTheOneThatDoes() async throws {
            // Kelp has another window, the first macOS names. The question of a tab behind another isn't put there.
            let small = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
            small.isReleasedWhenClosed = false
            small.orderFront(nil)
            defer { small.orderOut(nil) }
            let (rig, server, address) = try await drafted(), place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            let draft = try #require(place.tabs.front), other = place.tabs.open(address + "/next")
            #expect(try await waitFor { place.live[other]?.page.title == "Next" })
            try await type(on: rig.tab)
            place.close([other, draft])
            _ = try await rig.answer(false)
            #expect(try await waitFor { !rig.tab.asked.leaving.decides && rig.window.attachedSheet == nil })
            #expect(place.live[other]?.page.title == "Next" && place.tabs[other] != nil && place.tabs[draft] != nil)
            #expect(place.live[other]?.asked.leaving.agreed == false)   // it asks the next time

            place.close([other, draft])
            _ = try await rig.answer(true)
            #expect(try await waitFor { place.tabs[other] == nil && place.tabs[draft] == nil })
        }

        /// ⌘W while the page asks about a link leaves that question to be answered.
        @Test(.timeLimit(minutes: 1)) func aTabStaysWhileItsQuestionIsUp() async throws {
            let (rig, server, address) = try await drafted(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            try await type(on: tab)
            tab.load(address + "/next")
            #expect(try await waitFor { rig.window.attachedSheet != nil })
            #expect(await !tab.mayLeave())
            _ = try await rig.answer(false)
            #expect(try await waitFor { !tab.asked.leaving.asks })
            #expect(try await rig.read("t.value") == "Tide")
        }

        /// WebKit has asked by the time a page closes its own window.
        @Test(.timeLimit(minutes: 1)) func aPageThatClosesItselfAsksOnce() async throws {
            let (rig, server, _) = try await drafted(), place = rig.place, tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            let id = try #require(place.tabs.front)
            place.tabs.open(PlaceTabs.blank, inFront: false)
            try await type(on: tab)
            tab.webViewDidClose(tab.web)
            #expect(try await waitFor { place.tabs[id] == nil })
            #expect(rig.window.attachedSheet == nil)
        }

        /// Quitting asks about the page, and about files on their way. What came of those goes.
        @Test(.timeLimit(minutes: 1)) func quittingAsksAboutPagesAndDownloads() async throws {
            let (rig, server, _) = try await drafted(), place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            #expect(!place.losesByQuitting)
            #expect(await place.mayQuit() == .notAsked)
            try await type(on: rig.tab)
            #expect(place.losesByQuitting)
            async let stays = place.mayQuit()
            _ = try await rig.answer(false)
            #expect(await stays == .stay)
            _ = try await rig.tab.web.evaluateJavaScript("t.value = ''; 0")
            #expect(await place.mayQuit() == .notAsked)   // saved meanwhile: "Quit Kelp?" may still come

            let file = FileManager.default.temporaryDirectory.appending(path: "part-\(UUID().uuidString).zip")
            try Data("half".utf8).write(to: file)
            let downloads = Downloads.of(rig.app), one = NSObject()
            downloads.began(ObjectIdentifier(one), Progress(totalUnitCount: 100), to: file) {}
            async let quits = place.mayQuit()
            // It's about all of Kelp, so it comes on the window in front, which another test may have left.
            func asking() -> NSWindow? {
                NSApp.windows.first {
                    $0.attachedSheet?.contentView?.allSubviews(of: NSTextField.self).map(\.stringValue)
                        .contains("Quit while files are downloading?") == true
                }
            }
            #expect(try await waitFor { asking() != nil })
            let asks = try #require(asking())
            asks.endSheet(try #require(asks.attachedSheet), returnCode: .alertFirstButtonReturn)
            #expect(await quits == .quit)
            downloads.quit()
            #expect(!FileManager.default.fileExists(atPath: file.path) && !downloads.areComing)
        }
    }
}
