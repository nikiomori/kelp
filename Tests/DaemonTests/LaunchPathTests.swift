import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A command in a tab finds the same programs as an agent and the user's terminal do: a login shell of its own would
/// put the system's folders and Homebrew's first.
@Test func aCommandKeepsTheOrderOfPath() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let file = tmp().appendingPathComponent("path")
    defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
    let made = try await w.c.call(
        SessionCreate(worktreeId: wt.id, command: "printf %s \"$PATH\" > '\(file.path)'; exec cat"))
    #expect(made.customCommand != nil, "the record keeps the line as before")
    #expect(try await waitFor(10) { (try? String(contentsOf: file, encoding: .utf8)) == Sessions.childPath })
}
