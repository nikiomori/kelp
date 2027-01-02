import AppKit
import Core
import TestSupport
import Testing
import WebKit
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinBrowser
@_spi(Window) @testable import KelpKit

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
    tab.show(.init(id: "a", address: "about:blank"), sight: .none, icon: NSImage(), live: live, mark: nil)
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

/// A page with a player that only says what it was told: a real one would put a window on the screen.
func playerPage(_ first: String = "") -> String {
    """
    <title>Tides</title><video id=v width=640 height=360></video><script>
    let mode = 'inline';
    Object.defineProperty(v, 'paused', { get: () => v.stopped === true });
    Object.defineProperty(v, 'webkitPresentationMode', { get: () => mode });
    v.webkitSetPresentationMode = to => { mode = to; };
    \(first)
    </script>
    """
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
    tab.web.loadHTMLString(playerPage(first), baseURL: URL(string: "https://a.example"))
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

/// The same as the user goes from tab to tab: but not out of a space that locks behind them, nor once they turned it off.
@MainActor
@Test(.timeLimit(minutes: 1), arguments: ["", "locked", "off"])
func theWatchedVideoFloatsOverOtherTabs(_ stays: String) async throws {
    _ = testHome
    let app = AppModel(), place = BrowserPlace(app)
    place.restore()
    if stays == "off" { app.settings.apply([SettingKeys.floatVideo.key: false]) }
    var all = PlaceSpaces()
    all.spaces = ["video", "other"].map { name in
        let page = PlaceTabs.Page(id: name, address: "about:blank#" + name)
        return PlaceSpaces.Space(id: name, name: name, icon: "star", tabs: PlaceTabs(pages: [page]))
    }
    all.current = "video"
    if stays == "locked" { (all.spaces[0].locks, place.unlocked) = (true, ["video"]) }
    place.all = all
    let tab = try #require(place.live["video"])
    tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    tab.web.loadHTMLString(playerPage(), baseURL: URL(string: "https://a.example"))
    #expect(try await waitFor(40) { tab.page.title == "Tides" && !tab.web.isLoading })
    if stays == "locked" { place.shut(["video"]) } else { place.all.current = "other" }
    #expect(place.frontPage !== tab)
    _ = await tab.floating?.value
    #expect(
        try await tab.web.evaluateJavaScript("mode") as? String == (stays.isEmpty ? "picture-in-picture" : "inline"))
    guard stays.isEmpty else { return }
    place.all.current = "video"
    _ = await tab.floating?.value
    #expect(try await tab.web.evaluateJavaScript("mode") as? String == "inline")
}

/// The bar has a button for the video while one plays with sound: a song alone has none.
@MainActor @Test(.timeLimit(minutes: 1), arguments: [true, false])
func aPlayingVideoHasAButton(video: Bool) async throws {
    _ = testHome
    let place = BrowserPlace(AppModel()), tab = BrowserTab(uri: "about:blank", app: place.app, home: place)
    tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    tab.web.loadHTMLString(playerPage(video ? "" : "v.remove()"), baseURL: URL(string: "https://a.example"))
    #expect(try await waitFor(40) { tab.page.title == "Tides" && !tab.web.isLoading })
    let button = tab.placeBar.float
    #expect(button.isHidden)
    tab.heard.playing = true
    await tab.offerFloat()
    #expect(button.isHidden == !video)
    guard video else { return }
    button.onClick?()
    #expect(try await waitFor { try await tab.web.evaluateJavaScript("mode") as? String == "picture-in-picture" })
    tab.heard.playing = false
    await tab.offerFloat()
    #expect(button.isHidden)
}

/// The button goes once there is no video left to float, while the page still plays: its video window was closed, or a
/// click found none.
@MainActor @Test(.timeLimit(minutes: 1), arguments: [true, false])
func theVideosButtonGoesWithTheVideo(clicked: Bool) async throws {
    _ = testHome
    let place = BrowserPlace(AppModel()), tab = BrowserTab(uri: "about:blank", app: place.app, home: place)
    tab.web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
    tab.web.loadHTMLString(playerPage(""), baseURL: URL(string: "https://a.example"))
    #expect(try await waitFor(40) { tab.page.title == "Tides" && !tab.web.isLoading })
    tab.heard.playing = true
    await tab.offerFloat()
    #expect(!tab.placeBar.float.isHidden)
    _ = try await tab.web.evaluateJavaScript("v.remove(); 0")
    if clicked {
        tab.placeBar.float.onClick?()
    } else {
        tab.web.uiDelegate?.perform(
            Selector(("_webView:hasVideoInPictureInPictureDidChange:")), with: tab.web, with: nil)
    }
    #expect(try await waitFor { tab.placeBar.float.isHidden })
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
