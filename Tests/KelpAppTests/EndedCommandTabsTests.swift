import AppKit
import Core
import Foundation
import TestSupport
import Testing
import WorkbenchKit

@testable import KelpKit

// The tab of a command an agent ran in it, once the command ended.

extension OneAtATime {
    /// One way a command's tab can stand when the command ends, and whether the tab stays.
    struct EndedTab: CustomTestStringConvertible {
        let testDescription: String
        var agent = Session.customAgent, exitCode: Int? = 0
        var startedBy = "claude"   // "claude", "shell" (your own terminal), "gone", or "you" (Kelp's window)
        var inFront = false, movedToTab = false, sawItRun = true
        let stays: Bool
    }

    /// The tab of an agent's command goes by itself when the command ends well out of sight, though it was never
    /// opened. One that failed, is in front, or is yours stays.
    @Test(arguments: [
        EndedTab(testDescription: "ended well, behind another tab", stays: false),
        EndedTab(testDescription: "the agent's record is gone", startedBy: "gone", stays: false),
        EndedTab(testDescription: "failed", exitCode: 1, stays: true),
        EndedTab(testDescription: "stopped", exitCode: 143, stays: true),
        EndedTab(testDescription: "no exit code", exitCode: nil, stays: true),
        EndedTab(testDescription: "in front", inFront: true, stays: true),
        EndedTab(testDescription: "started from your terminal", startedBy: "shell", stays: true),
        EndedTab(testDescription: "started in Kelp's window", startedBy: "you", stays: true),
        EndedTab(testDescription: "moved to a tab by you", movedToTab: true, stays: true),
        EndedTab(testDescription: "an agent, not a command", agent: "claude", stays: true),
        EndedTab(testDescription: "opened after it ended", sawItRun: false, stays: true)
    ])
    func anAgentsCommandThatEndedWellTakesItsTabAlong(_ tab: EndedTab) {
        let app = BareApp().app, workspace = "ended-\(UUID().uuidString.prefix(6))"
        let claude = Session(worktreeId: workspace, cwd: "/", command: "claude", agent: "claude")
        let shell = Session(worktreeId: workspace, cwd: "/", command: "zsh", agent: Session.shellAgent)
        var run = Session(worktreeId: workspace, cwd: "/", command: "make", agent: tab.agent, title: "Build")
        run.origin = ["claude": claude.id, "shell": shell.id, "gone": "no-such-session"][tab.startedBy]
        if tab.movedToTab { app.uiState[Session.inTabKey] = .array([.string(run.id)]) }
        app.sessions = [claude, shell, run]
        let area = EditorArea(app: app, workspaceId: workspace), uri = TabURI.session(run.id)
        area.layout.add(TabURI.session(claude.id))
        if tab.sawItRun {
            area.reconcile()
            #expect(area.layout.tab(uri: uri) != nil)
        }
        run.status = .exited
        run.exitCode = tab.exitCode
        app.sessions = [claude, shell, run]
        if !tab.sawItRun {
            app.sessions = [claude, shell]
            area.reconcile()   // the first look at the daemon, before the tab is opened
            app.sessions = [claude, shell, run]
            area.layout.add(uri, select: false)
        }
        if tab.inFront, let id = area.layout.tab(uri: uri)?.id { area.select(id) }
        area.reconcile()
        area.reconcile()   // any later change decides the same
        #expect((area.layout.tab(uri: uri) != nil) == tab.stays)
        #expect(app.workbench.closedTabs.all.map(\.uri) == (tab.stays ? [] : [uri]))
        #expect(area.layout.tab(uri: TabURI.session(claude.id)) != nil)
    }

    /// ⇧⌘T brings such a tab back with what the command printed. It isn't run again: a release would go out twice.
    @Test func anAgentsCommandComesBackWithoutRunningAgain() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        let app = rig.app, made = SessionCreate(worktreeId: rig.workspace.id, command: "true")
        var run = try #require(await app.call(made))
        #expect(
            try await waitFor {
                run = try await rig.client.call(SessionList()).first { $0.id == run.id } ?? run
                return run.status == .exited
            })
        run.origin = "no-such-session"
        app.sessions = [run]
        let area = EditorArea(app: app, workspaceId: rig.workspace.id), uri = TabURI.session(run.id)
        area.reopen(ClosedTab(uri: uri, title: "Build", workspace: rig.workspace.id, group: nil, index: nil))
        await Task {}.value   // a restart asked for above has begun by now
        #expect(app.restarting.isEmpty)
        #expect(area.layout.allTabs.map(\.uri) == [uri])
        #expect(try await rig.client.call(SessionList()).map(\.id) == [run.id])
    }
}
