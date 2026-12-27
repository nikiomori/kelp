import AppKit
import Core
import DesignKit
import KelpKit
import SwiftUI

/// The key at the end of the address field: the accounts Kelp keeps for the page's site (`KeyLook`), and the card that
/// lists them. On the user's own page a click on one fills the form; on an agent's page it signs the agent in with one
/// its agent may know. A page of both (one the user gave an agent, one with the user's login) shows no key.
@MainActor
final class PasswordKey {
    private(set) lazy var button = IconButton(
        .symbol("key"), tip: String(localized: "Passwords for This Site")
    ) { [weak self] in self?.open() }
    private weak var tab: BrowserTab?
    private var reading: Task<Void, Never>?
    private(set) var look = KeyLook.none
    private var entries: [BrowserPasswords.Entry] = [], origin: String?
    private var card: NSPopover?, source: KeyCardSource?
    /// The account the user signed the agent's page in with, for the agent's next answer to name.
    var handed: String?

    init(_ tab: BrowserTab) {
        self.tab = tab
        button.isHidden = true
        track(owner: self, now: false) { [weak tab] in
            tab?.app.part { PasswordBook() }.changes ?? 0
        } changed: {
            [weak self] _ in
            self?.read()
        }
    }

    /// Whose passwords the page shows: the user's own page, or an agent's with the store of its chat's project.
    private var owner: (store: UUID?, agent: Session?)? {
        guard let tab else { return nil }
        if tab.isPersonal { return (tab.web.configuration.websiteDataStore.identifier, nil) }
        guard tab.agent, !tab.requiresHostNetwork, tab.loginSite == nil, tab.giving.grant == nil,
            let session = tab.ownerSession.flatMap(tab.app.session)
        else { return nil }
        return (PasswordBook.store(of: session.worktreeId, tab.app), session)
    }

    /// Reads again what the key shows: at each page the tab loads, and as the passwords change.
    func read() {
        reading?.cancel()
        reading = Task { [weak self] in await self?.reread() }
    }

    private func reread() async {
        guard let tab, let owner, !tab.web.isLoading, let origin = BrowserPasswords.origin(tab.web.url) else {
            return show(.none, [], nil)
        }
        let entries: [BrowserPasswords.Entry], form: Bool
        do {
            // The one used last comes first, as in the list under a field.
            entries = try await BrowserPasswords(store: owner.store).entries()
                .filter { $0.login.origin == origin && (owner.agent == nil || $0.ruling != .hidden) }
                .sorted { ($0.used ?? .distantPast) > ($1.used ?? .distantPast) }
            form = entries.isEmpty ? try await tab.run(BrowserTab.formJS) is String : false
        } catch {
            // A Keychain Kelp can't read (Passwords says why), or a page on its way to the next, which reads again.
            return show(.none, [], nil)
        }
        guard !Task.isCancelled, BrowserPasswords.origin(tab.web.url) == origin else { return }
        show(KeyLook(accounts: entries.count, form: form), entries, origin)
    }

    private func show(_ look: KeyLook, _ entries: [BrowserPasswords.Entry], _ origin: String?) {
        (self.look, self.entries, self.origin) = (look, entries, origin)
        button.isHidden = look == .none
        if case .accounts(let count) = look {
            button.title = "\(count)"
            button.contentTintColor = .themeAccent
            button.restFill = .fillTint(.themeAccent)
        } else {
            button.title = ""
            button.contentTintColor = .secondaryLabelColor
            button.restFill = nil
        }
        tab?.address.fitAccessory()
        if look == .none { close() } else { source?.model = model() }
    }

    private func model() -> KeyCardModel {
        let agent = owner?.agent.map { tab?.app.catalog.name($0.agent) ?? "" }
        return KeyCardModel(site: origin.map(BrowserPasswords.site) ?? "", entries: entries, agent: agent)
    }

    private func open() {
        guard let tab, origin != nil else { return }
        close()
        let source = KeyCardSource(model())
        let view = KeyCardView(
            source: source, names: { [app = tab.app] in app.catalog.name($0) },
            pick: { [weak self] in self?.pick($0) }, rule: { [weak self] in self?.change($0, $1) },
            all: { [weak self, weak tab] in
                self?.close()
                tab.map { $0.app.workbench.open($0.passwords) }
            })
        let card = Popover.make(Popover.host(view))
        (self.card, self.source) = (card, source)
        card.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    func close() {
        card?.close()
        (card, source) = (nil, nil)
    }

    private func pick(_ entry: BrowserPasswords.Entry) {
        close()
        guard let tab, let owner else { return }
        if let session = owner.agent {
            Task { await tab.signInForAgent(entry, session: session, store: owner.store) }
        } else if let target = tab.passwordFillTarget {
            Task { await tab.fill(entry.login, at: target) }
        }
    }

    /// What agents may do with a password that asks: the user's answer given here for good, or hidden by its tag.
    private func change(_ entry: BrowserPasswords.Entry, _ rule: BrowserPasswords.Rule) {
        guard let tab, let owner else { return }
        let login = entry.login, tags = entry.tags
        Task {
            await tab.app.part { PasswordBook() }.change(owner.store) { passwords in
                switch rule {
                case .use: try await passwords.allow(login, true)
                case .ask: try await passwords.allow(login, false)
                case .hidden: try await passwords.setTags(tags + [BrowserPasswords.Tag.hidden], for: login)
                }
            }
        }
    }
}
