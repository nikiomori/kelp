import Foundation

// Scoped local client grants (`client.*`). A background service or local tool (such as a launchd job or a bot bridge)
// runs outside every terminal and app, so Kelp holds it to an agent's rules by default (`Caller.detached`). The user
// may grant such a client a token scoped to specific projects and capabilities (`client.create`); the client presents
// that token once per socket connection (`client.auth`).

/// What a scoped local client may do on an authenticated socket connection.
public enum ClientCapability: String, Codable, Sendable, Hashable, CaseIterable {
    /// Read projects, workspaces, sessions, diffs, status and usage.
    case read
    /// Create workspaces, worktrees and sessions in allowlisted projects.
    case launch
    /// Send input to, rename, restart or stop sessions started by this client.
    case send
    /// Open `session:<id>` tabs in Kelp's window for allowlisted projects.
    case uiOpen = "ui-open"
}

/// A granted local client, without its secret token (only the token's SHA-256 hash is kept on disk).
public struct ClientGrant: Codable, Sendable, Hashable, Identifiable {
    /// Unique identifier for this grant.
    public var id: String
    /// Human-readable label chosen by the user.
    public var name: String
    /// Project ids (`Repo.id`) this client may act on.
    public var repos: [String]
    /// Capabilities granted to this client.
    public var capabilities: [ClientCapability]
    /// When the grant was created.
    public var createdAt: Date
    /// When a connection last authenticated with this grant, if ever.
    public var lastUsedAt: Date?

    public init(
        id: String, name: String, repos: [String], capabilities: [ClientCapability], createdAt: Date = Date(),
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.repos = repos
        self.capabilities = capabilities
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }
}

/// Returned once by `client.create`: the stored grant metadata and its secret token, which is not stored in plain text.
public struct ClientCreated: Codable, Sendable, Equatable {
    /// The newly created grant record.
    public var grant: ClientGrant
    /// Secret bearer token to present to `client.auth` on future connections; shown only once.
    public var token: String

    public init(grant: ClientGrant, token: String) {
        self.grant = grant
        self.token = token
    }
}

/// Result of `client.revoke`.
public struct ClientRevoked: Codable, Sendable, Equatable {
    /// True when a grant with that id existed and was removed.
    public var revoked: Bool

    public init(revoked: Bool) {
        self.revoked = revoked
    }
}

/// Creates a scoped local client grant and returns its one-time token. Only the user may call this.
public struct ClientCreate: RPCMethod {
    public static let name = "client.create"
    public typealias Result = ClientCreated
    /// Human-readable name for the client.
    public var name: String
    /// Project ids (`Repo.id`) this client may access.
    public var repos: [String]
    /// Capabilities granted to this client.
    public var capabilities: [ClientCapability]

    public init(name: String, repos: [String], capabilities: [ClientCapability]) {
        self.name = name
        self.repos = repos
        self.capabilities = capabilities
    }
}

/// Lists all active scoped local client grants (without tokens). Only the user may call this.
public struct ClientList: RPCMethod {
    public static let name = "client.list"
    public typealias Result = [ClientGrant]

    public init() {}
}

/// Revokes a scoped local client grant and disconnects its live connections. Only the user may call this.
public struct ClientRevoke: RPCMethod {
    public static let name = "client.revoke"
    public typealias Result = ClientRevoked
    /// Grant id to revoke.
    public var id: String

    public init(id: String) {
        self.id = id
    }
}

/// Authenticates the current Unix-socket connection as a scoped local client. Refused from inside any Kelp session or
/// agent process tree.
public struct ClientAuth: RPCMethod {
    public static let name = "client.auth"
    public typealias Result = ClientGrant
    /// Secret token returned by `client.create`.
    public var token: String

    public init(token: String) {
        self.token = token
    }
}
