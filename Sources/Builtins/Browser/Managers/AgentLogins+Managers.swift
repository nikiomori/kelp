// `kelp browser login` with a login of the user's password manager: what is asked first, and the sign-in once it's
// allowed.
import Core
import DesignKit
import KelpKit

extension BrowserTab {
    /// What to ask the user so that the agent can sign in with a login of their password manager (only the one called
    /// `name`, when given): which login, or to open a manager, or to connect one. nil when there is nothing to ask.
    /// Until they allow a login the agent hears of no account, only the question. One that Kelp has too, or that the
    /// user hid, isn't asked about (`known`).
    func askManager(
        _ name: String?, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        let managers = LoginSources.all(app).filter {
            $0.mayHelp(at: place.origin) && (name.map($0.answers) ?? true)
        }
        let connected = managers.filter(\.isConnected)
        guard !managers.isEmpty else { return nil }
        guard try await run(Self.signsInJS) as? Bool == true else {
            guard !connected.isEmpty else { return nil }
            throw RPCError.invalidParams("No sign-in form on this page: open the site's sign-in page first.")
        }
        guard !connected.isEmpty else { return ask(.offer, managers[0], at: place) }
        // The open ones first: nobody types a master password for a login that is in another.
        let taken = Set(known.map(\.login))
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
        guard let name = answer["manager"]?.string, let kind = answer["kind"]?.string.flatMap(PasswordAsk.Kind.init),
            kind == .login || kind == .pick
        else { return nil }
        let picked = place.session.flatMap { app.part { LoginAsks() }.asks[$0]?.picked }
        guard let user = answer["user"]?.string ?? picked,
            let login = BrowserPasswords.Login(site: place.origin, username: user),
            !known.contains(where: { $0.login == login && $0.ruling == .hidden })
        else { throw RPCError.refused("The user didn't say which account: kelp browser login asks them again.") }
        let manager = try connected(name), found = try await find(login, in: manager, at: place)
        try await place.passwords.lend(login, from: manager.name)
        return try await signIn(login, found.password, code: found.code, at: place)
    }

    /// Signs in with a login the user let agents use before, asking again if they took that back.
    func signIn(with entry: BrowserPasswords.Entry, at place: SignInPlace) async throws -> JSONValue {
        let manager = try connected(entry.manager ?? "")
        if entry.ruling == .ask || !manager.isOpen {
            guard try await run(Self.signsInJS) as? Bool == true else {
                throw RPCError.invalidParams("No sign-in form on this page: open the site's sign-in page first.")
            }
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

    /// The question for kelpd to put on the agent's row, and for the card over its terminal to answer.
    private func ask(
        _ kind: PasswordAsk.Kind, _ manager: any LoginSource, at place: SignInPlace, _ names: [String] = []
    ) -> JSONValue {
        if let session = place.session {
            app.part { LoginAsks() }.asks[session] = LoginAsks.Ask(
                kind, site: place.site, manager: manager.name, users: names, asksItself: manager.asksItself,
                unlock: { password in
                    do { try await manager.unlock(password) } catch { return AppModel.message(error) }
                    return nil
                },
                connect: { await manager.connect() }, stopOffering: { manager.stopOffering() })
        }
        var fields: [String: JSONValue] = [
            "kind": .string(kind.rawValue), "site": .string(place.site), "origin": .string(place.origin),
            "manager": .string(manager.name)
        ]
        if kind == .login { fields["user"] = names.first.map(JSONValue.string) }
        return .object(["ask": .object(fields)])
    }
}
