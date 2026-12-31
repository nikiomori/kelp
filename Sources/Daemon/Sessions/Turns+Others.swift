import Core
import Foundation
import GitKit

// Whether a turn can be undone in a folder that other agents work in too.

extension Turns {
    /// Whether undoing `mark` would take another agent's changes in `dir` with it: of one that is at work now, or was
    /// at any time since that turn began, with the agents it sent and the commands it left running. One that did
    /// nothing since then has nothing to lose, whatever it wrote before, and neither has one that only read. A paused
    /// or ended chat counts like any other: what it wrote is still there. What can't be told counts as a change.
    /// Limit: a chat is forgotten with its record, and what it wrote with it.
    func takesOthers(with mark: SessionTurns.Mark, in dir: String) throws -> Bool {
        try store.sessions().contains { other in
            try other.id != mark.session && hasChanged(dir, live[other.id]?.snapshot ?? other, since: mark.at)
        }
    }

    /// Whether what `chat` changed in `dir` since `start` is still there, as far as can be told.
    private func hasChanged(_ dir: String, _ chat: Session, since start: Date) throws -> Bool {
        let ls = live[chat.id]
        guard ls != nil || (chat.statusAt ?? chat.createdAt) >= start else { return false }   // gone since before it
        let marks = try store.turns(session: chat.id)   // the newest first
        func isHere(_ folder: String) -> Bool { Paths.inside(folder, dir) }
        let here = isHere(ls?.turnDir ?? chat.currentDir)
        guard here || marks.contains(where: { isHere($0.folder) }) else { return false }
        let history = setup.root.appendingPathComponent("history")
        let trail = (live.trail(chat.id) ?? StatusTrail(history: history, session: chat.id)).read()
        // A terminal has turns too, once an agent was typed into it, which its trail says when no snapshot does.
        guard chat.isAgent || !marks.isEmpty || trail.contains(Session.shellAgent + " → ") else { return false }
        // What a chat did before it was started again went with its old record.
        if here, chat.was != nil, chat.createdAt >= start { return true }

        let since = StatusTrail.turns(trail).filter { ($0.over ?? .distantFuture) >= start }
        let first = min(start, since.first?.began ?? start) - 0.01   // each is kept to the millisecond
        let own = marks.filter { $0.at > first }
        // One without its snapshot, or one the trail doesn't have (it is cut when it gets long).
        guard own.count == since.count, !trail.isEmpty || chat.turnAt == nil else { return true }
        let turns = zip(since, own.reversed()).filter { isHere($1.folder) }
        return turns.contains { turn, _ in turn.leaves } || isLeft(of: turns.map { $1 }, in: dir)
    }

    /// Whether something these turns of one chat (oldest first) changed is still there: they may only have read, or
    /// have been undone since.
    /// Limit: a database an undo put back still counts as changed.
    private func isLeft(of turns: [SessionTurns.Mark], in dir: String) -> Bool {
        // nil for one that is at work, or whose end was missed.
        if turns.contains(where: { $0.databases != false }) { return true }
        let wrote = turns.filter { $0.endTree != $0.tree }
        guard let first = wrote.first, let end = wrote.last?.endTree else { return false }
        return Log.session.attempt("what another chat left in \(dir)") {
            let changed = try Git.numstat(first.tree, end, cwd: dir, remotes: remotes).map { $0.path }
            let now = try Git.changed(since: first.tree, cwd: dir, remotes: remotes).files
            return !Set(changed).isDisjoint(with: now)
        } ?? true
    }
}
