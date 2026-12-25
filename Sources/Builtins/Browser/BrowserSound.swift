// A page's sound: whether it makes any, and whether the tab is muted.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit
import os

/// The sites the user always mutes (⋯ › Always Mute This Site), as `AgentSites.site` names them.
@MainActor
struct SiteList {
    let key: String
    static let muted = SiteList(key: "browser.mutedSites")
    func has(_ site: String, _ app: AppModel) -> Bool { app.uiState.strings(key).contains(site) }
    func set(_ site: String, _ on: Bool, _ app: AppModel) {
        let others = app.uiState.strings(key).filter { $0 != site }
        app.uiState[key] = .array((on ? others + [site] : others).map(JSONValue.string))
    }
}

extension BrowserTab {
    /// The site the page is on, or nil on a page of no site (a file, an empty page).
    var site: String? { page.url.flatMap { AgentSites.site(of: $0.absoluteString) } }

    /// The user's choice on this tab, or else how the page starts: an agent's page and a site the user always mutes
    /// start muted.
    var muted: Bool { heard.muteChoice ?? (agent || site.map { SiteList.muted.has($0, app) } ?? false) }

    /// The speaker shows while the page on show makes sound, and stays, crossed out, on a tab the user muted. A page
    /// that only started muted shows it once it plays, so agents' silent pages carry no mark.
    var sound: TabSound? {
        let page = shownPage
        if page.muted { return page.heard.playing || page.heard.muteChoice == true ? .muted : nil }
        return page.heard.playing ? .playing : nil
    }

    func toggleSound() { shownPage.heard.muteChoice = !shownPage.muted }

    func toggleSiteMute(_ site: String) {
        heard.muteChoice = nil   // the site's rule is the newer word
        SiteList.muted.set(site, !SiteList.muted.has(site, app), app)
    }

    /// Puts the page's video in a window over every other, or back in the page: the largest one that plays.
    /// Limit: not a player in a frame of another site; its own controls and right-click menu have it.
    func floatVideo() {
        web.evaluateJavaScript(
            """
            (() => { \(Self.videosJS)
                if (out) return out.webkitSetPresentationMode('inline');
                largest(v => !v.paused)?.webkitSetPresentationMode(mode);
            })(); 0
            """)
    }

    /// Whether its video is in the window over the others. Private in WebKit; without it, never.
    var floatsVideo: Bool {
        let key = "_isPictureInPictureActive"
        return web.responds(to: Selector((key))) && web.value(forKey: key) as? Bool == true
    }

    /// The bar's button for it shows while a video plays with sound, and while one floats.
    func offerFloat() async {
        guard home != nil else { return }
        var has = false
        if heard.playing {
            let ask = "(() => { \(Self.videosJS) return !!largest(v => !v.paused && v.clientWidth >= 200); })()"
            do { has = try await web.evaluateJavaScript(ask) as? Bool == true } catch {
                Logger.kelp("browser").debug("a page didn't say what plays: \(error)")
            }
        }
        placeBar.float.isHidden = !(has && heard.playing || floatsVideo)
    }

    /// WebKit's word that a video of the page went into its window over the others, or left it, which the user can do
    /// there too. Private; without it the button follows the sound alone.
    @objc(_webView:hasVideoInPictureInPictureDidChange:)
    func webView(_ web: WKWebView, hasVideoInPictureInPictureDidChange floats: Bool) {
        Task { await offerFloat() }
    }

    /// The floating window's own button back to the page: its tab comes in sight, as the video is there again. Private;
    /// WebKit asks only while the page is out of sight.
    @objc(_webViewFullscreenMayReturnToInline:)
    func webViewMayReturnToInline(_ web: WKWebView) {
        guard let home, let tab = home.id(of: self), !home.isShut(self) else { return }
        NSApp.activate()
        home.bring(tab)
        app.workbench.showWeb()
    }

    /// As the user goes to another tab or to the agents, the video they were watching goes on over them, and comes back
    /// with the user. One without sound, out of sight on its page or in a space that is locked now stays.
    /// Each going and coming waits for the one before: a quick look at the agents would come back before the page said
    /// whether it floated anything.
    func floatWatched(_ away: Bool) {
        if away, agent || muted || !app.settings[SettingKeys.floatVideo] { return }
        floating = Task { [weak self, floating] in
            let floats = await floating?.value == true
            guard floats != away, let self, !away || home?.isShut(self) != true else { return floats }
            do { return try await web.evaluateJavaScript(Self.floats(away)) as? Bool == true } catch {
                Logger.kelp("browser").debug("a page kept its video: \(error)")
                return false
            }
        }
    }
    private static func floats(_ away: Bool) -> String {
        """
        (() => { \(videosJS)
            if (!\(away)) { out?.webkitSetPresentationMode('inline'); return false; }
            if (out) return false;   // the user floated one already
            const inSight = v => {
                const box = v.getBoundingClientRect();
                return box.width >= 200 && box.height >= 110 && box.bottom > 0 && box.top < innerHeight;
            };
            const seen = largest(v => !v.paused && !v.muted && v.volume > 0 && inSight(v));
            seen?.webkitSetPresentationMode(mode);
            return !!seen;
        })()
        """
    }
    private static let videosJS = """
        const mode = 'picture-in-picture', all = [...document.querySelectorAll('video')];
        const out = all.find(v => v.webkitPresentationMode === mode), size = v => v.clientWidth * v.clientHeight;
        const largest = fits => all.filter(fits).sort((a, b) => size(b) - size(a))[0];
        """

    static let endHandler = "kelpEnded"
    /// A video with sound that ended is a pause of the user's (`Notifications.pause`). One under a minute isn't: it is
    /// an advertisement, or the next of many.
    private static let endsJS = """
        document.addEventListener('ended', event => {
            const video = event.target;
            if (video instanceof HTMLVideoElement && !video.muted && video.volume > 0 && video.duration >= 60)
                webkit.messageHandlers.\(endHandler).postMessage(video.webkitPresentationMode === 'picture-in-picture');
        }, true);
        """
    /// Nobody watched one in a tab they muted, or out of sight, unless it floats over the window.
    func ended(floating: Bool) {
        let isSeen = floating || view.window != nil && !view.isHiddenOrHasHiddenAncestor
        if isSeen, !muted { Notifications.pause(app, watched: true) }
    }
    private func followEnds() {
        let content = web.configuration.userContentController
        content.addUserScript(
            WKUserScript(source: Self.endsJS, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        content.add(WeakHandler(self), contentWorld: Self.world, name: Self.endHandler)
    }

    /// Follows the page's sound, and mutes the web view as `muted` says.
    func followSound() {
        if home != nil { followEnds() }
        placeBar.float.onClick = { [weak self] in
            self?.floatVideo()
            Task { await self?.offerFloat() }   // with nothing left to float, the button goes
        }
        soundWatch = SoundWatch(web) { [weak self] in
            self?.heard.playing = $0
            Task { await self?.offerFloat() }
        }
        track(owner: self) { [weak self] in
            self?.muted ?? false
        } changed: { [weak self] in
            self?.web.mutePage($0)
        }
    }
}

extension WKWebView {
    /// Mutes everything the page plays. WebKit has no public call for it: `_setPageMuted:` is what Safari's tabs use.
    /// On a system without it nothing happens. The same value says whether the camera and the microphone are paused, so
    /// that is said again: without it they would come back on.
    func mutePage(_ on: Bool) {
        guard responds(to: Selector(("_setPageMuted:"))) else { return }
        let paused = cameraCaptureState == .muted || microphoneCaptureState == .muted
        // _WKMediaAudioMuted and _WKMediaCaptureDevicesMuted
        setValue((on ? 1 : 0) | (paused ? 2 : 0), forKey: "pageMuted")
    }
}

/// Watches whether a web view plays sound (`_isPlayingAudio`, which WebKit changes on the main thread).
@MainActor
final class SoundWatch: NSObject {
    private static let key = "_isPlayingAudio"
    private let web: WKWebView?
    private let changed: (Bool) -> Void

    init(_ web: WKWebView, changed: @escaping (Bool) -> Void) {
        self.web = web.responds(to: Selector((Self.key))) ? web : nil
        self.changed = changed
        super.init()
        self.web?.addObserver(self, forKeyPath: Self.key, options: .initial, context: nil)
    }
    isolated deinit { web?.removeObserver(self, forKeyPath: Self.key) }

    // A private property has no key path to observe it by.
    // swiftlint:disable:next block_based_kvo
    override nonisolated func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
        context: UnsafeMutableRawPointer?
    ) {
        MainActor.assumeIsolated {   // WebKit changes it on the main thread
            changed(web?.value(forKey: Self.key) as? Bool ?? false)
        }
    }
}
