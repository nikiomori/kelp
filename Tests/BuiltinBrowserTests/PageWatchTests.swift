import AppKit
import Core
import TestSupport
import Testing
import WebKit
import os

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// Tell Me When This Changes: a place of a page that calls the user.

extension OneAtATime {
    @MainActor @Suite(.serialized) struct WatchedPages {
        /// A page with a line that says how a build is, in a tab behind another.
        @MainActor private struct Rig {
            let ask: AskRig, id: String, other: String
            var place: BrowserPlace { ask.place }
            var tab: BrowserTab { ask.tab }
            var state: PageWatch.State { tab.pageWatch.state }

            init(_ line: String = "<p id=line>62% done</p>", at address: String? = nil) async throws {
                ask = try AskRig()
                ask.tab.agentDone()   // the rig holds its page awake, as an agent at work does: here it is to rest
                ask.tab.rest()
                id = try #require(ask.place.tabs.front)
                let page = "<body><h1>Build</h1><div><b>a</b>\(line)</div></body>"
                let tab = ask.tab, url = try #require(URL(string: address ?? "https://builds.example/214"))
                if address == nil {
                    tab.web.loadHTMLString(page, baseURL: url)
                } else {
                    tab.web.load(URLRequest(url: url))
                }
                #expect(try await waitFor(20) { tab.page.url?.path == url.path && !tab.web.isLoading })
                other = ask.place.tabs.open("about:blank")
            }
            func end() { ask.window.orderOut(nil) }
            func run(_ script: String) async throws {
                _ = try await tab.web.callAsyncJavaScript(script, contentWorld: .page)
            }
            /// Longer than a change needs to be told.
            func passes() async throws { try await run("await new Promise(done => setTimeout(done, 3500))") }
            /// What a right click and its menu item do, and then another tab.
            func watch(leaving: Bool = true) async throws {
                try await run(
                    "document.querySelector('#line').dispatchEvent(new MouseEvent('contextmenu', {bubbles: true}))")
                await tab.pageWatch.start()
                place.tabs.front = leaving ? other : id
                #expect(try await waitFor { tab.onScreen != leaving })
            }
            var row: PlaceTab? { place.side.tabs[id] }
        }

        /// The tab has a bell while it waits, and a blue one once its page changed. It doesn't sleep meanwhile. Coming to
        /// it is the end.
        @Test(.timeLimit(minutes: 1)) func aPageCallsOnceItsLineChanged() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            #expect(rig.state == .off && !rig.tab.staysAwake)
            try await rig.watch()
            #expect(rig.state == .watching && rig.tab.staysAwake)
            #expect(try await waitFor { rig.row?.bell.isHidden == false })
            #expect(rig.row?.toolTip?.hasPrefix("Tells you when it changes") == true)
            #expect(rig.tab.web.configuration.preferences.inactiveSchedulingPolicy == .none)
            try await rig.run("document.querySelector('b').textContent = 'other'")
            try await rig.run("document.querySelector('#line').textContent = 'Passed'")
            #expect(try await waitFor(20) { rig.state == .called })
            #expect(try await waitFor { rig.row?.toolTip?.hasPrefix("Changed") == true })
            #expect(!rig.tab.staysAwake)
            #expect(rig.tab.web.configuration.preferences.inactiveSchedulingPolicy == .suspend)
            rig.place.come(rig.id)
            #expect(try await waitFor { rig.tab.onScreen && rig.state == .off && rig.row?.bell.isHidden == true })
        }

        /// WebKit suspends a hidden page's process after some three seconds, whatever its policy: not one that is waited
        /// for, nor once it was loaded again.
        @Test(.timeLimit(minutes: 1), arguments: [false, true])
        func aPageHiddenForLongCallsToo(reloaded: Bool) async throws {
            let rig = try await Rig()
            defer { rig.end() }
            try await rig.watch()
            if reloaded {
                rig.tab.web.loadHTMLString(
                    "<body><h1>Build</h1><div><b>a</b><p id=line>62% done</p></div></body>",
                    baseURL: URL(string: "https://builds.example/214"))
                #expect(try await waitFor(20) { !rig.tab.web.isLoading })
            }
            let left = ContinuousClock.now
            #expect(try await waitFor(10) { .now - left > .seconds(5) })
            try await rig.run("document.querySelector('#line').textContent = 'Passed'")
            #expect(try await waitFor(10) { rig.state == .called })
        }

        /// Loaded again, the page is looked at in the same place. One that goes on to another page by itself has changed;
        /// one the user leaves isn't waited for any more.
        @Test(.timeLimit(minutes: 1), arguments: ["reload", "goes on", "is left"])
        func anotherDocument(way: String) async throws {
            let loads = OSAllocatedUnfairLock(initialState: 0)
            let (server, base) = try await serving { request in
                let count = loads.withLock {
                    $0 += request.hasPrefix("GET /build") ? 1 : 0
                    return $0
                }
                let body = "<html><body><p id=line>\(count > 1 ? "Passed" : "Waiting")</p></body></html>"
                return "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
            }
            defer { server.cancel() }
            let rig = try await Rig(at: base + "/build")
            defer { rig.end() }
            var told: [String] = []
            rig.tab.pageWatch.tell = { told.append($0.body) }
            try await rig.watch(leaving: way != "is left")
            #expect(rig.state == .watching)
            if way == "reload" { rig.tab.web.reload() } else { try await rig.run("location.href = '/result'") }
            #expect(try await waitFor(20) { rig.state == (way == "is left" ? .off : .called) })
            #expect(told.count == (way == "is left" ? 0 : 1))
        }

        /// A line that went away has changed, and so has a page that went on to another by itself. A number that only
        /// counts is told once it stands still, and something else on the page isn't told.
        @Test(
            .timeLimit(minutes: 1),
            arguments: [
                ("document.querySelector('#line').remove()", true),
                ("document.querySelector('#line').textContent = '63% done'", false),
                ("document.querySelector('h1').textContent = 'Another'", false),
                ("document.querySelector('#line').outerHTML = '<p id=line>Failed</p>'", true)
            ])
        func whatCounts(change: String, called: Bool) async throws {
            let rig = try await Rig()
            defer { rig.end() }
            try await rig.watch()
            try await rig.run(change)
            if called {
                #expect(try await waitFor(20) { rig.state == .called })
            } else {
                try await rig.passes()
                #expect(rig.state == .watching)
            }
        }

        @Test(.timeLimit(minutes: 1)) func aNumberIsToldOnceItStandsStill() async throws {
            let usual = PageWatch.counting
            defer { PageWatch.counting = usual }
            PageWatch.counting = 1
            let rig = try await Rig()
            defer { rig.end() }
            try await rig.watch()
            try await rig.run("document.querySelector('#line').textContent = '63% done'")
            #expect(try await waitFor(20) { rig.state == .called })
        }

        /// A button that can be pressed now says the same words.
        @Test(.timeLimit(minutes: 1)) func aButtonThatWakesUpCounts() async throws {
            let rig = try await Rig("<button id=line disabled>Download</button>")
            defer { rig.end() }
            try await rig.watch()
            try await rig.run("document.querySelector('#line').disabled = false")
            #expect(try await waitFor(20) { rig.state == .called })
        }

        @Test(.timeLimit(minutes: 1)) func theUserStopsIt() async throws {
            let rig = try await Rig()
            defer { rig.end() }
            try await rig.watch()
            let menu = try #require(rig.place.side.menu(for: rig.id))
            let stop = try #require(menu.items.first { $0.title == "Stop Waiting for a Change" })
            #expect(NSApp.sendAction(try #require(stop.action), to: stop.target, from: stop))
            #expect(rig.state == .off)
            try await rig.run("document.querySelector('#line').textContent = 'Passed'")
            // What the page said just before it heard of it.
            _ = try await rig.tab.web.callAsyncJavaScript(
                "webkit.messageHandlers.kelpWatch.postMessage('Passed')", contentWorld: BrowserTab.world)
            try await rig.passes()
            #expect(rig.state == .off)
        }
    }
}

/// What macOS shows: Kelp's sentence about the site's words, cut short, and nothing of a page in a locked space.
@Test func whatAWatchedPageSays() {
    let page = (name: "Build 214", host: "builds.example")
    let said = PageWatch.content(page, was: "62% done", now: "Passed")
    #expect(said.title == "Build 214" && said.subtitle == "builds.example")
    #expect(said.body == "“62% done” is now “Passed”.")
    #expect(PageWatch.content(page, was: "Cancel", now: "").body == "“Cancel” is gone.")
    #expect(PageWatch.content(page, was: String(repeating: "a", count: 500), now: "b").body.count < 110)
    let locked = PageWatch.content(nil, was: "62% done", now: "Passed")
    #expect(locked.title == "A page you wait for has changed" && locked.subtitle.isEmpty && locked.body.isEmpty)
}
