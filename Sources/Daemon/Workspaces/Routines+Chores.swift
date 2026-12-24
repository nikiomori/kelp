import Core
import Foundation
import GRDB

/// Routines Kelp keeps for itself (`Routine.chore`), such as the nightly artifact sync. They run as a project's
/// routines do, but nobody opens their chats to look: a done run's agent is put away, a failed one says so as a failed
/// agent does, and their group shows in no list and counts as none of the project's workspaces.
extension Routines {
    /// Makes the routine that Artifacts Overview's Sync… added to a project, before routines could be Kelp's own, the
    /// artifact sync chore. Its group goes to the archive with its runs, whose agents pause, and the next run makes a
    /// group of its own. A group that can't be archived (the project's last workspace) stays the project's.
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
                (routine.chore, routine.worktreeId) = (.artifactSync, nil)
                try store.save(routine)
            }
            if !old.isEmpty { changed() }
        }
    }

    /// The groups the runs of Kelp's own chores go in, which count as none of their project's workspaces.
    func choreGroups() throws -> Set<String> {
        Set(try store.db.read { try Routine.filter(Column("chore") != nil).fetchAll($0) }.compactMap(\.worktreeId))
    }

    /// Returns the project a chore runs in: `preferred` when it is a project on this Mac, else the first that is. The
    /// chore works for every project, so this only says where its agent starts, which is never No Project's folder
    /// (dropped when unused) or a remote project's host. Nil when there's no such project.
    func home(preferring preferred: String?, except gone: String? = nil) throws -> Repo? {
        let scratch = ScratchChats(root: root)
        func fits(_ repo: Repo) -> Bool {
            repo.id != gone && !scratch.holds(repo.path) && HostFiles.of(repo.path, remotes) == nil
        }
        if let preferred, let repo = try store.repo(preferred), fits(repo) { return repo }
        return try store.repos().first(where: fits)
    }

    /// Moves the chores kept in `repo`, which is being removed, to another project on this Mac, so removing a project
    /// doesn't remove them. The next run makes its group there. With no other project, they go with it, as does what
    /// Agents Overview comes back to about that project.
    func rehome(leaving repo: Repo) throws {
        try queue.sync {
            let kept = try store.db.read {
                try Routine.filter(Column("chore") != nil && Column("repoId") == repo.id).fetchAll($0)
            }.filter { $0.chore != .overview || $0.allProjects == true }
            guard !kept.isEmpty, let home = try home(preferring: nil, except: repo.id) else { return }
            for var routine in kept {
                (routine.repoId, routine.worktreeId) = (home.id, nil)
                try store.save(routine)
            }
            changed()
        }
    }

    /// What a run asks of its agent once it has an outcome. One whose reply said it couldn't, or that nothing was new,
    /// has said so on its agent at its Stop; an agent whose Stop doesn't carry the reply hears it here.
    func settle(_ run: Routine.Run) throws {
        guard let id = run.sessionId else { return }
        if try chore(of: run) == .artifactSync { return settleChore(run, id) }
        guard sessions.existing(id)?.snapshot.status == .done else { return }
        switch run.outcome {
        case .quiet: Log.store.attempt("marking a quiet run read") { try sessions.setUnread(id, false) }
        case .failed: fail(id, why: run.summary)
        case .running, .asked, .done, .missed: break
        }
    }

    /// Closes the chats of quiet runs, which have nothing to show: their line stays in the week. One you have open
    /// waits until you close it, and one you went on with is yours.
    func closeQuiet(now: Date) throws {
        let quiet = try store.db.read {
            try Routine.Run.filter(
                Column("outcome") == Routine.Run.Outcome.quiet.rawValue
                    && Column("started") > now.addingTimeInterval(-2 * 86400)
            ).fetchAll($0)
        }
        let over = try quiet.compactMap { run -> Session? in
            // Agents Overview's one chat goes on.
            guard let session = try run.sessionId.flatMap(store.session), session.role != .overview,
                let ended = run.ended,
                abs((session.statusAt ?? ended).timeIntervalSince(ended)) < 1
            else { return nil }
            return try isClosable(session) ? session : nil
        }
        if !over.isEmpty { sessions.discard(over) }
    }

    /// What a chore's run asks of its agent once the run has an outcome. A done run's agent is marked read, so it waits
    /// in no Needs You line, and paused (`putAway`). A run whose agent sits idle without having started on it is marked
    /// failed on the agent too, so it comes through Needs You and a banner, as an agent's own failure does.
    /// Limit: a run whose agent ended, or that never started (`begin` threw), has no agent to mark; Artifacts
    /// Overview's line says it failed and why.
    private func settleChore(_ run: Routine.Run, _ id: String) {
        switch run.outcome {
        case .done, .quiet:
            Log.store.attempt("marking a chore's run read") { try sessions.setUnread(id, false) }
            putAway(id)
        case .failed: fail(id, why: run.summary)
        case .running, .asked, .missed: break
        }
    }

    /// Pauses a done chore run's agent when a pause loses nothing (`LiveSession.losesNothing`), so it isn't loaded
    /// overnight. While you watch it, it waits, and a later tick tries again (`putAwayDone`). True when it pauses.
    @discardableResult func putAway(_ id: String) -> Bool {
        let parents = Set(sessions.live.all.compactMap { $0.snapshot.parent })
        guard let ls = sessions.existing(id), ls.losesNothing(ls.snapshot, parents: parents) else { return false }
        let (sessions, seen) = (sessions, ls.inputs)   // input from now on keeps it (`pauseIdle`)
        DispatchQueue.global().async { sessions.pauseIdle(ls, inputs: seen) }   // a pause waits for the program to end
        return true
    }

    /// Puts away the agents of the last days' done chore runs still running, such as one you watched finish and
    /// closed since. Returns the ones it pauses.
    @discardableResult func putAwayDone(now: Date) throws -> [String] {
        let chores = try store.db.read {
            try Routine.filter(Column("chore") == Routine.Chore.artifactSync.rawValue).fetchAll($0)
        }.map(\.id)
        guard !chores.isEmpty else { return [] }
        let done = try store.db.read {
            try Routine.Run.filter(
                chores.contains(Column("routineId")) && Column("outcome") == Routine.Run.Outcome.done.rawValue
                    && Column("started") > now.addingTimeInterval(-2 * 86400)
            ).fetchAll($0)
        }
        return done.compactMap(\.sessionId).filter(putAway)
    }

    /// Marks a failed run's agent failed too, saying why, as a failure of its own would: its row, Needs You and a
    /// banner say so. An agent that ended is left as it is.
    private func fail(_ id: String, why: String) {
        guard let ls = sessions.existing(id) else { return }
        _ = ls.update { $0.summary = why }
        ls.overrideStatus(.error)
    }

    private func chore(of run: Routine.Run) throws -> Routine.Chore? {
        try store.db.read { try Routine.fetchOne($0, key: run.routineId) }?.chore
    }
}
