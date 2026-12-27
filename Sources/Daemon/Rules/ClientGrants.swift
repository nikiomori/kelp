import Core
import Foundation

/// The background clients the user let into projects (`client.*`), kept in the database with each token's SHA-256,
/// never the token. What a client may do is `AgentRules`' to say.
final class ClientGrants: Sendable {
    private struct Kept: Codable {
        var grant: ClientGrant, hash: String
    }
    private static let key = "clients"
    private let store: Store, clients: Clients
    /// Makes each read and its save one step. A sign-in marks its connection inside it too, so `revoke` finds every
    /// connection its client has.
    private let saving = NSLock()

    init(store: Store, clients: Clients) {
        self.store = store
        self.clients = clients
    }

    private func kept() throws -> [Kept] { try store.daemonState(Self.key, as: [Kept].self) ?? [] }

    func list() throws -> [ClientGrant] { try kept().map(\.grant) }

    func create(name: String, repos: [String], approvals: Bool? = nil) throws -> ClientCreated {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw RPCError.invalidParams("Name the client.") }
        guard !repos.isEmpty else { throw RPCError.invalidParams("Name a project to let the client into.") }
        for repo in repos where try store.repo(repo) == nil { throw RPCError.noProject(repo) }
        let token = "kelp_c_" + PhoneSeal.random(32).base64URL
        let grant = ClientGrant(id: UUID().uuidString, name: name, repos: repos, approvals: approvals)
        try saving.withLock {
            try store.setDaemonState(Self.key, try kept() + [Kept(grant: grant, hash: Data(token.utf8).sha256)])
        }
        return ClientCreated(grant: grant, token: token)
    }

    func revoke(_ id: String) throws {
        try saving.withLock {
            let all = try kept()
            guard all.contains(where: { $0.grant.id == id }) else {
                throw RPCError.invalidParams("No client \(id).")
            }
            try store.setDaemonState(Self.key, all.filter { $0.grant.id != id })
        }
        for connection in clients.everyone() {
            let its = connection.owner.withLock { owner in
                guard case .client(let grant) = owner, grant.id == id else { return false }
                owner = .unknown   // a call already read is refused, not answered as the client's
                return true
            }
            if its { connection.hangUp() }
        }
    }

    func signIn(_ token: String, on connection: Connection) throws -> ClientGrant {
        let hash = Data(token.utf8).sha256
        return try saving.withLock {
            var all = try kept()
            guard let index = all.firstIndex(where: { $0.hash == hash }) else {
                throw RPCError.refused("No background client has this token: it was taken back, or never made.")
            }
            all[index].grant.lastUsedAt = Date()
            try store.setDaemonState(Self.key, all)
            let grant = all[index].grant
            connection.owner.withLock { $0 = .client(grant) }
            return grant
        }
    }
}

extension ClientCreate: Handled {
    func handle(_ grants: ClientGrants) throws -> ClientCreated {
        try grants.create(name: name, repos: repos, approvals: approvals)
    }
}

extension ClientList: Handled {
    func handle(_ grants: ClientGrants) throws -> [ClientGrant] { try grants.list() }
}

extension ClientRevoke: Handled {
    func handle(_ grants: ClientGrants) throws -> Done {
        try grants.revoke(id)
        return Done()
    }
}

extension ClientAuth: Handled {
    /// What a client sends right behind it is already its own call.
    static var inOrder: Bool { true }
    func handle(_ grants: ClientGrants, conn: Int) throws -> ClientGrant {
        guard let connection = grants.connection(conn) else {
            throw RPCError.refused("Only a program on Kelp's socket signs in as a background client.")
        }
        return try grants.signIn(token, on: connection)
    }
}

extension ClientGrants {
    fileprivate func connection(_ conn: Int) -> Connection? { clients.connection(conn) }
}

extension Methods {
    static let clientMethods: [any Answered.Type] = [
        ClientCreate.self, ClientList.self, ClientRevoke.self, ClientAuth.self
    ]
}
