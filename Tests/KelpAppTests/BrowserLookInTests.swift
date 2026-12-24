import AppKit
import Core
import TestSupport
import Testing
import WebKit

@testable import BuiltinBrowser
@testable import DesignKit
@testable import KelpApp
@testable import KelpKit

// The card that shows a pinned tab's page while the pointer rests on the tab.

extension OneAtATime {
    /// It has the page as it is now, and goes with the pointer. A tab in front, one that sleeps and a loose one have
    /// none, and pointing wakes and moves nothing.
    @Test(.timeLimit(minutes: 1)) func pointingAtAPinnedTabShowsItsPage() async throws {
        let rig = try AskRig(), place = rig.place
        defer { rig.window.orderOut(nil) }
        rig.window.setContentSize(NSSize(width: 1000, height: 700))
        let id = try #require(place.tabs.front), page = rig.tab
        place.pages.layoutSubtreeIfNeeded()
        page.web.loadHTMLString(
            "<title>Week</title><body style='background:#f00'></body>", baseURL: URL(string: "https://cal.example/"))
        #expect(try await waitFor(40) { page.page.title == "Week" && !page.web.isLoading })
        place.tabs.pin(id, tile: true)
        #expect(place.lookIn.page(id) == nil)   // it is on screen
        let other = place.tabs.open("about:blank#other")
        #expect(place.lookIn.page(other) == nil && place.lookIn.page(id) === page)
        let spot = try #require(place.tabs.index(id)), kept = place.tabs.pages[spot]
        (place.tabs.pages[spot].tile, place.tabs.pages[spot].pinnedAt) = (false, nil)   // a loose one has none
        #expect(place.lookIn.page(id) == nil && place.live[id] === page)
        place.tabs.pages[try #require(place.tabs.index(id))] = kept

        place.side.update()
        let row = try #require(place.side.tabs[id])
        #expect(row.toolTip == nil)   // the card says it
        _ = try await page.web.callAsyncJavaScript(
            "document.body.style.background = '#00f'", contentWorld: .page)   // it changed out of sight
        row.onHover?(true)
        #expect(try await waitFor { place.lookIn.card.isShown })
        let shown = try #require(place.lookIn.card.popover.contentViewController?.view)
        func picture(_ view: NSView) throws -> NSColor {
            let rep = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return try #require(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 3)?.usingColorSpace(.sRGB))
        }
        let colour = try picture(shown)
        #expect(colour.blueComponent > 0.8 && colour.redComponent < 0.3)
        #expect(place.tabs.front == other && place.live[id] === page)
        let side = rig.window.convertToScreen(place.side.convert(place.side.bounds, to: nil))
        #expect(try #require(shown.window).frame.intersection(side).width < 20)   // the other icons stay in reach
        row.onHover?(false)
        #expect(try await waitFor { !place.lookIn.card.isShown })

        row.onHover?(true)
        #expect(try await waitFor { place.lookIn.card.isShown })
        row.onPress?([])   // a press shows the page itself
        #expect(!place.lookIn.card.isShown && place.tabs.front == id)
        place.tabs.front = other
        place.sleep(page)
        #expect(place.lookIn.page(id) == nil)
        place.side.update()
        #expect(row.toolTip?.contains("Week") == true)

        // It goes when its space is shut, also while another one shows.
        place.tabs.front = id
        #expect(try await waitFor { place.live[id]?.web.isLoading == false && place.live[id]?.web.url != nil })
        place.pages.layoutSubtreeIfNeeded()
        place.tabs.front = other
        place.side.update()
        try #require(place.side.tabs[id]).onHover?(true)
        #expect(try await waitFor { place.lookIn.card.isShown })
        let home = place.all.current
        place.all.add("Open")
        #expect(place.lookIn.card.isShown)
        place.setLock(of: home, to: true)
        #expect(!place.lookIn.card.isShown)
    }
}
