import Core
import Foundation

/// The goal of a Codex chat (/goal), which Codex goes on with by itself, turn after turn. It keeps one for each chat
/// in a database beside the chats: a chat's file has what the user did to its goal, and not that it got stuck.
public struct CodexGoal: Equatable, Sendable {
    let text: String
    /// Codex works on it. It doesn't on one that is paused, stuck or out of its budget.
    let isActive: Bool
    /// The plan's limit stopped it. Codex leaves it so when that has reset.
    public let isLimited: Bool
    let seconds: Double, tokens: Int, changed: Date

    /// The goal of the chat in `rollout` until it is met. nil when it has none, or its Codex keeps none.
    /// Limit: a database moved away from the chats (`sqlite_home`) isn't found.
    public static func open(in rollout: URL) -> CodexGoal? {
        let id = UUID(uuidString: String(rollout.deletingPathExtension().lastPathComponent.suffix(36)))
        guard let id, let database = database(beside: rollout) else { return nil }
        var goal: CodexGoal?
        _ = AgentDatabases.copied(database) { db in
            let sql = """
                SELECT objective, status, time_used_seconds, tokens_used, updated_at_ms FROM thread_goals
                WHERE status != 'complete' AND thread_id = '\(id.uuidString.lowercased())'
                """
            AgentDatabases.query(db, sql) {
                let status = AgentDatabases.text($0, 1)
                goal = CodexGoal(
                    text: AgentDatabases.text($0, 0), isActive: status == "active",
                    isLimited: status == "usage_limited",
                    seconds: Double(AgentDatabases.int($0, 2)), tokens: AgentDatabases.int($0, 3),
                    changed: Date(timeIntervalSince1970: Double(AgentDatabases.int($0, 4)) / 1000))
            }
        }
        return goal
    }

    /// What Codex goes on with by itself: its goal while it is active.
    public static func atWork(in rollout: URL) -> String? { open(in: rollout).flatMap { $0.isActive ? $0.text : nil } }

    /// Codex numbers its databases, one more each time what is in them changes.
    public static func database(beside rollout: URL) -> URL? {
        guard rollout.lastPathComponent.hasPrefix("rollout-"),
            let chats = rollout.path.range(of: "/sessions/", options: .backwards)
        else { return nil }
        return FileManager.default.items(in: URL(fileURLWithPath: String(rollout.path[..<chats.lowerBound])))
            .filter { $0.lastPathComponent.hasPrefix("goals_") && $0.pathExtension == "sqlite" }
            .max { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// As the chat shows it.
    public var aim: ChatAims.Goal {
        .init(
            text, since: isActive ? changed - seconds : nil, paused: isActive ? nil : seconds,
            tokens: tokens > 0 ? tokens : nil)
    }
}
