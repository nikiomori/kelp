import Foundation
import SQLite3
import TestSupport
import Testing

@testable import AgentData

private func scratch() throws -> URL {
    let d = tmp().appendingPathComponent("uf-\(UUID().uuidString.prefix(6))")
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

private func write(_ url: URL, _ lines: [[String: Any]]) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let text = try lines.map { String(decoding: try JSONSerialization.data(withJSONObject: $0), as: UTF8.self) }.joined(
        separator: "\n")
    try (text + "\n").write(to: url, atomically: true, encoding: .utf8)
}

private func iso(_ t: Date) -> String { ISO8601DateFormatter().string(from: t) }

/// Codex: the model and folder come from earlier lines; a snapshot written twice, an estimate with only a total and a
/// fork's replay of its parent count for nothing.
@Test func codexRolloutsCountEachCallOnce() throws {
    let dir = try scratch(), now = Date()
    func tokens(_ at: TimeInterval, _ input: Int, _ cached: Int, _ out: Int, total: Int) -> [String: Any] {
        [
            "timestamp": iso(now + at), "type": "event_msg",
            "payload": [
                "type": "token_count",
                "info": [
                    "last_token_usage": ["input_tokens": input, "cached_input_tokens": cached, "output_tokens": out],
                    "total_token_usage": ["total_tokens": total]
                ]
            ]
        ]
    }
    try write(
        dir.appendingPathComponent("2026/10/29/rollout-a.jsonl"),
        [
            [
                "timestamp": iso(now), "type": "session_meta",
                "payload": ["cwd": "/p/app", "forked_from_id": "parent", "git": ["branch": "fix"]]
            ],
            tokens(0.5, 1000, 0, 50, total: 1050),   // the parent's, replayed when it forked
            ["timestamp": iso(now + 5), "type": "turn_context", "payload": ["model": "gpt-5.5", "cwd": "/p/app"]],
            tokens(10, 300, 200, 20, total: 1370),
            tokens(10.1, 300, 200, 20, total: 1370),   // the same snapshot again
            tokens(11, 0, 0, 0, total: 6370)   // an estimate: a total and nothing else
        ])
    let rows = UsageIndex(cache: dir.appendingPathComponent("c.json"), format: .codex).rows(
        roots: [dir], since: now - 86400)
    #expect(rows.count == 1)
    #expect(rows.first?.model == "gpt-5.5" && rows.first?.cwd == "/p/app")
    #expect(rows.first?.tally.tokens == TokenCounts(input: 100, output: 20, cacheWrite: 0, cacheRead: 200))
    #expect(rows.first?.branch == "fix" && rows.first?.tally.turns == 1)
}

/// Grok: what it says a turn cost, the model that took most of it, the folder from the session's summary; a subagent's
/// turns are in its parent's already, a turn written twice counts once, and so does one that a fork copied.
@Test func grokTurnsCountWithTheirOwnCost() throws {
    let dir = try scratch(), ms = Date().timeIntervalSince1970 * 1000
    let turn: [String: Any] = [
        "method": "_x.ai/session/update",
        "params": [
            "update": [
                "sessionUpdate": "turn_completed", "prompt_id": "p1",
                "usage": [
                    "inputTokens": 1000, "outputTokens": 30, "cachedReadTokens": 800, "cacheCreationTokens": 0,
                    "costUsdTicks": 500_000_000,
                    "modelUsage": ["grok-4.7-build": ["totalTokens": 1020], "grok-mini": ["totalTokens": 10]]
                ]
            ],
            "_meta": ["agentTimestampMs": ms]
        ]
    ]
    let main = dir.appendingPathComponent("%2Fp%2Fweb/s1"), sub = dir.appendingPathComponent("%2Fp%2Fweb/s2")
    try write(main.appendingPathComponent("updates.jsonl"), [turn, turn])
    try write(main.appendingPathComponent("summary.json"), [["info": ["cwd": "/p/web"]]])
    try write(sub.appendingPathComponent("updates.jsonl"), [turn])
    try write(sub.appendingPathComponent("summary.json"), [["session_kind": "subagent", "info": ["cwd": "/p/web"]]])
    let fork = dir.appendingPathComponent("%2Fp%2Fweb/s3"), made = iso(Date() + 2).dropLast() + ".440295Z"
    try write(fork.appendingPathComponent("updates.jsonl"), [turn])
    try write(fork.appendingPathComponent("summary.json"), [["info": ["cwd": "/p/web"], "forked_at": String(made)]])
    let rows = UsageIndex(cache: dir.appendingPathComponent("c.json"), format: .grok).rows(
        roots: [dir], since: Date() - 86400)
    #expect(rows.count == 1)
    #expect(rows.first?.model == "grok-4.7-build" && rows.first?.cwd == "/p/web")
    #expect(rows.first?.tally.tokens == TokenCounts(input: 200, output: 30, cacheWrite: 0, cacheRead: 800))
    #expect(abs((rows.first?.tally.cost ?? 0) - 0.05) < 1e-9)
}

@Test func kimiRecordsCountWithTheirSessionsFolder() throws {
    let dir = try scratch(), session = dir.appendingPathComponent("wd_app_1/session_1")
    try write(session.appendingPathComponent("state.json"), [["cwd": "/p/kimi"]])
    try write(
        session.appendingPathComponent("agents/main/wire.jsonl"),
        [
            [
                "type": "usage.record", "model": "kimi-k3", "time": Date().timeIntervalSince1970 * 1000,
                "usage": ["inputOther": 10, "output": 5, "inputCacheRead": 7, "inputCacheCreation": 1]
            ],
            ["type": "token_counting.turn_recorded", "tokens": 999]   // a context estimate, not usage
        ])
    let rows = UsageIndex(cache: dir.appendingPathComponent("c.json"), format: .kimi).rows(
        roots: [dir], since: Date() - 86400)
    #expect(rows.map(\.cwd) == ["/p/kimi"])
    #expect(rows.first?.tally.tokens == TokenCounts(input: 10, output: 5, cacheWrite: 1, cacheRead: 7))
}

/// Copilot stores some calls twice under another turn: each counts once, its input without the cache.
@Test func copilotCallsStoredTwiceCountOnce() throws {
    let home = try scratch()
    var h: OpaquePointer?
    #expect(sqlite3_open(home.appendingPathComponent("session-store.db").path, &h) == SQLITE_OK)
    let now = iso(Date())
    let sql = """
        CREATE TABLE sessions (id TEXT PRIMARY KEY, cwd TEXT);
        CREATE TABLE assistant_usage_events (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT, turn_index INTEGER, model TEXT,
            input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER, created_at TEXT);
        INSERT INTO sessions VALUES ('s', '/p/cop');
        INSERT INTO assistant_usage_events VALUES (NULL, 's', 0, 'gpt-6-luna', 1000, 40, 600, 100, '\(now)');
        INSERT INTO assistant_usage_events VALUES (NULL, 's', 1, 'gpt-6-luna', 1000, 40, 600, 100, '\(now)');
        INSERT INTO assistant_usage_events VALUES (NULL, 's', 1, 'gpt-6-luna', 50, 5, 0, 0, '2020-01-01 00:00:00');
        """
    #expect(sqlite3_exec(h, sql, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(h)
    let rows = AgentDatabases.rows(
        "copilot", copies: [home.appendingPathComponent("session-store.db")], since: Date() - 86400)
    #expect(rows.map(\.cwd) == ["/p/cop"])
    #expect(rows.first?.tally.tokens == TokenCounts(input: 300, output: 40, cacheWrite: 100, cacheRead: 600))
}

/// pi and oh-my-pi: the folder from the session line, what pi priced a reply at; a line copied in by a fork is older than
/// the file, or than the fork, and counts for nothing.
@Test func piRepliesCountWithTheirFolderAndPrice() throws {
    let dir = try scratch(), ms = Date().timeIntervalSince1970 * 1000
    func reply(_ at: Double, _ input: Int) -> [String: Any] {
        [
            "type": "message",
            "message": [
                "role": "assistant", "model": "glm-5.3", "timestamp": at, "responseId": "r\(input)",
                "usage": ["input": input, "output": 20, "cacheRead": 300, "cacheWrite": 0, "cost": ["total": 0.01]]
            ]
        ]
    }
    try write(
        dir.appendingPathComponent("--p-app--/a.jsonl"),
        [
            ["type": "session", "cwd": "/p/app"], reply(ms - 5 * 86_400_000, 999), reply(ms, 100),
            ["type": "message", "message": ["role": "user"]]
        ])
    try write(
        dir.appendingPathComponent("--p-app--/fork.jsonl"),
        [
            ["type": "session", "cwd": "/p/app", "parentSession": "a.jsonl", "timestamp": iso(Date() + 2)],
            reply(ms, 100)
        ])
    let rows = UsageIndex(cache: dir.appendingPathComponent("c.json"), format: .pi).rows(
        roots: [dir], since: Date() - 30 * 86400)
    #expect(rows.map(\.cwd) == ["/p/app"] && rows.first?.model == "glm-5.3")
    #expect(rows.first?.tally.tokens == TokenCounts(input: 100, output: 20, cacheWrite: 0, cacheRead: 300))
    #expect(abs((rows.first?.tally.cost ?? 0) - 0.01) < 1e-9)
    // oh-my-pi's calls outside the conversation (a title, auto-thinking): a line of their own.
    try write(
        dir.appendingPathComponent("-p-omp/b.jsonl"),
        [
            ["type": "session", "cwd": "/p/omp"],
            [
                "type": "model_usage", "timestamp": iso(Date()), "purpose": "auto-thinking", "model": "jev-1",
                "usage": ["input": 40, "output": 5, "cacheRead": 0, "cacheWrite": 0, "cost": ["total": 0.002]]
            ]
        ])
    let omp = UsageIndex(cache: dir.appendingPathComponent("o.json"), format: .omp).rows(
        roots: [dir.appendingPathComponent("-p-omp")], since: Date() - 86400)
    #expect(omp.first?.model == "jev-1" && omp.first?.tally.tokens.input == 40 && omp.first?.cwd == "/p/omp")
}

/// Qwen Code and Gemini CLI write Gemini's numbers: the prompt (Gemini: input) counts the cache; Gemini writes a reply
/// again once its tokens come, under the same id. A reply that a Qwen Code fork copied counts for nothing.
@Test func qwenAndGeminiCountTheCacheOnce() throws {
    let dir = try scratch(), now = iso(Date())
    try write(
        dir.appendingPathComponent("-p-q/chats/s.jsonl"),
        [
            [
                "type": "assistant", "uuid": "u1", "cwd": "/p/q", "model": "qwen3-coder", "timestamp": now,
                "usageMetadata": [
                    "promptTokenCount": 1000, "cachedContentTokenCount": 600, "candidatesTokenCount": 40,
                    "totalTokenCount": 1050
                ]
            ],
            [
                "type": "assistant", "uuid": "u0", "cwd": "/p/q", "model": "qwen3-coder", "timestamp": now,
                "forkedFrom": ["sessionId": "p"], "usageMetadata": ["promptTokenCount": 70, "totalTokenCount": 80]
            ]
        ])
    let q = UsageIndex(cache: dir.appendingPathComponent("q.json"), format: .qwen).rows(
        roots: [dir], since: Date() - 86400)
    #expect(
        q.first?.tally.tokens == TokenCounts(input: 400, output: 50, cacheWrite: 0, cacheRead: 600)
            && q.first?.cwd == "/p/q")
    // An archived chat (chats/archive/) counts too.
    try write(
        dir.appendingPathComponent("-p-q/chats/archive/a.jsonl"),
        [
            [
                "type": "assistant", "uuid": "u2", "cwd": "/p/q", "model": "qwen3-coder", "timestamp": now,
                "usageMetadata": ["promptTokenCount": 100, "totalTokenCount": 110]
            ]
        ])
    let archived = UsageIndex(cache: dir.appendingPathComponent("q2.json"), format: .qwen).rows(
        roots: [dir], since: Date() - 86400)
    #expect(archived.map(\.tally.tokens.input).reduce(0, +) == 500)

    let gem = try scratch()
    try write(gem.appendingPathComponent("projects.json"), [["projects": ["/p/g": "g-app"]]])
    let reply: [String: Any] = [
        "id": "m1", "type": "gemini", "timestamp": now, "model": "gemini-3-pro",
        "tokens": ["input": 900, "output": 30, "cached": 500, "thoughts": 10, "total": 940]
    ]
    try write(
        gem.appendingPathComponent("tmp/g-app/chats/session-1.jsonl"),
        [["id": "m1", "type": "gemini", "timestamp": now], reply, reply])
    let g = UsageIndex(cache: gem.appendingPathComponent("c.json"), format: .gemini).rows(
        roots: [gem.appendingPathComponent("tmp")], since: Date() - 86400)
    #expect(
        g.first?.tally.tokens == TokenCounts(input: 400, output: 40, cacheWrite: 0, cacheRead: 500)
            && g.first?.cwd == "/p/g")
    // A subagent's conversation, a folder further down: counted too, in the same project.
    try write(gem.appendingPathComponent("tmp/g-app/chats/1/sub.jsonl"), [reply.merging(["id": "s1"]) { $1 }])
    let both = UsageIndex(cache: gem.appendingPathComponent("c2.json"), format: .gemini).rows(
        roots: [gem.appendingPathComponent("tmp")], since: Date() - 86400)
    #expect(Set(both.map(\.cwd)) == ["/p/g"] && both.map(\.tally.tokens.input).reduce(0, +) == 800)
}

/// OpenCode and Kilo: complete assistant messages, reasoning counted as output; what it says it cost. Messages that a
/// fork copied are older than the fork and count for nothing.
@Test func openCodeMessagesCountWhenComplete() throws {
    let dir = try scratch(), db = dir.appendingPathComponent("opencode.db"),
        ms = Int(Date().timeIntervalSince1970 * 1000)
    func message(_ completed: Bool) -> String {
        let time = completed ? #"{"created":\#(ms),"completed":\#(ms + 900)}"# : #"{"created":\#(ms)}"#
        return #"{"role":"assistant","modelID":"step-5","cost":0.25,"path":{"cwd":"/p/oc"},"time":\#(time),"#
            + #""tokens":{"input":10,"output":5,"reasoning":3,"cache":{"read":70,"write":2}}}"#
    }
    try sql(
        db,
        """
        CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT NOT NULL, title TEXT,
            time_created INTEGER NOT NULL);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, time_created INTEGER NOT NULL, data TEXT NOT NULL);
        INSERT INTO session VALUES ('s', '/p/oc', 'Tidy up', \(ms)), ('f', '/p/oc', 'Tidy up (fork #1)', \(ms + 1));
        INSERT INTO message VALUES ('a', 's', \(ms), '\(message(true))'), ('fa', 'f', \(ms), '\(message(true))');
        INSERT INTO message VALUES ('b', 's', \(ms), '\(message(false))');
        INSERT INTO message VALUES ('c', 's', \(ms), '{"role":"user"}');
        """)
    let rows = AgentDatabases.rows("opencode", copies: [db], since: Date() - 86400)
    #expect(
        rows.first?.tally.tokens == TokenCounts(input: 10, output: 8, cacheWrite: 2, cacheRead: 70)
            && rows.first?.cwd == "/p/oc")
    #expect(rows.first?.tally.cost == 0.25)
    #expect(rows.map(\.chat) == [.init(id: "s", title: "Tidy up")])
}

/// OpenCode 2: `session_message` with the old messages copied in, so the old table isn't counted on top; a fork's
/// copied messages aren't either.
@Test func openCode2ReadsItsOwnTablesOnly() throws {
    let dir = try scratch(), db = dir.appendingPathComponent("opencode.db"),
        ms = Int(Date().timeIntervalSince1970 * 1000)
    let reply =
        #"{"time":{"created":\#(ms),"completed":\#(ms + 900)},"model":{"id":"glm-5.2"},"cost":0.5,"#
        + #""tokens":{"input":10,"output":5,"reasoning":3,"cache":{"read":70,"write":2}}}"#
    try sql(
        db,
        """
        CREATE TABLE session (id TEXT PRIMARY KEY, directory TEXT NOT NULL, title TEXT);
        CREATE TABLE message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, time_created INTEGER NOT NULL,
            data TEXT NOT NULL);
        CREATE TABLE session_v2 (id TEXT PRIMARY KEY, directory TEXT NOT NULL, title TEXT,
            time_created INTEGER NOT NULL);
        CREATE TABLE session_message (id TEXT PRIMARY KEY, session_id TEXT NOT NULL, type TEXT NOT NULL,
            time_created INTEGER NOT NULL, data TEXT NOT NULL);
        INSERT INTO session VALUES ('s', '/p/oc', 'Tidy up');
        INSERT INTO session_v2 VALUES ('s', '/p/oc', 'Tidy up', \(ms)), ('f', '/p/oc', 'Tidy up (fork #1)', \(ms + 1));
        INSERT INTO message VALUES ('a', 's', \(ms), '{"role":"assistant",\(reply.dropFirst())');
        INSERT INTO session_message VALUES ('a', 's', 'assistant', \(ms), '\(reply)');
        INSERT INTO session_message VALUES ('fa', 'f', 'assistant', \(ms), '\(reply)');
        INSERT INTO session_message VALUES ('b', 's', 'user', \(ms), '\(reply)');
        """)
    let rows = AgentDatabases.rows("opencode", copies: [db], since: Date() - 86400)
    #expect(rows.count == 1 && rows.first?.model == "glm-5.2" && rows.first?.cwd == "/p/oc")
    #expect(rows.first?.tally.tokens == TokenCounts(input: 10, output: 8, cacheWrite: 2, cacheRead: 70))
}

/// Antigravity: protobuf per call; the time from its steps, the folder from the conversation; a call cut short (no usage)
/// counts for nothing.
@Test func antigravityCallsDecodeFromProtobuf() throws {
    func varint(_ n: UInt64) -> [UInt8] {
        var n = n, out: [UInt8] = []
        repeat {
            out.append(UInt8(n & 0x7F) | (n > 0x7F ? 0x80 : 0))
            n >>= 7
        } while n > 0
        return out
    }
    func num(_ f: UInt64, _ n: UInt64) -> [UInt8] { varint(f << 3) + varint(n) }
    func bytes(_ f: UInt64, _ b: [UInt8]) -> [UInt8] { varint(f << 3 | 2) + varint(UInt64(b.count)) + b }
    func hex(_ b: [UInt8]) -> String { "X'" + b.map { String(format: "%02x", $0) }.joined() + "'" }
    let now = UInt64(Date().timeIntervalSince1970)
    let usage = num(2, 2313) + num(3, 120) + num(5, 64140) + bytes(11, Array("r1".utf8))
    let call = bytes(1, bytes(4, usage) + bytes(19, Array("gemini-3.8-flash".utf8))) + bytes(2, varint(7) + varint(8))
    let aborted = bytes(1, bytes(4, []) + bytes(19, Array("gemini-3.8-flash".utf8))) + bytes(2, varint(9))
    let dir = try scratch(), db = dir.appendingPathComponent("c.db")
    try sql(
        db,
        """
        CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);
        CREATE TABLE steps (idx INTEGER PRIMARY KEY, metadata BLOB);
        CREATE TABLE trajectory_metadata_blob (id TEXT PRIMARY KEY, data BLOB);
        INSERT INTO gen_metadata VALUES (1, \(hex(call))), (2, \(hex(aborted)));
        INSERT INTO steps VALUES (7, \(hex(bytes(1, num(1, now + 5))))), (8, \(hex(bytes(1, num(1, now))))), (9, \(hex(bytes(1, num(1, now)))));
        INSERT INTO trajectory_metadata_blob VALUES ('main', \(hex(bytes(7, Array("file:///p/agy".utf8)))));
        """)
    let rows = AgentDatabases.rows("antigravity", copies: [db], since: Date() - 86400)
    #expect(rows.count == 1 && rows.first?.model == "gemini-3.8-flash" && rows.first?.cwd == "/p/agy")
    #expect(rows.first?.tally.tokens == TokenCounts(input: 2313, output: 120, cacheWrite: 0, cacheRead: 64140))
}

private func sql(_ db: URL, _ text: String) throws {
    var h: OpaquePointer?
    defer { sqlite3_close(h) }
    try #require(sqlite3_open(db.path, &h) == SQLITE_OK)
    try #require(sqlite3_exec(h, text, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(h)))")
}

/// The calls each hour holds are counted, so OpenRouter's free requests today can be told from oh-my-pi's sessions:
/// only the models picked, from the hour asked for on.
@Test func callsAreCountedByHourAndModel() throws {
    let dir = try scratch(), ms = Date().timeIntervalSince1970 * 1000
    func reply(_ model: String, _ id: String) -> [String: Any] {
        [
            "type": "message",
            "message": [
                "role": "assistant", "provider": "openrouter", "model": model, "timestamp": ms, "responseId": id,
                "usage": ["input": 10, "output": 2, "cacheRead": 0, "cacheWrite": 0]
            ]
        ]
    }
    try write(
        dir.appendingPathComponent("-p-omp/a.jsonl"),
        [
            ["type": "session", "cwd": "/p/omp"], reply("z-ai/glm-5.3:free", "r1"), reply("z-ai/glm-5.3:free", "r2"),
            reply("z-ai/glm-5.3:free", "r2"), reply("z-ai/glm-5.3", "r3")
        ])
    let index = UsageIndex(cache: dir.appendingPathComponent("c.json"), format: .omp)
    let hour = Date(timeIntervalSince1970: (ms / 3_600_000).rounded(.down) * 3600)
    let free = { (since: Date) in index.calls(roots: [dir], since: since) { $0.hasSuffix(":free") } }
    #expect(free(hour) == 2)   // one response written twice is one call
    #expect(free(hour + 3600) == 0)
    #expect(index.calls(roots: [dir], since: hour) { _ in true } == 3)
}
