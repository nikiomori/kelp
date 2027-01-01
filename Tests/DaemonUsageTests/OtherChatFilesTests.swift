import AgentData
import Agents
import Core
import Foundation
import SQLite3
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Which file the chat of a Grok, an Antigravity, a Copilot, a Crush, an OpenCode, a Cursor, a Muse, an fx or a Hermes
// is read from.

@Test func aGrokReadsItsOwnUpdatesHereAndOnAHost() throws {
    let root = tmp(), id = UUID().uuidString.lowercased()
    let folder = root.appendingPathComponent("sessions/%2Fp/\(id)"),
        file = folder.appendingPathComponent("updates.jsonl")
    try Paths.ensure(folder)
    try Data("mine\n".utf8).write(to: file)
    func session(_ argv: [String]) -> Session { Session(cwd: "/p", command: "grok", agent: "grok", argv: argv) }
    let sessions = root.appendingPathComponent("sessions")
    for flag in ["--session-id", "--resume"] {
        let mine = session(["grok", flag, id])
        #expect(
            Conversations.grokFile(of: mine, root: sessions).flatMap { Paths.real($0.path) } == Paths.real(file.path))
        let script = try #require(Conversations.grokTailScript(mine))
        let read = try Subprocess.output(["/bin/sh", "-c", script], cwd: "/", env: ["GROK_HOME": root.path])
        #expect(read == Data("mine\n".utf8))
    }
    // One that wasn't asked anything yet doesn't show the chat beside it.
    #expect(Conversations.grokFile(of: session(["grok", "--session-id", UUID().uuidString]), root: sessions) == nil)
    // Only an id goes into the host's shell, and nothing from the prompt.
    #expect(Conversations.grokTailScript(session(["grok", "--resume", "$(id)"])) == nil)
    #expect(Conversations.grokTailScript(session(["grok", "--", "--resume", id])) == nil)
}

/// What an agent of Grok's did is in a chat of its own, in the folder of where that one works.
@Test func anAgentOfGroksIsReadFromItsOwnChat() async throws {
    let w = try daemon(agents: [AgentManifest(id: "grok", name: "Grok", command: "/bin/cat")])
    defer { w.d.stop() }
    let agent = UUID().uuidString.lowercased(), sessions = w.root.appendingPathComponent("sessions")
    let files = ["%2Fp/\(UUID())", "%2Ftree/\(agent)"].map { sessions.appendingPathComponent($0 + "/updates.jsonl") }
    for file in files {
        try Paths.ensure(file.deletingLastPathComponent())
        let step = """
            {"method":"session/update","params":{"_meta":{"agentTimestampMs":1797947321000},"update":{\
            "sessionUpdate":"tool_call","toolCallId":"a","_meta":{"x.ai/tool":{"name":"run_terminal_command"}},\
            "rawInput":{"command":"\(file == files[0] ? "ls" : "swift test")"}}}}

            """
        try Data(step.utf8).write(to: file)
    }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "grok")).id
    _ = try await w.c.call(SessionHook(id: id, event: "working", transcript: files[0].path))
    let journal = try await w.c.call(SessionSubagentJournal(id: id, subagent: agent))
    #expect(journal?.steps.map(\.detail) == ["swift test"])
}

/// A chat with nothing said in it is looked at every other second: its agent's files aren't listed for that.
@Test func aChatWithoutAConversationListsNoFiles() {
    let session = Session(cwd: "/no such/p", command: "codex", agent: "codex", argv: ["codex"])
    var lists = 0
    func files() -> [URL] {
        lists += 1
        return []
    }
    #expect(Conversations.left(by: session, files(), nil) { _ in nil } == nil && lists == 0)
    #expect(Conversations.left(by: session, files(), .latest()) { _ in nil } == nil && lists == 1)
}

/// An agent's chats, by their folders and how many seconds ago they were begun and written.
private let begun: [(id: String, cwd: String, age: Double)] = [
    ("next", "/no such/p", 5), ("mine", "/no such/p", 20), ("old", "/no such/p", 900), ("other", "/no such/q", 40)
]
/// The first of them for a chat that started a minute ago.
private func first(_ others: Set<String> = []) -> Conversations.Pick { .first(since: Date() - 60, but: others) }
private func begin(_ file: URL, _ age: Double) throws {
    let at = Date() - age
    try FileManager.default.setAttributes([.creationDate: at, .modificationDate: at], ofItemAtPath: file.path)
}

/// A program that has `files` open, in their order, until it is ended.
private func holding(_ files: [URL]) throws -> Process {
    let p = Process(), inputs = try files.map { try FileHandle(forReadingFrom: $0) }
    defer { for input in inputs { try? input.close() } }
    p.executableURL = URL(fileURLWithPath: "/bin/sleep")
    p.arguments = ["60"]
    p.standardInput = inputs.first
    if inputs.count > 1 { p.standardOutput = inputs[1] }
    if inputs.count > 2 { p.standardError = inputs[2] }
    try p.run()
    return p
}

/// Codex's own chat among those it has open: the one it is in now, not the one before a /new, which it keeps open, nor
/// a subagent's or one for its own checks, though that was written to last.
@Test func aCodexReadsTheChatItIsInNow() throws {
    let folder = tmp()
    func rollout(_ source: String, age: Double) throws -> URL {
        let url = folder.appendingPathComponent("rollout-2026-12-29T10-00-00-\(UUID().uuidString.lowercased()).jsonl")
        try Data(#"{"type":"session_meta","payload":{"originator":"codex-tui","source":\#(source)}}"#.utf8).write(
            to: url)
        try begin(url, age)
        return url
    }
    let before = try rollout(#""cli""#, age: 60), mine = try rollout(#""cli""#, age: 30)
    let helper = try rollout(#"{"subagent":{"thread_spawn":{"depth":1}}}"#, age: 1)
    let check = try rollout(#"{"internal":"memory"}"#, age: 1)
    let rows = [([before], before), ([before, mine], mine), ([before, helper, mine], mine), ([check, mine], mine)]
    for (open, read) in rows {
        let p = try holding(open)
        defer {
            p.terminate()
            p.waitUntilExit()
        }
        #expect(Conversations.openRollout(pid: p.processIdentifier)?.lastPathComponent == read.lastPathComponent)
    }
}

/// Antigravity's own chat among the databases it has open: not a subagent's, though that was written to last.
@Test func anAntigravityReadsTheChatItHasOpen() throws {
    let folder = tmp().appendingPathComponent("antigravity-cli/conversations")
    try Paths.ensure(folder)
    func database(root: String?, age: Double) throws -> URL {
        let id = UUID().uuidString.lowercased(), url = folder.appendingPathComponent(id + ".db")
        let data = [UInt8(6 << 3 | 2), 36] + Array((root ?? id).utf8) + [UInt8(7 << 3 | 2), 9] + Array("file:///p".utf8)
        let blob = data.map { String(format: "%02x", $0) }.joined()
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
        let sql =
            "CREATE TABLE trajectory_metadata_blob (id TEXT, data BLOB); INSERT INTO trajectory_metadata_blob VALUES ('main', X'\(blob)');"
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        try begin(url, age)
        return url
    }
    let mine = try database(root: nil, age: 30), helper = try database(root: UUID().uuidString.lowercased(), age: 5)
    let other = try database(root: nil, age: 1)   // another Antigravity's
    let p = try holding([mine, helper])
    defer {
        p.terminate()
        p.waitUntilExit()
    }
    let open = Conversations.openFiles(pid: p.processIdentifier) { $0.hasSuffix(".db") }
    #expect(Set(open.map(\.lastPathComponent)) == Set([mine, helper].map(\.lastPathComponent)))
    let session = Session(cwd: "/p", command: "agy", agent: "antigravity", pid: p.processIdentifier, argv: ["agy"])
    let read = Conversations.antigravityFile(of: session, open: open)
    #expect(read?.lastPathComponent == mine.lastPathComponent)
    #expect(Conversations.antigravityFile(of: session, open: []) == nil)   // nothing asked yet
    // Asleep, it is the one its command names, though another's was written to last.
    var paused = session
    paused.argv = ["agy", "--conversation", mine.deletingPathExtension().lastPathComponent]
    #expect(Conversations.antigravityFile(of: paused, open: nil, all: [other, mine])?.path == mine.path)
    // With none named, one begun in its folder.
    paused.argv = ["agy"]
    for (others, file) in [([], mine), ([mine.deletingPathExtension().lastPathComponent], other)] {
        let first = Conversations.Pick.first(since: Date() - 60, but: Set(others))
        #expect(Conversations.antigravityFile(of: paused, open: nil, first, all: [other, mine])?.path == file.path)
    }
    #expect(Conversations.antigravityFile(of: paused, open: nil, .latest(), all: [mine, other])?.path == other.path)
    #expect(Conversations.antigravityFile(of: paused, open: nil, all: [other, mine]) == nil)
}

/// A database's newest rows go to its WAL, over its older ones, and Grok keeps beside its chat whether it plans: the
/// size of the file alone doesn't say that something changed.
@Test(arguments: [("a.db", "a.db-wal"), ("updates.jsonl", "plan_mode.json")])
func whatIsWrittenBesideAChatIsSeen(name: String, beside: String) throws {
    let folder = tmp(), file = folder.appendingPathComponent(name), other = folder.appendingPathComponent(beside)
    #expect(ChatFile.version(of: file).isEmpty)
    try Data("rows".utf8).write(to: file)
    try Data("one".utf8).write(to: other)
    let before = ChatFile.version(of: file)
    try Data("two".utf8).write(to: other)
    try FileManager.default.setAttributes([.modificationDate: Date() + 5], ofItemAtPath: other.path)
    #expect(!before.isEmpty && ChatFile.version(of: file) != before)
}

/// Crush's chat is the first one begun in its project since it started, or the latest, never a helper's, nor another
/// chat's.
@Test func aCrushReadsTheFirstChatOfItsProjectSinceItStarted() throws {
    let root = tmp(), database = root.appendingPathComponent("crush.db")
    let projects: [String: Any] = ["projects": [["path": "/no such/p", "data_dir": root.path]]]
    try JSONSerialization.data(withJSONObject: projects).write(to: root.appendingPathComponent("projects.json"))
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(database.path, &handle) == SQLITE_OK)
    let now = Int(Date().timeIntervalSince1970)
    func add(_ id: String, parent: String = "NULL", at: Int) throws {
        let sql = "INSERT INTO sessions VALUES ('\(id)', \(parent), \(at), \(at))"
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }
    let table = "CREATE TABLE sessions (id TEXT, parent_session_id TEXT, created_at INTEGER, updated_at INTEGER)"
    try #require(sqlite3_exec(handle, table, nil, nil, nil) == SQLITE_OK)
    let old = UUID().uuidString, mine = UUID().uuidString, next = UUID().uuidString
    try add(old, at: now - 900)
    try add(UUID().uuidString, parent: "'\(old)'", at: now + 20)   // a helper's
    func chat(_ pick: Conversations.Pick?, _ argv: [String] = []) -> String? {
        let session = Session(cwd: "/no such/p", command: "crush", agent: "crush", argv: ["crush"] + argv)
        return Conversations.crushChat(of: session, pick, root: root)?.fragment
    }
    let since = Date()
    #expect(chat(.first(since: since)) == nil && chat(.latest()) == old)   // nothing asked yet
    try add(mine, at: now + 10)
    try add(next, at: now + 30)
    #expect(chat(.first(since: since)) == mine && chat(.first(since: since, but: [mine])) == next)
    #expect(chat(.latest()) == next && chat(.latest(but: [mine, next])) == old)
    #expect(chat(nil) == nil && chat(nil, ["--session", old]) == old)
}

/// Copilot's own chat by the file it holds open, and once it ended the first of its folder since it started.
@Test func aCopilotReadsTheChatItHolds() throws {
    let root = tmp(), state = root.appendingPathComponent("session-state")
    for (id, cwd, age) in begun {
        let file = state.appendingPathComponent(id + "/events.jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        try Data(#"{"type":"session.start","data":{"context":{"cwd":"\#(cwd)"}}}"#.utf8).write(to: file)
        try begin(file, age)
    }
    try Paths.ensure(state.appendingPathComponent("new"))
    func read(_ held: [String]?, _ pick: Conversations.Pick? = nil, argv: [String] = []) -> String? {
        let session = Session(cwd: "/no such/p", command: "copilot", agent: "copilot", argv: ["copilot"] + argv)
        let held = held.map { $0.map { state.appendingPathComponent($0 + "/inuse.7.hold") } }
        return Conversations.copilotFile(of: session, held: held, pick, root: root)?.deletingLastPathComponent()
            .lastPathComponent
    }
    #expect(read(["old"], first()) == "old" && read(nil, first()) == "mine" && read(nil, first(["mine"])) == "next")
    #expect(read(["new"], first()) == nil && read([], first()) == nil && read(nil) == nil)   // nothing asked yet
    #expect(read(nil, .latest()) == "next" && read(nil, .latest(but: ["mine", "next"])) == "old")
    #expect(read(nil, argv: ["--resume", "old"]) == "old")
}

/// OpenCode's chat is the one its plugin names, and two chats of its one database are told apart.
@Test func anOpenCodeReadsTheChatItShows() throws {
    let db = tmp().appendingPathComponent("opencode.db")
    try Data().write(to: db)
    let session = Session(cwd: "/p", command: "opencode", agent: "opencode", argv: ["opencode"])
    let one = try #require(Conversations.openCodeChat(of: session, shown: "ses_1", in: db))
    let two = try #require(Conversations.openCodeChat(of: session, shown: "ses_2", in: db))
    #expect(one.fragment == "ses_1" && one.path == db.path && ChatFile.version(of: one) != ChatFile.version(of: two))
    #expect(Conversations.openCodeChat(of: session, shown: "$(id)", in: db) == nil)
    var paused = session
    paused.argv = ["opencode", "--session", "ses_1"]
    #expect(Conversations.openCodeChat(of: paused, shown: nil, in: db) == one)
}

/// Droid and Qwen Code name their chat's file with each hook. Before the first, it is the first of the chat's folder
/// since it started.
@Test(arguments: [("droid", ""), ("qwen", "chats/")])
func theFirstChatOfItsFolderIsFound(agent: String, inside: String) throws {
    let root = tmp()
    for (id, cwd, age) in begun {
        let file = root.appendingPathComponent("\(cwd.suffix(1))/\(inside)\(id).jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        try Data((#"{"type":"user","cwd":"\#(cwd)"}"# + "\n").utf8).write(to: file)
        try begin(file, age)
    }
    func read(_ pick: Conversations.Pick?, _ argv: [String] = []) -> String? {
        let session = Session(cwd: "/no such/p", command: agent, agent: agent, argv: [agent] + argv)
        return Conversations.projectChat(of: session, pick, root: root)?.lastPathComponent
    }
    #expect(read(first()) == "mine.jsonl" && read(first(["mine"])) == "next.jsonl")
    #expect(read(.first(since: Date() + 5)) == nil && read(nil) == nil && read(.latest()) == "next.jsonl")
    // The one its command names is its own, however long ago it was begun.
    #expect(read(nil, ["--resume", "old"]) == "old.jsonl")
}

/// Cursor's own chat among those it holds open, and once it ended the one it was opened again in, or else the first of
/// its folder since it started. A helper's has nothing beside it that says whose it is.
@Test func aCursorReadsTheChatItHasOpen() throws {
    let root = tmp()
    func chat(_ id: String) -> URL { root.appendingPathComponent("h/\(id)/store.db") }
    for (id, cwd, age) in begun + [("helper", "", 30)] {
        try Paths.ensure(chat(id).deletingLastPathComponent())
        try Data().write(to: chat(id))
        try begin(chat(id), age)
        let about = chat(id).deletingLastPathComponent().appendingPathComponent("meta.json")
        if !cwd.isEmpty { try Data(#"{"cwd":"\#(cwd)"}"#.utf8).write(to: about) }
    }
    func read(_ pick: Conversations.Pick? = nil, _ argv: [String] = [], open: [String]? = nil) -> String? {
        let session = Session(
            cwd: "/no such/p", command: "cursor-agent", agent: "cursor", argv: ["cursor-agent"] + argv)
        return Conversations.cursorFile(of: session, open: open?.map(chat), pick, root: root)?
            .deletingLastPathComponent().lastPathComponent
    }
    #expect(read(open: ["helper", "old"]) == "old" && read(first(), open: []) == nil)   // nothing asked yet
    #expect(read(first()) == "mine" && read(first(["mine"])) == "next" && read(.latest()) == "next")
    #expect(read() == nil && read(nil, ["--resume", "old"]) == "old")
}

/// Muse's and fx's own chat among the logs they hold open: the one it is in now, not the one before a /clear, nor a
/// helper's, though that was written to last. Once it ended, the one it was opened again in, or else the first of its
/// folder since it started.
@Test(arguments: [
    ("muse", "2026/12/29/", "session.jsonl", "mine/subagent/helper", "resume"),
    ("fx", "", "log.jsonl", "helper", "--resume")
])
func anAgentReadsTheLogItIsInNow(
    agent: String, day: String, file: String, helper: String, flag: String
) async throws {
    let root = tmp().appendingPathComponent("sessions"), isMuse = agent == "muse"
    func log(_ id: String) -> URL { root.appendingPathComponent("\(day)\(id)/\(file)") }
    for (id, cwd, age) in begun + [(helper, "/no such/p", 1)] {
        let muse = #"{"payload_type":"runtime.session.metadata","payload":{"record":{"workspace_root":"\#(cwd)"}}}"#
        let parent = id == helper ? #","parent":"mine""# : ""
        let fx = #"{"v":1,"seq":1,"ts":0,"kind":"session_created","workspace":"\#(cwd)"\#(parent)}"#
        try Paths.ensure(log(id).deletingLastPathComponent())
        try Data(((isMuse ? #"{"retained_frame":{}}"# + "\n" + muse : fx) + "\n").utf8).write(to: log(id))
        try begin(log(id), age)
    }
    let p = try holding([log("old"), log("mine"), log(helper)])
    defer {
        p.terminate()
        p.waitUntilExit()
    }
    func read(_ pick: Conversations.Pick? = nil, _ argv: [String] = [], open: [URL]? = nil) -> String? {
        let session = Session(cwd: "/no such/p", command: agent, agent: agent, argv: [agent] + argv)
        let file =
            isMuse
            ? Conversations.museFile(of: session, open: open, pick, root: root)
            : Conversations.fxFile(of: session, open: open, pick, root: root)
        return file.flatMap { Conversations.id(of: $0, agent) }
    }
    let pid = p.processIdentifier
    // On a busy Mac lsof takes longer than Kelp waits for it, and the next look has them.
    let open = { isMuse ? Conversations.openMuseChats(pid: pid) : Conversations.openFxChats(pid: pid) }
    #expect(try await waitFor(20) { read(open: open()) == "mine" })
    #expect(read(first(), open: []) == nil)   // nothing asked yet
    #expect(read(first()) == "mine" && read(first(["mine"])) == "next" && read(.latest()) == "next")
    #expect(read() == nil && read(nil, [flag, "old"]) == "old")
}

/// Runs `sql` in the database of the Hermes at `home`.
private func write(_ sql: String, to home: URL, file: String = "state.db") throws {
    try Paths.ensure(home)
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(home.appendingPathComponent(file).path, &handle) == SQLITE_OK)
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
}

/// A Hermes notes the chat that it is in for its terminal, in its home or that of a profile, whose log it holds open.
/// Once it ended, the one it was opened again in, or else the first of its folder since it started.
@Test func aHermesReadsTheChatItNoted() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let home = tmp(), work = home.appendingPathComponent("profiles/work"),
        log = work.appendingPathComponent("logs/agent.log")
    func add(_ chats: [(id: String, cwd: String, age: Double)], source: String, to home: URL) throws {
        let now = Date().timeIntervalSince1970
        let rows = chats.map { "('\($0.id)', '\(source)', '\($0.cwd)', \(now - $0.age), \(now - $0.age))" }
        try write(
            """
            CREATE TABLE IF NOT EXISTS
                sessions (id TEXT, source TEXT, cwd TEXT, started_at REAL, last_activity_at REAL);
            INSERT INTO sessions VALUES \(rows.joined(separator: ","))
            """, to: home)
    }
    try add(begun, source: "local", to: home)
    try add([("helper", "/no such/p", 1)], source: "subagent", to: home)
    try add([("there", "/no such/q", 30)], source: "cli", to: work)
    try Paths.ensure(log.deletingLastPathComponent())
    try Data().write(to: log)
    let pid = try #require(try await c.call(SessionCreate(cwd: root.path, command: "exec tail -f '\(log.path)'")).pid)
    func read(_ pick: Conversations.Pick? = nil, _ argv: [String] = [], runs: Bool = false) -> String? {
        let session = Session(cwd: "/no such/p", command: "hermes", agent: "hermes", pid: pid, argv: ["hermes"] + argv)
        return Conversations.hermesChat(of: session, runs: runs, pick, root: home)?.fragment
    }
    #expect(read(first()) == "mine" && read(first(["mine"])) == "next" && read(.latest()) == "next")
    #expect(read() == nil && read(nil, ["--resume", "old"]) == "old" && read(nil, ["--resume", "there"]) == "there")
    #expect(read(nil, ["--resume", "gone"]) == nil)

    #expect(try await waitFor(20) { Conversations.openFiles(pid: pid) { $0.hasSuffix("/agent.log") }.count == 1 })
    let terminal = String(cString: devname(dev_t(try #require(Subprocess.terminal(pid))), S_IFCHR))
    let note = work.appendingPathComponent("terminal-sessions/tty-dev-" + terminal)
    try Paths.ensure(note.deletingLastPathComponent())
    try Data(#"{"session_id": "there", "cwd": "/no such/q", "ts": 1798000000.5}"#.utf8).write(to: note)
    #expect(read(first(), runs: true) == "there" && read(nil, ["--resume", "old"], runs: true) == "there")
    // One from before it started is another's, as its terminal's name was.
    try begin(note, 3600)
    #expect(read(runs: true) == nil && read(nil, ["--resume", "there"], runs: true) == "there")
}

/// The agents that a Hermes started have their chats in its database. Those that ended aren't at work.
@Test func hermesAgentsAreReadFromTheirChats() async throws {
    let home = tmp(), log = home.appendingPathComponent("logs/agent.log")
    try Paths.ensure(log.deletingLastPathComponent())
    try Data().write(to: log)
    func read(_ file: String) -> String {
        #"[{"id":"r","function":{"name":"read_file","arguments":"{\"path\":\"\#(file)\"}"}}]"#
    }
    try write(
        """
        CREATE TABLE sessions (id TEXT, source TEXT, parent_session_id TEXT, model TEXT, model_config TEXT,
            title TEXT, started_at REAL, ended_at REAL);
        CREATE TABLE messages (id INTEGER PRIMARY KEY, session_id TEXT, role TEXT, content TEXT, tool_calls TEXT,
            tool_call_id TEXT, timestamp REAL, finish_reason TEXT, reasoning TEXT, reasoning_content TEXT,
            _compressed_summary INTEGER, active INTEGER DEFAULT 1, compacted INTEGER, display_kind TEXT,
            display_metadata TEXT, display_order INTEGER);
        INSERT INTO sessions (id, source, parent_session_id, started_at, ended_at) VALUES
            ('mine', 'local', NULL, 1, NULL), ('one', 'subagent', 'mine', 9e9, NULL),
            ('two', 'subagent', 'mine', 9e9, NULL), ('old', 'subagent', 'mine', 9e9, 7),
            ('lost', 'subagent', 'mine', 2, NULL);
        INSERT INTO messages (session_id, role, content, tool_calls, timestamp, display_order) VALUES
            ('one', 'assistant', '', '\(read("a.swift"))', 5, 1), ('two', 'assistant', '', '\(read("b.swift"))', 6, 2),
            ('old', 'assistant', '', '\(read("c.swift"))', 7, 3);
        """, to: home)
    let agent = AgentManifest(
        id: "hermes", name: "Hermes", command: "/bin/zsh",
        args: ["-c", "exec tail -f '\(log.path)'", "--resume", "mine"])
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, agent: "hermes")).id
    func steps() async throws -> [String: SessionSubagentSteps.Last] {
        try await w.c.call(SessionSubagentSteps(id: id))
    }
    #expect(
        try await waitFor(20) { try await steps().mapValues(\.step.detail) == ["one": "a.swift", "two": "b.swift"] })
    #expect(try await steps().mapValues(\.touched.timeIntervalSince1970) == ["one": 5, "two": 6])
    #expect(try await w.c.call(SessionSubagentJournal(id: id, subagent: "old"))?.steps.map(\.detail) == ["c.swift"])
}

/// An agent that a Crush started is found by the call that sent it: its chat has that in its id.
@Test func aCrushAgentIsReadFromItsChat() async throws {
    let (mine, message) = (UUID().uuidString.lowercased(), UUID().uuidString.lowercased())
    let agent = AgentManifest(
        id: "crush", name: "Crush", command: "/bin/zsh", args: ["-c", "sleep 60", "--session", mine])
    let w = try await world(agents: [agent])
    defer { w.d.stop() }
    let place = try await firstWorkspace(w)
    try write(
        """
        CREATE TABLE sessions (id TEXT, parent_session_id TEXT, title TEXT);
        CREATE TABLE messages (session_id TEXT, role TEXT, parts TEXT, model TEXT, created_at INTEGER,
            is_summary_message INTEGER);
        INSERT INTO sessions VALUES ('\(mine)', NULL, 'Queue'),
            ('\(message)$$call_1', '\(mine)', 'Subagent: amy-Look at the tests');
        INSERT INTO messages VALUES
            ('\(message)$$call_1', 'assistant', '[{"type":"text","data":{"text":"They pass."}}]', 'glm-5', 5, 0);
        """, to: URL(fileURLWithPath: place.path).appendingPathComponent(".crush"), file: "crush.db")
    let id = try await w.c.call(SessionCreate(worktreeId: place.id, agent: "crush")).id
    let journal = try #require(try await w.c.call(SessionSubagentJournal(id: id, subagent: "call_1")))
    #expect(journal.kind == "amy" && journal.task == "Look at the tests" && journal.report == "They pass.")
    #expect(try await w.c.call(SessionSubagentJournal(id: id, subagent: "call_2")) == nil)
}
