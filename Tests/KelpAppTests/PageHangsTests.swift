import AppKit
import KelpKit
import Network
import TestSupport
import Testing
import WebKit
import os

@testable import BuiltinBrowser
@testable import KelpApp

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

        /// Reload opens a page again whose script never ends, and an address typed there leads on. The keys are Kelp's
        /// meanwhile.
        @Test(.timeLimit(minutes: 1), arguments: ["", "/next"]) func aPageThatHangsCanBeLeft(_ next: String)
            async throws
        {
            let (server, address) = try await serving {
                http($0.contains("GET /next") ? "<title>Next</title>" : "<title>Tides</title>")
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
            #expect(!box.isHeard())

            if next.isEmpty { tab.reloadPage() } else { tab.load(address + next) }
            let title = next.isEmpty ? "Tides" : "Next"
            #expect(try await waitFor { !tab.asked.hangs && tab.page.title == title && !tab.web.isLoading })
            #expect(try await rig.read("document.title") == title)   // it answers
            #expect(box.isHeard() && tab.failed == nil)
        }

        /// The answer to a form whose process ends isn't opened again as it was: that would send the form once more.
        @Test(.timeLimit(minutes: 1)) func aFormIsNotSentAgainAfterACrash() async throws {
            let asked = OSAllocatedUnfairLock(initialState: [String]())
            let (server, address) = try await serving { request in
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

        /// A link's new tab that is stopped before anything came goes to its address again with Reload.
        @Test(.timeLimit(minutes: 1)) func aStoppedLinkIsReloaded() async throws {
            let asked = OSAllocatedUnfairLock(initialState: 0)
            let (server, address) = try await serving(slow: "GET /slow") {
                guard $0.contains("GET /slow") else { return http("<title>Shop</title>") }
                asked.withLock { $0 += 1 }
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
            #expect(try await waitFor { place.live.count == 2 && asked.withLock { $0 } == 1 })
            let new = try #require(place.live.values.first { $0 !== tab })
            new.web.stopLoading()
            #expect(try await waitFor { !new.web.isLoading && new.web.url == nil })
            new.reloadPage()
            #expect(try await waitFor { asked.withLock { $0 } == 2 && new.page.url?.path == "/slow" })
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
