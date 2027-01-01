import Foundation

// What a session's record (`Session`) holds beside its own fields: the limit that stopped it, its subagents, the page
// its turn works on.

/// A plan limit that stopped a session's turn.
public struct LimitHit: Codable, Sendable, Equatable {
    /// The limit's name as the agent gives it, such as "5-hour", "weekly" or "usage".
    public var kind: String
    /// When the limit resets, as the agent printed it ("3:40pm", "Oct 20 at 5am"). nil when the agent didn't say.
    public var resets: String?
    /// When the limit stopped the turn. `resets` is read relative to this time, so "3pm" still means that day's 3pm
    /// after it has passed.
    public var at: Date
    /// True once the user has dealt with it: handed the work to another agent, or put the strip about it away. nil
    /// before.
    public var settled: Bool?
    /// True once the user said that this chat isn't to go on by itself, though every other does
    /// (`SettingKeys.continueAfterLimit`).
    public var stays: Bool?
    /// True while this chat goes on because every one does, not because the user said so of it.
    public var byRule: Bool?
    public init(kind: String, resets: String?, at: Date = Date()) {
        self.kind = kind
        self.resets = resets
        self.at = at
    }
    /// When the limit resets, if that can be told. The time is read relative to when the session stopped, so "3pm"
    /// still means that day's 3pm once it has passed.
    public var resetAt: Date? { resets.flatMap { ResetTime.parse($0, now: at) } }
    /// When a chat goes on after the reset: a minute later, because a turn that goes on by itself has started by then.
    public var goesOnAt: Date? { resetAt?.addingTimeInterval(60) }
}

/// A subagent that an agent started during its turn, either still at work or finished. `kind` is empty when Kelp only
/// learned of the subagent from a terminal report.
public struct Subagent: Codable, Sendable, Equatable, Identifiable {
    public var id: String, kind: String, task: String?
    public var started: Date
    public var ended: Date?
    /// True while the subagent's permission dialog is open.
    public var asks: Bool?
    public init(id: String, kind: String, task: String?, started: Date = Date()) {
        self.id = id
        self.kind = kind
        self.task = task
        self.started = started
    }
}

/// An artifact page an agent works with now: what opens it (`ArtifactItem.target`), what the agent does with it, and
/// when it last did.
public struct SessionPage: Codable, Sendable, Equatable {
    public enum Doing: String, Codable, CaseIterable, Sendable {
        case editing, reading, answering
    }
    public var target: String
    public var doing: Doing
    public var at: Date
    public init(target: String, doing: Doing, at: Date) {
        self.target = target
        self.doing = doing
        self.at = at
    }
}

/// A conversation the chat was in before one of its messages was changed (`SessionGoBack`). The agent still has it.
public struct EarlierChat: Codable, Sendable, Equatable {
    /// The agent's own id of the conversation.
    public var conversation: String
    /// When the chat left it: the next message is the changed one.
    public var at: Date
    /// How many answers left the chat with it, and how many files were put back.
    public var answers: Int, files: Int
    public init(conversation: String, at: Date, answers: Int, files: Int) {
        self.conversation = conversation
        self.at = at
        self.answers = answers
        self.files = files
    }
}

extension Session {
    /// When the conversation it is in can have begun at the earliest.
    public var conversationSince: Date { earlier?.last?.at ?? createdAt }

    /// Keeps `page` among the pages the chat has used. Limit: the latest 200, as the record goes out on every change.
    public mutating func use(page: String) {
        guard pages?.contains(page) != true else { return }
        pages = ((pages ?? []) + [page]).suffix(200)
    }
}

extension Session {
    /// Returns the agents that `id` started and that haven't ended, plus the agents those started, all the way down.
    public static func children(of id: String, in all: [Session]) -> [Session] {
        all.filter { $0.parent == id && $0.status != .exited }.flatMap { [$0] + children(of: $0.id, in: all) }
    }

    /// Returns a sentence for a question about ending `ids`, saying that the agents they started end with them. Empty
    /// when they started none.
    public static func childrenWords(of ids: [String], in all: [Session]) -> String {
        let startedCount = all.filter {
            $0.parent.map(ids.contains) == true && $0.status != .exited && !ids.contains($0.id)
        }.count
        return startedCount == 0 ? "" : " " + String(localized: "\(startedCount) agents they started end too.")
    }
}
