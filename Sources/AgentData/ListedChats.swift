import Core
import Foundation

/// The chats that people had with an agent which keeps them all in one database.
public struct ListedChat: Sendable, Equatable {
    public var file: URL, folder: String, title: String, at: Date
}

extension CodexHistory {
    /// Whether the conversation in `url` is a script's (`codex exec`).
    public static func isScripted(_ url: URL) -> Bool {
        String(decoding: Data(head: 4096, of: url) ?? Data(), as: UTF8.self).contains(#""source":"exec""#)
    }
}

extension OpenCodeChat {
    /// Those in OpenCode's or Kilo's database, without its subagents'.
    public static func chats(in db: URL) -> [ListedChat] {
        func sql(_ table: String) -> String {
            "SELECT id, directory, title, time_updated FROM \(table) WHERE parent_id IS NULL"
        }
        return AgentDatabases.chats(in: db, [sql("session_v2"), sql("session")], url: url) { $0 / 1000 }
    }
}

extension CrushChat {
    /// Those of every project Crush lists in `root`, without its subagents'.
    public static func chats(root: URL = root) -> [ListedChat] {
        let list = FileManager.default.contents(atPath: root.appendingPathComponent("projects.json").path)
        let projects = list.flatMap(JSONL.object)?["projects"] as? [[String: Any]] ?? []
        return projects.compactMap { $0["path"] as? String }.flatMap { folder in
            let sql = "SELECT id, '', title, updated_at FROM sessions WHERE parent_session_id IS NULL"
            return AgentDatabases.chats(in: database(cwd: folder, root: root), [sql], url: url).map {
                ListedChat(file: $0.file, folder: folder, title: $0.title, at: $0.at)
            }
        }
    }
}

extension HermesChat {
    /// Those someone had in a terminal. The other sources are its agents, what it does on a schedule, and its chats in
    /// other programs.
    public static func chats(in db: URL) -> [ListedChat] {
        let sql = "SELECT id, cwd, title, last_activity_at FROM sessions WHERE source IN ('local', 'cli')"
        return AgentDatabases.chats(in: db, [sql], url: { url($0, in: $1) })
    }
}

extension AntigravityChat {
    /// The folder a chat was started in. nil for a subagent's.
    public static func folder(_ url: URL) -> String? { began(url) ?? nil }
}

extension AgentDatabases {
    /// The rows of the first of `queries` that `db` has the table for: id, folder, title, and when it was written to.
    fileprivate static func chats(
        in db: URL, _ queries: [String], url: (String, URL) -> URL?, seconds: (Double) -> Double = { $0 }
    ) -> [ListedChat] {
        copied(db) { copy in
            var chats: [ListedChat] = []
            for sql in queries {
                let isThere = query(copy, sql) { row in
                    guard let file = url(text(row, 0), db) else { return }
                    let at = Date(timeIntervalSince1970: seconds(Double(text(row, 3)) ?? 0))
                    chats.append(ListedChat(file: file, folder: text(row, 1), title: text(row, 2), at: at))
                }
                if isThere { break }
            }
            return chats
        } ?? []
    }
}
