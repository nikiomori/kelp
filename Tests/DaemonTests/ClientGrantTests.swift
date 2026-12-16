import Core
import Foundation
import Testing

@testable import Daemon

/// End-to-end tests for scoped local client grants (`client.create`, `client.list`, `client.revoke`, `client.auth`):
/// atomic 0600 hash-only persistence, connection authentication, lineage recording, enforcement, and live revocation.
@Test func clientGrantLifecycleAuthScopingAndRevocation() async throws {
    let world = try await world()
    defer { world.d.stop() }
    let worktree = try await firstWorkspace(world)
    let userSession = try await world.c.call(SessionCreate(worktreeId: worktree.id, command: "cat"))

    // Create a second non-enrolled project to verify repo allowlist isolation over the live socket.
    let otherFolder = tmp().appendingPathComponent("other-client-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: otherFolder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: otherFolder) }
    let otherRepo = try await world.c.call(RepoAdd(path: otherFolder.path, init: false))
    let otherWorktree = try #require(try await world.c.call(WorktreeList(repoId: otherRepo.id)).first)

    // 1. User creates a scoped grant; raw token is never persisted to clients.json and file mode is 0600.
    let created = try await world.c.call(
        ClientCreate(name: "telegram-bot", repos: [world.repo.id], capabilities: [.read, .launch, .send, .uiOpen]))
    #expect(created.grant.name == "telegram-bot")
    #expect(created.grant.repos == [world.repo.id])
    #expect(created.grant.capabilities == [.read, .launch, .send, .uiOpen])
    #expect(created.grant.lastUsedAt == nil)
    #expect(created.token.hasPrefix("kelp_c_"))

    let storeFile = world.d.root.appendingPathComponent("clients.json")
    let rawDisk = try String(contentsOf: storeFile, encoding: .utf8)
    #expect(!rawDisk.contains(created.token))
    #expect(rawDisk.contains(Data(created.token.utf8).sha256))
    let mode = try FileManager.default.attributesOfItem(atPath: storeFile.path)[.posixPermissions] as? Int
    #expect(mode == 0o600)

    let listed = try await world.c.call(ClientList())
    #expect(listed.map(\.id) == [created.grant.id])

    // 2. Invalid tokens are rejected on a separate connection.
    let badConn = try RPCClient(socket: world.d.socketPath)
    defer { badConn.close() }
    await #expect(throws: RPCError.self) {
        _ = try await badConn.call(ClientAuth(token: "kelp_c_not_a_real_token"))
    }

    // 3. Valid token authenticates the connection, records lastUsedAt, and scopes actions cleanly.
    let clientConn = try RPCClient(socket: world.d.socketPath)
    defer { clientConn.close() }
    let authed = try await clientConn.call(ClientAuth(token: created.token))
    #expect(authed.id == created.grant.id)
    #expect(authed.lastUsedAt != nil)

    // Allowed: create a session in the enrolled repo and send to it; origin records `client:<id>`.
    let launched = try await clientConn.call(SessionCreate(worktreeId: worktree.id, command: "cat"))
    #expect(launched.origin == Caller.clientPrefix + created.grant.id)
    #expect(try world.d.store.forAnAgent(launched.id))
    _ = try await clientConn.call(SessionSend(id: launched.id, text: "hello-client", enter: false))
    #expect(try await waitFor { try await clientConn.call(SessionRead(id: launched.id)).contains("hello-client") })

    // Blocked: non-enrolled repo, unrelated user session, permission dialogs, and privilege escalation.
    await #expect(throws: RPCError.self) {
        _ = try await clientConn.call(SessionCreate(worktreeId: otherWorktree.id, command: "cat"))
    }
    await #expect(throws: RPCError.self) {
        _ = try await clientConn.call(SessionSend(id: userSession.id, text: "nope"))
    }
    await #expect(throws: RPCError.self) {
        _ = try await clientConn.call(SessionChoose(id: launched.id, answer: "allow"))
    }
    await #expect(throws: RPCError.self) {
        _ = try await clientConn.call(ClientCreate(name: "esc", repos: [otherRepo.id], capabilities: [.read]))
    }

    // 4. Revoking the grant disconnects the live authenticated connection and rejects future logins.
    let revoked = try await world.c.call(ClientRevoke(id: created.grant.id))
    #expect(revoked.revoked == true)
    #expect(try await world.c.call(ClientList()).isEmpty)
    await #expect(throws: (any Error).self) {
        _ = try await clientConn.call(RepoList())
    }
    let afterRevoke = try RPCClient(socket: world.d.socketPath)
    defer { afterRevoke.close() }
    await #expect(throws: RPCError.self) {
        _ = try await afterRevoke.call(ClientAuth(token: created.token))
    }
}

/// A program running inside an active Kelp session cannot authenticate as a local client even if it obtains a valid
/// client token (e.g. from a leaked environment variable).
@Test func sessionProcessCannotEscalateWithClientAuth() async throws {
    let world = try await world()
    defer { world.d.stop() }
    let worktree = try await firstWorkspace(world)
    let created = try await world.c.call(
        ClientCreate(name: "bot", repos: [world.repo.id], capabilities: [.read, .launch]))
    let authCall = #"\#(zshCall); r auth client.auth "{\"token\":\"\#(created.token)\"}"; cat"#
    let session = try await world.c.call(SessionCreate(worktreeId: worktree.id, command: "/bin/zsh -c '\(authCall)'"))
    #expect(
        try await waitFor(10) {
            try await world.c.call(SessionRead(id: session.id)).contains("may not authenticate as a local client")
        })
}

/// Invalid client creation requests (unknown project, empty name, empty capabilities) are refused cleanly.
@Test func clientCreateValidatesInputs() async throws {
    let world = try await world()
    defer { world.d.stop() }
    await #expect(throws: RPCError.self) {
        _ = try await world.c.call(ClientCreate(name: "   ", repos: [world.repo.id], capabilities: [.read]))
    }
    await #expect(throws: RPCError.self) {
        _ = try await world.c.call(ClientCreate(name: "bot", repos: [world.repo.id], capabilities: []))
    }
    await #expect(throws: RPCError.self) {
        _ = try await world.c.call(ClientCreate(name: "bot", repos: [UUID().uuidString], capabilities: [.read]))
    }
}
