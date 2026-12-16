import Core
import Foundation
import os

/// Persists scoped local client grants under `<KELP_HOME>/clients.json` (0600, atomic replace). Raw tokens are never
/// written to disk: only their SHA-256 hex digest is stored, and verification uses constant-time comparison.
final class ClientStore: Sendable {
    private struct StoredGrant: Codable, Sendable {
        var grant: ClientGrant
        var tokenHash: String
    }

    private let file: URL
    private let state = OSAllocatedUnfairLock<[StoredGrant]?>(initialState: nil)

    init(root: URL) {
        file = root.appendingPathComponent("clients.json")
    }

    /// Creates a new grant, persists its token hash atomically, and returns the grant with its one-time bearer token.
    func create(name: String, repos: [String], capabilities: [ClientCapability]) throws -> ClientCreated {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RPCError.invalidParams("Client name must not be empty.") }
        let uniqueCapabilities = uniqueOrdered(capabilities)
        guard !uniqueCapabilities.isEmpty else {
            throw RPCError.invalidParams("A client grant needs at least one capability.")
        }
        let uniqueRepos = uniqueOrdered(repos)
        let token = "kelp_c_" + PhoneSeal.random(32).base64URL
        let grant = ClientGrant(
            id: UUID().uuidString, name: trimmed, repos: uniqueRepos, capabilities: uniqueCapabilities,
            createdAt: Date(), lastUsedAt: nil)
        let entry = StoredGrant(grant: grant, tokenHash: Self.hash(token))
        try state.withLock { cached in
            var entries = cached ?? loadFromDisk()
            entries.append(entry)
            try writeToDisk(entries)
            cached = entries
        }
        return ClientCreated(grant: grant, token: token)
    }

    /// Returns all active grants sorted by creation time, without token hashes.
    func list() -> [ClientGrant] {
        state.withLock { cached in
            let entries = cached ?? loadFromDisk()
            cached = entries
            return entries.map(\.grant).sorted { $0.createdAt < $1.createdAt }
        }
    }

    /// Removes the grant with `id` and returns whether one was present.
    func revoke(id: String) throws -> Bool {
        try state.withLock { cached in
            var entries = cached ?? loadFromDisk()
            let before = entries.count
            entries.removeAll { $0.grant.id == id }
            guard entries.count != before else {
                cached = entries
                return false
            }
            try writeToDisk(entries)
            cached = entries
            return true
        }
    }

    /// Looks up a token in constant time across all stored grants, updates `lastUsedAt`, and returns the grant.
    func verify(token: String) -> ClientGrant? {
        guard !token.isEmpty else { return nil }
        let candidate = Array(Self.hash(token).utf8)
        return state.withLock { cached in
            var entries = cached ?? loadFromDisk()
            var matchedIndex: Int?
            for index in entries.indices where Self.constantTimeEqual(candidate, Array(entries[index].tokenHash.utf8)) {
                matchedIndex = index
            }
            guard let index = matchedIndex else {
                cached = entries
                return nil
            }
            entries[index].grant.lastUsedAt = Date()
            let updated = entries[index].grant
            cached = entries
            Log.store.attempt("updating \(file.lastPathComponent)") { try writeToDisk(entries) }
            return updated
        }
    }

    private func loadFromDisk() -> [StoredGrant] {
        guard let data = Data(contentsIfAny: file) else { return [] }
        return Log.store.attempt("reading \(file.lastPathComponent)") {
            try Self.decoder.decode([StoredGrant].self, from: data)
        } ?? []
    }

    /// Writes `clients.json` atomically with 0600 permissions so token hashes are never group- or world-readable.
    private func writeToDisk(_ entries: [StoredGrant]) throws {
        let data = try Self.encoder.encode(entries)
        let temp = file.deletingLastPathComponent().appendingPathComponent(".clients.\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            let reason = String(cString: strerror(errno))
            throw RPCError.internalError("Could not write \(file.lastPathComponent): \(reason)")
        }
        var written = false
        defer {
            _ = close(fd)
            if !written { _ = unlink(temp.path) }
        }
        let ok = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let count = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += count
            }
            return true
        }
        guard ok, fchmod(fd, 0o600) == 0, fsync(fd) == 0 else {
            let reason = String(cString: strerror(errno))
            throw RPCError.internalError("Could not flush \(file.lastPathComponent): \(reason)")
        }
        guard rename(temp.path, file.path) == 0 else {
            let reason = String(cString: strerror(errno))
            throw RPCError.internalError("Could not replace \(file.lastPathComponent): \(reason)")
        }
        written = true
    }

    private static func hash(_ token: String) -> String { Data(token.utf8).sha256 }

    private static func constantTimeEqual(_ left: [UInt8], _ right: [UInt8]) -> Bool {
        guard left.count == right.count else { return false }
        var diff: UInt8 = 0
        for index in left.indices { diff |= left[index] ^ right[index] }
        return diff == 0
    }

    private func uniqueOrdered<Element: Hashable>(_ items: [Element]) -> [Element] {
        var seen: Set<Element> = []
        return items.filter { seen.insert($0).inserted }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// What `client.*` handlers receive: the grant store, the records store (to verify repo ids), and live connections.
struct ClientGrants {
    let callers: Callers, records: Store, clients: Clients
    var store: ClientStore { callers.grants }
    init(_ callers: Callers, _ records: Store, _ clients: Clients) {
        self.callers = callers
        self.records = records
        self.clients = clients
    }
}

extension ClientCreate: Handled {
    func handle(_ grants: ClientGrants) throws -> ClientCreated {
        for repoId in repos where try grants.records.repo(repoId) == nil {
            throw RPCError.noProject(repoId)
        }
        return try grants.store.create(name: name, repos: repos, capabilities: capabilities)
    }
}

extension ClientList: Handled {
    static var quick: Bool { true }
    func handle(_ grants: ClientGrants) throws -> [ClientGrant] { grants.store.list() }
}

extension ClientRevoke: Handled {
    func handle(_ grants: ClientGrants) throws -> ClientRevoked {
        let revoked = try grants.store.revoke(id: id)
        if revoked {
            for connection in grants.clients.everyone() {
                let matched = connection.owner.withLock { owner -> Bool in
                    guard case .client(let grant)? = owner, grant.id == id else { return false }
                    owner = .unknown
                    return true
                }
                if matched { connection.hangUp() }
            }
        }
        return ClientRevoked(revoked: revoked)
    }
}

extension ClientAuth: Handled {
    /// Runs in order on the reader thread so a client that pipelines `client.auth` before its first call always sees
    /// the authenticated caller on that call.
    static var inOrder: Bool { true }
    func handle(_ grants: ClientGrants, conn: Int) throws -> ClientGrant {
        guard let connection = grants.clients.connection(conn) else {
            throw RPCError.refused("No active socket connection to authenticate.")
        }
        let current = grants.callers.caller(conn)
        guard current == .user || current == .detached else {
            throw RPCError.refused("This connection may not authenticate as a local client.")
        }
        guard let grant = grants.store.verify(token: token) else {
            throw RPCError.refused("Invalid or revoked client token.")
        }
        let upgraded = connection.owner.withLock { owner -> Bool in
            guard owner == .user || owner == .detached || owner == nil else { return false }
            owner = .client(grant)
            return true
        }
        guard upgraded else {
            throw RPCError.refused("This connection is already bound to another caller.")
        }
        return grant
    }
}

extension Methods {
    static let clientMethods: [any Answered.Type] = [
        ClientCreate.self, ClientList.self, ClientRevoke.self, ClientAuth.self
    ]
}
