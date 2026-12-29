import AppKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import KelpApp

@Test(
    arguments: [
        ("https://a.b/x#two", "https://a.b/x#one", true), ("https://a.b/x#two", "https://a.b/x", true),
        ("https://a.b/x?v=2", "https://a.b/x?v=1", false), ("https://a.b/#/mail", "https://a.b/#/notes", false),
        ("https://a.b/#!/mail", "https://a.b/", false), ("https://a.b/y", "https://a.b/x", false)
    ])
func aPartOfAPageIsNoPageOfItsOwn(url: String, other: String, same: Bool) throws {
    #expect(BrowserTab.isPart(try #require(URL(string: url)), of: try #require(URL(string: other))) == same)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct PageStepsTests {
        /// A site that goes to its next page without loading it has both in the history, each by its name.
        @Test(.timeLimit(minutes: 1)) func aPageShownWithoutALoadIsInTheHistory() async throws {
            let (server, address) = try await serving { _ in http("<title>First</title><h1 id=low>Low</h1>") }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/watch", "/watch?at=30"] { BrowserHistory.forget(address + page) }
            }
            func here() -> [String] { BrowserHistory.urls.filter { $0.hasPrefix(address) } }
            func run(_ script: String) async throws { _ = try await tab.web.evaluateJavaScript(script + "; 0") }
            tab.load(address)
            #expect(try await waitFor { here().count == 1 })
            try await run("history.pushState({}, '', '/watch')")
            try await run("document.title = 'Second'")   // as sites do: a moment later
            #expect(try await waitFor { here().first == address + "/watch" })
            #expect(BrowserHistory.titles[address + "/watch"] == "Second")

            // Another address for the same place, and a part of the page, are no pages of their own.
            try await run("history.replaceState({}, '', '/watch?at=30')")
            #expect(try await waitFor { tab.web.url?.query == "at=30" })
            tab.noteStep()
            try await run("location.hash = 'low'")
            #expect(try await waitFor { tab.web.url?.fragment == "low" })
            tab.noteStep()
            #expect(here().count == 2)

            tab.web.goBack()   // from the part
            // Its address is told before it's there, and Back in between would lead to the same place.
            #expect(
                try await waitFor {
                    tab.web.backForwardList.currentItem?.url.query == "at=30"
                        && tab.web.backForwardList.currentItem?.url.fragment == nil
                })
            tab.web.goBack()
            #expect(try await waitFor { tab.web.url?.path != "/watch" })
            #expect(try await waitFor { here().first?.hasSuffix("/watch") == false })   // gone to again: it's first
        }

        /// Searched, the history has every page of a site that tells them apart after the `?`. A page removed from it
        /// goes with the places on it, or the next of them would take its row.
        @Test func aSitesPagesAreFoundAndForgotten() throws {
            let rig = try AskRig(), one = "https://films.example/watch?v=1", two = "https://films.example/watch?v=2"
            defer {
                rig.window.orderOut(nil)
                for page in [one, two] { BrowserHistory.forget(page) }
            }
            for (page, title) in [(one, "One"), (two, "Two"), (one + "#t=30", "One")] {
                BrowserHistory.visited(try #require(URL(string: page)), title: title)
            }
            #expect(
                rig.place.historyRows("films.example")
                    == [.visited(one + "#t=30", title: "One"), .visited(two, title: "Two")])
            #expect(rig.place.historyRows("films two") == [.visited(two, title: "Two")])
            BrowserHistory.forget(one + "#t=30")
            #expect(rig.place.historyRows("films.example") == [.visited(two, title: "Two")])
        }

        /// A page is in the history once it is there, though it may never end loading.
        @Test(.timeLimit(minutes: 1)) func aPageThatNeverEndsLoadingIsInTheHistory() async throws {
            let (server, address) = try await serving(slow: "GET /") { _ in
                "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 90000\r\n\r\n<title>Live</title><p>Now"
                    + String(repeating: " ", count: 2000)
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                BrowserHistory.forget(address + "/")
            }
            tab.load(address)
            #expect(try await waitFor { BrowserHistory.titles[address + "/"] == "Live" })
            #expect(tab.web.isLoading)
        }

        /// One that goes on before all of it came doesn't note the address that it goes to, which may never answer.
        @Test(.timeLimit(minutes: 1)) func anAddressThatNeverAnswersIsNotInTheHistory() async throws {
            let (server, address) = try await serving(slow: "GET /bank") {
                $0.contains("GET /bank")
                    ? "" : http("<title>Shop</title><script>setTimeout(() => { location = '/bank' }, 300)</script>")
            }
            let rig = try AskRig(), tab = rig.tab
            defer {
                server.cancel()
                rig.window.orderOut(nil)
                for page in ["/", "/bank"] { BrowserHistory.forget(address + page) }
            }
            tab.load(address)
            #expect(try await waitFor { tab.web.url?.path == "/bank" })
            tab.noteSoon()
            try await Task.sleep(for: .milliseconds(1300))   // it notes after a second
            #expect(!BrowserHistory.urls.contains(address + "/bank"))
        }

        /// Nor what is gone to in a private tab.
        @Test(.timeLimit(minutes: 1)) func aPrivatePageShownWithoutALoadIsNotNoted() async throws {
            let (server, address) = try await serving { _ in http("<title>First</title>") }
            let rig = try AskRig()
            defer {
                server.cancel()
                rig.window.orderOut(nil)
            }
            rig.place.newPrivateTab()
            let tab = try #require(rig.place.frontPage)
            tab.load(address)
            #expect(try await waitFor { tab.page.title == "First" && !tab.web.isLoading })
            _ = try await tab.web.evaluateJavaScript("history.pushState({}, '', '/watch'); 0")
            #expect(try await waitFor { tab.web.url?.path == "/watch" })
            tab.noteStep()
            #expect(!BrowserHistory.urls.contains { $0.hasPrefix(address) })
        }
    }
}
