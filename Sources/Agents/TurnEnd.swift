import Core
import Foundation

/// What Claude Code's Stop means: the turn ended, unless the agent goes on by itself. It waits for subagents or a
/// workflow, checks a /goal after each turn, or is woken when a command it started in the background ends (a
/// `<task-notification>` prompt).
public struct TurnEnd: Codable, Sendable {
    public enum Verdict: Equatable, Sendable { case done, working, goal(String), command(String) }

    /// Work that wakes the agent when it ends. Claude Code's other background tasks don't count, because a memory save,
    /// a dream, a scan, an MCP task or a cloud session ends with no hook to say so, and a Stop that met one read as
    /// working for half an hour.
    private static let wakesIt: Set = ["subagent", "workflow", "teammate"]
    /// What each background shell runs, keyed by its task id and by the tool call that started it, because the prompt
    /// that says a shell ended names both. It is optional because a kelpd handing over from an older version doesn't
    /// have it.
    private var shells: [String: String]?
    /// The commands the last Stop waits for beside the one its verdict names, for when that one turns out to be a
    /// server (`nextAwaited`). It is optional for the same reason.
    private var alsoAwaited: [String]?
    public init() {}

    /// A command sent to the background, as its tool call ended.
    public mutating func started(_ id: String, command: String) {
        shells = (shells ?? [:]).merging([id: command]) { $1 }
    }

    /// The commands of the shells a `<task-notification>` says ended (`SessionHook.endedTasks`).
    public mutating func ended(_ ids: [String]) -> [String] {
        let gone = Set(ids.compactMap { shells?[$0] })
        shells = shells?.filter { !gone.contains($0.value) }
        alsoAwaited?.removeAll(where: gone.contains)
        return gone.sorted()
    }

    /// Takes the next command the last Stop waits for, once the one before it needs no waiting; nil when it was the
    /// last.
    public mutating func nextAwaited() -> String? {
        alsoAwaited?.isEmpty == false ? alsoAwaited?.removeFirst() : nil
    }

    /// `tasks` are the Stop hook's `background_tasks`; `goal` is the transcript's last goal_status; `serving` are the
    /// background commands that listen on a port now (`LiveSession.serving`). Also returns the commands still running
    /// in the background, for the row.
    /// The agent waits for every background shell that isn't a server, and for a Monitor it started, which wakes it on
    /// each event. A monitor with no command is Claude Code's own (a published page's live updates, for the rest of
    /// the session), and isn't waited for. A shell still running from an earlier turn is waited for too: a prompt
    /// typed meanwhile doesn't end it.
    public mutating func stop(_ tasks: [JSONValue], goal: GoalStatus?, serving: Set<String> = [])
        -> (Verdict, [String])
    {
        alsoAwaited = nil
        let live = tasks.filter { ($0["status"]?.string ?? "running") == "running" }
        let shells = live.filter { $0["type"]?.string == "shell" }
        let running = shells.map { $0["command"]?.string ?? $0["description"]?.string ?? "" }
        for shell in shells {
            if let id = shell["id"]?.string, let command = shell["command"]?.string { started(id, command: command) }
        }
        if tasks.contains(where: { Self.wakesIt.contains($0["type"]?.string ?? "") }) { return (.working, running) }
        if let goal, !goal.met { return (.goal(goal.condition), running) }
        let awaited =
            shells.compactMap { $0["command"]?.string }.filter {
                !Self.isServer($0, listening: serving.contains($0))
            } + live.filter { $0["type"]?.string == "monitor" }.compactMap { $0["command"]?.string }
        guard let first = awaited.first else { return (.done, running) }
        alsoAwaited = Array(awaited.dropFirst())
        return (.command(first), running)
    }

    /// Whether a background command is a server the agent leaves running rather than something it waits for: it
    /// listens on a port (`listening`), or it follows something that never ends (a log, an attached `compose up`).
    /// A test run is waited for even while it listens, because a test runner may serve the pages it tests.
    /// Limit: a watcher that serves nothing (`tsc --watch`) holds the row working until the wait runs out.
    public static func isServer(_ command: String, listening: Bool) -> Bool {
        guard command.range(of: Self.testRun, options: .regularExpression) == nil else { return false }
        return listening || command.range(of: Self.endless, options: .regularExpression) != nil
    }
    private static let testRun = #"(?i)\b(test|tests|spec|pytest|jest|vitest|playwright|cypress)\b"#
    private static let endless = #"(?i)tail -[a-z]*f|--follow\b|\blogs -f\b|compose up(?!.*\s-d\b)"#

    /// Whether the words a turn ended with ask the user something: a sentence of their last paragraph, code blocks
    /// aside, ends in a question mark. The agent then needs an answer, whatever it left running.
    /// Limit: a request with no question mark ("pick one on the canvas") isn't seen.
    public static func asks(_ reply: String) -> Bool {
        let words = reply.replacingOccurrences(of: "(?s)```.*?(```|$)", with: "\n\n", options: .regularExpression)
        let last = words.replacingOccurrences(of: #"\n\s*\n"#, with: "\n\n", options: .regularExpression)
            .components(separatedBy: "\n\n").last { !$0.allSatisfy(\.isWhitespace) }
        return last?.range(of: #"[?？؟][*_"'”’»)\]`]*(\s|$)"#, options: .regularExpression) != nil
    }
}

/// A /goal's state as Claude Code writes it into its transcript (a `goal_status` attachment, after each check).
/// `met` is true once the goal is settled, also when Claude gave it up (`failed`), because either way it no longer
/// holds the turn open.
public struct GoalStatus: Equatable, Sendable {
    public var met: Bool, condition: String, id: String
    public init(met: Bool, condition: String, id: String) {
        self.met = met
        self.condition = condition
        self.id = id
    }

    /// The last goal_status in a transcript's tail (JSON lines; the first may be cut).
    public static func last(in tail: String) -> GoalStatus? {
        for line in tail.split(separator: "\n").reversed() where line.contains("\"goal_status\"") {
            guard let entry = try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)),
                let attachment = entry["attachment"],
                attachment["type"]?.string == "goal_status"
            else { continue }
            return GoalStatus(
                met: attachment["met"]?.bool == true || attachment["failed"]?.bool == true,
                condition: attachment["condition"]?.string ?? "",
                id: entry["uuid"]?.string ?? String(line.hashValue))
        }
        return nil
    }

    /// Reads the last goal_status from the last 256 KB of a transcript, because goal checks are near its end.
    public static func last(inFile path: String) -> GoalStatus? {
        Data(tail: 262_144, of: URL(fileURLWithPath: path)).flatMap { last(in: String(decoding: $0, as: UTF8.self)) }
    }
}
