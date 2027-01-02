import Foundation
import Testing
import WorkbenchKit

@testable import AppTestKit
@testable import Core
@_spi(Window) @testable import KelpKit

/// A new terminal (⌘T, "+", New Terminal to the Right) asks to start where the terminal in front is; with an agent in
/// front, or nothing, it starts at the workspace's root.
@MainActor
@Test(arguments: [(String?.some(Session.shellAgent), true), (Session.claudeAgent, false), (nil, false)])
func aNewTerminalStartsWhereTheTerminalInFrontIs(front: String?, here: Bool) {
    let app = AppModel(builtins: []), workspace = "here-\(UUID().uuidString.prefix(6))"
    let session = Session(worktreeId: workspace, cwd: "/tmp", command: "zsh", agent: front)
    app.sessions = [session]
    let area = EditorArea(app: app, workspaceId: workspace)
    if front != nil { area.layout.add(TabURI.session(session.id)) }
    #expect(area.starter.terminalHere.cwdOf == (here ? session.id : nil))
    #expect(area.starter.terminalHere.agent == Session.shellAgent)
}
