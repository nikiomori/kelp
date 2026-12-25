import Core
import Foundation
import GRDB

/// What Agents Overview comes back to by itself (`Routine.Chore.overview`). At its time Overview's one chat is told it
/// as it is told another agent's report, so in that turn it only reads and tells (`TurnRights`). It is planned in that
/// chat, in a turn of the user's (`OverviewRules`).
extension Routines {
    /// How many single times may be planned at once, since nobody is asked about those.
    static let mostOnce = 10

    /// The routine Overview's agent asked for, as one Overview comes back to itself. One about no project is about all
    /// of them.
    func overviews(_ asked: Routine) throws -> Routine {
        guard asked.onlyIf == nil else {
            throw RPCError.invalidParams("Only a project's routine has a command: leave out `--only-if`.")
        }
        var routine = asked
        (routine.chore, routine.onWake, routine.model) = (.overview, true, nil)
        routine.agent = sessions.settings[SettingKeys.overviewAgent]
        if routine.repoId.isEmpty {
            guard let home = try home(preferring: nil) ?? store.repos().first else {
                throw RPCError.invalidParams("Kelp has no project yet, so there is nothing to come back to.")
            }
            (routine.repoId, routine.allProjects) = (home.id, true)
        }
        if routine.once != nil {
            let planned = try store.db.read {
                try Routine.filter(Column("once") != nil && Column("enabled") == true).fetchCount($0)
            }
            guard planned < Self.mostOnce else {
                throw RPCError.refused(
                    "\(planned) single times are planned already: ask the user which to delete, under Later.")
            }
        }
        return routine
    }

    /// What one of Overview's is about, in the question the user reads.
    func place(of routine: Routine) throws -> String {
        try routine.allProjects == true ? "all projects" : store.repo(routine.repoId)?.name ?? "a project"
    }

    /// Whether a due time of Overview's has to wait for a later tick: its chat is in a turn, asks something or is at
    /// another one. While Agents Overview can't be talked to nothing runs. What repeats then counts on from now, and
    /// what comes once waits until it can be.
    func waitsForOverview(_ routine: Routine, now: Date) throws -> Bool {
        guard routine.chore == .overview else { return false }
        guard talks else {
            if routine.once == nil { try store.update(Routine.self, routine.id) { $0.checked = now } }
            return true
        }
        return try overviewIsBusy()
    }

    /// Throws when Overview can't be told something now (Run Now).
    func mayTellOverview() throws {
        guard talks else {
            throw RPCError.refused("Talking to Agents Overview is off: Settings › Agents turns it on.")
        }
        guard try !overviewIsBusy() else {
            throw RPCError.refused("Agents Overview is busy: try again once it has answered.")
        }
    }

    private var talks: Bool { sessions.settings[SettingKeys.overviewTalk] != "off" }

    private func overviewIsBusy() throws -> Bool {
        guard let kept = try store.overviewSession() else { return false }
        let chat = sessions.existing(kept.id)?.snapshot ?? kept
        return [.working, .waiting].contains(chat.status) || store.isOpenRun(chat.id)
    }

    /// Tells Overview's chat what is due, and the run follows that chat's turn.
    func tellOverview(_ run: Routine.Run, of routine: Routine) throws -> Routine.Run {
        let about = try routine.allProjects == true ? "" : "\nProject: \(place(of: routine))"
        let words = ChildReports.block(from: routine.name, status: "due", routine.prompt + about)
        var run = run
        run.sessionId = try OverviewChat(root: sessions.root).remind(words + "\n\n" + RunVerdict.note, sessions).id
        try store.save(run)
        return run
    }

    /// Whether Overview's chat hasn't begun on the run yet: its status is still that of its turn before.
    /// Limit: a message the user sends in the second before the run is typed counts as the run's turn.
    func awaitsOverview(_ run: Routine.Run, _ chat: Session) -> Bool {
        chat.role == .overview && (chat.statusAt ?? .distantPast) <= run.started
    }

    /// Deletes what came once, as long after as runs are listed.
    func forgetOnce(now: Date) throws {
        _ = try store.db.write {
            try Routine.filter(Column("once") < now.addingTimeInterval(-14 * 86400) && Column("enabled") == false)
                .deleteAll($0)
        }
    }
}

extension Store {
    /// The name of what Agents Overview's `chat` says or just said by itself; nil for an answer to the user.
    func plannedName(_ chat: Session) -> String? {
        guard chat.role == .overview else { return nil }
        return look("what \(chat.id) was to come back to") {
            try $0.db.read { db in
                let last = try Routine.Run.filter(Column("sessionId") == chat.id).order(Column("started").desc)
                guard let run = try last.fetchOne(db),
                    run.ended.map({ abs($0.timeIntervalSince(chat.statusAt ?? $0)) < 1 }) != false
                else { return nil }
                return try Routine.fetchOne(db, key: run.routineId)?.name
            }
        }
    }
}
