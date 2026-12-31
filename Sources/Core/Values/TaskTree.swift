import Foundation

/// What the user wants, in their words, and the tasks Agents Overview's agent split it into (`tree.*`). kelpd keeps it,
/// not that agent's chat, so another agent can take over in the middle. Which task may start is decided here, with no
/// model.
public struct TaskTree: Codable, Sendable, Equatable, Identifiable {
    /// The most tasks one tree holds.
    public static let most = 8

    public enum State: String, Codable, Sendable, CaseIterable {
        /// Its tasks are being made, or wait for the user's first OK. Nothing runs.
        case draft
        /// The user put it under Later, as it is. Nothing runs before they start it.
        case later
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
    /// The project it is for. A task may be in another one (`TreeTask.repoId`).
    public var repoId: String, words: String
    /// A short name for it, which its agent gives it.
    public var title: String?
    public var state = State.draft
    public var tasks: [TreeTask] = [], questions: [TreeQuestion] = []
    /// Counts the changes to what the user reads before an OK, so an OK covers only what was on screen (`allow`).
    public var revision = 0 { didSet { changed = Date() } }
    public var made = Date()
    /// When its agent was last asked to plan it, and when that last changed or the tree ended.
    public var asked: Date?, changed: Date?
    /// What the agent told the user last: what they have now.
    public var told: String?
    /// Kelp's copies of the pictures that came with `words`.
    public var files: [String]?

    public init(repoId: String, words: String) { (self.repoId, self.words) = (repoId, words) }

    public subscript(_ id: String) -> TreeTask? { tasks.first { $0.id == id } }

    /// The project `task` is in.
    public func project(of task: TreeTask) -> String { task.repoId ?? repoId }
    /// The projects its tasks are in, each once.
    public var projects: [String] {
        let all = tasks.filter { $0.state != .dropped }.map(project)
        return all.isEmpty ? [repoId] : all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    /// Whether it is only a list: no task builds on another, so there is no order to show.
    public var isList: Bool {
        let tasks = tasks.filter { $0.state != .dropped }
        return !tasks.isEmpty && tasks.allSatisfy { task in !tasks.contains { task.needs.contains($0.id) } }
    }

    /// What it goes by: the user's words until it has a name.
    public var name: String { title ?? words }

    /// Whether its agent, in Agents Overview's `chat`, is still at its tasks: it was asked and hasn't changed them yet,
    /// or it changed them in this very turn. The user is shown a plan once it is whole.
    public func isPlanned(in chat: Session?, now: Date = Date()) -> Bool {
        guard !state.isOver else { return false }
        if let chat, chat.status.isAtWork {
            return isBehind || changed ?? .distantPast >= chat.turnAt ?? chat.statusAt ?? chat.createdAt
        }
        // An agent takes a while to begin, and news waits until it has rested for a moment (`takesReport`).
        return isBehind && now < max((asked ?? made) + 30, (chat?.statusAt ?? .distantPast) + 5)
    }
    /// Whether its agent was asked and hasn't changed it since. One it leaves as it is gets `changed` too, once it is
    /// through (`Trees`), or it would count as planned whenever the agent works on something else.
    public var isBehind: Bool { changed ?? .distantPast <= asked ?? made }

    /// What a tree waits for from the user.
    public enum Ask: Equatable, Sendable {
        /// The OK for its first plan, or a word more, when its agent made none or took every task out.
        case plan
        /// The OK for so many tasks, new or changed since the last one.
        case changed(Int)
        /// Something only the user knows.
        case answer
        /// So many tasks are stuck, and its agent left them so.
        case stuck(Int)
    }
    public func asks(in chat: Session?, now: Date = Date()) -> Ask? {
        guard !state.isOver, state != .later, !isPlanned(in: chat, now: now) else { return nil }
        if state == .draft || tasks.allSatisfy({ $0.state == .dropped }) { return .plan }
        let new = tasks.count { !$0.allowed && $0.state == .planned }, stuck = tasks.count { $0.state == .stuck }
        return new > 0 ? .changed(new) : !openQuestions.isEmpty ? .answer : stuck > 0 ? .stuck(stuck) : nil
    }

    /// The questions with no answer that a task still waits for, and those about the whole.
    public var openQuestions: [TreeQuestion] {
        questions.filter { question in
            question.answer == nil
                && (question.holds.isEmpty || question.holds.contains { self[$0]?.state.isOver == false })
        }
    }

    /// What `task` still waits for. A task taken out holds nobody back.
    public func lacks(_ task: TreeTask) -> [TreeTask] { task.needs.compactMap { self[$0] }.filter { !$0.state.isOver } }

    /// The open question that holds `task` back.
    public func question(holding task: TreeTask) -> TreeQuestion? {
        questions.first { $0.answer == nil && $0.holds.contains(task.id) }
    }

    /// The tasks that wait for nothing but a place (`AgentPlaces`).
    public var startable: [TreeTask] {
        guard state == .running else { return [] }
        return tasks.filter {
            $0.state == .planned && $0.allowed && lacks($0).isEmpty && question(holding: $0) == nil
        }
    }

    /// Whether the user's OK is still missing for a task.
    public var asksOK: Bool { !state.isOver && tasks.contains { !$0.allowed && $0.state == .planned } }
}

/// One task of a tree: what one agent does in one go, on a branch of its own.
public struct TreeTask: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable, CaseIterable {
        case planned, working
        /// Its draft waits for the user (`TreeDraft`).
        case drafted
        /// Its pull request is with the manager, who looks at it and has it merged (`TreeCheck`).
        case merging
        /// Its pull request waits for the user to merge it.
        case ready
        case merged
        /// Its agent can't go on, or ended with no pull request.
        case stuck
        /// Taken out of the tree.
        case dropped
        public var isOver: Bool { self == .merged || self == .dropped }
    }
    /// How its work gets to the user.
    public enum Landing: String, Codable, Sendable, CaseIterable {
        /// They look at a draft before anything is built.
        case draft
        /// It is built at once and comes as a pull request.
        case pull
        /// It goes into the project's base branch once its tests pass, and nobody looks at it before (`tree.main`).
        case main
    }
    /// A short word for it ("dial"), one of a kind in its tree.
    public var id: String
    /// `words` is all its agent is told, and `done` what a person can see once it's done.
    public var title: String, words: String, done: String
    /// The tasks it builds on, which have to be merged first.
    public var needs: [String]
    /// The agent to give it to, or nil for the project's usual one.
    public var agent: String?
    /// The project it is in, or nil for its tree's.
    public var repoId: String?
    public var state = State.planned
    /// Whether the user's OK covers it, as it is now.
    public var allowed = false
    public var worktreeId: String?, chat: String?, number: Int?
    /// nil is `pull`, as every task was before there were drafts.
    public var lands: Landing?
    /// What its agent drew, the newest last, what was said about that, and the user's OK for one of them.
    public var drafts: [TreeDraft]?, talk: [TreeTalk]?, approved: TreeDraftOK?
    /// The commit that went into the base branch, for one that lands there by itself.
    public var landed: String?
    /// What its pull request changes, how that looks, and the manager's look at it.
    public var built: TreeBuilt?, proof: TreeProof?, check: TreeCheck?
    /// When its agent was last given something to do. Its turn from before that says nothing of it.
    public var handed: Date?
    /// Why it is stuck.
    public var note: String?

    public init(
        id: String, title: String, words: String, done: String, needs: [String] = [], agent: String? = nil,
        repoId: String? = nil
    ) {
        (self.id, self.title, self.words, self.done) = (id, title, words, done)
        (self.needs, self.agent, self.repoId) = (needs, agent, repoId)
    }
}

/// Something only the user knows. The tasks it `holds` wait for the answer, and the rest goes on.
public struct TreeQuestion: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var text: String, choices: [String], holds: [String]
    public var answer: String?
    /// Kelp's copies of the pictures that came with the answer.
    public var files: [String]?
    /// The server this asks to connect to, for Kelp's own question (`TaskTree.askToConnect`).
    public var connects: String?
    public init(id: Int, text: String, choices: [String], holds: [String]) {
        (self.id, self.text, self.choices, self.holds) = (id, text, choices, holds)
    }
}

extension TaskTree {
    /// The tree in lines, as `kelp tree show` prints it: everything another agent needs to take over.
    public var asText: String {
        var lines = ["\(id.prefix(8))  \(state.rawValue)  \(words)"]
        if let title { lines.append("name: \(title)") }
        if let files { lines.append("pictures: \(files.joined(separator: ", "))") }
        for task in tasks where task.state != .dropped {
            var line = "- \(task.id)  \(task.state.rawValue)  \(task.title)"
            let lacks = lacks(task).map(\.id)
            if task.state == .planned, !lacks.isEmpty { line += "  (after \(lacks.joined(separator: ", ")))" }
            if task.state == .planned, !task.allowed { line += "  (waits for the user's OK)" }
            if task.isDrawn { line += task.draft.map { "  (draft \($0.number))" } ?? "  (draft first)" }
            if task.lands == .main {
                line += task.landed.map { "  (in main: \($0.prefix(10)))" } ?? "  (straight to main)"
            }
            if let repo = task.repoId, repo != repoId { line += "  in \(repo.prefix(8))" }
            if let number = task.number { line += "  #\(number)" }
            if let chat = task.chat { line += "  chat \(chat.prefix(8))" }
            lines += [line, "    words: \(task.words)", "    done: \(task.done)"]
            if let ok = task.approved { lines.append("    the user said OK to: \(ok.asText)") }
            if let said = task.check?.words { lines.append("    you found it right: \(said)") }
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
