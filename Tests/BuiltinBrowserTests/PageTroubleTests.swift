import AppKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

// What stands in place of a page that doesn't open.

/// The title says what happened, and only a certificate can be passed over.
@Test(
    arguments: [
        ("http://localhost:5173/", NSURLErrorCannotConnectToHost, "Nothing answers at localhost:5173", .server),
        ("http://localhost/", NSURLErrorCannotConnectToHost, "Nothing answers at localhost", .site),   // no port
        ("https://tides.example/a", NSURLErrorCannotConnectToHost, "Nothing answers at tides.example", .site),
        ("https://tides.example/", NSURLErrorNotConnectedToInternet, "You’re offline", .site),
        ("https://tdies.example/", NSURLErrorCannotFindHost, "There’s no site at tdies.example", .site),
        ("https://tides.example/", NSURLErrorTimedOut, "tides.example took too long to answer", .site),
        (
            "https://a.example/", NSURLErrorServerCertificateHasBadDate, "This site’s certificate has expired",
            .certificate
        ),
        (
            "https://a.example/", NSURLErrorServerCertificateUntrusted, "This site’s certificate can’t be checked",
            .certificate
        ),
        ("https://a.example/", NSURLErrorHTTPTooManyRedirects, "Can’t open this page", .site)
    ] as [(String, Int, String, PageTrouble.Kind)])
func aFailedPageSaysWhatHappened(address: String, code: Int, title: String, kind: PageTrouble.Kind) {
    let error = NSError(domain: NSURLErrorDomain, code: code), url = URL(string: address)
    let trouble = PageTrouble.of(error, at: url)
    #expect(trouble.title == title && trouble.kind == kind && !trouble.text.isEmpty)
    #expect(PageTrouble.of(error, at: url, isCut: true).title == "This tab is set to Offline")
}

/// The safe way out of a site that can't be trusted comes first. With nothing behind the page it closes the tab.
@MainActor @Test func theSafeWayOutComesFirst() {
    func names(_ tab: BrowserTab, _ code: Int, at address: String) -> [String] {
        let error = NSError(domain: NSURLErrorDomain, code: code)
        return tab.ways(out: .of(error, at: URL(string: address))).map(\.title)
    }
    let app = AppModel(), place = BrowserPlace(app), site = "https://tides.example/"
    let tab = BrowserTab(uri: PlaceTabs.blank, app: app, home: place)
    #expect(names(tab, NSURLErrorServerCertificateUntrusted, at: site) == ["Close Tab", "Open Anyway"])
    #expect(names(tab, NSURLErrorTimedOut, at: site) == ["Try Again"])
    #expect(names(tab, NSURLErrorCannotConnectToHost, at: "http://localhost:5173/") == ["Try Now"])
    let besideAnAgent = BrowserTab(uri: PlaceTabs.blank, app: app)
    #expect(names(besideAnAgent, NSURLErrorServerCertificateUntrusted, at: site) == ["Close Tab", "Open Anyway"])
    let agents = BrowserTab(uri: TabURI.agentPage(PlaceTabs.blank), app: app)
    #expect(names(agents, NSURLErrorServerCertificateUntrusted, at: site) == ["Try Again"])
}

/// Fingers on it scroll the page under it, which knows a swipe.
@MainActor @Test func aSwipeOverTheTroubleIsThePages() throws {
    final class Page: NSView {
        var heard = 0
        override func scrollWheel(with event: NSEvent) { heard += 1 }
    }
    let page = Page(), host = PageTroubleHost(rootView: PageTroubleView(trouble: .crashes, ways: []))
    host.web = page
    let swipe = try #require(
        CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 9, wheel3: 0))
    host.scrollWheel(with: try #require(NSEvent(cgEvent: swipe)))
    #expect(page.heard == 1)
}

extension OneAtATime {
    /// An agent's page is held out of view while it works. What failed there, or before, is said once it is back.
    @MainActor @Test(arguments: [true, false]) func thePageComesBackWithItsTrouble(failsAway: Bool) throws {
        let rig = try AskRig(), tab = rig.tab
        defer { rig.window.orderOut(nil) }
        if !failsAway { tab.show(.crashes) }
        tab.park = PagePark(tab.web)
        if failsAway { tab.show(.crashes) }
        tab.leavePark()
        rig.window.layoutIfNeeded()
        let view = try #require(tab.meter.cover.trouble as? PageTroubleHost)
        #expect(view.window === rig.window && view.frame == tab.web.frame && view.frame.width > 100)
        #expect(view.web === tab.web && view.superview?.subviews.filter { $0 is PageTroubleHost }.count == 1)
        tab.show(nil)
        tab.placeWeb()
        #expect(tab.meter.cover.trouble == nil && view.superview == nil && !tab.web.isAccessibilityHidden())
    }

    /// It stands over the page until another comes, and its button tries again.
    @MainActor @Test(.timeLimit(minutes: 1)) func theTroubleGoesOnceAPageComes() async throws {
        let (free, address) = try await serving { _ in "" }   // a port nobody has
        free.cancel()
        let port = try #require(URL(string: address)?.port)
        let rig = try AskRig(), tab = rig.tab
        defer { rig.window.orderOut(nil) }
        tab.load("http://localhost:\(port)/")
        #expect(try await waitFor(20) { tab.meter.cover.trouble != nil && !tab.web.isLoading })
        let view = try #require(tab.meter.cover.trouble)
        rig.window.layoutIfNeeded()
        #expect(view.superview === tab.web.superview && view.frame == tab.web.frame && view.frame.width > 100)
        #expect(tab.web.isAccessibilityHidden())
        tab.web.loadHTMLString("<title>Tide</title>", baseURL: URL(string: "https://tides.example"))
        #expect(try await waitFor { tab.page.title == "Tide" })
        #expect(tab.meter.cover.trouble == nil && view.superview == nil && !tab.web.isAccessibilityHidden())
    }
}
