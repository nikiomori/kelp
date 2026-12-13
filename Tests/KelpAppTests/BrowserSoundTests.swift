import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import BuiltinBrowser
@testable import KelpKit

// A page's sound: the speaker on its tab, the tab's mute, and the sites that are always muted.

/// The speaker shows while a page plays and stays, crossed out, on a tab the user muted. An agent's page starts muted,
/// with no mark until it plays.
@MainActor
@Test(
    arguments: [
        (false, false, nil, nil), (false, true, nil, .playing), (false, true, true, .muted),
        (false, false, true, .muted), (true, false, nil, nil), (true, true, nil, .muted), (true, true, false, .playing)
    ] as [(Bool, Bool, Bool?, TabSound?)])
func aPagesSpeaker(agent: Bool, plays: Bool, choice: Bool?, shows: TabSound?) {
    _ = testHome
    let tab = BrowserTab(uri: agent ? TabURI.agentPage("about:blank") : "about:blank", app: AppModel())
    tab.heard.playing = plays
    tab.heard.muteChoice = choice
    #expect(tab.sound == shows)
}

/// Whether WebKit has the page muted.
@MainActor private func isMuted(_ tab: BrowserTab) -> Bool { tab.web.value(forKey: "_mediaMutedState") as? Int == 1 }

/// A click on the speaker mutes the web view itself, and the next one unmutes it. This also fails on a system where
/// WebKit's own names changed.
@MainActor @Test func theSpeakerMutesThePage() async throws {
    _ = testHome
    let tab = BrowserTab(uri: "about:blank", app: AppModel())
    #expect(tab.web.responds(to: Selector(("_isPlayingAudio"))))
    #expect(!isMuted(tab))
    tab.toggleSound()
    #expect(try await waitFor { isMuted(tab) })
    tab.toggleSound()
    #expect(try await waitFor { !isMuted(tab) })
}

/// Always Mute This Site mutes the site in every tab, its subdomains too, and lets go of it when turned off.
@MainActor @Test func aSiteAlwaysMutedIsMutedInEveryTab() async throws {
    _ = testHome
    let app = AppModel()
    let tabs = ["https://radio.example/live", "https://www.radio.example/", "https://shop.example/"].map { uri in
        let tab = BrowserTab(uri: "about:blank", app: app)
        tab.web.loadHTMLString("<title>x</title>", baseURL: URL(string: uri))
        return tab
    }
    #expect(try await waitFor { tabs.allSatisfy { $0.site != nil } })
    let site = try #require(tabs[0].site)
    tabs[0].heard.muteChoice = false   // unmuted by hand before: the site's rule is newer
    tabs[0].toggleSiteMute(site)
    #expect(tabs.map(\.muted) == [true, true, false])
    #expect(try await waitFor { isMuted(tabs[1]) })
    tabs[0].toggleSiteMute(site)
    #expect(tabs.allSatisfy { !$0.muted })
}

extension OneAtATime {
    /// A click on a tab's speaker mutes the tab and doesn't choose it. The speaker takes its own room in the tab.
    @Test func aTabsSpeakerIsAButtonOfItsOwn() throws {
        let strip = TabStrip(frame: NSRect(x: 0, y: 0, width: 400, height: 40))
        var muted: [String] = [], chosen: [String] = []
        strip.onSound = { muted.append($0) }
        strip.onSelect = { chosen.append($0) }
        let quiet = TabStrip.Item(id: "t", title: "Lo-fi radio", toolTip: nil)
        var plays = quiet
        plays.sound = .playing
        strip.set([quiet], selected: nil)
        let tab = try #require(strip.buttons.first), width = tab.regularMinimum
        #expect(tab.speaker.isHidden)
        strip.set([plays], selected: nil)
        strip.layoutSubtreeIfNeeded()
        #expect(!tab.speaker.isHidden && tab.regularMinimum > width)
        let middle = tab.speaker.convert(
            NSPoint(x: tab.speaker.bounds.midX, y: tab.speaker.bounds.midY), to: tab.superview)
        #expect(tab.hitTest(middle) === tab.speaker)
        tab.speaker.onClick?()
        #expect(muted == ["t"] && chosen.isEmpty)
    }
}
