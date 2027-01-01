import Core
import CoreEvents
import CorePasswords
import Foundation
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

private let vault = "chrome-extension://ponmlkjihgfedcbaponmlkjihgfedcbb/"

/// What the daemon's events said, as they came.
private final class Heard: Sendable {
    let said = OSAllocatedUnfairLock<[String]>(initialState: [])
    init(_ client: RPCClient) {
        client.onEvent = { [said] event in
            guard let event = event as? NativeHostEvent else { return }
            said.withLock { $0.append(event.id + " " + (event.message ?? "ended")) }
        }
    }
    func waits(for count: Int) async throws -> [String] {
        _ = try await waitFor(10) { said.withLock { $0.count } >= count }
        return said.withLock { $0 }
    }
}

@Test(arguments: [
    ("com.vault", vault, true), ("com.fox", "fox@vault.example", true),
    ("com.vault", "chrome-extension://abcdefghabcdefghabcdefghabcdefgh/", false), ("com.vault", "", false),
    ("com.fox", vault, false), ("com.none", vault, false), ("com.other", vault, false),
    ("../hosts/com.vault", vault, false)   // a name, not a path
])
func onlyTheExtensionsAnAppNamesReachItsHelper(name: String, caller: String, found: Bool) throws {
    let folder = try nativeHosts()
    defer { try? FileManager.default.removeItem(at: folder) }
    #expect((NativeHost.find(name, for: caller, in: [folder.appendingPathComponent("none"), folder]) != nil) == found)
}

/// The helper is told who calls and answers each message in turn; it reads what it was sent before it ends, and both an
/// end of its own and one asked for are told once.
@Test func aHelperAnswersUntilItEnds() async throws {
    let (d, c, _) = try daemon(), folder = try nativeHosts(), heard = Heard(c)
    defer {
        d.stop()
        try? FileManager.default.removeItem(at: folder)
    }
    d.clients.standIn(helpers: folder)
    _ = try await c.call(NativeHostOpen(id: "a", name: "com.vault", caller: vault))
    for message in [#"{"n":1}"#, "\"é\"", #""bye""#] { _ = try await c.call(NativeHostSend(id: "a", message: message)) }
    #expect(
        try await heard.waits(for: 3) == [
            #"a {"from":"\#(vault)","heard":{"n":1}}"#, #"a {"from":"\#(vault)","heard":"é"}"#, "a ended"
        ])
    await #expect(throws: RPCError.self) { try await c.call(NativeHostSend(id: "a", message: "1")) }
    // Firefox's helpers get the file, then who calls.
    _ = try await c.call(NativeHostOpen(id: "b", name: "com.fox", caller: "fox@vault.example"))
    _ = try await c.call(NativeHostSend(id: "b", message: "2"))
    _ = try await c.call(NativeHostClose(id: "b"))
    #expect(
        try await heard.waits(for: 5).suffix(2) == [#"b {"from":"fox@vault.example","heard":2}"#, "b ended"])
}

/// A password app's helper is for Kelp's browser: another program, an agent's too, can't start one.
@Test func onlyKelpsWindowStartsAHelper() async throws {
    let (d, c, _) = try daemon(), folder = try nativeHosts()
    defer {
        d.stop()
        try? FileManager.default.removeItem(at: folder)
    }
    d.clients.standIn(helpers: folder)
    d.clients.standIn(window: "/nowhere/KelpApp")   // this test runner is another program now
    await #expect(throws: RPCError.refused("Only Kelp's window talks to an extension's app.")) {
        try await c.call(NativeHostOpen(id: "a", name: "com.vault", caller: vault))
    }
}

/// A window that goes takes its helpers with it, one that doesn't end by itself too.
@Test func aHelperEndsWithItsWindow() async throws {
    let (d, c, root) = try daemon(), folder = try nativeHosts(stubborn: true)
    defer {
        d.stop()
        try? FileManager.default.removeItem(at: folder)
    }
    d.clients.standIn(helpers: folder)
    let window = try client(root), heard = Heard(window)
    _ = try await window.call(NativeHostOpen(id: "a", name: "com.vault", caller: vault))
    _ = try await window.call(NativeHostSend(id: "a", message: "1"))
    #expect(try await heard.waits(for: 1).count == 1)
    func runs() async throws -> Bool {
        try await c.call(ProcessRun(argv: ["/usr/bin/pgrep", "-f", folder.lastPathComponent + "/helper"])).code == 0
    }
    #expect(try await runs())
    window.close()
    #expect(try await waitFor(10) { try await !runs() })
}
