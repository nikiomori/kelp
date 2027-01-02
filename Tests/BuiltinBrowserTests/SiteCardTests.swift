import AppKit
import DesignKit
import Foundation
import TestSupport
import Testing
import WebKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

@MainActor
@Test(arguments: [
    ("https://atlas.example/", false, true, PageWay.encrypted), ("https://atlas.example/", true, true, .unchecked),
    ("https://atlas.example/", false, false, .partly), ("http://atlas.example/", false, false, .open),
    ("http://localhost:3000/", false, false, .onThisMac), ("file:///tmp/a.html", false, true, nil),
    ("about:blank", false, true, nil), (nil, false, true, nil)
])
func aPageSaysHowItCame(address: String?, trusted: Bool, allSecure: Bool, way: PageWay?) {
    #expect(PageWay.of(address.flatMap(URL.init), trusted: trusted, allSecure: allSecure) == way)
}

extension OneAtATime {
    @MainActor @Suite(.serialized) struct SiteCards {
        private func go(_ rig: AskRig, _ address: String) async throws {
            let title = UUID().uuidString
            rig.tab.web.loadHTMLString("<title>\(title)</title>", baseURL: URL(string: address))
            #expect(try await waitFor { rig.tab.page.title == title && !rig.tab.web.isLoading })
        }

        /// The site's icon opens its card, but not for an empty page nor while an agent has the page. A page without
        /// encryption has an open lock there, and can't ask for the camera at all.
        @Test(.timeLimit(minutes: 1)) func theIconOpensTheSitesCard() async throws {
            let rig = try AskRig(), tab = rig.tab, plate = tab.placeBar.plate
            defer { rig.window.orderOut(nil) }
            #expect(!plate.door.isEnabled && tab.way == nil)
            try await go(rig, "https://card.example")
            #expect(plate.door.isEnabled && plate.door.toolTip == "About This Site")
            #expect(tab.wishes == [.capture, .news, .popups])
            tab.set(.location, .allow)
            #expect(tab.wishes == SiteWish.allCases)
            plate.show(
                hold: .init(
                    logo: nil, words: "", tip: "", acts: false, take: .init(title: "", tip: nil) {}, second: nil,
                    hand: false))
            #expect(!plate.door.isEnabled)
            plate.show(hold: nil)
            #expect(plate.door.isEnabled)
            try await go(rig, "http://card.example")
            #expect(tab.way == .open && tab.wishes == [.popups])
        }

        /// The card's word for the camera is what the site gets, with no question but for Ask.
        @Test(.timeLimit(minutes: 1)) func theCameraGoesByTheCard() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            tab.web.configuration.preferences.setValue(true, forKey: "mockCaptureDevicesEnabled")   // not the Mac's
            try await go(rig, "https://lens.example")
            func asks() async throws {
                _ = try await tab.web.evaluateJavaScript(
                    """
                    window.said = ''; navigator.mediaDevices.getUserMedia({ video: true })
                        .then(() => { said = 'seen' }, e => { said = e.name }); 0
                    """)
            }
            tab.set(.capture, .allow)
            try await asks()
            #expect(try await waitFor { try await rig.read("said") == "seen" && tab.captures })
            tab.set(.capture, .never)
            #expect(tab.answer(.capture) == .never)
            #expect(try await waitFor { !tab.captures })   // it stops seeing at once
            try await asks()
            #expect(try await waitFor { try await rig.read("said") == "NotAllowedError" })
            #expect(rig.window.attachedSheet == nil)
            tab.set(.capture, .ask)
            try await asks()
            _ = try await rig.answer(false)
            #expect(try await waitFor { try await rig.read("said") == "NotAllowedError" })
            tab.set(.capture, .ask)   // chosen again, the site may ask again
            try await asks()
            _ = try await rig.answer(true)
            #expect(try await waitFor { try await rig.read("said") == "seen" })
            #expect(tab.answer(.capture) == .allow)
        }

        @Test(.timeLimit(minutes: 1)) func notificationsGoByTheCard() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            try await go(rig, "https://bell.example")
            for (answer, word) in [(SiteAnswer.never, "denied"), (.allow, "granted"), (.ask, "default")] {
                SiteList.news.set("bell.example", false, rig.app)
                tab.setNews("bell.example", answer)
                #expect(tab.answer(.news) == answer && tab.tellsNews == (answer == .allow))
                try await go(rig, "https://bell.example")
                #expect(try await rig.read("Notification.permission") == word)
            }
        }

        /// Allowed notifications load the page again to tell it, but not over a text typed on it.
        @Test(.timeLimit(minutes: 1), arguments: [false, true]) func aTypedTextIsWorthMoreThanTheNews(typed: Bool)
            async throws
        {
            let rig = try AskRig(), tab = rig.tab
            defer {
                rig.window.orderOut(nil)
                SiteList.news.set("bell.example", false, rig.app)
            }
            try await go(rig, "https://bell.example")
            _ = try await tab.web.evaluateJavaScript("window.mark = 'here'; 0")
            if typed { tab.holds.typed = [try #require(await tab.frameNow())] }
            tab.set(.news, .allow)
            #expect(tab.answer(.news) == .allow)
            if typed {
                #expect(try await rig.read("window.mark ?? ''") == "here" && !tab.web.isLoading)
            } else {
                #expect(try await waitFor { try await rig.read("window.mark ?? ''").isEmpty })
            }
        }

        /// A card that is still up when its page goes to another site gives that one nothing.
        @Test(.timeLimit(minutes: 1)) func aCardIsForItsOwnSite() async throws {
            let rig = try AskRig(), tab = rig.tab
            defer { rig.window.orderOut(nil) }
            try await go(rig, "https://mine.example")
            let card = SiteCard(tab: tab, site: "mine.example", way: .encrypted, wishes: tab.wishes) {}
            card.answer(to: .capture).wrappedValue = .allow
            #expect(tab.answer(.capture) == .allow)
            try await go(rig, "https://other.example")
            card.answer(to: .capture).wrappedValue = .allow
            #expect(tab.answer(.capture) == .ask && !SiteList.capture.has("camera other.example", rig.app))
        }
    }
}
