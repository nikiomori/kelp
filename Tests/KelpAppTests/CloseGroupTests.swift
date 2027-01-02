import AppKit
import Core
import Foundation
import GitKit
import TestSupport
import Testing
import WorkbenchKit

@testable import AppTestKit
@_spi(Window) @testable import KelpKit

/// The banner after a group closed says what went with it, and that its agents are paused, not ended.
@MainActor
@Test(arguments: [
    (0, 0, "Closed “fix-login”."), (1, 0, "Closed “fix-login” and its tab."),
    (3, 1, "Closed “fix-login” and its 3 tabs. Its agent is paused."),
    (2, 2, "Closed “fix-login” and its 2 tabs. Its 2 agents are paused.")
])
func aClosedGroupsBannerSaysWhatWent(tabs: Int, agents: Int, words: String) {
    #expect(WorkspaceActions.closed("fix-login", tabs: tabs, agents: agents) == words)
}

extension OneAtATime {
    /// Closing a group asks nothing, though a terminal runs there, and removes nothing yet: it leaves the sidebar
    /// archived, its folder and branch kept, while a banner offers Undo. Undo brings it back, and so does ⇧⌘T in the
    /// project for the whole minute, after the banner has gone; once the minute is over it is removed, a branch's
    /// folder too.
    @Test func aClosedGroupCanComeBackForItsMinute() async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.orderFrontRegardless()   // a banner shows in a window on screen
        defer { window.orderOut(nil) }

        let undone = try await closedGroup(rig, branch: "fix-undo")
        click(try #require(undoButton(on: undone.words)))
        try await ended(rig, undone.group, branch: "fix-undo", kept: true)

        let reopened = try await closedGroup(rig, branch: "fix-reopen")
        try await bannerGoes(rig, reopened.group)
        rig.app.workbench.workspaceId = rig.workspace.id
        WorkspaceActions(rig.app).reopenClosed()
        try await ended(rig, reopened.group, branch: "fix-reopen", kept: true)

        rig.app.workbench.groupUndoFor = 2
        let branch = try await closedGroup(rig, branch: "fix-login")
        try await bannerGoes(rig, branch.group)
        let plain = try await closedGroup(rig, branch: nil)
        try await bannerGoes(rig, plain.group)
        try await ended(rig, branch.group, branch: "fix-login", kept: false)
        try await ended(rig, plain.group, branch: nil, kept: false)
    }

    /// The banner of a closed tab, or group, goes before its time once ⇧⌘T brought that back: its Undo has nothing to do.
    @Test func undoGoesOnceItIsDoneAnotherWay() async throws {
        let rig = try await AppRig(files: [:])
        defer { rig.done() }
        _ = NSApplication.shared
        rig.app.extensions.reload()   // the Agents built-in closes a session's tab
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.orderFrontRegardless()   // a banner shows in a window on screen
        defer { window.orderOut(nil) }
        rig.app.workbench.workspaceId = rig.workspace.id
        func goes(_ words: String) async throws -> Bool {
            #expect(try await waitFor { undoButton(on: words) != nil })
            await mainActorTurns()   // ⇧⌘T is a key pressed later
            WorkspaceActions(rig.app).reopenClosed()
            return try await waitFor(5) { undoButton(on: words) == nil }
        }

        let run = try #require(await rig.app.call(SessionCreate(worktreeId: rig.workspace.id, command: "sleep 30")))
        rig.app.upsert(run)
        let area = EditorArea(app: rig.app, workspaceId: rig.workspace.id)
        area.open(TabURI.session(run.id))
        #expect(await area.closeTabAsking(try #require(area.layout.allTabs.first?.id)))
        #expect(try await goes("Closed “\(rig.app.catalog.displayName(run))”. It runs on for a minute."))
        #expect(try await goes(try await closedGroup(rig, branch: nil).words))
    }
}

/// Makes a group (on `branch`, or on the project's own folder) with a shell that still runs, and closes it. `words`
/// are its banner's.
@MainActor private func closedGroup(_ rig: AppRig, branch: String?) async throws -> (group: Worktree, words: String) {
    let group: Worktree
    if let branch {
        group = try await rig.client.call(
            WorktreeCreate(repoId: rig.project.id, branch: branch, tabs: false, setup: false)
        ).worktree
    } else {
        group = try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
    }
    // The archived too, as the app has them: one closed before this is still to be removed.
    rig.app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id, archived: true))
    rig.app.upsert(try await rig.client.call(SessionCreate(worktreeId: group.id, agent: "shell")))
    WorkspaceActions(rig.app).close(group)
    let words = WorkspaceActions.closed(group.displayName, tabs: 0, agents: 0)
    #expect(try await waitFor { undoButton(on: words) != nil })
    #expect(try await listed(rig, group)?.archived == true)
    #expect(FileManager.default.fileExists(atPath: group.path))
    if let branch { #expect(Git.branchExists(rig.repo, branch, remotes: .none)) }
    #expect(try await waitFor { rig.app.worktree(group.id)?.archived == true })
    return (group, words)
}

/// The banner goes, the minute goes on.
@MainActor private func bannerGoes(_ rig: AppRig, _ group: Worktree) async throws {
    Banner.dismissTop()
    await mainActorTurns()
    #expect(try await listed(rig, group)?.archived == true)
}

/// Waits until the closed group is back (`kept`) or removed. The project's own folder stays either way.
@MainActor private func ended(_ rig: AppRig, _ group: Worktree, branch: String?, kept: Bool) async throws {
    #expect(
        try await waitFor {
            let now = try await listed(rig, group)
            return kept ? now?.archived == false : now == nil
        })
    #expect(FileManager.default.fileExists(atPath: group.path) == (kept || branch == nil))
    if let branch { #expect(Git.branchExists(rig.repo, branch, remotes: .none) == kept) }
}

@MainActor private func listed(_ rig: AppRig, _ group: Worktree) async throws -> Worktree? {
    try await rig.client.call(WorktreeList(repoId: rig.project.id, archived: true)).first { $0.id == group.id }
}
