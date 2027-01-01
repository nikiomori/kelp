import AppKit
import KelpKit
import TestSupport
import Testing
import WebKit
import os

@testable import AppTestKit
@testable import BuiltinBrowser

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageAddressTests {
        /// A page that goes to a site which never answers stays under its own address, so it can't pass for that site.
        /// Where the user goes shows at once.
        @Test(.timeLimit(minutes: 1)) func aPageStandsUnderItsOwnAddress() async throws {
            let asked = OSAllocatedUnfairLock(initialState: 0)
            let (server, address) = try await serving(slow: "GET /bank") {
                guard $0.contains("GET /bank") else { return http("<title>Shop</title><p>Sign in to your bank") }
                asked.withLock { $0 += 1 }
                return ""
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

            let before = asked.withLock { $0 }
            tab.load(address + "/bank")
            #expect(try await waitFor { asked.withLock { $0 } > before })   // WebKit hears no Stop before that
            tab.web.stopLoading()
            #expect(try await waitFor { tab.page.url?.path == "/shop" })
            tab.load(address + "/next")
            #expect(try await waitFor { tab.page.url?.path == "/next" && !tab.web.isLoading })
        }

        /// A link's new tab says where it goes while its site is slow, so ⌘T doesn't take it for an empty one. What the
        /// page before writes in it meanwhile stands under no site's address.
        @Test(.timeLimit(minutes: 1)) func aLinksNewTabSaysWhereItGoes() async throws {
            let (server, address) = try await serving(slow: "GET /bank") {
                $0.contains("GET /bank") ? "" : http("<title>Shop</title>")
            }
            let rig = try AskRig(), tab = rig.tab, place = rig.place
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "Shop" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("w = open('/bank'); 0")
            #expect(try await waitFor { place.live.count == 2 })
            let new = try #require(place.live.values.first { $0 !== tab }), id = try #require(place.id(of: new))
            #expect(
                try await waitFor {
                    new.page.url?.path == "/bank" && place.tabs[id]?.address.hasSuffix("/bank") == true
                })
            #expect(!new.hasDrawn)   // nothing of the page is in sight under that address

            _ = try await tab.web.evaluateJavaScript("w.document.body.innerHTML = '<h1>Your bank</h1>'; 0")
            #expect(try await waitFor { !new.hasDrawn || new.page.url?.path != "/bank" })
        }
    }
}
