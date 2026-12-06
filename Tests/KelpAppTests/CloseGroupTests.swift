import AppKit
import Core
import Foundation
import GitKit
import TestSupport
import Testing

@testable import KelpKit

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
    /// archived, its folder and branch kept, while a banner offers Undo. Undo brings it back; the banner going
    /// unanswered removes it, a branch's folder too.
    @Test(arguments: [(true, true), (true, false), (false, false)])
    func aClosedGroupStaysUntilItsBannerGoes(branch: Bool, undo: Bool) async throws {
        let rig = try await AppRig()
        defer { rig.done() }
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        window.orderFrontRegardless()   // a banner shows in a window on screen
        defer { window.orderOut(nil) }
        let group =
            branch
            ? try await rig.client.call(
                WorktreeCreate(repoId: rig.project.id, branch: "fix-login", tabs: false, setup: false)
            ).worktree
            : try await rig.client.call(WorkspaceCreate(repoId: rig.project.id))
        rig.app.worktrees = try await rig.client.call(WorktreeList(repoId: rig.project.id))
        rig.app.upsert(try await rig.client.call(SessionCreate(worktreeId: group.id, agent: "shell")))   // still runs
        @MainActor func listed() async throws -> Worktree? {
            try await rig.client.call(WorktreeList(repoId: rig.project.id, archived: true)).first { $0.id == group.id }
        }
        WorkspaceActions(rig.app).close(group)
        let words = WorkspaceActions.closed(group.displayName, tabs: 0, agents: 0)
        #expect(try await waitFor { undoButton(on: words) != nil })
        #expect(try await listed()?.archived == true)
        #expect(FileManager.default.fileExists(atPath: group.path))
        #expect(Git.branchExists(rig.repo, "fix-login", remotes: .none) == branch)
        #expect(try await waitFor { rig.app.worktree(group.id)?.archived == true })
        if undo {
            click(try #require(undoButton(on: words)))
            #expect(try await waitFor { try await listed()?.archived == false })
        } else {
            Banner.dismissTop()
            #expect(try await waitFor { try await listed() == nil })
        }
        #expect(FileManager.default.fileExists(atPath: group.path) == (undo || !branch))
        #expect(Git.branchExists(rig.repo, "fix-login", remotes: .none) == (branch && undo))
    }
}

/// The Undo button on the banner that says `words`, in whichever window shows banners.
@MainActor private func undoButton(on words: String) -> NSButton? {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    for label in NSApp.windows.compactMap(\.contentView).flatMap(all).compactMap({ $0 as? NSTextField })
    where label.stringValue == words {
        var card = label.superview
        while let view = card {
            if let undo = all(view).compactMap({ $0 as? NSButton }).first(where: { $0.title == "Undo" }) { return undo }
            card = view.superview
        }
    }
    return nil
}
