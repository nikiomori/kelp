import Foundation
import SQLite3
import Testing

/// A made-up OpenBot: its data folder, with the tables of its database that Kelp reads.
public struct StandInOpenBot: Sendable {
    public let folder: URL

    public init(in folder: URL = tmp()) throws {
        self.folder = folder
        try run(
            """
            CREATE TABLE projection_agents (agent_id TEXT PRIMARY KEY, thread_id TEXT, sort_order INTEGER, agent_json TEXT);
            CREATE TABLE projection_threads (thread_id TEXT PRIMARY KEY, agent_id TEXT, active_turn_id TEXT);
            CREATE TABLE projection_turns (turn_id TEXT PRIMARY KEY, thread_id TEXT, status TEXT, started_at TEXT,
             completed_at TEXT);
            CREATE TABLE projection_deliveries (delivery_id TEXT PRIMARY KEY, recipient_agent_id TEXT, status TEXT,
             turn_id TEXT, error TEXT);
            CREATE TABLE projection_thread_messages (thread_id TEXT, message_id TEXT, turn_id TEXT, author TEXT,
             item_type TEXT, created_at TEXT, ordinal INTEGER, message_json TEXT, PRIMARY KEY (thread_id, message_id));
            CREATE TABLE projection_thread_reads (thread_id TEXT, through_message_id TEXT);
            CREATE TABLE projection_agent_routines (routine_id TEXT, agent_id TEXT, name TEXT);
            CREATE TABLE projection_attachments (attachment_id TEXT, path TEXT);
            """)
    }

    public func run(_ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(folder.appendingPathComponent("openbot.db").path, &handle) == SQLITE_OK)
        sqlite3_busy_timeout(handle, 5000)
        try #require(
            sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(handle)))")
    }
    private func insert(_ table: String, _ values: [String?]) throws {
        let row = values.map { $0.map { "'\($0.replacingOccurrences(of: "'", with: "''"))'" } ?? "NULL" }
        try run("INSERT OR REPLACE INTO \(table) VALUES (\(row.joined(separator: ", ")))")
    }
    private func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    /// Settings › Agent defaults › Local scripts, for every bot that doesn't say itself.
    public func allowScripts(_ on: Bool) throws {
        try Data(#"{"version":1,"allowAutomation":\#(on)}"#.utf8)
            .write(to: folder.appendingPathComponent("openbot-agent-defaults-v1.json"))
    }

    /// Adds a bot, whose chat is the thread `chat-<id>`.
    public func add(_ id: String, _ name: String, _ own: [String: Any] = [:], order: Int = 0) throws {
        let all = own.merging(["id": id, "name": name]) { $1 }
        try insert("projection_agents", [id, "chat-\(id)", "\(order)", json(all)])
        try insert("projection_threads", ["chat-\(id)", id, nil])
    }

    /// The minute of the made-up day a thing happened at.
    public static func at(_ minute: Int, _ second: Int = 0) -> String {
        String(format: "2026-12-24T%02d:%02d:%02d.000Z", 9 + minute / 60, minute % 60, second)
    }

    /// A turn of `bot`'s chat, still at work without an `outcome` ("completed", "failed", "interrupted").
    public func turn(_ id: String, of bot: String, from: Int, to: Int? = nil, _ outcome: String? = nil) throws {
        try insert(
            "projection_turns",
            [id, "chat-\(bot)", outcome ?? "running", Self.at(from), outcome == nil ? nil : Self.at(to ?? from + 1)])
        try run(
            """
            UPDATE projection_threads SET active_turn_id = \(outcome == nil ? "'\(id)'" : "NULL")
            WHERE thread_id = 'chat-\(bot)'
            """)
    }
    /// What was sent to `bot`: `status` is "queued", "running", "completed" or "failed".
    public func delivery(_ id: String, to bot: String, _ status: String, turn: String? = nil, error: String? = nil)
        throws
    {
        try insert("projection_deliveries", [id, bot, status, turn, error])
    }
    public func routine(_ id: String, _ name: String, of bot: String) throws {
        try insert("projection_agent_routines", [id, bot, name])
    }
    /// The person looked at `message` in OpenBot.
    public func read(_ message: String, of bot: String) throws {
        try insert("projection_thread_reads", ["chat-\(bot)", message])
    }
    public func file(_ id: String, at path: String) throws { try insert("projection_attachments", [id, path]) }

    /// A message in `bot`'s chat. `more` is the rest of it as OpenBot writes it.
    public func message(
        _ id: String, in bot: String, turn: String? = nil, _ author: String, _ kind: String? = nil, _ text: String,
        at: String, _ more: [String: Any] = [:]
    ) throws {
        var all: [String: Any] = ["id": id, "author": author, "text": text, "createdAt": at, "status": "completed"]
        all["turnId"] = turn
        all["itemType"] = kind
        try insert(
            "projection_thread_messages",
            ["chat-\(bot)", id, turn, author, kind, at, "0", json(all.merging(more) { $1 })])
    }
}
