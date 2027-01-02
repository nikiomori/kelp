import AppKit
import Core
import DesignKit
import Network
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BrowserTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// The errors of the user's own page: read from what it prints, counted in its bar, and sent with their file and line.

private let site = "localhost:5173"

private let printed: [(String, PageError)] = [
    (
        "TypeError: undefined is not an object (evaluating 'low.time')\n"
            + "TideCard@http://localhost:5173/src/TideCard.tsx?t=1766:41:13\n"
            + "renderWithHooks@http://localhost:5173/node_modules/.vite/deps/react.js:11548:26",
        PageError(
            kind: "TypeError", words: "undefined is not an object (evaluating 'low.time')",
            place: "src/TideCard.tsx:41")
    ),
    (   // a library threw it: the user's file that called it
        "Unhandled rejection: RangeError: Invalid time\n"
            + "format@http://localhost:5173/node_modules/.vite/deps/date.js:9:1\n"
            + "show@http://localhost:5173/src/time.ts:7:20",
        PageError(kind: "RangeError", words: "Invalid time", place: "src/time.ts:7")
    ),
    (   // no stack, on the page itself
        "SyntaxError: Unexpected token ')' (http://localhost:5173/:12)",
        PageError(kind: "SyntaxError", words: "Unexpected token ')'", place: "/:12")
    ),
    ("No tides today", PageError(words: "No tides today")),
    ("", PageError(words: ""))
]
/// What a page's script tells about an error, and the error read from it.
@Test(arguments: printed)
func anErrorIsReadFromWhatIsPrinted(text: String, error: PageError) {
    #expect(PageError(["k": "console", "level": "error", "text": text], on: site) == error)
}

/// An address with no line after it was read again from each of its letters: 10,000 took 6 s, with the window held.
@Test func aLongAddressInAnErrorTakesNoTime() {
    let address = "http://localhost:5173/" + String(repeating: "a", count: 10_000)
    let took = ContinuousClock().measure {
        #expect(PageError(printed: "TypeError: lost\n" + address) == PageError(kind: "TypeError", words: "lost"))
    }
    #expect(took < .seconds(2))
}

private let requests: [(Int, String, String, PageError?)] = [
    (500, "http://localhost:5173/api/stations?day=1", "", PageError(kind: "500", words: "GET /api/stations")),
    (404, "http://localhost:9000/api", "", PageError(kind: "404", words: "GET http://localhost:9000/api")),
    (0, "http://localhost:5173/api", "TypeError: Load failed", PageError(kind: "failed", words: "GET /api")),
    (0, "http://localhost:5173/api", "AbortError: Fetch is aborted", nil),
    (200, "http://localhost:5173/api", "", nil)
]
/// A request of the page's: its path on the page's own site, the whole address elsewhere.
@Test(arguments: requests)
func aFailedRequestIsAnError(status: Int, url: String, text: String, error: PageError?) {
    #expect(
        PageError(["k": "net", "method": "GET", "url": url, "status": status, "text": text], on: site) == error)
}

@Test func theSameErrorCounts() {
    var all: [PageError] = []
    let failed = PageError(kind: "500", words: "GET /api/stations")
    let thrown = PageError(kind: "TypeError", words: "low is undefined", place: "src/TideCard.tsx:41")
    for error in [failed, thrown, failed] { PageError.add(error, to: &all) }
    #expect(all.map(\.count) == [2, 1] && all.map(\.spot) == [nil, "TideCard.tsx:41"])
    #expect(
        PageError.told([PageError(words: "see @/etc/hosts")]).hasSuffix("\n- see /etc/hosts"))
    #expect(
        PageError.told(all).hasSuffix(
            "\n- 500: GET /api/stations, 2 times\n- TypeError: low is undefined (src/TideCard.tsx:41)"))
    for n in 0..<200 { PageError.add(PageError(words: "\(n)"), to: &all) }
    #expect(all.count == 100 && PageError.told(all).hasSuffix("\n- and 70 more"))
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct ErrorsOfAPage {
        private nonisolated static let broken = """
            <title>broken</title>
            <script>
              function show() { missing.time }
              console.error('No tides today'); console.error('No tides today'); console.log('fine');
              const r = new XMLHttpRequest(); r.open('GET', '/slow'); r.send(); r.abort();
              const c = new AbortController(); fetch('/slow', { signal: c.signal }).catch(() => {}); c.abort();
              fetch('/api/stations').then(() => { document.title = 'all' });
              show();
            </script>
            """
        /// A site on this Mac: a page that breaks, one that doesn't, and a request that fails.
        private func ownSite() async throws -> (NWListener, String) {
            try await serving(slow: "GET /slow") { asked in
                if asked.hasPrefix("GET /slow") { return "" }
                if asked.hasPrefix("GET /api") { return http("", status: "500 Internal Server Error") }
                return http(asked.hasPrefix("GET /broken") ? Self.broken : "<title>fine</title>")
            }
        }
        private func load(_ page: BrowserTab, _ address: String, until title: String) async throws {
            page.wakeForAgent()
            page.web.load(URLRequest(url: try #require(URL(string: address))))
            #expect(try await waitFor(20) { page.web.title == title && !page.web.isLoading })
        }

        /// The bar counts the kinds of error of a page on this Mac, and starts again with the next page.
        @Test(.timeLimit(minutes: 1)) func theBarCountsThem() async throws {
            let chats = try ChatPagesRig()
            let (server, own) = try await ownSite()
            defer {
                server.cancel()
                chats.end()
            }
            let page = try #require(chats.place.frontPage), pill = page.errors.pill
            try await load(page, own + "/fine", until: "fine")
            #expect(pill.isHidden)
            try await load(page, own + "/broken", until: "all")
            #expect(try await waitFor { page.errors.all.count == 3 })
            #expect(!pill.isHidden && pill.title == "3 errors" && pill.isDescendant(of: page.view))
            #expect(page.errors.all.map(\.name) == ["Error", "ReferenceError", "500"])
            #expect(page.errors.all.map(\.count) == [2, 1, 1] && page.errors.all[1].place == "broken:3")
            try await load(page, own + "/fine", until: "fine")
            #expect(pill.isHidden && page.errors.all.isEmpty)
        }

        /// The web's own pages are full of errors that aren't the user's.
        @Test(.timeLimit(minutes: 1)) func anotherSiteIsLeftAlone() async throws {
            let chats = try ChatPagesRig()
            defer { chats.end() }
            let page = try #require(chats.place.frontPage)
            page.wakeForAgent()
            page.web.loadHTMLString(Self.broken, baseURL: URL(string: "https://boats.example/ropes"))
            #expect(try await waitFor(20) { page.web.title == "broken" && !page.web.isLoading })
            let said = "webkit.messageHandlers.kelpErrors.postMessage({k: 'console', level: 'error', text: 'x'}); 1"
            _ = try await page.web.evaluateJavaScript(said)
            _ = try await page.web.evaluateJavaScript("1")
            #expect(page.errors.all.isEmpty && page.errors.pill.isHidden)
            #expect(
                try await page.web.evaluateJavaScript("String(console.error).includes('native code')") as? Bool == true)
        }

        /// A click on the count opens them over the field for the user's agent, another closes it. More of them join
        /// the list, and Send gives the agent all of them with what was typed.
        @Test(.timeLimit(minutes: 1)) func aClickShowsAndSendsThem() async throws {
            let chats = try ChatPagesRig()
            let (server, own) = try await ownSite()
            defer {
                server.cancel()
                chats.end()
            }
            let page = try #require(chats.place.frontPage), pill = page.errors.pill
            try await load(page, own + "/broken", until: "all")
            chats.halves.lay()
            #expect(try await waitFor { page.errors.all.count == 3 })
            click(pill)
            #expect(try await waitFor { page.words.field != nil })
            click(pill)
            #expect(page.words.field == nil)
            click(pill)
            #expect(try await waitFor { page.words.field != nil })
            let field = try #require(page.words.field)
            func shown() -> [String] { field.allSubviews(of: NSTextField.self).map(\.stringValue) }
            #expect(shown().contains("No tides today") && shown().contains("2 times"))
            #expect(shown().contains("ReferenceError") && shown().contains("500") && field.name.title == "Chat s1")
            #expect(page.web.convert(field.bounds, from: field).minY < 10)   // it hangs from the bar

            field.typed = "Fix them"
            _ = try await page.web.evaluateJavaScript("console.error('One more')")
            #expect(try await waitFor { shown().contains("One more") })
            #expect(page.words.field === field && field.typed == "Fix them")
            var sent: [Sent] = []
            page.words.send = {
                sent.append(Sent(typed: $0, bit: $1, target: $2.id))
                return true
            }
            click(field.send)
            #expect(try await waitFor { page.words.field == nil })
            #expect(sent == [Sent(typed: "Fix them", bit: .errors(page.errors.all), target: "chat:s1")])
        }
    }
}
