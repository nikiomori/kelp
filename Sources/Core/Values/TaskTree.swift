import Foundation

/// What the user wants, in their words, and the tasks Agents Overview's agent split it into (`tree.*`). kelpd keeps it,
/// not that agent's chat, so another agent can take over in the middle. Which task may start is decided here, with no
/// model.
public struct TaskTree: Codable, Sendable, Equatable, Identifiable {
    /// The most tasks at work at once in one tree, and the most tasks it holds.
    public static let atOnce = 3, most = 8

    public enum State: String, Codable, Sendable, CaseIterable {
        /// Its tasks are being made, or wait for the user's first OK. Nothing runs.
        case draft
        /// Its tasks start by themselves.
        case running
        /// The user holds it: a task at work goes on, and no other starts.
        case paused
        /// Every task is merged or taken out.
        case done
        /// The user ended it before that.
        case stopped
        public var isOver: Bool { self == .done || self == .stopped }
    }

    public var id = UUID().uuidString
    public var repoId: String, words: String
    public var state = State.draft
    public var tasks: [TreeTask] = [], questions: [TreeQuestion] = []
    /// Counts the changes to what the user reads before an OK, so an OK covers only what was on screen (`allow`).
    public var revision = 0
    public var made = Date()
    /// What the agent told the user last: what they have now.
    public var told: String?

    public init(repoId: String, words: String) { (self.repoId, self.words) = (repoId, words) }

    public subscript(_ id: String) -> TreeTask? { tasks.first { $0.id == id } }

    /// What `task` still waits for. A task taken out holds nobody back.
    public func lacks(_ task: TreeTask) -> [TreeTask] { task.needs.compactMap { self[$0] }.filter { !$0.state.isOver } }

    /// The open question that holds `task` back.
    public func question(holding task: TreeTask) -> TreeQuestion? {
        questions.first { $0.answer == nil && $0.holds.contains(task.id) }
    }

    /// The tasks to start now, as many as there are places free.
    public var startable: [TreeTask] {
        guard state == .running else { return [] }
        let free = Self.atOnce - tasks.count { $0.state == .working }
        let can = tasks.filter {
            $0.state == .planned && $0.allowed && lacks($0).isEmpty && question(holding: $0) == nil
        }
        return Array(can.prefix(max(0, free)))
    }

    /// Whether the user's OK is still missing for a task.
    public var asksOK: Bool { !state.isOver && tasks.contains { !$0.allowed && $0.state == .planned } }
}

/// One task of a tree: what one agent does in one go, on a branch of its own.
public struct TreeTask: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case planned, working
        /// Its pull request waits for the user to merge it.
        case ready
        case merged
        /// Its agent can't go on, or ended with no pull request.
        case stuck
        /// Taken out of the tree.
        case dropped
        public var isOver: Bool { self == .merged || self == .dropped }
    }
    /// A short word for it ("dial"), one of a kind in its tree.
    public var id: String
    /// `words` is all its agent is told, and `done` what a person can see once it's done.
    public var title: String, words: String, done: String
    /// The tasks it builds on, which have to be merged first.
    public var needs: [String]
    /// The agent to give it to, or nil for the project's usual one.
    public var agent: String?
    public var state = State.planned
    /// Whether the user's OK covers it, as it is now.
    public var allowed = false
    public var worktreeId: String?, chat: String?, number: Int?
    /// Why it is stuck.
    public var note: String?

    public init(id: String, title: String, words: String, done: String, needs: [String] = [], agent: String? = nil) {
        (self.id, self.title, self.words, self.done) = (id, title, words, done)
        (self.needs, self.agent) = (needs, agent)
    }
}

/// Something only the user knows. The tasks it `holds` wait for the answer, and the rest goes on.
public struct TreeQuestion: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var text: String, choices: [String], holds: [String]
    public var answer: String?
    public init(id: Int, text: String, choices: [String], holds: [String]) {
        (self.id, self.text, self.choices, self.holds) = (id, text, choices, holds)
    }
}

extension TaskTree {
    /// The tree in lines, as `kelp tree show` prints it: everything another agent needs to take over.
    public var asText: String {
        var lines = ["\(id.prefix(8))  \(state.rawValue)  \(words)"]
        for task in tasks where task.state != .dropped {
            var line = "- \(task.id)  \(task.state.rawValue)  \(task.title)"
            let lacks = lacks(task).map(\.id)
            if task.state == .planned, !lacks.isEmpty { line += "  (after \(lacks.joined(separator: ", ")))" }
            if task.state == .planned, !task.allowed { line += "  (waits for the user's OK)" }
            if let number = task.number { line += "  #\(number)" }
            if let chat = task.chat { line += "  chat \(chat.prefix(8))" }
            lines += [line, "    words: \(task.words)", "    done: \(task.done)"]
            if let note = task.note { lines.append("    why: \(note)") }
        }
        if tasks.isEmpty { lines.append("no tasks yet") }
        for question in questions {
            let holds = question.holds.isEmpty ? "" : " (holds \(question.holds.joined(separator: ", ")))"
            let choices = question.choices.isEmpty ? "" : " [\(question.choices.joined(separator: " / "))]"
            lines.append("? \(question.id)  \(question.text)\(choices)\(holds): \(question.answer ?? "no answer yet")")
        }
        if let told { lines.append("told: \(told)") }
        if asksOK { lines.append("The user starts it with: kelp tree ok \(id.prefix(8)) \(revision)") }
        return lines.joined(separator: "\n")
    }
}
