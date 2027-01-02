import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import BuiltinAgents
@_spi(Window) @testable import KelpKit
@testable import KelpWindow

/// Insert File… types the chosen files' paths into the pane as a drop of them does, and nothing when the picker is
/// cancelled. The picker is asked over the pane's window; a test answers for it, so no panel shows.
@MainActor
@Test(
    arguments: [
        (["shot 1.png"], #"{}/shot\ 1.png "#), (["a.png", "b.txt"], "{}/a.png {}/b.txt "), ([], nil)
    ] as [([String], String?)])
func insertFileTypesThePathsAsADropDoes(chosen: [String], typed: String?) async throws {
    _ = testHome
    let folder = tmp()
    let app = AppModel(builtins: Builtins.tested)
    let s = Session(id: "insert", cwd: folder.path, command: "zsh", agent: Session.shellAgent, status: .idle)
    app.upsert(s)
    let pane = PaneView(session: s, app: app)
    let real = PaneView.choose
    defer { PaneView.choose = real }
    var asked = 0
    PaneView.choose = { _ in
        asked += 1
        return chosen.map { folder.appendingPathComponent($0) }
    }
    #expect(await pane.insertFile() == typed?.replacingOccurrences(of: "{}", with: folder.path))
    #expect(asked == 1)
}

/// Insert File… is offered in ⌘P while an agent or terminal is the tab in front, saying where the path goes; in a group
/// with no such tab it isn't.
@MainActor @Test func insertFileIsOfferedForTheAgentOrTerminalInFront() {
    _ = testHome
    _ = NSApplication.shared
    let app = AppModel(builtins: Builtins.tested)
    app.extensions.reload()
    let folder = tmp().path
    let command = app.extensions.command("terminal.insertFile")
    withExtendedLifetime(MainWindowController(app: app)) {
        app.repos = [Repo(id: "r", name: "Atlas", path: folder)]
        app.worktrees = [
            Worktree(id: "own", repoId: "r", branch: "main", path: folder, createdAt: .distantPast),
            Worktree(id: "empty", repoId: "r", branch: "main", path: folder, note: "Empty")
        ]
        app.sessions = [Session(id: "s", worktreeId: "own", cwd: folder, command: "claude", agent: "claude")]
        app.workbench.show(workspace: "empty")
        #expect(command?.enabled?() == false)
        app.workbench.show(workspace: "own")   // its agent's tab comes in front
        #expect(command?.enabled?() == true)
        let name = app.catalog.displayName(app.sessions[0])
        #expect(command?.palette?.detail() == "Its path goes into “\(name)”, as a drop does")
        #expect(command?.palette?.icon == "plus")
    }
}
