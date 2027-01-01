import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Background clients over the socket (`client.*`): what is kept of a token, whose calls a connection's are once it
// signed in, and what a token taken back leaves. What a client may do is in AgentRulesClientTests.

private func signedIn(_ d: Daemon, _ token: String) async throws -> RPCClient {
    let connection = try RPCClient(socket: d.socketPath)
    _ = try await connection.call(ClientAuth(token: token))
    return connection
}

@Test func aClientSignsInStartsItsSessionsAndIsHungUpOnWhenTakenBack() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let place = try await firstWorkspace(w)
    let users = try await w.c.call(SessionCreate(worktreeId: place.id, command: "cat"))
    let made = try await w.c.call(ClientCreate(name: " bot ", repos: [w.repo.id]))
    #expect(made.grant.name == "bot" && made.grant.lastUsedAt == nil)
    let kept = try #require(try w.d.store.daemonState("clients", as: JSONValue.self)), text = "\(kept)"
    #expect(!text.contains(made.token) && text.contains(Data(made.token.utf8).sha256))

    let bot = try await signedIn(w.d, made.token)
    defer { bot.close() }
    #expect(try await w.c.call(ClientList()).first?.lastUsedAt != nil)
    let its = try await bot.call(SessionCreate(worktreeId: place.id, command: "cat"))
    #expect(try w.d.store.forAnAgent(its.id), "what it starts is an agent's")
    _ = try await bot.call(SessionSend(id: its.id, text: "hello-client", enter: false))
    #expect(try await waitFor { try await bot.call(SessionRead(id: its.id)).contains("hello-client") })
    await expectRefusal { try await bot.call(SessionSend(id: users.id, text: "no")) }

    _ = try await w.c.call(ClientRevoke(id: made.grant.id))
    await #expect(throws: (any Error).self) { _ = try await bot.call(RepoList()) }
    #expect(try await w.c.call(ClientList()).isEmpty)
    #expect(try await w.c.call(SessionList()).first { $0.id == its.id }?.status != .exited, "its session goes on")
    await expectRefusal { try await signedIn(w.d, made.token) }
}

/// A client has no session to be its sessions' parent, so the one it names, of its own, is kept as it says.
@Test func aClientsSessionKeepsTheParentItNames() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let place = try await firstWorkspace(w)
    let bot = try await signedIn(w.d, try await w.c.call(ClientCreate(name: "bot", repos: [w.repo.id])).token)
    defer { bot.close() }
    let first = try await bot.call(SessionCreate(worktreeId: place.id, command: "cat"))
    let live = try #require(w.d.sessions.existing(first.id))
    _ = live.update { $0.agent = "claude" }
    w.d.sessions.publish(live)
    #expect(try await waitFor { try w.d.store.session(first.id)?.isAgent == true })
    let command = try await bot.call(SessionCreate(worktreeId: place.id, command: "cat", parent: first.id))
    #expect(command.startedBy == first.id)
}

@Test func aClientNeedsANameAndProjectsThatAreThere() async throws {
    let w = try await world()
    defer { w.d.stop() }
    for (name, repos) in [("  ", [w.repo.id]), ("bot", []), ("bot", [UUID().uuidString])] {
        await #expect(throws: RPCError.self, "\(name) \(repos)") {
            _ = try await w.c.call(ClientCreate(name: name, repos: repos))
        }
    }
    #expect(try await w.c.call(ClientList()).isEmpty)
}

/// A client's `kelp` starts kelpd when none runs, with the client's token in its environment. No session inherits it:
/// an agent could read it, and every `kelp` there would be refused as a sign-in from inside a session.
@Test func sessionsDontInheritTheTokenKelpdWasStartedWith() async throws {
    let kelp = try #require(ProcessInfo.processInfo.environment["KELP_TRAMPOLINE"])
    let home = tmp(), kelpd = Process()
    kelpd.executableURL = URL(fileURLWithPath: kelp).deletingLastPathComponent().appendingPathComponent("kelpd")
    kelpd.environment = ProcessInfo.processInfo.environment.merging(
        ["KELP_HOME": home.path, ClientAuth.variable: "kelp_c_leaked"]) { $1 }
    kelpd.standardOutput = FileHandle.nullDevice
    kelpd.standardError = FileHandle.nullDevice
    try kelpd.run()
    defer { if kelpd.isRunning { kill(kelpd.processIdentifier, SIGKILL) } }   // only the one this test started
    let socket = home.appendingPathComponent("kelp.sock").path
    var answering: RPCClient?   // its file is there a moment before it listens
    _ = try await waitFor(10) {
        answering = try? RPCClient(socket: socket)
        return answering != nil
    }
    let c = try #require(answering)
    defer { c.close() }
    let shown = try await c.call(
        SessionCreate(cwd: home.path, command: "/bin/sh -c 'echo \"token=[$\(ClientAuth.variable)]\"; cat'"))
    #expect(try await waitFor(10) { try await c.call(SessionRead(id: shown.id)).contains("token=[") })
    #expect(try await c.call(SessionRead(id: shown.id)).contains("token=[]"))
    _ = try await c.call(DaemonShutdown())
}
