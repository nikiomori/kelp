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

/// A tab too narrow for its speaker, one of four on a row, has it again once the list is wider.
@MainActor @Test func theSpeakerIsBackWhenThereIsRoom() throws {
    _ = testHome
    let tab = PlaceTab()
    tab.paired = true
    tab.frame.size = NSSize(width: 40, height: 24)
    let live = BrowserTab(uri: "about:blank", app: AppModel())
    live.heard.playing = true
    tab.show(.init(id: "a", address: "about:blank"), selected: false, icon: NSImage(), live: live, mark: nil)
    tab.layoutSubtreeIfNeeded()
    let speaker = try #require(tab.subviews.first { $0.toolTip == TabSound.playing.action })
    #expect(speaker.isHidden)
    tab.frame.size.width = 240
    tab.needsLayout = true
    tab.layoutSubtreeIfNeeded()
    #expect(!speaker.isHidden)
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

/// Going to the agents floats the video being watched, and coming back puts it in its page again; what is silent,
/// small, scrolled away or an agent's stays, and so does one the user floated.
@MainActor
@Test(
    .timeLimit(minutes: 1),
    arguments: [
        ("", "about:blank", "picture-in-picture", "inline"),
        ("v.muted = true", "about:blank", "inline", "inline"), ("v.stopped = true", "about:blank", "inline", "inline"),
        ("v.width = 120", "about:blank", "inline", "inline"),
        ("v.style.marginTop = '4000px'", "about:blank", "inline", "inline"),
        ("", TabURI.agentPage("about:blank"), "inline", "inline"),
        ("v.webkitSetPresentationMode('picture-in-picture')", "about:blank", "picture-in-picture", "picture-in-picture")
    ])
func theWatchedVideoComesAlong(first: String, uri: String, away: String, back: String) async throws {
    _ = testHome
    let tab = BrowserTab(uri: uri, app: AppModel())
    tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    // A player that only says what it was told: a real one would put a window on the screen.
    tab.web.loadHTMLString(
        """
        <title>Tides</title><video id=v width=640 height=360></video><script>
        let mode = 'inline';
        Object.defineProperty(v, 'paused', { get: () => v.stopped === true });
        Object.defineProperty(v, 'webkitPresentationMode', { get: () => mode });
        v.webkitSetPresentationMode = to => { mode = to; };
        \(first)
        </script>
        """, baseURL: URL(string: "https://a.example"))
    #expect(try await waitFor(40) { tab.page.title == "Tides" && !tab.web.isLoading })
    func mode() async throws -> String? { try await tab.web.evaluateJavaScript("mode") as? String }
    tab.floatWatched(true)
    #expect(await (tab.floating?.value ?? false) == (away != back))
    #expect(try await mode() == away)
    tab.floatWatched(false)
    _ = await tab.floating?.value
    #expect(try await mode() == back)
    tab.floatWatched(true)
    tab.floatWatched(false)   // back before the page said a word
    _ = await tab.floating?.value
    #expect(try await mode() == back)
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
