import Core
import Foundation
import SQLite3
import TestSupport
import Testing

@testable import AgentData

// The user's OpenBot bots and their chats, read from OpenBot's database.

private typealias Bots = StandInOpenBot
extension OpenBot {
    fileprivate static func looks(in root: URL, jobs: [Job] = []) -> [Look]? { found(in: root, jobs: jobs)?.looks }
}

private func readBot(_ bot: String, in openbot: Bots) throws -> SessionConversation.Conversation {
    let look = try #require(OpenBot.looks(in: openbot.folder)?.first { $0.bot.id == bot })
    return try readChat(look.chat)
}

/// A look at a database writes next to nothing: its copy is a clone, and what is in the WAL is read there. Written back
/// into the copy as it closed, it was 8.6 GB on the disk in nine hours with one bot's chat open.
@Test func aLookAtADatabaseLeavesItsWALAlone() throws {
    let db = tmp().appendingPathComponent("a.db")
    var writer: OpaquePointer?
    defer { sqlite3_close(writer) }
    try #require(sqlite3_open(db.path, &writer) == SQLITE_OK)
    let rows = "WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 500)"
    let sql = "PRAGMA journal_mode = wal; CREATE TABLE t(x); \(rows) INSERT INTO t SELECT randomblob(1000) FROM c"
    try #require(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK)
    func size(_ path: String) -> Int? { (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int }
    let looked = AgentDatabases.copied(db) { copy in
        let before = [size(copy.path), size(copy.path + "-wal")]
        var count = 0
        AgentDatabases.query(copy, "SELECT count(*) FROM t") { count = AgentDatabases.int($0, 0) }
        #expect(count == 500)   // rows only the WAL has
        #expect([size(copy.path), size(copy.path + "-wal")] == before)
        return true
    }
    #expect(looked == true)
}

/// A database in WAL mode as an agent that has ended leaves it: its last connection took the WAL away.
private func closedDatabase(_ name: String, _ sql: String) throws -> URL {
    let db = tmp().appendingPathComponent(name)
    var writer: OpaquePointer?, keeps: Int32 = 0   // the Mac's own SQLite would leave an empty one
    try #require(sqlite3_open(db.path, &writer) == SQLITE_OK)
    try #require(sqlite3_exec(writer, "PRAGMA journal_mode = wal; " + sql, nil, nil, nil) == SQLITE_OK)
    try #require(sqlite3_file_control(writer, nil, SQLITE_FCNTL_PERSIST_WAL, &keeps) == SQLITE_OK)
    try #require(sqlite3_close(writer) == SQLITE_OK)
    try #require(!FileManager.default.fileExists(atPath: db.path + "-wal"))
    return db
}

/// Opened only to read, that one says nothing: the chat was empty, and the agent's usage missing.
@Test func aDatabaseItsAgentClosedIsRead() throws {
    let id = "bf5182b0-49dd-4771-8390-bda060cd8126"
    let crush = try closedDatabase(
        "crush.db",
        """
        CREATE TABLE sessions (id, parent_session_id, created_at, updated_at);
        CREATE TABLE messages (session_id, role, parts, model, created_at, is_summary_message);
        INSERT INTO sessions VALUES ('\(id)', NULL, 1, 2);
        INSERT INTO messages VALUES
          ('\(id)', 'user', '[{"type": "text", "data": {"text": "Fix it"}}]', NULL, 1, 0);
        """)
    let chat = CrushChat.newest(since: .distantPast, in: crush)
    #expect(try chat.map(readChat)?.turns.map(\.text) == ["Fix it"])

    let copilot = try closedDatabase(
        "session-store.db",
        """
        CREATE TABLE sessions (id, cwd);
        CREATE TABLE assistant_usage_events (session_id, created_at, model, input_tokens, output_tokens,
          cache_read_tokens, cache_write_tokens);
        INSERT INTO assistant_usage_events VALUES ('s', '2026-12-28T10:00:00Z', 'gpt-6-luna', 1000, 40, 600, 100);
        """)
    #expect(AgentDatabases.rows("copilot", copies: [copilot], since: .distantPast).map(\.tally.tokens.output) == [40])
}

/// A bot shows only while a local program may talk to it: by its own switch, or by the one for all.
@Test func onlyBotsThatAllowLocalScriptsAreRead() throws {
    let openbot = try Bots()
    try openbot.add("agent-1", "Ada", ["title": "Code reviewer", "avatarColor": "#d6adf2"], order: 2)
    try openbot.add("agent-2", "Juno", ["allowAutomation": true, "avatarHue": 0, "model": "claude-opus-5-6"], order: 1)
    try openbot.add("agent-3", "Max", ["allowAutomation": false], order: 0)
    try openbot.add("agent-4", "Hidden", ["allowAutomation": true, "hiddenAt": Bots.at(0)])
    try openbot.routine("r1", "Morning digest", of: "agent-2")
    #expect(OpenBot.looks(in: openbot.folder)?.map(\.bot.name) == ["Juno"])
    // Of the others the name and the color, to connect them from; nothing of one that is hidden there.
    #expect(
        OpenBot.found(in: openbot.folder)?.others == [
            Bot(id: "agent-3", name: "Max"), Bot(id: "agent-1", name: "Ada", color: "#d6adf2")
        ])
    try openbot.allowScripts(true)
    let bots = try #require(OpenBot.looks(in: openbot.folder)).map(\.bot)
    #expect(bots.map(\.name) == ["Juno", "Ada"])   // as OpenBot lists them
    #expect(OpenBot.found(in: openbot.folder)?.others.map(\.name) == ["Max"])
    #expect(bots[0].color == "#b84646" && bots[0].model == "claude-opus-5-6")
    #expect(bots[0].routines == [.init(id: "r1", name: "Morning digest")])
    #expect(bots[1].color == "#d6adf2" && bots[1].title == "Code reviewer")
    #expect(OpenBot.looks(in: tmp()) == [])   // no OpenBot
    // Files Kelp can't read aren't the same as no bots.
    let switches = openbot.folder.appendingPathComponent("openbot-agent-defaults-v1.json"),
        kept = try Data(contentsOf: switches)
    try Data("{".utf8).write(to: switches)
    #expect(OpenBot.looks(in: openbot.folder) == nil)
    try kept.write(to: switches)
    try openbot.run("DROP TABLE projection_deliveries")
    #expect(OpenBot.looks(in: openbot.folder) == nil)
}

@Test func whatABotDoesNow() throws {
    let openbot = try Bots()
    try openbot.allowScripts(true)
    try openbot.add("a", "Ada")
    func look() throws -> OpenBot.Look { try #require(OpenBot.looks(in: openbot.folder)?.first) }
    #expect(try !look().works && look().last == nil)
    try openbot.delivery("d1", to: "a", "queued")
    #expect(try look().works)   // its turn starts in a moment
    try openbot.turn("t1", of: "a", from: 1)
    try openbot.delivery("d1", to: "a", "running", turn: "t1")
    #expect(try look().works && look().last == nil)
    try openbot.message("m1", in: "a", turn: "t1", "assistant", "commentary", "Reading.", at: Bots.at(1))
    try openbot.message("m2", in: "a", turn: "t1", "assistant", "agentMessage", "All good.", at: Bots.at(2))
    try openbot.message("m3", in: "a", turn: "t1", "assistant", "agent_attachment", "a.png", at: Bots.at(2, 1))
    try openbot.turn("t1", of: "a", from: 1, to: 2, "completed")
    try openbot.delivery("d1", to: "a", "completed", turn: "t1")
    #expect(try look().last == .init(id: "t1", answer: "All good.") && !look().works && !look().seen)
    try openbot.read("m3", of: "a")
    #expect(try look().seen)
    try openbot.turn("t2", of: "a", from: 5, "failed")
    try openbot.delivery("d2", to: "a", "failed", turn: "t2", error: "No credits left.")
    #expect(try look().last == .init(id: "t2", failure: "No credits left."))
    try openbot.message(
        "t2:turn-failure", in: "a", "system", "turn-failure-notice", "Add credits.", at: Bots.at(6))
    #expect(try look().last?.failure == "Add credits.")   // OpenBot's own words for it
    try openbot.turn("t3", of: "a", from: 8, "interrupted")
    #expect(try look().last == .init(id: "t3"))
    // A routine with nothing to report says so to nobody.
    try openbot.turn("t4", of: "a", from: 9, "completed")
    try openbot.message("m4", in: "a", turn: "t4", "assistant", "routine_quiet_answer", "Nothing new.", at: Bots.at(9))
    #expect(try look().last == .init(id: "t4"))
}

@Test func aBotsChatHasItsSteps() throws {
    let openbot = try Bots()
    try openbot.allowScripts(true)
    try openbot.add("a", "Ada", ["model": "claude-opus-5-6", "reasoningEffort": "high"])
    try openbot.add("b", "Juno")
    try openbot.message("w", in: "a", turn: "t0", "user", "agent_welcome", "Say hello.", at: Bots.at(0))
    try openbot.turn("t1", of: "a", from: 1, to: 5, "completed")
    try openbot.message("u1", in: "a", turn: "t1", "user", nil, "Review it", at: Bots.at(1))
    try openbot.message("c1", in: "a", turn: "t1", "assistant", "commentary", "Looking.", at: Bots.at(2))
    // It was sent while the first turn ran, and is the next one's.
    try openbot.turn("t2", of: "a", from: 6)
    try openbot.message(
        "u2", in: "a", turn: "t2", "agent", nil, "And the tests?", at: Bots.at(3), ["senderAgentId": "b"])
    func step(_ id: String, _ tool: String, _ text: String, at second: Int, _ more: [String: Any] = [:]) -> [String:
        Any]
    {
        [
            "id": id, "kind": "tool", "toolName": tool, "text": text, "startedAt": Bots.at(2, second),
            "endedAt": Bots.at(2, second + 1)
        ].merging(more) { $1 }
    }
    let steps = [
        ["id": "s0", "kind": "reasoning", "startedAt": Bots.at(2, 1), "endedAt": Bots.at(2, 2)],
        step(
            "s1", "Bash", "Running the tests…", at: 3,
            ["command": "npm test\nnpm run lint", "failed": true, "error": "1 failed"]),
        step("s2", "Read", "Reading the file app.ts…", at: 5),
        step("s3", "buffer.create_post", "Using create post in Buffer…", at: 7)
    ]
    try openbot.file("f1", at: "/tmp/a shot.png")
    try openbot.message(
        "a1", in: "a", turn: "t1", "assistant", "agentMessage", "Two bugs.", at: Bots.at(4), ["trace": ["steps": steps]]
    )
    try openbot.message(
        "a2", in: "a", turn: "t1", "assistant", "agent_attachment", "", at: Bots.at(4, 1),
        ["attachments": [["id": "f1", "name": "shot.png", "mimeType": "image/png"]]])
    let chat = try readBot("a", in: openbot)
    #expect(chat.turns.map(\.role) == [.user, .agent, .did, .agent, .user])
    #expect(chat.turns[0].text == "Review it" && chat.turns[1].text == "Looking.")
    #expect(chat.turns[3].text == "Two bugs.\n\n![shot.png](file:///tmp/a%20shot.png)")
    #expect(chat.turns[4].text == "Juno: And the tests?")
    let did = try #require(chat.turns[2].steps)
    #expect(did.map(\.tool) == ["Bash", "Read", "mcp__buffer__create_post"])
    #expect(did.map(\.detail) == ["npm test", "app.ts", "Using create post in Buffer"])
    #expect(did.map(\.failed) == [true, nil, nil])
    #expect(chat.setup == ChatSetup(model: "claude-opus-5-6", effort: "high"))
    let look = try #require(OpenBot.looks(in: openbot.folder)?.first)
    #expect(StepResult.read("s1", picture: nil, in: look.chat)?.text == "$ npm test\nnpm run lint\n\n1 failed")
}

/// What a bot asks is asked by its card, and stays in its chat once it is answered.
@Test func whatABotAskedStaysWithItsAnswer() throws {
    let openbot = try Bots()
    try openbot.allowScripts(true)
    try openbot.add("a", "Ada")
    try openbot.turn("t1", of: "a", from: 1)
    let question: [String: Any] = ["id": "q", "header": "Port", "question": "Which port?", "options": NSNull()]
    func ask(_ resolution: Any) throws -> [ChatNotice?] {
        try openbot.message(
            "p1", in: "a", turn: "t1", "assistant", "question_prompt", "Which port?", at: Bots.at(1),
            ["questionPrompt": ["requestId": "r", "questions": [question], "resolution": resolution]])
        return try readBot("a", in: openbot).turns.map(\.note)
    }
    #expect(try ask(NSNull()).isEmpty)
    let answered: [String: Any] = [
        "status": "answered", "responses": ["q": ["status": "answered", "answers": ["8080"]]]
    ]
    #expect(try ask(answered) == [asked("Which port?", "8080")])
    let chat = try #require(OpenBot.looks(in: openbot.folder)?.first?.chat)
    #expect(StepResult.read("p1", picture: nil, in: chat)?.text == "Which port? 8080")
}

/// A job given to a bot shows only what was asked and what came of it, though its bot has one chat for everything.
@Test func aJobIsOnlyItsOwnTurnsOfTheChat() throws {
    let openbot = try Bots()
    try openbot.allowScripts(true)
    try openbot.add("a", "Ada")
    for (number, words) in ["Old", "Job", "After"].enumerated() {
        let turn = "t\(number)", from = number * 10
        try openbot.turn(turn, of: "a", from: from, "completed")
        try openbot.delivery("d\(number)", to: "a", "completed", turn: turn)
        try openbot.message("d\(number)", in: "a", turn: turn, "user", nil, words, at: Bots.at(from))
        try openbot.message("a\(number)", in: "a", turn: turn, "assistant", nil, words + " done", at: Bots.at(from + 1))
    }
    let whole = try #require(OpenBot.looks(in: openbot.folder)?.first?.chat)
    let job = try #require(OpenBotChat.job(whole, sent: ["d1"]))
    #expect(try readChat(job).turns.map(\.text) == ["Job", "Job done"])
    #expect(try readChat(whole).turns.count == 6)
    #expect(OpenBotChat.last(job, in: openbot.folder.appendingPathComponent("openbot.db")).turn?.answer == "Job done")
    #expect(OpenBotChat.job(whole, sent: ["d1') --"]) == nil)
}

/// Whose the turn is that runs, and whose news the one that ended: the bot's own chat has none of a job's.
@Test func aJobsTurnsAreNoNewsOfTheBots() throws {
    let openbot = try Bots()
    try openbot.allowScripts(true)
    try openbot.add("a", "Ada")
    func look(_ sent: [String]) throws -> (own: OpenBot.Look, job: OpenBot.Look) {
        let jobs = [OpenBot.Job(session: "s", bot: "a", sent: sent)]
        let own = try #require(OpenBot.looks(in: openbot.folder, jobs: jobs)?.first)
        return (own, try #require(own.jobs.first))
    }
    try openbot.turn("t0", of: "a", from: 0, "completed")
    try openbot.delivery("d1", to: "a", "queued")
    var now = try look(["d1"])
    #expect(!now.own.works && now.job.works && !now.job.holds && now.job.last == nil && now.job.job == "s")
    try openbot.turn("t1", of: "a", from: 1)
    try openbot.delivery("d1", to: "a", "running", turn: "t1")
    now = try look(["d1"])
    #expect(!now.own.works && !now.own.holds && now.job.works && now.job.holds)
    // What the person wrote meanwhile is taken up in the same turn: it's theirs as well.
    try openbot.delivery("d2", to: "a", "running", turn: "t1")
    now = try look(["d1"])
    #expect(now.own.holds && now.job.works && !now.job.holds)
    try openbot.run("DELETE FROM projection_deliveries WHERE delivery_id = 'd2'")
    try openbot.message("m1", in: "a", turn: "t1", "assistant", "agentMessage", "Found it.", at: Bots.at(2))
    try openbot.delivery("d1", to: "a", "completed", turn: "t1")
    #expect(try look(["d1"]).job.last == nil)   // the turn's end isn't written yet
    try openbot.turn("t1", of: "a", from: 1, "completed")
    now = try look(["d1"])
    #expect(now.job.last == .init(id: "d1", answer: "Found it.") && !now.job.works)
    #expect(now.own.last?.id == "t0")
    // Cancelled before it ran, it has no turn. The one sent last counts.
    try openbot.delivery("d3", to: "a", "cancelled", error: "The queue was cleared.")
    #expect(try look(["d1", "d3"]).job.last == .init(id: "d3", failure: "The queue was cleared."))
    // A closed job is nobody's to look at, and still no news of the bot's.
    var closed = OpenBot.Job(session: "s", bot: "a", sent: ["d1"])
    closed.over = true
    let own = try #require(OpenBot.looks(in: openbot.folder, jobs: [closed])?.first)
    #expect(own.jobs.isEmpty && own.last?.id == "t0")
}
