// An article alone, in the browser's own type: without the site's menus, banners and columns.
import AppKit
import DesignKit
import KelpKit
import Observation
import WebKit
import os

@MainActor @Observable
final class PageReader: NSObject, WKScriptMessageHandler {
    static let handler = "kelpRead"
    /// Whether the page has an article, which the bar then has a button for.
    private(set) var offers = false
    private(set) var on = false
    @ObservationIgnored private weak var tab: BrowserTab?
    /// The page looked at, without the place on it.
    @ObservationIgnored private var page: URL?
    let button = IconButton(.symbol("doc.plaintext"), tip: "", target: nil, action: nil)

    override init() {
        super.init()
        button.isHidden = true
    }

    func follow(_ tab: BrowserTab) {
        self.tab = tab
        tab.web.configuration.userContentController.add(
            WeakHandler(self), contentWorld: BrowserTab.world, name: Self.handler)
        button.onClick = { [weak self] in self?.toggle() }
        track(owner: self) { [weak self] in
            Values(self?.offers == true, self?.on == true)
        } changed: { [weak self] _ in
            self?.showButton()
        }
    }

    var name: String { on ? String(localized: "Close Reading View") : String(localized: "Reading View") }

    /// An agent works on the page itself, which the view takes away.
    var canRead: Bool { (offers || on) && isFree }
    private var isFree: Bool { tab?.drive == nil && tab?.giving.grant == nil }

    func showButton() {
        button.isHidden = !canRead
        button.isOn = on
        button.toolTip = tab?.app.extensions.hint(name, "workspace.revealInFinder") ?? name   // its key, in the browser
        button.setAccessibilityLabel(name)
    }

    /// Without what says where the visitor came from, too: sites take it off their address a little later.
    private static func bare(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.fragment = nil
        let asked = parts.queryItems?.filter { !$0.name.hasPrefix("utm_") && !["fbclid", "gclid"].contains($0.name) }
        parts.queryItems = asked?.isEmpty == false ? asked : nil
        return parts.url
    }

    /// Another page is coming, and takes the view with it.
    func left() { (offers, on, page) = (false, false, nil) }

    /// How long a script has to draw an article, in milliseconds from one look at the page to the next.
    static var pauses = [0, 1000, 3000]

    /// The page is there.
    func arrived() async {
        page = Self.bare(tab?.web.url)
        let page = page
        await tell(Self.script)
        let has = await tell("return await kelpRead?.waits(pauses)", ["pauses": Self.pauses]) as? Bool == true
        if self.page == page { offers = has }
    }

    /// A site went to another of its pages without loading it.
    func moved() {
        // While a link loads it has the next page's address already, and may not get there.
        guard let page, tab?.web.isLoading == false, let now = Self.bare(tab?.web.url), now != page else { return }
        close(stays: false)
        offers = false
        Task { await arrived() }
    }

    func toggle() {
        guard !on else { return close() }
        Task { await open() }
    }

    func open() async {
        guard let tab, let url = tab.web.url, isFree else { return NSSound.beep() }
        let look = tab.ownHost.flatMap { SiteLooks.of(tab.app).kept[$0] }
        await tell(Self.script)
        let shows = await tell(
            "return kelpRead.open(font, dark)",
            ["font": (look?.font ?? .serif).rawValue, "dark": look?.dark != nil])
        guard Self.bare(tab.web.url) == Self.bare(url) else { return }
        on = shows as? Bool == true
        if on {
            tab.web.window?.makeFirstResponder(tab.web)   // Esc is the page's to hear
        } else {
            Banner.show(String(localized: "Kelp found no article on this page"))
        }
    }

    func close(stays: Bool = true) {
        guard on else { return }
        on = false
        Task { _ = await tell("kelpRead?.close(\(stays))") }
    }

    /// Esc, in the page.
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) { on = false }

    @discardableResult
    private func tell(_ script: String, _ arguments: [String: Any] = [:]) async -> Any? {
        do {
            return try await tab?.web.callAsyncJavaScript(script, arguments: arguments, contentWorld: BrowserTab.world)
        } catch {
            Logger.kelp("browser").debug("reading a page: \(error)")   // the page may be gone meanwhile
            return nil
        }
    }
}
