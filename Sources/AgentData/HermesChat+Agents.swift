import Foundation
import SQLite3

/// The agents that a Hermes sent. Each has a chat of its own in the same database.
extension HermesChat {
    /// The agents that the one in `url` sent since `since` and that haven't ended, by their chats' ids, each with what
    /// it is there for. One at work as Hermes itself ends is never said to have ended.
    public static func atWork(_ url: URL, since: Date) -> [String: String] {
        guard let id = url.fragment, Self.url(id, in: url) != nil else { return [:] }
        var found: [String: String] = [:]
        _ = AgentDatabases.copied(url) { db in
            let sql = """
                SELECT id, title FROM sessions WHERE parent_session_id = '\(id)' AND source = 'subagent'
                 AND ended_at IS NULL AND started_at >= ?
                """
            AgentDatabases.query(db, sql, Int64(since.timeIntervalSince1970)) { st in
                found[AgentDatabases.text(st, 0)] = AgentDatabases.text(st, 1)
                    .replacingOccurrences(of: "Subagent: ", with: "", options: .anchored)
            }
        }
        return found
    }

    /// Those of the chat `id`: their chats by Hermes' own names for them, and what those said last that are done. One
    /// that failed or was cut has no answer at its end.
    static func agents(of id: String, in db: URL) -> (chats: [String: String], answers: [String: Answer]) {
        var chats: [String: String] = [:], answers: [String: Answer] = [:]
        let sql = """
            SELECT json_extract(model_config, '$._subagent_id'), id, ended_at, (
             SELECT CASE WHEN ended_at AND role = 'assistant' AND finish_reason > '' AND tool_calls IS NULL
              AND coalesce(display_kind, '') = '' THEN content END
             FROM messages WHERE session_id = sessions.id ORDER BY messages.id DESC LIMIT 1)
            FROM sessions WHERE parent_session_id = '\(id)'
            """
        AgentDatabases.query(db, sql) { st in
            let chat = AgentDatabases.text(st, 1), words = AgentDatabases.text(st, 3)
            chats[AgentDatabases.text(st, 0)] = chat
            guard !words.isEmpty else { return }
            answers[chat] = (Date(timeIntervalSince1970: sqlite3_column_double(st, 2)), words)
        }
        return (chats, answers)
    }
    typealias Answer = (at: Date, words: String)
}
