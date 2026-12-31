import Foundation
import SQLite3
import Testing

/// A chat in a made-up home of Codex's, and the database where that keeps the goals of all its chats.
public final class StandInCodex {
    /// The chat's file.
    public let chat: URL
    private let id = UUID().uuidString.lowercased()
    private var goals: OpaquePointer?

    /// The database stays open, as Codex has it: the newest of it is in its WAL.
    public init(in home: URL = tmp(), goals name: String = "goals_1.sqlite") throws {
        let day = home.appendingPathComponent("sessions/2026/12/30")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        chat = day.appendingPathComponent("rollout-2026-12-30T09-41-00-\(id).jsonl")
        try Data().write(to: chat)
        try #require(sqlite3_open(home.appendingPathComponent(name).path, &goals) == SQLITE_OK)
        try run(
            """
            PRAGMA journal_mode = wal;
            CREATE TABLE IF NOT EXISTS thread_goals (thread_id TEXT PRIMARY KEY, goal_id TEXT, objective TEXT,
             status TEXT, token_budget INTEGER, tokens_used INTEGER, time_used_seconds INTEGER, created_at_ms INTEGER,
             updated_at_ms INTEGER);
            """)
    }
    deinit { sqlite3_close(goals) }

    private func run(_ sql: String) throws {
        try #require(sqlite3_exec(goals, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(goals)))")
    }

    /// Sets the chat's goal, or clears it.
    public func goal(
        _ text: String?, _ status: String = "active", seconds: Int = 0, tokens: Int = 0, at: Date = Date()
    ) throws {
        guard let text else { return try run("DELETE FROM thread_goals WHERE thread_id = '\(id)'") }
        let now = Int(at.timeIntervalSince1970 * 1000)
        try run(
            """
            INSERT OR REPLACE INTO thread_goals VALUES ('\(id)', 'g', '\(text)', '\(status)', NULL, \(tokens),
             \(seconds), \(now), \(now));
            """)
    }

    /// Codex notes in the chat's file that a turn began ("task_started") or how it ended ("task_complete",
    /// "turn_aborted").
    public func turn(_ event: String) throws {
        let file = try FileHandle(forWritingTo: chat)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data((#"{"type":"event_msg","payload":{"type":"\#(event)"}}"# + "\n").utf8))
    }
}
