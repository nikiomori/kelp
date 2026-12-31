import Core
import Foundation

// Agents' status over time (`session.history`), for the Agents Overview's day and week: read from the trails the
// sessions already keep, so nothing new is stored.

extension SessionHistory: Handled {
    /// Handed the turns' service, which keeps the store and the folder the trails are in (`SessionSetup.root`). The ids
    /// come from the store, so each names a session's own file.
    func handle(_ turns: Turns) throws -> Result {
        let folder = turns.setup.root.appendingPathComponent("history")
        let known = turns.trailsRead.withLock { $0 }
        var kept: [String: (stamp: [Int], changes: [Change])] = [:]
        // A session whose status last changed before the span didn't change in it, so its trail isn't read.
        let entries = try turns.store.sessions().filter { ($0.statusAt ?? $0.createdAt) >= since }.compactMap {
            let trail = StatusTrail(history: folder, session: $0.id), path = trail.url.path
            let stamp = Self.stamp(path)
            let all = known[path].flatMap { $0.stamp == stamp ? $0.changes : nil } ?? StatusTrail.changes(trail.read())
            kept[path] = (stamp, all)
            let changes = StatusTrail.changes(all, since: since)
            return changes.isEmpty ? nil : Entry(session: $0.id, changes: changes)
        }
        turns.trailsRead.withLock { [kept] in $0 = kept }   // only the trails still asked about stay
        return entries
    }

    /// The file's size and modification time to the nanosecond; empty when there's none.
    private static func stamp(_ path: String) -> [Int] {
        var info = stat()
        guard stat(path, &info) == 0 else { return [] }
        return [Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
    }
}

extension Methods {
    static let historyMethods: [any Answered.Type] = [SessionHistory.self]
}

extension StatusTrail {
    /// What became what: a status ("idle → working"), or who runs in a terminal ("shell → claude").
    struct Move { var at: Date, from: String, to: String, goesOn: Bool }

    /// The moves in a trail's lines ("<time>  up <n>  idle → working  hook: …"), oldest first. Lines of hooks and other
    /// notes are skipped.
    static func moves(_ text: String) -> [Move] {
        let time = ISO8601DateFormatter()
        time.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // The arrow is looked for first: most lines are hooks', and reading a date is the costly part.
        return text.split(separator: "\n").compactMap { line in
            guard line.contains(" → ") else { return nil }
            let fields = line.components(separatedBy: "  ")
            guard let at = fields.first.flatMap(time.date(from:)),
                let words = fields.dropFirst().first(where: { $0.contains(" → ") })?.components(separatedBy: " → ")
            else { return nil }
            return Move(at: at, from: words[0], to: words[words.count - 1], goesOn: line.hasSuffix(goesOn))
        }
    }

    /// Every status change in a trail.
    static func changes(_ text: String) -> [SessionHistory.Change] {
        moves(text).compactMap { move in AgentStatus(rawValue: move.to).map { .init(at: move.at, status: $0) } }
    }

    /// One turn of the agent. `began` is nil when the trail doesn't say it, `over` is nil while it goes on. A turn that
    /// `leaves` something running isn't over before the next line, which is the agent woken by it, or closed.
    struct Turn { var began: Date?, over: Date?, leaves = false }

    /// The agent's turns in a trail, oldest first, told apart as their snapshots are (`turnMoved`): one begins with
    /// work, not with a question at the start. One whose end kelpd missed, as it went down, lasts until the next line.
    static func turns(_ text: String) -> [Turn] {
        var turns: [Turn] = [], isShell = false
        var isOn: Bool { turns.last.map { $0.over == nil } ?? false }
        for move in moves(text) {
            guard let from = AgentStatus(rawValue: move.from), let to = AgentStatus(rawValue: move.to) else {
                // An agent was typed into a terminal, or quit there. What ran before the first was the user's own.
                if move.from == Session.shellAgent, !isShell { turns = [] }
                if isOn { turns[turns.count - 1].over = move.at }
                isShell = move.to == Session.shellAgent
                continue
            }
            if isShell || from == to { continue }   // as it was, in the next kelpd
            if from == .working, !isOn { turns.append(Turn()) }
            if isOn, !from.isAtWork || !to.isAtWork {
                if move.goesOn { turns[turns.count - 1].leaves = true } else { turns[turns.count - 1].over = move.at }
            }
            if to == .working, !isOn { turns.append(Turn(began: move.at)) }
        }
        return turns
    }

    /// The changes from `since` on, with the status the session had at `since` first.
    static func changes(_ all: [SessionHistory.Change], since: Date) -> [SessionHistory.Change] {
        var out = all.filter { $0.at >= since }
        if let before = all.last(where: { $0.at < since }), !out.isEmpty {
            out.insert(.init(at: since, status: before.status), at: 0)
        }
        return out
    }
}
