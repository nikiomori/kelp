import AppKit
import Core
import WorkbenchKit

/// A group closed in the last minute: archived, and removed once the minute is over unless Undo or ⇧⌘T brought it
/// back meanwhile.
@_spi(Window) public struct ClosedGroup: Equatable {
    let id: String, at: Date, wasOnScreen: Bool
}

extension Workbench {
    /// The group ⇧⌘T brings back: the last closed in the project on screen, still archived and within its minute.
    @_spi(Window) public var nextClosedGroup: ClosedGroup? {
        guard let repo = app.worktree(workspaceId)?.repoId else { return nil }
        return closedGroups.last { app.worktree($0.id)?.repoId == repo && app.worktree($0.id)?.archived == true }
    }
}

extension WorkspaceActions {
    /// ⇧⌘T: the group closed last in the project on screen when it closed after the last tab did, or else that tab.
    @_spi(Window) public func reopenClosed() {
        let bench = app.workbench
        if let group = bench.nextClosedGroup, group.at > bench.nextClosedTab?.at ?? .distantPast {
            reopen(group)
        } else {
            bench.reopenClosedTab()
        }
    }

    /// Undo for a closed group, from its banner or ⇧⌘T: it comes back, on screen if it was.
    func reopen(_ group: ClosedGroup) {
        let app = app
        app.workbench.closedGroups.removeAll { $0.id == group.id }
        Task {
            await app.call(WorktreeUnarchive(id: group.id))
            if group.wasOnScreen { app.workbench.show(workspace: group.id, comes: false) }
        }
    }

    /// Removes the closed group once its minute is over (its banner has gone by then), unless it came back: by Undo,
    /// ⇧⌘T, or Window › Archived Groups.
    func removeWhenOver(_ group: ClosedGroup) {
        let app = app, over = group.at.addingTimeInterval(app.workbench.groupUndoFor).timeIntervalSinceNow
        _ = Task {   // a sleep throws only when cancelled, which ends this as well
            try await Task.sleep(for: .seconds(max(over, 0)))
            guard app.workbench.closedGroups.contains(group) else { return }
            app.workbench.closedGroups.removeAll { $0 == group }
            guard app.worktree(group.id)?.archived == true else { return }
            // Refused (something was written there at the last moment): it comes back, and the error says why.
            if await app.call(WorktreeRemove(id: group.id)) == nil { await app.call(WorktreeUnarchive(id: group.id)) }
        }
    }
}
