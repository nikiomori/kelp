// A page's login fields: the user's accounts under the one they click, a strong password for a new account, and the
// card that asks whether to save what they signed in with.
import AppKit
import Core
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
    /// What was sent and the site hasn't taken yet.
    private(set) var sent: Typed?
    /// The username last typed on a site, for one that asks for the password on its next page.
    private var named: (origin: String, name: String)?
    /// The strong password put in the page's form, and the login it is saved under once that has a name.
    private(set) var made: (origin: String, password: String, login: BrowserPasswords.Login?)?
    private(set) var card: NSView?
    /// Counts what was asked for, so a late answer of the Keychain's shows nothing.
    private(set) var asked = 0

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
                source: LoginFormsJS.watch, injectionTime: .atDocumentStart, forMainFrameOnly: true,
                in: BrowserTab.world))
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let said = message.body as? [String: Any] else { return }
        heard(said)
    }

    func heard(_ said: [String: Any]) {
        guard let tab, tab.isPersonal,
            let origin = BrowserPasswords.origin((said["origin"] as? String).flatMap(URL.init(string:)))
        else { return }
        let name = (said["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if let kind = said["list"] as? String {
            if kind != "strong" { made = nil }   // they sign in with an account now
            let side = { (key: String) in (said[key] as? Double ?? 0) * tab.web.pageZoom }
            let field = NSRect(x: side("x"), y: side("y"), width: side("w"), height: side("h"))
            Task { await showList(strong: kind == "strong", named: said["named"] as? Bool == true, under: field) }
        } else if said["close"] != nil {
            closeList()
        } else if said["sent"] != nil, let password = said["password"] as? String {
            sent = Typed(
                origin: origin, name: name ?? (named?.origin == origin ? named?.name : nil), password: password,
                current: said["current"] as? String)
            if let sent, sent.password == made?.password { Task { await keepMade(sent.name, at: origin) } }
        } else if said["taken"] != nil {
            Task { await ask() }
        } else if said["refused"] != nil {
            refused()
        } else if let name {
            named = (origin, name)
            if said["here"] as? Bool == true { Task { await keepMade(name, at: origin) } }
        }
    }

    /// Another document came: the site took the password unless it asks for one again.
    func arrived() {
        guard sent != nil, let tab else { return made = nil }   // they left the form without sending it
        tab.web.evaluateJavaScript("window.__kelpLogins?.asks()", in: nil, in: BrowserTab.world) { [weak self] said in
            guard let self else { return }
            if case .success(let asks) = said, asks as? Bool == true { refused() } else { Task { await self.ask() } }
        }
    }

    /// A password Kelp made is asked about all the same: nobody else knows it, should the site have taken it.
    private func refused() {
        if let sent, sent.password == made?.password { Task { await ask() } } else { sent = nil }
    }

    // MARK: the list under a field

    /// Shows the site's accounts under the field, or a strong password for a new one. With neither, nothing shows.
    func showList(strong: Bool, named: Bool, under field: NSRect) async {
        closeList()
        guard let tab, let target = tab.passwordFillTarget else { return }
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
        // Without a username to save it under, a made password would be lost.
        guard turn == asked, tab.passwordFillTarget == target, tab.view.window != nil,
            strong ? named || entries.count == 1 : !entries.isEmpty
        else { return }
        let rows: [LoginChoices.Row] =
            strong ? [.strong(URL(string: target.origin)?.host ?? "")] : entries.map { .account($0) }
        let list = LoginList(rows) { [weak self] row in self?.pick(row, at: target) }
        self.list = list
        list.show(under: field, of: tab.web)
    }

    func closeList() {
        asked += 1
        list?.close()
        list = nil
    }

    func pick(_ row: LoginChoices.Row, at target: BrowserTab.PasswordFillTarget) {
        closeList()
        switch row {
        case .account(let entry): Task { await tab?.fill(entry.login, at: target) }
        case .strong: Task { await useStrong(at: target) }
        case .all: tab?.app.workbench.open("passwords:")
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

    /// Asks whether to save what the user signed in with, if it is new.
    private func ask() async {
        guard let tab, let typed = sent, tab.isPersonal else { return sent = nil }
        (sent, made) = (nil, nil)
        asking = true
        defer { asking = false }
        let store = tab.web.configuration.websiteDataStore.identifier
        do {
            guard let offer = try await BrowserPasswords(store: store).offer(for: typed) else { return }
            show(offer.login, typed.password, isNew: offer.isNew, in: store)
        } catch {
            Banner.show(String(localized: "Couldn’t read the password from your Keychain."), style: .error)
        }
    }

    private func show(_ login: BrowserPasswords.Login, _ password: String, isNew: Bool, in store: UUID?) {
        closeCard()
        guard let tab, let page = tab.web.superview else { return }
        let book = tab.app.part { PasswordBook() }
        let card = SavePasswordCard.floating(login, isNew: isNew) { [weak self] answer in
            self?.closeCard()
            guard answer != .notNow else { return }
            Task {
                await book.change(store) {
                    if answer == .save {
                        try await $0.save(password, for: login)
                    } else {
                        try await $0.neverAsk(login.origin)
                    }
                }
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
