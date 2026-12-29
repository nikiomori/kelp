import AppKit
import KelpKit
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import KelpApp

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageAddressTests {
        /// A page that goes to a site which never answers stays under its own address, so it can't pass for that site.
        /// Where the user goes shows at once.
        @Test(.timeLimit(minutes: 1)) func aPageStandsUnderItsOwnAddress() async throws {
            let (server, address) = try await serving(slow: "GET /bank") {
                $0.contains("GET /bank") ? "" : http("<title>Shop</title><p>Sign in to your bank")
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            func shown() -> String { tab.address.whole?() ?? tab.address.stringValue }
            tab.load(address + "/shop")
            #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading && tab.hasDrawn })
            _ = try await tab.web.evaluateJavaScript("location = '/bank'; 0")
            #expect(try await waitFor { tab.web.url?.path == "/bank" && tab.web.isLoading })
            #expect(tab.page.url?.path == "/shop" && shown().hasSuffix("/shop"))

            tab.load(address + "/bank")
            #expect(tab.page.url?.path == "/bank" && shown().hasSuffix("/bank"))
            // The page goes elsewhere meanwhile: that is its own choice again.
            _ = try await tab.web.evaluateJavaScript("location = '/bank?mine'; 0")
            #expect(try await waitFor { tab.web.url?.query == "mine" })
            #expect(try await waitFor { tab.page.url?.path == "/shop" && shown().hasSuffix("/shop") })

            tab.load(address + "/bank")
            #expect(
                try await waitFor {
                    tab.web.stopLoading()   // WebKit doesn't hear one in the moment the load begins
                    return tab.page.url?.path == "/shop"
                })
            tab.load(address + "/next")
            #expect(try await waitFor { tab.page.url?.path == "/next" && !tab.web.isLoading })
        }
    }
}
