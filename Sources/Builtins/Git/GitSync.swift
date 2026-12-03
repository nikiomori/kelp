import Core
import Foundation
import KelpKit

/// What runs on each workspace's branch now, by worktree id. The branch chip, the popover and the Source Control panel
/// all show it, and it outlives whichever of them started it. The app has one, as a part (`AppModel.part`).
@MainActor
@Observable
final class SyncState {
    struct Running: Equatable {
        /// "Pushing…", or the caller's word for several steps ("Syncing…").
        var title: String
        /// The step running now.
        var op: GitRemoteOp.Step
    }
    var running: [String: Running] = [:]
}

/// Every pull, push and fetch of a workspace's branch, wherever it's asked for (the window bar's popover, the panel,
/// the commands, Commit & Push). They run one at a time per branch, and `SyncState` says which. The git watch reads
/// again when one ends.
@MainActor
enum GitSync {
    static func state(_ app: AppModel) -> SyncState { app.part { SyncState() } }

    /// Runs `ops` (pull | push | fetch) one after another, stops at the first failure and returns its message, else
    /// nil. A push starts CI, so the branch chip looks for its run now. While one runs on the branch, another is
    /// refused.
    static func run(_ app: AppModel, _ wid: String, _ ops: [GitRemoteOp.Step], title: String? = nil) async -> String? {
        guard state(app).running[wid] == nil, let first = ops.first else {
            return ops.isEmpty ? nil : String(localized: "A pull or push is already running on this branch.")
        }
        state(app).running[wid] = .init(title: title ?? Self.title(first), op: first)
        defer {
            state(app).running[wid] = nil
            app.watchAgain(.git, app.gitKey(wid))
        }
        await BackgroundFetch.of(app).settle(wid)   // a background fetch of the project's refs ends first
        for op in ops {
            state(app).running[wid] = .init(title: title ?? Self.title(op), op: op)
            if let error = await app.tryCall(GitRemoteOp(id: wid, op: op)).error { return error }
            if op == .push { app.watchAgain(.ci, app.gitKey(wid)) }
        }
        if ops.contains(.fetch) || ops.contains(.pull) { BackgroundFetch.of(app).fetchedByHand(wid) }
        return nil
    }

    /// Pushes the branch, or, when the repository has no remote yet, asks to publish it to GitHub instead
    /// (`PublishSheet`). Returns whether it went out; when git refused, its reason is offered to an agent to fix.
    static func push(_ app: AppModel, _ wid: String) async -> Bool {
        if await app.quiet(GitBranches(id: wid))?.unpublished != nil { return await PublishSheet.run(app, wid) }
        guard let refused = await run(app, wid, [.push]) else { return true }
        GitFix(app).offer(refused, recipe: "fixPush", worktree: wid)
        return false
    }

    static func title(_ op: GitRemoteOp.Step) -> String {
        switch op {
        case .push: String(localized: "Pushing…")
        case .pull: String(localized: "Pulling…")
        case .fetch: String(localized: "Fetching…")
        }
    }

    /// A pull that stopped on conflicts is work for the agent: it is offered to it, and the answer is true. Any other
    /// failure is left to the caller.
    static func offerConflicts(_ app: AppModel, _ error: String, _ ops: [GitRemoteOp.Step], _ wid: String) -> Bool {
        guard ops.contains(.pull), error.lowercased().contains("conflict") else { return false }
        GitFix(app).offer(
            error, recipe: "resolveConflicts", worktree: wid,
            vars: ["base": String(localized: "the remote branch"), "files": String(localized: "see git status")])
        return true
    }

    /// Whether git refused a push because the remote has commits this branch lacks (the fix is to pull first).
    static func isRejected(_ error: String) -> Bool {
        ["[rejected]", "Updates were rejected", "fetch first", "non-fast-forward"].contains { error.contains($0) }
    }
}
