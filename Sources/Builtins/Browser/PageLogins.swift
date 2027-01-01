// A page's login fields: the user's accounts under the one they click, a strong password for a new account, and the
// card that asks whether to save what they signed in with.
import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import WebKit

/// What a browser tab knows of the logins on its page. What the user typed is held only until it is saved or declined.
@MainActor
final class PageLogins: NSObject, WKScriptMessageHandler {
    typealias Typed = BrowserPasswords.Typed
    /// Weak, as what waits for the Keychain can outlast the tab.
    private weak var tab: BrowserTab?
    private(set) var list: LoginList?
    /// The card that asks for a closed manager's master password, once the user chose to unlock it.
    private(set) var unlocking: NSPopover?
    /// What was sent and the site hasn't taken yet.
    private(set) var sent: Typed? { didSet { leaving?.cancel() } }
    /// Whether it was sent in a frame, and the wait for what comes in its place once its document went.
    private var sentInFrame = false, leaving: Task<Void, any Error>?
    /// How long a frame that went may take to ask again. Tests shorten it.
    static var patience: Duration = .seconds(3)
    /// The username last typed on a site, for one that asks for the password on its next page.
    private var named: (origin: String, name: String)?
    /// The strong password put in the page's form, and the login it is saved under once that has a name.
    private(set) var made: (origin: String, password: String, login: BrowserPasswords.Login?)?
    /// What was filled in from the user's password manager, which has it: Kelp doesn't ask to save that.
    var filled: (origin: String, password: String)?
    private(set) var card: NSView?
    /// Counts what was asked for, so a late answer of the Keychain's shows nothing.
    private(set) var asked = 0
    /// Counts the lists asked for whose answer came, shown or not: what a test waits for.
    private(set) var answered = 0

    init(_ tab: BrowserTab) { self.tab = tab }

    /// Whether something would be lost with the page.
    var holds: Bool { sent != nil || asking || card != nil }
    /// Whether it is being looked up what to ask about what was sent.
    private var asking = false

    func follow() {
        guard let tab, !tab.agent, tab.previewFile == nil, !tab.openedByPage else { return }
        let content = tab.web.configuration.userContentController
        content.add(WeakHandler(self), contentWorld: BrowserTab.world, name: LoginFormsJS.handler)
        content.addUserScript(
            WKUserScript(
                source: LoginFormsJS.watch, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                in: BrowserTab.world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let said = message.body as? [String: Any], let origin = Self.origin(message.frameInfo) else { return }
        heard(said, from: origin, in: message.frameInfo.isMainFrame ? nil : message.frameInfo)
    }

    /// The site of a frame's document, as WebKit has it: nothing a page says counts. A sandboxed one has none.
    static func origin(_ frame: WKFrameInfo) -> String? {
        let site = frame.securityOrigin
        let port = site.port == 0 ? "" : ":\(site.port)"
        return BrowserPasswords.origin(URL(string: "\(site.protocol)://\(site.host)\(port)"))
    }

    func heard(_ said: [String: Any], from origin: String, in frame: WKFrameInfo? = nil) {
        guard let tab, tab.isPersonal else { return }
        let name = (said["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let kind = said["list"] as? String {
            if kind != "strong" { made = nil }   // they sign in with an account now
            guard let page = tab.passwordFillTarget, let field = place(said, in: frame, of: tab.web) else { return }
            let target = BrowserTab.PasswordFillTarget(
                origin: origin, store: page.store, frame: frame, page: page.origin)
            let named = said["named"] as? Bool == true
            Task { await showList(strong: kind == "strong", named: named, under: field, at: target) }
        } else if said["close"] != nil {
            closeList()
        } else if said["sent"] != nil, let password = said["password"] as? String {
            sent = Typed(
                origin: origin, name: name ?? (named?.origin == origin ? named?.name : nil), password: password,
                current: said["current"] as? String)
            sentInFrame = frame != nil
            if let sent, sent.password == made?.password { Task { await keepMade(sent.name, at: origin) } }
        } else if said["came"] != nil || said["left"] != nil {
            if sentInFrame, sent?.origin == origin { frameMoved(said) }
        } else if said["taken"] != nil {
            took()
        } else if said["refused"] != nil {
            refused()
        } else if let name {
            named = (origin, name)
            if said["here"] as? Bool == true { Task { await keepMade(name, at: origin) } }
        }
    }

    /// Where a field is in the web view. A frame can't tell where it stands in the page, but the click in it says where
    /// it was on the screen too.
    private func place(_ said: [String: Any], in frame: WKFrameInfo?, of web: WKWebView) -> NSRect? {
        let number = { (key: String) in said[key] as? Double ?? 0 }, side = { number($0) * web.pageZoom }
        let field = NSRect(x: side("x"), y: side("y"), width: side("w"), height: side("h"))
        guard frame != nil else { return field }
        // The page counts down from the top of the first screen, AppKit up from its bottom.
        guard let window = web.window, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        let click = window.convertPoint(fromScreen: NSPoint(x: number("screenX"), y: top - number("screenY")))
        let point = web.convert(click, from: nil)
        return field.offsetBy(dx: point.x - side("atX"), dy: point.y - side("atY"))
    }

    /// The frame the password was sent in went to another document: the site took the password unless that one asks
    /// again, or none of the site's comes.
    private func frameMoved(_ said: [String: Any]) {
        if said["left"] != nil {
            leaving = Task { [weak self] in
                try await Task.sleep(for: Self.patience)
                guard let self, tab?.web.isLoading == false else { return }   // else the whole page goes: `arrived`
                took()
            }
        } else if let leaving {
            leaving.cancel()
            guard let asks = said["asks"] as? Bool else { return }
            if asks { refused() } else { took() }
        }
    }

    /// Another document came: the site took the password unless it asks for one again.
    func arrived() {
        guard sent != nil, let tab else { return (made, filled) = (nil, nil) }   // they left without sending it
        tab.web.evaluateJavaScript("window.__kelpLogins?.asks()", in: nil, in: BrowserTab.world) { [weak self] said in
            guard let self else { return }
            if case .success(let asks) = said, asks as? Bool == true { refused() } else { took() }
        }
    }

    /// The site took what was sent: the user is signed in there, and on the page it led to.
    func took() {
        if let tab, let sent {
            let store = tab.web.configuration.websiteDataStore
            let sites = [BrowserPasswords.origin(tab.web.url), sent.origin].compactMap { $0 }
            Task { [weak tab] in
                await BrowserTab.signIns(in: store) { try await $0.signedIn(sent.name, at: sites) }
                tab?.checkLogin()
            }
        }
        Task { await ask() }
    }

    /// A password Kelp made is asked about all the same: nobody else knows it, should the site have taken it.
    private func refused() {
        if let sent, sent.password == made?.password { Task { await ask(taken: false) } } else { sent = nil }
    }

    // MARK: the list under a field

    /// Shows the site's accounts under the field, or a strong password for a new one. With neither, nothing shows.
    private func showList(
        strong: Bool, named: Bool, under field: NSRect, at target: BrowserTab.PasswordFillTarget
    ) async {
        closeList()
        defer { answered += 1 }
        guard let tab else { return }
        let turn = asked
        let entries: [BrowserPasswords.Entry]
        do {
            // The one used last comes first, where Return picks it.
            entries = try await BrowserPasswords(store: target.store).entries()
                .filter { $0.login.origin == target.origin }
                .sorted { ($0.used ?? .distantPast) > ($1.used ?? .distantPast) }
        } catch {
            Banner.show(String(localized: "Couldn’t read the password from your Keychain."), style: .error)
            return
        }
        // The managers' first; one that Kelp has too is Kelp's.
        let managers = LoginSources.inTabs(tab.app), saved = Set(entries.map(\.login))
        let theirs = strong ? [] : await LoginSources.accounts(at: target.origin, in: managers)
        let all =
            theirs.filter { !saved.contains($0.login) }.map(LoginChoices.Row.theirs)
            + entries.map(LoginChoices.Row.account)
            + managers.filter { !strong && !$0.isOpen && $0.mayHelp(at: target.origin) }.map { .unlock($0.name) }
        // Without a username to save it under, a made password would be lost.
        guard turn == asked, tab.holds(target), tab.view.window != nil,
            strong ? named || entries.count == 1 : !all.isEmpty
        else { return }
        let rows: [LoginChoices.Row] =
            strong ? [.strong(URL(string: target.origin)?.host ?? "")] : all
        let frame = target.around.map { LoginChoices.Frame(site: Self.name(target.origin), page: Self.name($0)) }
        let list = LoginList(rows, in: frame, managed: !managers.isEmpty) { [weak self] row in
            self?.pick(row, at: target, under: field)
        }
        self.list = list
        list.show(under: field, of: tab.web)
    }

    /// A site as the user knows it, without its scheme.
    private static func name(_ origin: String) -> String { BrowserPasswords.site(origin) }

    func closeList() {
        asked += 1
        list?.close()
        list = nil
    }

    func pick(_ row: LoginChoices.Row, at target: BrowserTab.PasswordFillTarget, under field: NSRect) {
        closeList()
        switch row {
        case .account(let entry): Task { await tab?.fill(entry.login, at: target) }
        case .theirs(let one): Task { await tab?.fill(one.login, from: one.manager, at: target) }
        case .unlock(let manager): unlock(manager, at: target, under: field)
        case .strong: Task { await useStrong(at: target) }
        case .all: tab.map { $0.app.workbench.open($0.passwords) }
        }
    }

    /// Asks for the manager's master password where the list was, or has the manager ask the user. Once it is open, the
    /// list comes back with what it has.
    private func unlock(_ name: String, at target: BrowserTab.PasswordFillTarget, under field: NSRect) {
        guard let tab, let manager = LoginSources.connected(tab.app).first(where: { $0.name == name }) else { return }
        guard !manager.asksItself else {
            Task {
                do {
                    try await manager.unlock("")
                    await listAgain(under: field, at: target)
                } catch {
                    if case OnePasswordTool.Failure.refused = error { return }   // their own no
                    Banner.show(AppModel.message(error), style: .error)
                }
            }
            return
        }
        let view = UnlockCard(manager: manager, site: Self.name(target.origin)) { [weak self] opened in
            guard let self, let card = unlocking, card.isShown else { return }   // they went on without it
            card.close()
            unlocking = nil
            if opened { Task { await self.listAgain(under: field, at: target) } }
        }
        let card = Popover.make(Popover.host(view))
        unlocking = card
        card.show(relativeTo: field.offsetBy(dx: Metrics.popoverInset, dy: 0), of: tab.web, preferredEdge: .maxY)
    }

    private func listAgain(under field: NSRect, at target: BrowserTab.PasswordFillTarget) async {
        await showList(strong: false, named: false, under: field, at: target)
        if list == nil, tab?.holds(target) == true {
            Banner.show(String(localized: "No saved passwords for this site"))
        }
    }

    private func useStrong(at target: BrowserTab.PasswordFillTarget) async {
        let password = BrowserPasswords.strong()
        do {
            guard let name = try await tab?.fillStrong(password, at: target) else {
                Banner.show(String(localized: "No usable sign-in form on this page"))
                return
            }
            made = (target.origin, password, nil)
            await keepMade(name, at: target.origin)
        } catch {
            Banner.show(String(localized: "Couldn’t fill the saved password"))
        }
    }

    /// Saves the made password as soon as its username is known, and again under the name it is changed to. One for a
    /// login that is saved already waits for the site to take it: until then the old password is the right one.
    private func keepMade(_ name: String?, at origin: String) async {
        guard let tab, let name, let made, made.origin == origin,
            let login = BrowserPasswords.Login(site: origin, username: name), login != made.login
        else { return }
        self.made?.login = login
        await tab.app.part { PasswordBook() }.change(tab.web.configuration.websiteDataStore.identifier) { passwords in
            if try await !passwords.logins(for: origin).contains(login) {
                try await passwords.save(made.password, for: login)
            }
            // The name before was a typing error, unless something else is saved there.
            if let old = made.login, try await passwords.password(for: old) == made.password {
                try await passwords.remove(old)
            }
        }
    }

    // MARK: the card that asks to save

    /// Asks whether to save what the user signed in with, if it is new. The connected Bitwarden is where new ones go,
    /// and where those it has are updated.
    private func ask(taken: Bool = true) async {
        guard let tab, let typed = sent, tab.isPersonal else { return sent = nil }
        let isTheirs = filled?.origin == typed.origin && filled?.password == typed.password
        let ours = taken && made?.password == typed.password ? made?.login : nil
        (sent, made, filled) = (nil, nil, nil)
        guard !isTheirs else { return }
        asking = true
        defer { asking = false }
        let store = tab.web.configuration.websiteDataStore.identifier, passwords = BrowserPasswords(store: store)
        let bitwarden = Bitwarden.keeper(at: typed.origin, tab.app)
        do {
            let theirs = await bitwarden?.known(at: typed.origin) ?? []
            if let offer = try await passwords.offer(for: typed, beside: theirs) {
                let isKelps = try await passwords.logins(for: typed.origin).contains(offer.login)
                show(
                    offer.login, typed.password, isNew: offer.isNew, in: store, to: isKelps ? nil : bitwarden)
            } else if let ours, let bitwarden {
                // One Kelp made is saved already, and nobody was asked: it doesn't replace another unasked either.
                let isNew = !theirs.contains { $0.login == ours }
                if isNew, bitwarden.isOpen {
                    await bitwarden.take(ours, from: store)
                } else {
                    show(ours, typed.password, isNew: isNew, in: store, to: bitwarden)
                }
            }
        } catch {
            Banner.show(String(localized: "Couldn’t read the password from your Keychain."), style: .error)
        }
    }

    private func show(
        _ login: BrowserPasswords.Login, _ password: String, isNew: Bool, in store: UUID?, to bitwarden: Bitwarden?
    ) {
        closeCard()
        guard let tab, let page = tab.pageHolder else { return }
        let book = tab.app.part { PasswordBook() }
        let elsewhere = BrowserPasswords.origin(tab.web.url) != login.origin
        let site = elsewhere ? Self.name(login.origin) : nil
        let card = SavePasswordCard.floating(login, on: site, isNew: isNew, to: bitwarden) { [weak self] answer in
            self?.closeCard()
            guard answer != .notNow else { return }
            Task {
                let isDone = await book.change(store) {
                    if answer == .save {
                        try await $0.save(password, for: login)
                    } else {
                        try await $0.neverAsk(login.origin)
                    }
                }
                if isDone, answer == .save { await bitwarden?.take(login, from: store) }
            }
        }
        card.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: page.topAnchor, constant: Metrics.inset),
            card.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -Metrics.inset)
        ])
        self.card = card
        card.comeIn()
    }

    private func closeCard() {
        if let card, let page = card.superview { card.leaveGhost(in: page) }
        card?.removeFromSuperview()
        card = nil
    }
}
