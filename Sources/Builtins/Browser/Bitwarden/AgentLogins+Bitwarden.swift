// `kelp browser login` with a login of the user's Bitwarden: what is asked first, and the sign-in once it's allowed.
import Core
import DesignKit
import KelpKit

extension BrowserTab {
    /// What to ask the user so that the agent can sign in with a login of their Bitwarden: to connect it, to open it,
    /// or which login. nil when there is nothing to ask. Until they allow one the agent hears of no account, only the
    /// question. A login that Kelp has too, or that the user hid, isn't asked about (`known`).
    func askBitwarden(
        _ bitwarden: Bitwarden, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        guard place.origin.hasPrefix("https://"), bitwarden.account != nil || bitwarden.offers else { return nil }
        guard try await run(Self.signsInJS) as? Bool == true else {
            guard bitwarden.account != nil else { return nil }
            throw RPCError.invalidParams("No sign-in form on this page: open the site's sign-in page first.")
        }
        guard bitwarden.account != nil else { return ask(.offer, bitwarden, at: place) }
        guard bitwarden.isOpen else { return ask(.unlock, bitwarden, at: place) }
        let taken = Set(known.map(\.login))
        let names = try await bitwarden.logins(at: place.origin).map(\.login).filter { !taken.contains($0) }
            .map(\.username)
        guard !names.isEmpty else { return nil }
        return ask(names.count == 1 ? .login : .pick, bitwarden, at: place, names)
    }

    /// Signs in with the login the user just allowed. nil when their answer was about something else: Bitwarden is
    /// connected or open now, and the command goes on from there.
    func signIn(
        allowedIn bitwarden: Bitwarden, _ answer: JSONValue, at place: SignInPlace, known: [BrowserPasswords.Entry]
    ) async throws -> JSONValue? {
        guard answer["manager"] != nil, let kind = answer["kind"]?.string.flatMap(PasswordAsk.Kind.init),
            kind == .login || kind == .pick
        else { return nil }
        let picked = place.session.flatMap { app.part { LoginAsks() }.asks[$0]?.picked }
        guard let user = answer["user"]?.string ?? picked,
            let login = BrowserPasswords.Login(site: place.origin, username: user),
            !known.contains(where: { $0.login == login && $0.ruling == .hidden })
        else { throw RPCError.refused("The user didn't say which account: kelp browser login asks them again.") }
        let password = try await password(for: login, in: bitwarden, at: place)
        try await place.passwords.lend(login, from: Bitwarden.name)
        return try await signIn(login, password, at: place)
    }

    /// Signs in with a login the user let agents use before, asking again if they took that back.
    func signIn(
        with entry: BrowserPasswords.Entry, in bitwarden: Bitwarden, at place: SignInPlace
    ) async throws -> JSONValue {
        if entry.ruling == .ask || !bitwarden.isOpen {
            guard try await run(Self.signsInJS) as? Bool == true else {
                throw RPCError.invalidParams("No sign-in form on this page: open the site's sign-in page first.")
            }
            guard bitwarden.isOpen else { return ask(.unlock, bitwarden, at: place) }
            return ask(.login, bitwarden, at: place, [entry.login.username])
        }
        return try await signIn(entry.login, password(for: entry.login, in: bitwarden, at: place), at: place)
    }

    private func password(
        for login: BrowserPasswords.Login, in bitwarden: Bitwarden, at place: SignInPlace
    ) async throws -> String {
        do {
            if let found = try await bitwarden.logins(at: place.origin).first(where: { $0.login == login }) {
                return found.password
            }
        } catch is Bitwarden.Locked {
            throw RPCError.refused("The user's Bitwarden closed: kelp browser login asks them to open it.")
        }
        throw RPCError.refused("The user's Bitwarden has no \(login.username) for \(place.site) any more.")
    }

    /// The question for kelpd to put on the agent's row, and for the card over its terminal to answer.
    private func ask(
        _ kind: PasswordAsk.Kind, _ bitwarden: Bitwarden, at place: SignInPlace, _ names: [String] = []
    ) -> JSONValue {
        if let session = place.session {
            app.part { LoginAsks() }.asks[session] = LoginAsks.Ask(
                kind, site: place.site, manager: Bitwarden.name, users: names,
                unlock: { password in
                    do { try await bitwarden.unlock(password) } catch { return AppModel.message(error) }
                    return nil
                },
                connect: { [app] in await BitwardenSheet.run(app) },
                stopOffering: { bitwarden.stopOffering() })
        }
        var fields: [String: JSONValue] = [
            "kind": .string(kind.rawValue), "site": .string(place.site), "origin": .string(place.origin),
            "manager": .string(Bitwarden.name)
        ]
        if kind == .login { fields["user"] = names.first.map(JSONValue.string) }
        return .object(["ask": .object(fields)])
    }
}
