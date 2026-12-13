// A page's sound: whether it makes any, and whether the tab is muted.
import AppKit
import Core
import DesignKit
import KelpKit
import WebKit

/// The sites the user always mutes (⋯ › Always Mute This Site), as `AgentSites.site` names them.
@MainActor
enum MutedSites {
    static let key = "browser.mutedSites"
    static func has(_ site: String, _ app: AppModel) -> Bool { app.uiState.strings(key).contains(site) }
    static func set(_ site: String, _ on: Bool, _ app: AppModel) {
        let others = app.uiState.strings(key).filter { $0 != site }
        app.uiState[key] = .array((on ? others + [site] : others).map(JSONValue.string))
    }
}

extension BrowserTab {
    /// The site the page is on, or nil on a page of no site (a file, an empty page).
    var site: String? { page.url.flatMap { AgentSites.site(of: $0.absoluteString) } }

    /// The user's choice on this tab, or else how the page starts: an agent's page and a site the user always mutes
    /// start muted.
    var muted: Bool { heard.muteChoice ?? (agent || site.map { MutedSites.has($0, app) } ?? false) }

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
        MutedSites.set(site, !MutedSites.has(site, app), app)
    }

    /// Follows the page's sound, and mutes the web view as `muted` says.
    func followSound() {
        soundWatch = SoundWatch(web) { [weak self] in self?.heard.playing = $0 }
        track(owner: self) { [weak self] in
            self?.muted ?? false
        } changed: { [weak self] in
            self?.web.mutePage($0)
        }
    }
}

extension WKWebView {
    /// Mutes everything the page plays. WebKit has no public call for it: `_setPageMuted:` is what Safari's tabs use.
    /// On a system without it nothing happens.
    func mutePage(_ on: Bool) {
        guard responds(to: Selector(("_setPageMuted:"))) else { return }
        setValue(on ? 1 : 0, forKey: "pageMuted")   // _WKMediaAudioMuted, or _WKMediaNoneMuted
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
