import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// How a page runs: what reaches its tab, the bar's word, and the card's rows.

@MainActor private func opened(_ app: AppModel = AppModel(), _ url: String = "http://localhost/shop") async throws
    -> BrowserTab
{
    _ = testHome
    let tab = BrowserTab(uri: "about:blank", app: app)
    tab.web.loadHTMLString("<title>Shop</title><button>Buy</button>", baseURL: URL(string: url))
    #expect(try await waitFor { tab.page.url?.absoluteString == url && !tab.web.isLoading })
    return tab
}

@MainActor private func post(_ readings: String, _ tab: BrowserTab, _ world: WKContentWorld) async throws {
    _ = try await tab.web.callAsyncJavaScript(
        "window.webkit.messageHandlers.kelpReadings.postMessage(\(readings))", contentWorld: world)
}

/// The bar says Slow while a reading is bad, with what is slow in its tooltip, and goes quiet on the next page. The
/// page's own scripts can't post a reading.
@MainActor @Test func theBarSaysSlowOnlyOfASlowPage() async throws {
    let tab = try await opened()
    #expect(tab.meter.button.isEnabled && tab.meter.slow.isHidden)
    await #expect(throws: (any Error).self) { try await post("{answers: 620}", tab, .page) }
    try await post("{opens: 600}", tab, BrowserTab.world)
    try await post("{answers: 620}", tab, BrowserTab.world)
    #expect(try await waitFor { !tab.meter.slow.isHidden })
    #expect(tab.meter.slow.toolTip == "Slow to answer" && tab.readings.opens == 600)

    tab.web.loadHTMLString("<title>Shop</title>", baseURL: URL(string: "http://localhost/shop"))   // the same page again
    #expect(try await waitFor { tab.readings.openedBefore == 600 })
    #expect(tab.readings.answers == nil)
    #expect(try await waitFor { tab.meter.slow.isHidden })
    tab.web.loadHTMLString("<title>Docs</title>", baseURL: URL(string: "http://localhost/docs"))
    #expect(try await waitFor { tab.page.url?.path == "/docs" && !tab.web.isLoading })
    #expect(try await waitFor { tab.readings.openedBefore == nil })
}

/// An empty tab has nothing to read.
@MainActor @Test func anEmptyTabsCardStaysShut() {
    _ = testHome
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    #expect(!tab.meter.button.isEnabled)
}

/// `kelp browser info` says what the page's process weighs. This also fails on a system where WebKit's own name for the
/// process changed.
@MainActor @Test func infoWeighsThePage() async throws {
    let tab = try await opened()
    let runs = try #require(try await tab.browse(.info, .object([:]))["runs"]?.string)
    #expect(runs.contains(/weighs [1-9]\d* MB \(good\), \d+% CPU/))
}

/// The card's verdict and rows. A reading that isn't there yet says so, and what opening took before stands in for the
/// word.
@Test func theCardsRows() {
    var readings = PageReadings()
    #expect(readings.verdict == ("Runs well", false))
    #expect(readings.rows.map(\.value) == [nil, nil, nil, nil])
    #expect(readings.rows.map(\.word) == ["not seen yet", "no click yet", "not seen yet", ""])
    readings.opens = 840
    readings.answers = 90
    readings.moves = 58.4
    readings.memory = 210 * 1_048_576
    readings.cpu = 3.1
    #expect(readings.rows.map(\.value) == ["0.8 s", "90 ms", "58 of 60", "210 MB"])
    #expect(readings.rows.map(\.word) == ["good", "good", "smooth", "3% CPU"])
    readings.openedBefore = 40
    #expect(readings.rows[0].word == "was 40 ms")
    readings.memory = 2 * 1_073_741_824
    #expect(readings.verdict == ("Heavy", true) && readings.slow == nil)   // heavy isn't slow: the bar stays quiet
    readings.moves = 12
    #expect(readings.verdict == ("Jerky", true))
    readings.opens = 5000
    #expect(readings.verdict == ("Slow to open", true))
    readings.answers = 620
    #expect(readings.verdict == ("Slow to answer", true))
}
