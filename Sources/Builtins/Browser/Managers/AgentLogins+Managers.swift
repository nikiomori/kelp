// `kelp browser login` with a login the user is asked about first, in Kelp or in their password manager: the question,
// and the sign-in once it's allowed.
import Core
import DesignKit
import KelpKit

extension BrowserTab {
    /// What to ask the user so that the agent can sign in with a login it may not use yet: one of those Kelp has for
    /// the site (`known`), else one in a password manager. `name`: only that account, or what is in the place called
    /// so. nil when there is nothing to ask. Until they allow a login the agent hears of no account, only the question.
    func askLogin(
        _ name: String?, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        let asking = known.filter { $0.rule == .ask }
        if let entry = asking.first(where: { $0.manager != nil && $0.login.username == name }) {
            return try await signIn(with: entry, at: place)
        }
        let all = name == nil || name?.lowercased() == "kelp"
        let own = asking.filter { $0.manager == nil && (all || $0.login.username == name) }.map(\.login.username)
        guard !own.isEmpty else { return try await askManager(name, at: place, known: known) }
        try await needsForm()
        return ask(own.count == 1 ? .login : .pick, nil, at: place, own)
    }

    /// The user is asked for nothing where the page has no form to sign in with.
    private func needsForm() async throws {
        guard try await run(Self.signsInJS) as? Bool == true else {
            throw RPCError.invalidParams("No sign-in form on this page: open the site's sign-in page first.")
        }
    }

    /// The same for the user's password managers: which login, or to open a manager, or to connect one. A login they
    /// hid isn't asked about, nor one that Kelp has too (`known`).
    private func askManager(
        _ name: String?, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        let managers = LoginSources.all(app).filter {
            $0.mayHelp(at: place.origin) && (name.map($0.answers) ?? true)
        }
        let connected = managers.filter(\.isConnected)
        guard !managers.isEmpty else { return nil }
        if connected.isEmpty, try await run(Self.signsInJS) as? Bool != true { return nil }
        try await needsForm()
        guard !connected.isEmpty else { return ask(.offer, managers[0], at: place) }
        // The open ones first: nobody types a master password for a login that is in another.
        let taken = Set(known.filter { $0.manager == nil || $0.rule != .ask }.map(\.login))
        for manager in connected where manager.isOpen {
            let names = try await manager.logins(at: place.origin).map(\.login).filter { !taken.contains($0) }
                .map(\.username)
            if !names.isEmpty { return ask(names.count == 1 ? .login : .pick, manager, at: place, names) }
        }
        return connected.first { !$0.isOpen }.map { ask(.unlock, $0, at: place) }
    }

    /// Signs in with the login the user just allowed. nil when their answer was about something else: a manager is
    /// connected or open now, and the command goes on from there.
    func signIn(
        allowedBy answer: JSONValue, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        guard let kind = answer["kind"]?.string.flatMap(PasswordAsk.Kind.init), kind == .login || kind == .pick
        else { return nil }
        let picked = place.session.flatMap { app.part { LoginAsks() }.asks[$0]?.picked }
        guard let user = answer["user"]?.string ?? picked,
            let login = BrowserPasswords.Login(site: place.origin, username: user),
            !known.contains(where: { $0.login == login && $0.rule == .hidden })
        else { throw RPCError.refused("The user didn't say which account: kelp browser login asks them again.") }
        guard let name = answer["manager"]?.string else {
            guard known.contains(where: { $0.login == login && $0.manager == nil }) else {
                throw RPCError.refused("Kelp has no \(login.username) for \(place.site) any more.")
            }
            try await place.passwords.set(.use, for: [login])
            return try await signIn(login, place.passwords.password(for: login), at: place)
        }
        let manager = try connected(name), found = try await find(login, in: manager, at: place)
        try await place.passwords.lend(login, from: manager.name)
        return try await signIn(login, found.password, code: found.code, at: place)
    }

    /// Signs in with a login the user let agents use before, asking again if they took that back.
    func signIn(with entry: BrowserPasswords.Entry, at place: SignInPlace) async throws -> JSONValue {
        let manager = try connected(entry.manager ?? "")
        if entry.rule == .ask || !manager.isOpen {
            try await needsForm()
            guard manager.isOpen else { return ask(.unlock, manager, at: place) }
            return ask(.login, manager, at: place, [entry.login.username])
        }
        let found = try await find(entry.login, in: manager, at: place)
        return try await signIn(entry.login, found.password, code: found.code, at: place)
    }

    private func connected(_ name: String) throws -> any LoginSource {
        guard let manager = LoginSources.connected(app).first(where: { $0.name == name }) else {
            throw RPCError.refused("The user disconnected their \(name): kelp browser login looks elsewhere.")
        }
        return manager
    }

    private func find(
        _ login: BrowserPasswords.Login, in manager: any LoginSource, at place: SignInPlace
    ) async throws -> FoundLogin {
        do {
            if let found = try await manager.logins(at: place.origin).first(where: { $0.login == login }) {
                return found
            }
        } catch is Bitwarden.Locked {
            throw RPCError.refused("The user's \(manager.name) closed: kelp browser login asks them to open it.")
        }
        throw RPCError.refused("The user's \(manager.name) has no \(login.username) for \(place.site) any more.")
    }

    /// The question for kelpd to put on the agent's row, and for the card over its terminal to answer. `manager` is
    /// nil for a login of Kelp's own.
    private func ask(
        _ kind: PasswordAsk.Kind, _ manager: (any LoginSource)?, at place: SignInPlace, _ names: [String] = []
    ) -> JSONValue {
        if let session = place.session {
            app.part { LoginAsks() }.asks[session] = LoginAsks.Ask(
                kind, site: place.site, manager: manager?.name, users: names, asksItself: manager?.asksItself ?? false,
                unlock: { password in
                    do { try await manager?.unlock(password) } catch { return AppModel.message(error) }
                    return nil
                },
                connect: { await manager?.connect() ?? false }, stopOffering: { manager?.stopOffering() })
        }
        var fields: [String: JSONValue] = [
            "kind": .string(kind.rawValue), "site": .string(place.site), "origin": .string(place.origin)
        ]
        fields["manager"] = (manager?.name).map(JSONValue.string)
        if kind == .login { fields["user"] = names.first.map(JSONValue.string) }
        return .object(["ask": .object(fields)])
    }
}
