import Core
import Foundation
import Testing

@testable import AppTestKit
@testable import BuiltinMachines
@_spi(Window) @testable import KelpKit

/// A machine's terminal opens in the folder of the project on screen. It opens in the machine's home when that folder
/// can't be shared or there is none, and for a project on a host too, run from this Mac.
@MainActor
@Test(
    arguments: [
        ("home", false, ""), ("outside", false, " --home"), ("none", false, " --home"), ("host", true, " --home")
    ])
func aMachinesTerminalOpensInTheProjectOnScreen(place: String, remote: Bool, ending: String) throws {
    _ = testHome
    let made = URL(fileURLWithPath: Paths.root.path).appendingPathComponent("remote/box/app-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: made) }
    if remote {
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: "box", path: "/srv/app"))
            .write(to: made.appendingPathComponent(RemoteHost.marker))
    }
    let folders = ["home": NSHomeDirectory() + "/no-such-project", "outside": "/opt/app", "host": made.path]
    let app = AppModel(builtins: [])
    app.repos = [Repo(id: "r", name: "app", path: "/opt/app")]
    app.worktrees = folders[place].map { [Worktree(id: "w", repoId: "r", branch: "main", path: $0)] } ?? []
    app.workbench.workspaceId = "w"
    let shell = Machines.machineShell(app, "deb")
    #expect(shell.line == "kelp vm run 'deb'" + ending)
    #expect(shell.cwd == (remote ? NSHomeDirectory() : nil))
}
