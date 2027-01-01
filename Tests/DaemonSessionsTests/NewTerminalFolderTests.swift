import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A terminal opened from another starts in the folder that one's shell was in at its last prompt, when it's inside the
/// workspace; a folder outside it, or none known, starts it at the workspace's root as before.
@Test func aNewTerminalStartsInTheShellsFolder() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let workspace = try await firstWorkspace(w)
    let web = workspace.path + "/web"
    try FileManager.default.createDirectory(atPath: web, withIntermediateDirectories: true)
    let from = try await w.c.call(SessionCreate(worktreeId: workspace.id, command: "cat"))
    let shell = try #require(w.d.sessions.existing(from.id))
    let rows: [(shellsFolder: String?, starts: String)] = [
        (web, web), ("/usr", workspace.path), (nil, workspace.path)
    ]
    for (folder, starts) in rows {
        shell.state.withLock { $0.shellFolder = folder }   // as its prompt read it
        var create = SessionCreate(worktreeId: workspace.id, agent: Session.shellAgent)
        create.cwdOf = from.id
        #expect(try await w.c.call(create).cwd == starts, "\(folder ?? "none known")")
    }
}
