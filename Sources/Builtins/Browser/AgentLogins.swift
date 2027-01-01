// `kelp browser login` and `signup`: an agent's page signed in with a password the agent never sees.
import AppKit
import Core
import CorePasswords
import DesignKit
import KelpKit
import WebKit

extension BrowserTab {
    /// Where an agent's page may be signed in: its address, its site, and the passwords of the project's profile.
    struct SignInPlace {
        let url: URL, origin: String, passwords: BrowserPasswords, store: UUID?, chat: BrowserPasswords.Chat
        var session: String?
        var site: String { BrowserPasswords.site(origin) }
    }

    /// A page of the agent's own alone: in a tab with the user's login, signing in would take theirs away.
    private func signInPlace(_ args: JSONValue) throws -> SignInPlace {
        guard agent, !requiresHostNetwork else {
            throw RPCError.refused("Kelp signs in on a page of your own only: kelp browser open <url> opens one.")
        }
        guard let session = args["session"]?.string.flatMap(app.session), let url = web.url, !web.isLoading else {
            throw RPCError.internalError("The page is still loading: kelp browser wait, then try again.")
        }
        guard let origin = BrowserPasswords.origin(url) else {
            throw RPCError.refused(
                "Kelp keeps passwords for https sites and dev servers on this Mac only. On a page like this one, "
                    + "use a test password of your own.")
        }
        let store = PasswordBook.store(of: args["workspace"]?.string, app)
        return SignInPlace(
            url: url, origin: origin, passwords: BrowserPasswords(store: store), store: store,
            chat: .init(title: session.displayTitle, agent: session.agent), session: session.id)
    }

    /// Lists the accounts the agent may use on the site, or signs in with one. Of the others it hears no name: where
    /// it may use none, or asks for others by where they are ("kelp", "bitwarden"), the answer is what to ask the user
    /// (`BrowserRelay.askForPassword`), and kelpd sends the command again once they allowed it (`allowed`). One the
    /// user hid isn't there for an agent: it hears the same words as when there is none.
    func login(_ args: JSONValue) async throws -> JSONValue {
        let place = try signInPlace(args)
        let here = try await LoginSources.known(at: place.origin, place.passwords, app)
        let accounts = here.filter { $0.rule == .use }
        // The page may have gone to another site while the user was asked.
        let answer = args["allowed"].flatMap { $0["origin"]?.string == place.origin ? $0 : nil }
        if let answer, let signedIn = try await signIn(allowedBy: answer, at: place, known: here) {
            return signedIn
        }
        let wanted = args["account"]?.string
        let numbered = wanted.flatMap(Int.init).flatMap { accounts.indices.contains($0 - 1) ? accounts[$0 - 1] : nil }
        if let entry = accounts.first(where: { $0.login.username == wanted }) ?? numbered {
            if entry.manager != nil { return try await signIn(with: entry, at: place) }
            return try await signIn(entry.login, place.passwords.password(for: entry.login), at: place)
        }
        if wanted != nil || accounts.isEmpty, let ask = try await askLogin(wanted, at: place, known: here) {
            return ask
        }
        if let wanted {
            throw RPCError.invalidParams("No account \(wanted) for \(place.site): kelp browser login lists them.")
        }
        return listing(accounts.map { ($0.login.username, $0.purpose) }, at: place, known: here)
    }

    /// The accounts the agent may use, by name and what they are for.
    func listing(
        _ named: [(user: String, purpose: String?)], at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) -> JSONValue {
        let rows = named.map { one in
            let user = ["user": JSONValue.string(one.user)]
            return JSONValue.object(one.purpose.map { user.merging(["for": .string($0)]) { $1 } } ?? user)
        }
        var listed: [String: JSONValue] = ["site": .string(place.site), "accounts": .array(rows)]
        if !rows.isEmpty { listed["others"] = others(at: place.origin, in: known, offered: false) }
        return .object(listed)
    }

    /// Where the user has logins for the site that the agent may ask for, so that it knows to: in Kelp, whose
    /// `entries` of the site wait for an answer, or in a password manager. `offered`: also one that isn't connected.
    private func others(at origin: String, in entries: [BrowserPasswords.Entry], offered: Bool) -> JSONValue? {
        let kelp = entries.contains { $0.manager == nil && $0.rule == .ask }
        let managers = offered || !LoginSources.connected(app).isEmpty ? LoginSources.names(at: origin, app) : []
        let names = (kelp ? ["Kelp"] : []) + managers
        return names.isEmpty ? nil : .string(names.joined(separator: " or "))
    }

    /// Signs the agent's page in with a password it doesn't see.
    func signIn(
        _ login: BrowserPasswords.Login, _ password: String, at place: SignInPlace
    ) async throws -> JSONValue {
        try await shut(at: place, password) {
            try await $0.signIn(as: login.username)
        } then: {
            try await place.passwords.used(login, by: place.chat)
        }
    }
    /// The same with a login of `manager`, and the code of its two-step login, which the agent doesn't see either.
    func signIn(_ found: FoundLogin, of manager: any LoginSource, at place: SignInPlace) async throws -> JSONValue {
        try await shut(at: place, found.password) {
            try await $0.signIn(as: found.login.username, code: found.code)
        } then: {
            try await place.passwords.used(found.listed, by: place.chat, in: manager.name)
        }
    }

    /// Makes an account: Kelp makes the password, keeps it for agents and sends the form the agent filled in.
    func signup(_ args: JSONValue) async throws -> JSONValue {
        let place = try signInPlace(args)
        let user = args["user"]?.string ?? "", purpose = Self.oneLine(args["for"]?.string ?? "")
        guard let login = BrowserPasswords.Login(site: place.origin, username: user), !purpose.isEmpty else {
            throw RPCError.invalidParams("signup needs a username and what the account is for")
        }
        guard let form = try await run(Self.typedJS, ["username": login.username]) as? [String: Any] else {
            throw RPCError.invalidParams("No sign-up form that Kelp can fill on this page: open it first.")
        }
        if let missing = form["missing"] as? [String], !missing.isEmpty {
            throw RPCError.invalidParams(
                "The form wants more: \(missing.joined(separator: ", ")). Fill that in on the page, then sign up again."
            )
        }
        // The same words whether the user hid that password or not.
        let taken = RPCError.refused("Kelp can't keep a new password for \(login.username) there: choose another name.")
        let bitwarden = Bitwarden.keeper(at: place.origin, app)
        let known =
            try await LoginSources.known(at: place.origin, place.passwords, app).map(\.login)
            + (await bitwarden?.known(at: place.origin).map(\.login) ?? [])
        guard !known.contains(where: { $0.username == login.username }) else { throw taken }
        let password = BrowserPasswords.strong(), typed = form["typed"] as? [[String: Any]] ?? []
        return try await shut(at: place, password) { page in
            // Kept before it is sent: nobody else knows it, should the site take it and Kelp quit.
            guard try await place.passwords.keep(password, for: login, by: place.chat, purpose: purpose) else {
                throw taken
            }
            do { try await page.signUp(as: login.username, typed: typed) } catch {
                guard page.mayHaveAccount else {
                    try await place.passwords.remove(login)
                    throw error
                }
                throw RPCError.internalError(
                    "\((error as? RPCError)?.message ?? error.localizedDescription) The site may have made the account "
                        + "all the same, so Kelp keeps its password: kelp browser login \(login.username) tries it.")
            }
        } then: {
            try await place.passwords.used(login, by: place.chat)
            await bitwarden?.take(login, from: place.store)
        }
    }

    /// Shuts the agent out of its page while `signIn` runs on a hidden one, then opens the page where the site led, or
    /// as it was when the site refused. Everything the agent left behind goes first (its scripts with the page's
    /// process, what it put in the site's storage and caches), so nothing of it runs on the page with the password.
    private func shut(
        at place: SignInPlace, _ password: String, _ signIn: (HiddenSignIn) async throws -> Void,
        then signedIn: () async throws -> Void
    ) async throws -> JSONValue {
        guard signInCover == nil else { throw Self.shutOut }
        coverPage()
        if let pid = webProcess { kill(pid, SIGKILL) }
        let store = web.configuration.websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        let page = HiddenSignIn(origin: place.origin, password: password, in: store)
        var left: (url: URL?, session: [String: String]) = (place.url, [:]), failure: Error?
        do {
            try await page.open(place.url)
            try await signIn(page)
            left = try await page.left()
            try await signedIn()
        } catch { failure = error }
        page.close()
        uncoverPage()
        await app.part { PasswordBook() }.change(place.store) { _ in }   // the Passwords tab reads again
        web.load(URLRequest(url: left.url ?? place.url))
        let answer = try await settled(["site": .string(place.site), "change": .string("new page")], within: 10)
        if let failure { throw failure }
        guard !left.session.isEmpty, BrowserPasswords.origin(web.url) == BrowserPasswords.origin(left.url) else {
            return answer
        }
        _ = try await run(
            "for (const [k, v] of Object.entries(kept)) sessionStorage.setItem(k, v)", ["kept": left.session])
        web.reload()
        return try await settled(["site": .string(place.site), "change": .string("new page")], within: 10)
    }

    /// An answer that brought a new page of the agent's own, with the sign-in or sign-up form that page shows, so the
    /// agent knows `login` and `signup` are there. A sign-in form comes with the number of accounts the agent may use
    /// there, as `login` lists them. Pages with the user's login get nothing.
    /// Limit: a page that shows its form without loading anew (a route of a single-page app) isn't noted.
    func formNoted(_ action: BrowserAction, _ answer: JSONValue, _ args: JSONValue) async -> JSONValue {
        guard case .object(var fields) = answer, fields["page"] != nil, action != .info,
            agent, !requiresHostNetwork, loginSite == nil, signInCover == nil,
            let origin = BrowserPasswords.origin(web.url)
        else { return answer }
        do {
            guard let kind = try await run(Self.formJS) as? String else { return answer }
            var form: [String: JSONValue] = ["kind": .string(kind)]
            if kind == "signIn" {
                let passwords = BrowserPasswords(store: PasswordBook.store(of: args["workspace"]?.string, app))
                let here = try await LoginSources.known(at: origin, passwords, app)
                let usable = here.count { $0.rule == .use }
                form["accounts"] = .int(usable)
                if usable == 0 { form["others"] = others(at: origin, in: here, offered: true) }
            }
            fields["form"] = .object(form)
            return .object(fields)
        } catch {
            return answer   // the page went on to another one, or the Keychain can't be read: the answer holds as it is
        }
    }

    /// The user signs the agent's page in from the key's card with an account its agent may know, as `login` does:
    /// the agent never sees the password. The click is the user's yes, and the agent's next answer says who it is now.
    func signInForAgent(_ entry: BrowserPasswords.Entry, session: Session, store: UUID?) async {
        guard agent, let url = web.url, let origin = BrowserPasswords.origin(url), entry.login.origin == origin,
            entry.rule != .hidden
        else { return }
        let place = SignInPlace(
            url: url, origin: origin, passwords: BrowserPasswords(store: store), store: store,
            chat: .init(title: session.displayTitle, agent: session.agent))
        do {
            if entry.rule == .ask { try await place.passwords.set(.use, for: [entry.login]) }
            _ = try await signIn(entry.login, place.passwords.password(for: entry.login), at: place)
            key.handed = entry.login.username
        } catch {
            Banner.show(String(localized: "Couldn’t sign the page in: \(AppModel.message(error))"), style: .error)
        }
    }

    /// The answer of the agent's first command after the user signed its page in, with the account.
    func handedNoted(_ answer: JSONValue) -> JSONValue {
        guard let user = key.handed, case .object(var fields) = answer else { return answer }
        key.handed = nil
        fields["userSignedIn"] = .string(user)
        return .object(fields)
    }

    static let shutOut = RPCError.internalError("Kelp is signing in on this page: wait until that command is done.")

    /// One line of the agent's words, as the Passwords tab shows it.
    private static func oneLine(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
    }

    /// Whether the agent's page shows a sign-in form, so the user isn't asked for nothing.
    static let signsInJS = """
        window.__kelpAnywhere = true;
        \(LoginFormsJS.forms)
        return allForms().filter(signIn).length === 1;
        """
    /// Which form the page shows: the one `login` signs in with, else the one `signup` fills.
    static let formJS = """
        window.__kelpAnywhere = true;
        \(LoginFormsJS.forms)
        return allForms().filter(signIn).length === 1 ? 'signIn' : signUpForm() ? 'signUp' : null;
        """
    /// What the agent typed in the sign-up form, and the fields still missing. Passwords aren't read.
    private static let typedJS = """
        window.__kelpAnywhere = true;
        \(LoginFormsJS.forms)
        const form = signUpForm();
        if (!form) return null;
        const controls = others(formOf(form.fresh[0]));
        return {
          typed: controls.map(e => ({key: keyOf(e), value: e.value, on: !!e.checked})),
          missing: controls.filter(e => e !== form.user && !e.checkValidity()).map(e =>
            (e.labels?.[0]?.textContent || e.getAttribute('aria-label') || e.placeholder || e.name || e.type).trim())
        };
        """

    // MARK: the cover

    /// Covers the page while the agent is shut out of it. The user's clicks stay off the page too.
    private func coverPage() {
        let cover = SignInCover()
        pageHolder?.pin(cover)
        cover.fadeIn(Motion.base)
        signInCover = cover
        showButtons()
    }

    private func uncoverPage() {
        if let cover = signInCover, let page = cover.superview { cover.leaveGhost(in: page) }
        signInCover?.removeFromSuperview()
        signInCover = nil
        showButtons()
    }
}

/// "Kelp is signing in" in the page's place, and what that means for the agent.
final class SignInCover: NSView {
    init() {
        super.init(frame: .zero)
        let says = EmptyStateView()
        pin(says)
        says.show(
            String(localized: "Kelp is signing in"), symbol: "lock",
            text: String(localized: "The agent can’t read, run scripts, take pictures or record"))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.cardGround.cgColor }
    override func mouseDown(with event: NSEvent) {}   // not the page's
}
