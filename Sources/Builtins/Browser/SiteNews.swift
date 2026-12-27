// What a site tells the user while its page is open: mail came, a call starts. WebKit gives no notifications to an
// app's pages, so Kelp's script stands in for them, and macOS shows them as Kelp's with the site's name.
// Limit: only from an open tab. What a site sends to a page that's closed goes through Safari's own service.
// Limit: what the user answers in one tab, a site's other open tabs know at once only when they are opened again.
import AppKit
import Core
import DesignKit
import KelpKit
import UserNotifications
import WebKit
import os

extension SiteList {
    static let news = SiteList(key: "browser.newsSites")
    /// The sites the user refused, which don't ask again.
    static let noNews = SiteList(key: "browser.noNewsSites")
}

enum SiteNews {
    static let handler = "kelpNews"
    typealias Answer = @MainActor @Sendable (Any?, String?) -> Void

    /// What macOS shows. The site's name is Kelp's to write, so a page can't pass for another or for Kelp.
    static func content(_ said: [String: Any], host: String) -> UNMutableNotificationContent {
        func words(_ key: String, _ most: Int) -> String { String((said[key] as? String ?? "").prefix(most)) }
        let content = UNMutableNotificationContent()
        content.title = words("title", 200)
        content.subtitle = host
        content.body = words("body", 600)
        content.sound = said["silent"] as? Bool == true ? nil : .default
        content.threadIdentifier = host
        return content
    }

    /// `known` has the user's answers by site, as a page reads its own while it loads. It stays inside the script: no
    /// page can see what another was told.
    static func script(_ known: [String: String]) -> String {
        let list = Logger.kelp("browser").attempt("listing the sites' answers") {
            String(decoding: try JSONEncoder().encode(known), as: UTF8.self)
        }
        // With no prototype and no call on the way to it, nothing the page has changed is asked about the list.
        return "(known => {" + body + "})({ __proto__: null, ...\(list ?? "{}") });"
    }
    private static let body = """
            const kelp = window.webkit?.messageHandlers?.\(handler);
            if (!isSecureContext || !kelp) return;
            const post = kelp.postMessage.bind(kelp);
            const site = location.protocol === 'https:' && !location.port ? location.hostname : location.origin;
            let permission = known[site] ?? 'default', count = 0;
            const learned = post({ do: 'state' }).then(state => { permission = state; }, () => {});
            class Notification extends EventTarget {
                #id;
                static get permission() { return permission; }
                static get maxActions() { return 0; }
                static async requestPermission(tell) {
                    await learned;
                    // As in Safari, only a click's own work may ask.
                    if (permission === 'default' && navigator.userActivation?.isActive !== false) {
                        permission = await post({ do: 'ask' });
                    }
                    tell?.(permission);
                    return permission;
                }
                constructor(title, { body = '', tag = '', data = null, icon = '', silent = null } = {}) {
                    super();
                    Object.assign(this, { title: String(title), body: String(body), tag: String(tag) });
                    Object.assign(this, { data, icon, silent });
                    this.#id = this.tag || String(++count % 20);
                    learned.then(async () => {
                        if (permission !== 'granted') return this.#tell('error');
                        this.#tell('show');
                        const end = await post({
                            do: 'tell', id: this.#id, title: this.title, body: this.body, silent: silent === true
                        });
                        if (end) this.#tell(end);
                    }).catch(() => {});
                }
                close() { post({ do: 'close', id: this.#id }).catch(() => {}); }
                #tell(name) {
                    const event = new Event(name, { cancelable: true });
                    this.dispatchEvent(event);
                    this['on' + name]?.(event);
                }
            }
            Object.defineProperty(window, 'Notification', { value: Notification, configurable: true, writable: true });
            const query = navigator.permissions?.query?.bind(navigator.permissions);
            if (query) navigator.permissions.query = async asked => {
                if (asked?.name !== 'notifications') return query(asked);
                await learned;
                const state = permission === 'default' ? 'prompt' : permission;
                return Object.assign(new EventTarget(), { name: 'notifications', state, onchange: null });
            };
            const worker = window.ServiceWorkerRegistration?.prototype;
            if (worker) {
                worker.showNotification = async (title, options) => { new Notification(title, options); };
                worker.getNotifications = async () => [];
            }
        """
}

/// Hears the page's script and answers it, without keeping the tab.
private final class NewsHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var tab: BrowserTab?
    init(_ tab: BrowserTab) { self.tab = tab }
    func userContentController(
        _ controller: WKUserContentController, didReceive message: WKScriptMessage,
        replyHandler: @escaping SiteNews.Answer
    ) {
        guard let tab, let said = message.body as? [String: Any] else { return replyHandler(nil, "closed") }
        tab.news(said, from: message.frameInfo, replyHandler)
    }
}

extension BrowserTab {
    func followNews() {
        guard home != nil, !isPrivate else { return }
        let content = web.configuration.userContentController
        content.addScriptMessageHandler(NewsHandler(self), contentWorld: .page, name: SiteNews.handler)
        addNewsScript()
        track(owner: self) { [weak self] in
            self?.listed
        } changed: { [weak self] _ in
            self?.stayAwake()
        }
    }
    /// Added again after an answer, it takes the earlier one's place on the next page.
    private func addNewsScript() {
        let told = [(SiteList.noNews, "denied"), (.news, "granted")].flatMap { list, word in
            app.uiState.strings(list.key).map { ($0, word) }
        }
        let source = SiteNews.script(Dictionary(told) { $1 })
        web.configuration.userContentController.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
    /// Whether the page is to tell of something, as new mail, also while it is hidden.
    private var tells: Bool { tellsNews || pageWatch.state == .watching }
    /// Hidden, a page stands still. One that is to tell of something goes on: the policy alone lets WebKit suspend its
    /// process some seconds later all the same, but not while a script of ours there hasn't ended.
    func stayAwake() {
        web.configuration.preferences.inactiveSchedulingPolicy = tells ? .none : .suspend
        guard tells, awake == nil else { return }
        awake = Task { [weak self] in
            do {
                while self?.tells == true {
                    _ = try await self?.web.callAsyncJavaScript(
                        "await new Promise(done => setTimeout(done, 10_000))", contentWorld: Self.world)
                }
                self?.awake = nil
            } catch {   // another document is coming, and starts a wait of its own once it is there
                Logger.kelp("browser").debug("a page's wait ended: \(error)")
            }
        }
    }

    /// Whether the page's site may tell the user something: then it doesn't sleep.
    var tellsNews: Bool { home != nil && !isPrivate && listed.map { SiteList.news.has($0, app) } == true }

    /// What the page's script asked. The page can send these itself, so nothing here goes by what it says of itself.
    fileprivate func news(_ said: [String: Any], from frame: WKFrameInfo, _ answer: @escaping SiteNews.Answer) {
        let host = frame.securityOrigin.host, site = frame.securityOrigin.site
        guard frame.isMainFrame, !host.isEmpty, site == listed else { return answer("denied", nil) }
        let allowed = SiteList.news.has(site, app), id = "news-\(pageId)-\((said["id"] as? String ?? "").prefix(100))"
        switch said["do"] as? String {
        case "state": answer(allowed ? "granted" : SiteList.noNews.has(site, app) ? "denied" : "default", nil)
        case "ask": Task { answer(allowed ? "granted" : await askNews(site), nil) }
        case "tell" where home?.isShut(self) == true: answer("close", nil)
        case "tell" where allowed:
            asked.news.updateValue(answer, forKey: id)?("close", nil)
            Notifications.notifyUser(app, id, SiteNews.content(said, host: Self.shown(site))) { [weak self] in
                guard let self else { return }
                if let home, let tab = home.id(of: self) { home.bring(tab) }
                app.workbench.showWeb()
                asked.news.removeValue(forKey: id)?("click", nil)
            }
        case "close":
            asked.news.removeValue(forKey: id)?("close", nil)
            Notifications.takeBack(app, id)
            answer(nil, nil)
        default: answer(nil, nil)
        }
    }

    /// Its page goes: so do its notifications that are still up.
    func takeBackNews() {
        for id in asked.news.keys { Notifications.takeBack(app, id) }
        asked.news = [:]
    }

    private func askNews(_ site: String) async -> String {
        guard !agentAnswers, web.window != nil, asked.refused.insert("news \(site)").inserted,
            !SiteList.noNews.has(site, app)
        else { return "denied" }
        let alert = NSAlert(
            question: String(localized: "“\(Self.shown(site))” wants to send you notifications"),
            detail: String(
                localized: "They come while its tab is open. The page’s ⋯ menu turns them off."),
            action: String(localized: "Allow"), cancel: String(localized: "Don’t Allow"))
        let yes = await runSheet(alert, on: web.window) == .alertFirstButtonReturn
        setNews(site, yes)
        return yes ? "granted" : "denied"
    }
    private func setNews(_ site: String, _ on: Bool) {
        SiteList.news.set(site, on, app)
        SiteList.noNews.set(site, !on, app)
        addNewsScript()
        stayAwake()
    }

    /// The ⋯ menu's switch, once the site has asked.
    func addNews(to menu: NSMenu) {
        guard home != nil, !isPrivate, let site = listed, tellsNews || SiteList.noNews.has(site, app) else { return }
        menu.add(String(localized: "Notifications from This Site")) { [weak self] in
            guard let self else { return }
            setNews(site, !tellsNews)
            web.reload()   // the page learns it as it loads
        }.state = tellsNews ? .on : .off
    }
}
