import Core
import Foundation
import GRDB

/// Routines Kelp keeps for itself (`Routine.chore`), such as the nightly artifact sync. They run as a project's
/// routines do, but nobody opens their chats to look: a done run's agent is put away, and their group shows in no list.
extension Routines {
    /// Makes the routine that Artifacts Overview's Sync… added to a project, before routines could be Kelp's own, the
    /// artifact sync chore. Its group goes to the archive with its runs, whose agents pause, and the next run makes a
    /// group of its own.
    func adoptArtifactSync(_ workspaces: Workspaces) {
        Log.store.attempt("making the artifact sync Kelp's own") {
            let old = try store.db.read {
                try Routine.filter(Column("chore") == nil && Column("prompt") == Routine.artifactSyncPrompt).fetchAll(
                    $0)
            }
            for var routine in old {
                if let id = routine.worktreeId, let group = try store.worktree(id), !group.archived,
                    let repo = try store.repo(group.repoId)
                {
                    Log.store.attempt("archiving the artifact sync's old group") { try workspaces.archive(group, repo) }
                }
                routine.chore = .artifactSync
                try store.save(routine)
            }
            if !old.isEmpty { changed() }
        }
    }

    /// Puts a chore's agent away once its run is done: marked read, so it waits in no Needs You line, and paused, so it
    /// isn't loaded overnight. A failed run is left as it is, to be looked at.
    func putAway(_ run: Routine.Run) {
        guard run.outcome == .done, let id = run.sessionId,
            let routine = Log.store.attempt(
                "reading a run's routine", { try store.db.read { try Routine.fetchOne($0, key: run.routineId) } }),
            routine?.chore != nil
        else { return }
        let sessions = sessions
        DispatchQueue.global().async {   // a pause waits for the agent's program to end
            sessions.pauseOne(id)
            // After the pause, which marks an agent that can't come back unread as it ends.
            Log.store.attempt("marking a chore's run read") { try sessions.setUnread(id, false) }
        }
    }
}
