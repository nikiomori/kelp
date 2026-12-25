// Tell Me When This Changes: a right click points at a number, a line or a button of a page, and Kelp calls the user
// once it says something else. The user does other things meanwhile, as with an agent at work.
import AppKit
import Core
import DesignKit
import KelpKit
import UserNotifications
import WebKit
import os

/// Watches one place of a page of the user's.
/// Limit: a page that shows news only when it is loaded again is looked at when the user loads it. Kelp doesn't.
/// Limit: not in a frame of another page, and not over a restart of Kelp.
@MainActor @Observable
final class PageWatch: NSObject, WKScriptMessageHandler {
    enum State { case off, watching, called }
    private static let handler = "kelpWatch"
    private(set) var state = State.off
    @ObservationIgnored private weak var tab: BrowserTab?
    /// The place, as the page's script finds it again after a reload, and what it said.
    @ObservationIgnored private var place: [String: String] = [:]
    @ObservationIgnored private var address: String?

    func follow(_ tab: BrowserTab) {
        guard !tab.isPrivate, tab.previewFile == nil else { return }
        self.tab = tab
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: BrowserTab.world, name: Self.handler)
        content.addUserScript(
            WKUserScript(
                source: Self.script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: BrowserTab.world))
    }

    /// Watches what the last right click was on.
    func start() async {
        guard let tab, let found = await look(for: [:]) else { return NSSound.beep() }
        (place, address, state) = (found, Self.page(tab), .watching)
        tab.stayAwake()
    }
    func stop() {
        guard state != .off else { return }
        state = .off
        tab?.web.evaluateJavaScript("__kelpWatch(null)", in: nil, in: BrowserTab.world)
        tab?.stayAwake()
    }
    /// The user came to the page.
    func seen() { if state == .called { stop() } }

    /// Another document is there. The page may have gone on by itself, as a build's does to its result.
    func left() {
        guard state == .watching, let tab, Self.page(tab) != address else { return }
        if tab.onScreen { stop() } else { call(now: tab.page.title ?? "") }
    }
    /// The page was loaded again.
    func loaded() {
        guard state == .watching, let tab, Self.page(tab) == address else { return }
        Task { _ = await look(for: place) }
    }

    private static func page(_ tab: BrowserTab) -> String? {
        tab.web.url?.absoluteString.split(separator: "#", maxSplits: 1).first.map(String.init)
    }
    private func look(for place: [String: String]) async -> [String: String]? {
        do {
            return try await tab?.web.callAsyncJavaScript(
                "return __kelpWatch(place)", arguments: ["place": place], contentWorld: BrowserTab.world)
                as? [String: String]
        } catch {   // no document of the site's: an error page, a PDF
            Logger.kelp("browser").debug("a page can't be watched: \(error)")
            return nil
        }
    }

    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        guard state == .watching, let now = message.body as? String else { return }
        call(now: now)
    }

    private func call(now: String) {
        guard let tab else { return }
        state = tab.onScreen ? .off : .called
        tab.stayAwake()
        tell(
            Self.content(
                tab.home?.isShut(tab) == true ? nil : (tab.listedName, tab.web.url?.host ?? ""),
                was: place["words"] ?? "",
                now: now))
    }
    /// The notification, which leads to the page.
    @ObservationIgnored lazy var tell: @MainActor (UNMutableNotificationContent) -> Void = { [weak self] content in
        guard let tab = self?.tab else { return }
        Notifications.notifyUser(tab.app, "watch-\(tab.pageId)", content) { [weak tab] in
            guard let tab else { return }
            if let home = tab.home, let id = home.id(of: tab) { home.bring(id) }
            tab.app.workbench.showWeb()
        }
    }

    /// `page` is its name and its site, or nil for one in a locked space, which stays unsaid.
    nonisolated static func content(
        _ page: (name: String, host: String)?, was: String, now: String
    ) -> UNMutableNotificationContent {
        func short(_ words: String) -> String { words.count > 80 ? words.prefix(79) + "…" : words }
        let content = UNMutableNotificationContent()
        content.sound = .default
        guard let page else {
            content.title = String(localized: "A page you wait for has changed")
            return content
        }
        (content.title, content.subtitle) = (String(page.name.prefix(200)), page.host)
        content.body =
            now.isEmpty
            ? String(localized: "“\(short(was))” is gone.")
            : String(localized: "“\(short(was))” is now “\(short(now))”.")
        return content
    }

    /// Words that only count (62%, 3 min left) are told once they stand still for `counting` seconds, any others after
    /// `settling`: a page may draw them in steps.
    private static var script: String {
        """
        (() => {
          let aimed, place, was, waits, looks;
          const said = e => (e.innerText ?? '').trim().replace(/\\s+/g, ' ');
          const state = e => e ? said(e) + (e.closest('button, input')?.disabled ? '\\n' : '') : '';
          const bare = s => s.replace(/[\\d.,:]+/g, '#');
          const path = e => {
            if (e === document.body) return 'body';
            if (e.id && document.querySelectorAll('#' + CSS.escape(e.id)).length === 1) return '#' + CSS.escape(e.id);
            const up = e.parentElement;
            return up ? path(up) + ' > :nth-child(' + (1 + [...up.children].indexOf(e)) + ')' : e.localName;
          };
          addEventListener('contextmenu', e => {
            let on = e.composedPath().find(n => n.nodeType === 1);
            while (on && on !== document.body && !said(on)) on = on.parentElement;
            aimed = on?.isConnected && document.body.contains(on) ? on : document.body;
          }, true);
          const look = () => {
            looks = 0;
            if (!place) return;
            const now = state(document.querySelector(place.path));
            if (now === was) return;
            was = now;
            clearTimeout(waits);
            if (now === place.state) return;
            const counts = now && now !== place.state && bare(now) === bare(place.state);
            waits = setTimeout(() => {
              place = null;
              webkit.messageHandlers.\(handler).postMessage(now.trim());
            }, 1000 * (counts ? \(counting) : \(settling)));
          };
          const soon = () => { if (place) looks ||= setTimeout(look, 200) };
          let eye;
          globalThis.__kelpWatch = old => {
            clearTimeout(waits);
            if (!old) { place = null; eye?.disconnect(); return null }
            if (!old.path && !aimed) return null;
            place = old.path ? old : { path: path(aimed), state: state(aimed), words: said(aimed).slice(0, 300) };
            was = place.state;
            eye ??= new MutationObserver(soon);
            eye.observe(document, { subtree: true, childList: true, characterData: true, attributes: true,
              attributeFilter: ['class', 'style', 'hidden', 'disabled'] });
            soon();
            return place;
          };
        })();
        """
    }
    /// Tests shorten the first.
    static var counting = 20.0
    private static let settling = 2.0
}

extension BrowserTab {
    /// What the browser's list calls the page.
    fileprivate var listedName: String {
        home.flatMap { home in home.id(of: self).flatMap { home.tabs[$0]?.called } } ?? page.title ?? ""
    }

    var canWatch: Bool {
        home != nil && !isPrivate && page.url?.absoluteString.hasPrefix(PlaceTabs.blank) == false
    }
    func addWatch(to menu: NSMenu) {
        if pageWatch.state == .watching {
            menu.add(String(localized: "Stop Waiting for a Change")) { [weak self] in self?.pageWatch.stop() }
        } else {
            menu.add(String(localized: "Tell Me When This Changes")) { [weak self] in
                Task { await self?.pageWatch.start() }
            }
        }
    }
}

extension PlaceTab {
    /// Whether its page is to tell of a change: a bell, which is blue once it did and until the user comes to it.
    func show(_ watch: PageWatch.State) {
        bell.isHidden = watch == .off
        bell.image = .symbol(watch == .called ? "bell.badge.fill" : "bell")
        bell.contentTintColor = watch == .called ? .textBlue : .secondaryLabelColor
        let said =
            watch == .off
            ? nil : watch == .called ? String(localized: "Changed") : String(localized: "Tells you when it changes")
        guard let said else { return }
        toolTip = [said, toolTip].compactMap { $0 }.joined(separator: "\n")
        setAccessibilityLabel([accessibilityLabel(), said].compactMap { $0 }.joined(separator: ", "))
    }
}
