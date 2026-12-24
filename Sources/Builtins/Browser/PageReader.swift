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
    @ObservationIgnored private var page: String?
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

    private func showButton() {
        button.isHidden = !offers && !on
        button.isOn = on
        button.toolTip = name + " (⌥⌘R)"
        button.setAccessibilityLabel(name)
        tab?.home?.side.needsLayout = true
    }

    private static func bare(_ url: URL?) -> String? {
        url.map { String($0.absoluteString.prefix { $0 != "#" }) }
    }

    /// Another page is coming, and takes the view with it.
    func left() { (offers, on, page) = (false, false, nil) }

    /// The page is there.
    func arrived() async {
        page = Self.bare(tab?.web.url)
        let page = page
        await tell(Self.script)
        let has = await tell("return await kelpRead?.waits()") as? Bool == true
        if self.page == page { offers = has }
    }

    /// A site went to another of its pages without loading it.
    func moved() {
        guard let page, let now = Self.bare(tab?.web.url), now != page else { return }
        close()
        offers = false
        Task { await arrived() }
    }

    func toggle() {
        guard !on else { return close() }
        Task { await open() }
    }

    func open() async {
        guard let tab, let url = tab.web.url else { return NSSound.beep() }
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

    func close() {
        guard on else { return }
        on = false
        Task { _ = await tell("kelpRead?.close()") }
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
