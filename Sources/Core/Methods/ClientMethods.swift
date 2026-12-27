import Foundation

// Background clients (`client.*`). A program in the background (a launchd job, a chat bot's bridge) runs outside every
// terminal and app, so Kelp can't tell it is the user's and gives it an agent's rules with no session and no project
// (`Caller.detached`). The user lets one into projects of theirs with a token (`client.create`), which it sends once on
// each connection (`client.auth`).

/// A background client the user let in. Its token isn't here: Kelp keeps only the token's SHA-256.
public struct ClientGrant: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    /// The name the user gave it.
    public var name: String
    /// The projects (`Repo.id`) it may start sessions and workspaces in, and whose sessions it may read.
    public var repos: [String]
    /// Only true when the owner delegated one-time tool approvals in these projects.
    public var approvals: Bool?
    public var createdAt: Date
    /// When it last signed in; nil if it never did.
    public var lastUsedAt: Date?

    public init(
        id: String, name: String, repos: [String], createdAt: Date = Date(), lastUsedAt: Date? = nil,
        approvals: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.repos = repos
        self.approvals = approvals
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }
}

/// A client just let in, with its token, which is said this once.
public struct ClientCreated: Codable, Sendable, Equatable {
    public var grant: ClientGrant
    /// What the client sends to `client.auth`.
    public var token: String

    public init(grant: ClientGrant, token: String) {
        self.grant = grant
        self.token = token
    }
}

/// Lets a background client into projects and returns its token. The user's alone to call.
public struct ClientCreate: RPCMethod {
    public static let name = "client.create"
    public typealias Result = ClientCreated
    public var name: String
    /// The projects (`Repo.id`) it is let into: one at least.
    public var repos: [String]

    /// Permit one-time tool decisions for OMP, Codex and Antigravity, including chats started in the IDE.
    public var approvals: Bool?

    public init(name: String, repos: [String], approvals: Bool? = nil) {
        self.name = name
        self.repos = repos
        self.approvals = approvals
    }
}

/// Lists the background clients the user let in, oldest first. The user's alone to call.
public struct ClientList: RPCMethod {
    public static let name = "client.list"
    public typealias Result = [ClientGrant]

    public init() {}
}

/// Takes a client's token back and hangs up on it. The sessions it started go on. The user's alone to call.
public struct ClientRevoke: RPCMethod {
    public static let name = "client.revoke"
    public typealias Result = Done
    public var id: String

    public init(id: String) { self.id = id }
}

/// Signs this connection in as the background client `token` was made for: every later call on it is that client's.
/// Refused to a program in a session of Kelp's.
public struct ClientAuth: RPCMethod {
    public static let name = "client.auth"
    public typealias Result = ClientGrant
    /// The variable `kelp` takes a client's token from. kelpd drops it as it starts, or a kelpd that a client's `kelp`
    /// started would hand the token to every session.
    public static let variable = "KELP_CLIENT_TOKEN"
    public var token: String

    public init(token: String) { self.token = token }
}
