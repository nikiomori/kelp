import AppKit
import KelpKit
import Network
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser

extension OneAtATime {
    /// What the network lets down.
    @MainActor @Suite(.serialized) struct PageCutOffTests {
        /// A page whose connection ends before all of it came stays to be read. One with nothing on it says why.
        @Test(.timeLimit(minutes: 1), arguments: ["<title>Tides</title><p>High at six", "<title>Tides</title>"])
        func whatCameOfAPageStays(_ part: String) async throws {
            let (server, address) = try await serving { _ in
                "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 90000\r\n\r\n" + part
                    + String(repeating: " ", count: 4000)
            }
            let rig = try AskRig(), tab = rig.tab, reads = part.contains("<p>")
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { reads ? tab.page.title == "Tides" && !tab.web.isLoading : tab.failed != nil })
            _ = try await rig.read("''")   // after the page said what is on it
            #expect((tab.failed == nil && tab.meter.cover.trouble == nil) == reads)
            if reads { #expect(try await rig.read("document.body.innerText").contains("High at six")) }
        }

        /// A page that failed with the Mac off every network opens once there is one, not again and again on one that
        /// doesn't lead there.
        @Test(.timeLimit(minutes: 1), arguments: [true, false])
        func aPageThatFailedOfflineOpensByItself(wasOff: Bool) async throws {
            let (server, address) = try await serving { _ in http("<title>Tides</title><p>High at six") }
            let rig = try AskRig(), tab = rig.tab, mac = BrowserTab.network
            let (network, says) = AsyncStream<Bool>.makeStream()
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserTab.network = mac
                BrowserHistory.forget(address + "/")
            }
            BrowserTab.network = { network }
            let error = NSError(
                domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet,
                userInfo: [NSURLErrorFailingURLErrorKey: try #require(URL(string: address + "/"))])
            tab.showError(error)
            #expect(tab.failed != nil && tab.meter.cover.says?.symbol == "wifi.slash")
            let waits = try #require(tab.asked.online)
            says.yield(!wasOff)
            says.yield(true)
            await waits.value
            if wasOff {
                #expect(try await waitFor { tab.page.title == "Tides" && tab.failed == nil })
            } else {
                #expect(tab.failed != nil && tab.asked.going == nil)
            }
        }
    }
}
