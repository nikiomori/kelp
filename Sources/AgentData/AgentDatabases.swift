import Core
import Foundation
import SQLite3

/// Reads usage from the agents that keep their calls in SQLite: GitHub Copilot CLI, OpenCode and Kilo (one database
/// each) and Antigravity (one per conversation). It reads copies that the daemon makes, never the agent's own files.
/// The newest rows sit in the WAL, which only a connection that may write applies, and Kelp doesn't write to an
/// agent's files.
public enum AgentDatabases {
    public static let agents = ["copilot", "opencode", "kilo", "antigravity"]
    /// The agents whose rows say what each call cost.
    public static let ownPrice = ["opencode", "kilo"]

    /// Returns the databases of `agent` that changed since `since`, because an older file has no newer rows.
    public static func files(_ agent: String, changedSince since: Date) -> [URL] {
        let env = ProcessInfo.processInfo.environment, fm = FileManager.default, home = fm.homeDirectoryForCurrentUser
        func dir(_ variable: String, _ fallback: String) -> URL {
            env[variable].map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(fallback)
        }
        let data = dir("XDG_DATA_HOME", ".local/share")
        let all: [URL] =
            switch agent {
            case "copilot": [AgentHome.dir(agent)].compactMap { $0?.appendingPathComponent("session-store.db") }
            case "opencode":
                [
                    env["OPENCODE_DB"].map { URL(fileURLWithPath: $0) }
                        ?? data.appendingPathComponent("opencode/opencode.db")
                ]
            // KILO_DB is a path, or a file name in Kilo's folder. Without it, Kilo's databases are kilo.db and a
            // kilo-<channel>.db for each release channel.
            case "kilo":
                env["KILO_DB"].map { [URL(fileURLWithPath: $0, relativeTo: data.appendingPathComponent("kilo/"))] }
                    ?? fm.items(in: data.appendingPathComponent("kilo")).filter {
                        $0.lastPathComponent.hasPrefix("kilo") && $0.pathExtension == "db"
                    }
            case "antigravity":
                (AgentHome.dir(agent).map { fm.items(in: $0.appendingPathComponent("conversations")) } ?? []).filter {
                    $0.pathExtension == "db"
                }
            default: []
            }
        func changed(_ path: String) -> TimeInterval { fm.modified(path)?.timeIntervalSince1970 ?? 0 }
        return all.filter { max(changed($0.path), changed($0.path + "-wal")) >= since.timeIntervalSince1970 }
    }

    public static func rows(_ agent: String, copies: [URL], since: Date) -> [UsageIndex.Row] {
        UsageIndex.rows(
            copies.flatMap { db -> [UsageEntry] in
                switch agent {
                case "copilot": copilot(db, since: since)
                case "opencode", "kilo": openCode(db, since: since)
                case "antigravity": antigravity(db, since: since)
                default: []
                }
            })
    }

    /// Reads Copilot's `assistant_usage_events`, where input includes the cache, and takes the folder from the session.
    /// The same call is sometimes stored twice under another turn (same session, time and counts), so DISTINCT keeps
    /// one.
    static func copilot(_ db: URL, since: Date) -> [UsageEntry] {
        var out: [UsageEntry] = []
        query(
            db,
            """
            SELECT DISTINCT e.session_id, e.created_at, e.model, e.input_tokens, e.output_tokens, e.cache_read_tokens,
                            e.cache_write_tokens, COALESCE(s.cwd, '')
            FROM assistant_usage_events e LEFT JOIN sessions s ON s.id = e.session_id
            """
        ) { st in
            // The time is ISO with a "Z", or SQLite's own "2026-10-25 01:17:12" (UTC) when the row took the
            // column's default.
            let at = text(st, 1)
            guard let created = JSONL.date(at) ?? JSONL.date(at.replacingOccurrences(of: " ", with: "T") + "Z"),
                created >= since
            else { return }
            let read = int(st, 5), written = int(st, 6)
            out.append(
                UsageEntry(
                    time: created.timeIntervalSince1970, model: text(st, 2), cwd: text(st, 7), id: nil,
                    tokens: TokenCounts(
                        input: max(0, int(st, 3) - read - written), output: int(st, 4), cacheWrite: written,
                        cacheRead: read), chat: UsageEntry.Chat(id: text(st, 0), title: nil)))
        }
        return out
    }

    /// Reads OpenCode and Kilo from the JSON of each completed assistant message. The message's `tokens` count input
    /// without the cache and output without the reasoning, and the message carries its own cost. OpenCode 2 keeps
    /// messages in `session_message`, with the older ones copied over too. So when that table exists, the old table
    /// isn't read, because it would count those messages twice. A fork's copied messages are older than the fork.
    static func openCode(_ db: URL, since: Date) -> [UsageEntry] {
        var out: [UsageEntry] = []
        let ms = Int64(since.timeIntervalSince1970 * 1000)
        let v2 = """
            SELECT m.data, s.directory, s.id, s.title FROM session_message m JOIN session_v2 s ON s.id = m.session_id
            WHERE m.type = 'assistant' AND m.time_created >= ? AND m.time_created >= s.time_created
            """
        let v1 =
            """
            SELECT m.data, s.directory, s.id, s.title FROM message m JOIN session s ON s.id = m.session_id
            WHERE m.time_created >= ? AND m.time_created >= s.time_created
            """
        let read = { (st: OpaquePointer) in
            guard let message = JSONL.object(Data(text(st, 0).utf8)),
                message["role"] as? String ?? "assistant" == "assistant",
                let time = message["time"] as? [String: Any], time["completed"] != nil,
                let created = (time["created"] as? NSNumber)?.doubleValue,
                let counts = message["tokens"] as? [String: Any]
            else { return }
            let cache = counts["cache"] as? [String: Any] ?? [:]
            let tokens = TokenCounts(
                input: JSONL.int(counts, "input"),
                output: JSONL.int(counts, "output") + JSONL.int(counts, "reasoning"),
                cacheWrite: JSONL.int(cache, "write"), cacheRead: JSONL.int(cache, "read"))
            guard tokens.total > 0 else { return }
            let cost = (message["cost"] as? NSNumber)?.doubleValue ?? 0, title = text(st, 3)
            out.append(
                UsageEntry(
                    time: created / 1000,
                    model: message["modelID"] as? String ?? (message["model"] as? [String: Any])?["id"] as? String
                        ?? "opencode",
                    cwd: (message["path"] as? [String: Any])?["cwd"] as? String ?? text(st, 1), id: nil, tokens: tokens,
                    cost: cost > 0 ? cost : nil, endsTurn: message["finish"] as? String == "stop",
                    chat: UsageEntry.Chat(id: text(st, 2), title: title.isEmpty ? nil : title)))
        }
        if !query(db, v2, ms, row: read) { query(db, v1, ms, row: read) }
        return out
    }

    /// Reads Antigravity, which stores one protobuf per model call in `gen_metadata`. Field 1 is the call. Inside the
    /// call, field 4 is the usage (2 input without the cache, 3 output, 4 cache writes, 5 cache reads) and field 19 is
    /// the model. Top-level field 2 lists the call's steps, and the time comes from those rows in `steps` (field 1 is
    /// the creation time, and its field 1 the seconds). The folder comes from the conversation's
    /// `trajectory_metadata_blob`, where field 7 holds its workspaces. A call that was cut short has no usage.
    static func antigravity(_ db: URL, since: Date) -> [UsageEntry] {
        var started: [Int: Double] = [:], cwd = ""
        query(db, "SELECT idx, metadata FROM steps") { st in
            guard let at = Proto.message(blob(st, 1), 1).flatMap({ Proto.number($0, 1) }) else { return }
            started[int(st, 0)] = Double(at)
        }
        query(db, "SELECT data FROM trajectory_metadata_blob WHERE id = 'main'") { st in
            cwd = Proto.string(blob(st, 0), 7).flatMap { URL(string: $0)?.path } ?? ""
        }
        var out: [UsageEntry] = []
        query(db, "SELECT data FROM gen_metadata") { st in
            let top = blob(st, 0)
            guard let call = Proto.message(top, 1), let usage = Proto.message(call, 4) else { return }
            let tokens = TokenCounts(
                input: Proto.number(usage, 2).map(Int.init) ?? 0, output: Proto.number(usage, 3).map(Int.init) ?? 0,
                cacheWrite: Proto.number(usage, 4).map(Int.init) ?? 0,
                cacheRead: Proto.number(usage, 5).map(Int.init) ?? 0)
            let steps = Proto.message(top, 2).map(Proto.packed) ?? Proto.number(top, 2).map { [$0] } ?? []
            guard tokens.total > 0, let time = steps.compactMap({ started[Int($0)] }).min(),
                time >= since.timeIntervalSince1970
            else { return }
            out.append(
                UsageEntry(
                    time: time, model: Proto.string(call, 19) ?? "antigravity", cwd: cwd, id: nil, tokens: tokens))
        }
        return out
    }

    /// Reads a copy of `db` with its WAL, gone afterwards. On the same disk it is a clone, however big it is.
    @discardableResult
    static func copied<T>(_ db: URL, _ read: (URL) -> T) -> T? {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("kelp-chat-\(UUID().uuidString)")
        guard fm.fileExists(atPath: db.path) else { return nil }
        defer { probe("removing", dir.path) { try fm.removeItem(at: dir) } }
        let copy = dir.appendingPathComponent("chat.db")
        return probe("copying", db.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for part in ["", "-wal"] where part.isEmpty || fm.fileExists(atPath: db.path + part) {
                try fm.copyItem(atPath: db.path + part, toPath: copy.path + part)
            }
            return read(copy)
        }
    }

    /// Runs `sql` and hands each row to `row`. Returns false when the statement doesn't prepare (no such table).
    /// Only to read: closing a connection that may write puts the whole WAL into the copy first, megabytes on the disk
    /// for each look at a bot. An agent that has ended took its WAL away, and SQLite opens none only to read without
    /// it.
    @discardableResult
    static func query(_ db: URL, _ sql: String, _ arg: Int64? = nil, row: (OpaquePointer) -> Void) -> Bool {
        var handle: OpaquePointer?, st: OpaquePointer?
        defer {
            sqlite3_finalize(st)
            sqlite3_close(handle)
        }
        let hasWAL = FileManager.default.fileExists(atPath: db.path + "-wal")
        let flags = hasWAL ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(db.path, &handle, flags, nil) == SQLITE_OK,
            sqlite3_prepare_v2(handle, sql, -1, &st, nil) == SQLITE_OK, let st
        else { return false }
        if let arg { sqlite3_bind_int64(st, 1, arg) }
        while sqlite3_step(st) == SQLITE_ROW { row(st) }
        return true
    }
    static func text(_ st: OpaquePointer, _ column: Int32) -> String {
        sqlite3_column_text(st, column).map { String(cString: $0) } ?? ""
    }
    static func int(_ st: OpaquePointer, _ column: Int32) -> Int { Int(sqlite3_column_int64(st, column)) }
    static func blob(_ st: OpaquePointer, _ column: Int32) -> Data {
        guard let bytes = sqlite3_column_blob(st, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(st, column)))
    }
}

/// Reads just enough of the Protocol Buffers wire format for Antigravity's numbers: the first value of a field, as a
/// number or as the bytes of a string or nested message.
enum Proto {
    static func number(_ data: Data, _ field: Int) -> UInt64? {
        if case .number(let value)? = first(data, field) { value } else { nil }
    }
    static func message(_ data: Data, _ field: Int) -> Data? {
        if case .bytes(let bytes)? = first(data, field) { bytes } else { nil }
    }
    /// The message that `path` leads to, a field at a time.
    static func message(_ data: Data, at path: [Int]) -> Data? {
        path.reduce(data as Data?) { inner, field in inner.flatMap { message($0, field) } }
    }
    static func string(_ data: Data, _ field: Int) -> String? {
        message(data, field).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Every value of a repeated field of messages.
    static func messages(_ data: Data, _ field: Int) -> [Data] {
        var found: [Data] = []
        _ = first(data, field) { found.append($0) }
        return found
    }

    /// Returns the values of a packed repeated number field.
    static func packed(_ data: Data) -> [UInt64] {
        let bytes = [UInt8](data)
        var offset = 0, out: [UInt64] = []
        while offset < bytes.count, let value = varint(bytes, &offset) { out.append(value) }
        return out
    }

    private enum Value { case number(UInt64), bytes(Data) }

    /// `each` takes the field's messages one after another, in place of stopping at the first.
    private static func first(_ data: Data, _ field: Int, each: ((Data) -> Void)? = nil) -> Value? {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count, let key = varint(bytes, &offset) {
            let wire = key & 7, here = Int(key >> 3) == field
            switch wire {
            case 0:
                guard let value = varint(bytes, &offset) else { return nil }
                if here { return .number(value) }
            case 2:
                guard let len = varint(bytes, &offset), len <= UInt64(bytes.count - offset) else { return nil }
                if here {
                    let value = Data(bytes[offset..<offset + Int(len)])
                    guard let each else { return .bytes(value) }
                    each(value)
                }
                offset += Int(len)
            case 1: offset += 8
            case 5: offset += 4
            default: return nil   // groups don't occur in these messages
            }
        }
        return nil
    }

    private static func varint(_ bytes: [UInt8], _ offset: inout Int) -> UInt64? {
        var value: UInt64 = 0, shift: UInt64 = 0
        while offset < bytes.count, shift < 64 {
            let byte = bytes[offset]
            offset += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte < 0x80 { return value }
            shift += 7
        }
        return nil
    }
}
