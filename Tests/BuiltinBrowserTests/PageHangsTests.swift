import AppKit
import KelpKit
import Network
import TestSupport
import Testing
import WebKit
import os

@testable import AppTestKit
@testable import BuiltinBrowser

extension OneAtATime {
    /// A page that answers nothing, one whose process ended, and a load that is stopped.
    @MainActor @Suite(.serialized) struct PageHangsTests {
        private func key(_ letter: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags, in window: NSWindow) throws
            -> NSEvent
        {
            try #require(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: mods,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: code))
        }

        /// Reload opens a page again whose script never ends, with its scripts anew, and an address typed there leads
        /// on. The keys are Kelp's meanwhile. However often that was done, the page didn't crash.
        @Test(.timeLimit(minutes: 1), arguments: ["", "/next"]) func aPageThatHangsCanBeLeft(_ next: String)
            async throws
        {
            let scripts = OSAllocatedUnfairLock(initialState: 0)
            let (server, address) = try await serving {
                if $0.contains("GET /a.js") {
                    scripts.withLock { $0 += 1 }
                    return http("window.a = 1", more: "Cache-Control: max-age=600\r\n")
                }
                return http(
                    $0.contains("GET /next") ? "<title>Next</title>" : "<title>Tides</title><script src=/a.js></script>"
                )
            }
            let rig = try AskRig(), tab = rig.tab, box = try #require(tab.view as? BrowserBox)
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
                for page in ["/", "/next"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Tides" && !tab.web.isLoading })
            #expect(rig.window.makeFirstResponder(tab.web))
            #expect(box.isHeard())
            _ = try await tab.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 0")
            #expect(rig.window.performKeyEquivalent(with: try key("e", 14, .command, in: rig.window)))
            #expect(try await waitFor { tab.asked.hangs })   // WebKit waits three seconds
            #expect(!box.isHeard() && tab.stuck.words == ["This page isn’t answering"])

            let process = try #require(tab.webProcess)
            tab.asked.crashes = [Date(), Date()]
            if next.isEmpty { tab.reloadPage(fromOrigin: true) } else { tab.load(address + next) }
            let title = next.isEmpty ? "Tides" : "Next"
            // The page that hung keeps its title until its process is gone.
            try #require(
                try await waitFor {
                    tab.webProcess.map { $0 != process } == true && tab.page.title == title && !tab.web.isLoading
                })
            #expect(try await rig.read("document.title") == title && !tab.asked.hangs)   // it answers
            #expect(tab.stuck.words.isEmpty)
            #expect(box.isHeard() && tab.failed == nil && scripts.withLock { $0 } == (next.isEmpty ? 2 : 1))
        }

        /// An address typed before anyone knew that the page hangs leads on too.
        @Test(.timeLimit(minutes: 1)) func anAddressTypedOnAHangingPageOpens() async throws {
            let (server, address) = try await serving {
                http($0.contains("GET /next") ? "<title>Next</title>" : "<title>Tides</title>")
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
                for page in ["/", "/next"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Tides" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("setTimeout(() => { for (;;); }, 0); 0")
            tab.load(address + "/next")
            #expect(!tab.asked.hangs)
            #expect(try await waitFor(20) { tab.page.title == "Next" && !tab.web.isLoading })
        }

        /// WebKit would take a page that hung from its cache, to hang once more. It comes from its site, where the
        /// fault may be put right by now, and stands in the Back list once.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aPageThatHungComesFromItsSite(fromOrigin: Bool)
            async throws
        {
            let state = OSAllocatedUnfairLock(initialState: (isRight: false, scripts: 0))
            let (server, address) = try await serving {
                let kept = "Cache-Control: max-age=600\r\n"
                if $0.contains("GET /a.js") {
                    state.withLock { $0.scripts += 1 }
                    return http("window.a = 1", more: kept)
                }
                let own = state.withLock { $0.isRight } ? "" : "<script>setTimeout(() => { for (;;); }, 0)</script>"
                return http(
                    "<title>\(own.isEmpty ? "Right" : "Hangs")</title><script src=/a.js></script>\(own)", more: kept)
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                if let pid = tab.webProcess { kill(pid, SIGKILL) }
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Hangs" && !tab.web.isLoading })
            state.withLock { $0.isRight = true }
            tab.asked.hangs = true   // as WebKit says after three seconds
            tab.reloadPage(fromOrigin: fromOrigin)
            try #require(try await waitFor { tab.page.title == "Right" && !tab.web.isLoading })
            #expect(try await rig.read("String(window.a)") == "1")   // its scripts run
            #expect(state.withLock { $0.scripts } == (fromOrigin ? 2 : 1) && !tab.web.canGoBack)
        }

        /// A page that quits comes back itself, not the address that was typed before the user went on from there.
        @Test(.timeLimit(minutes: 1)) func aPageThatQuitsComesBackWhereItWas() async throws {
            let (server, address) = try await serving {
                http($0.contains("GET /two") ? "<title>Two</title>" : "<title>One</title>")
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/two"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "One" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("location.href = '/two'; 0")
            #expect(try await waitFor { tab.page.title == "Two" && !tab.web.isLoading })
            let process = try #require(tab.webProcess)
            kill(process, SIGKILL)
            #expect(try await waitFor { tab.webProcess.map { $0 != process } == true && !tab.web.isLoading })
            #expect(tab.web.url?.path == "/two" && tab.web.backForwardList.backList.count == 1)
        }

        /// The answer to a form whose process ends isn't opened again as it was: that would send the form once more.
        @Test(.timeLimit(minutes: 1)) func aFormIsNotSentAgainAfterACrash() async throws {
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let (server, address) = try await serving { request in
                guard !request.contains("/favicon.ico") else { return http("") }
                asked.withLock { $0.append(String(request.prefix { $0 != " " })) }
                let count = asked.withLock { $0.count }
                return http("<title>Page \(count)</title><form method=post action=/pay><input name=a value=1></form>")
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/pay"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Page 1" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("document.forms[0].submit(); 0")
            #expect(try await waitFor { tab.page.title == "Page 2" && !tab.web.isLoading })
            #expect(tab.holds.posted)
            kill(try #require(tab.webProcess), SIGKILL)
            #expect(try await waitFor { tab.page.title == "Page 3" && !tab.web.isLoading })
            #expect(asked.withLock { $0 } == ["GET", "POST", "GET"] && tab.page.url?.path == "/pay")
        }

        /// A link's new tab that is stopped before anything came goes to its address again with Reload, or to the one
        /// that was typed there since.
        @Test(.timeLimit(minutes: 1)) func aStoppedLinkIsReloaded() async throws {
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let (server, address) = try await serving(slow: "GET /slow") { request in
                guard request.contains("GET /slow") else { return http("<title>Shop</title>") }
                asked.withLock { $0.append(request.split(separator: " ")[1].description) }
                return ""
            }
            let rig = try AskRig(), tab = rig.tab, place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("window.open('/slow'); 0")
            #expect(try await waitFor { place.live.count == 2 && asked.withLock { $0 } == ["/slow"] })
            let new = try #require(place.live.values.first { $0 !== tab })
            new.web.stopLoading()
            #expect(try await waitFor { !new.web.isLoading && new.web.url == nil })
            new.reloadPage()
            #expect(try await waitFor { asked.withLock { $0.count } == 2 && new.page.url?.path == "/slow" })
            new.load(address + "/slower")
            #expect(try await waitFor { asked.withLock { $0.count } == 3 })
            new.web.stopLoading()
            #expect(try await waitFor { !new.web.isLoading && new.web.url == nil })
            new.reloadPage()
            #expect(try await waitFor { asked.withLock { $0.count } == 4 })
            #expect(asked.withLock { $0 } == ["/slow", "/slow", "/slower", "/slower"])
        }

        /// A page on a card over the chats has Esc for the card, as it loads too.
        @Test func escClosesTheCardFirst() throws {
            let rig = try AskRig(), box = try #require(rig.tab.view as? BrowserBox)
            defer { rig.window.orderOut(nil) }
            var stops = 0, ways: [PlaceGlance.Way] = []
            box.stop = {
                stops += 1
                return true
            }
            box.keyDown(with: try key("\u{1B}", 53, [], in: rig.window))
            #expect(stops == 1)
            let card = PlaceGlance(rig.tab, overChats: true) { ways.append($0) }
            #expect(box.isDescendant(of: card))
            box.keyDown(with: try key("\u{1B}", 53, [], in: rig.window))
            #expect(stops == 1 && ways == [.close])
        }

        /// Esc stops a load, unless the page has a use for it. What came stays, and counts as the page.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func escStopsALoad(takes: Bool) async throws {
            let (server, address) = try await serving(slow: "GET /") { _ in
                "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 90000\r\n\r\n<title>Live</title><p>Now"
                    + "<script>addEventListener('keydown', e => { window.had = e.key; if (\(takes)) e.preventDefault() })"
                    + "</script>" + String(repeating: " ", count: 3000)
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Live" && tab.web.isLoading })
            #expect(rig.window.makeFirstResponder(tab.web))
            rig.window.sendEvent(try key("\u{1B}", 53, [], in: rig.window))
            #expect(try await waitFor { try await rig.read("window.had ?? ''") == "Escape" })
            if takes {
                _ = try await rig.read("''")
                #expect(tab.web.isLoading)
            } else {
                #expect(try await waitFor { !tab.web.isLoading })
                #expect(tab.failed == nil && tab.page.title == "Live" && tab.hasDrawn)
            }
        }
    }
}
