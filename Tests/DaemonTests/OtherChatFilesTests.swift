import AgentData
import Agents
import Core
import Foundation
import SQLite3
import Testing

@testable import Daemon

// Which file a Grok's, an Antigravity's, a Copilot's, a Crush's or an OpenCode's chat is read from.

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

/// Antigravity's own chat among the databases it has open: not a subagent's, though that was written to last.
@Test func anAntigravityReadsTheChatItHasOpen() throws {
    let folder = tmp().appendingPathComponent("antigravity-cli/conversations")
    try Paths.ensure(folder)
    func database(root: String?, age: Double) throws -> URL {
        let id = UUID().uuidString.lowercased(), url = folder.appendingPathComponent(id + ".db")
        let data = [UInt8(6 << 3 | 2), 36] + Array((root ?? id).utf8)
        let blob = data.map { String(format: "%02x", $0) }.joined()
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(url.path, &handle) == SQLITE_OK)
        let sql =
            "CREATE TABLE trajectory_metadata_blob (id TEXT, data BLOB); INSERT INTO trajectory_metadata_blob VALUES ('main', X'\(blob)');"
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: url.path)
        return url
    }
    let mine = try database(root: nil, age: 30), helper = try database(root: UUID().uuidString.lowercased(), age: 5)
    let other = try database(root: nil, age: 1)   // another Antigravity's
    let p = Process(), inputs = try [mine, helper].map { try FileHandle(forReadingFrom: $0) }
    defer { for input in inputs { try? input.close() } }
    p.executableURL = URL(fileURLWithPath: "/bin/sleep")
    p.arguments = ["60"]
    p.standardInput = inputs[0]
    p.standardError = inputs[1]
    try p.run()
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

/// Crush's chat is the last one written to in its project since it started, and never a helper's. One told to go on
/// takes an older one.
@Test func aCrushReadsTheNewestChatOfItsProject() throws {
    let root = tmp(), database = root.appendingPathComponent("crush.db")
    let projects: [String: Any] = ["projects": [["path": "/no such/p", "data_dir": root.path]]]
    try JSONSerialization.data(withJSONObject: projects).write(to: root.appendingPathComponent("projects.json"))
    var handle: OpaquePointer?
    defer { sqlite3_close(handle) }
    try #require(sqlite3_open(database.path, &handle) == SQLITE_OK)
    let now = Int(Date().timeIntervalSince1970)
    func add(_ id: String, parent: String = "NULL", at: Int) throws {
        let sql = "INSERT INTO sessions VALUES ('\(id)', \(parent), \(at))"
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }
    let table = "CREATE TABLE sessions (id TEXT, parent_session_id TEXT, updated_at INTEGER)"
    try #require(sqlite3_exec(handle, table, nil, nil, nil) == SQLITE_OK)
    let old = UUID().uuidString, mine = UUID().uuidString
    try add(old, at: now - 900)
    try add(UUID().uuidString, parent: "'\(old)'", at: now + 20)   // a helper's
    func chat(_ argv: [String]) -> String? {
        let session = Session(cwd: "/no such/p", command: "crush", agent: "crush", argv: argv)
        return Conversations.crushChat(of: session, named: Conversations.named(session), root: root)?.fragment
    }
    #expect(chat(["crush"]) == nil)   // nothing asked yet
    #expect(chat(["crush", "--continue"]) == old)
    try add(mine, at: now + 10)
    #expect(chat(["crush"]) == mine && chat(["crush", "--session", old]) == old)
}

/// Copilot's own chat by the file it holds open, and once it ended the newest of its folder.
@Test func aCopilotReadsTheChatItHolds() throws {
    let root = tmp(), state = root.appendingPathComponent("session-state")
    for (id, cwd, age) in [("mine", "/no such/p", 20.0), ("old", "/no such/p", 900), ("other", "/no such/q", 1)] {
        let file = state.appendingPathComponent(id + "/events.jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        try Data(#"{"type":"session.start","data":{"context":{"cwd":"\#(cwd)"}}}"#.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: file.path)
    }
    try Paths.ensure(state.appendingPathComponent("new"))
    var session = Session(cwd: "/no such/p", command: "copilot", agent: "copilot", argv: ["copilot"])
    session.createdAt = Date() - 60
    func read(_ held: [String]?) -> String? {
        let held = held.map { $0.map { state.appendingPathComponent($0 + "/inuse.7.hold") } }
        return Conversations.copilotFile(of: session, held: held, root: root)?.deletingLastPathComponent()
            .lastPathComponent
    }
    #expect(read(["old"]) == "old" && read(nil) == "mine")
    #expect(read(["new"]) == nil && read([]) == nil)   // nothing asked yet
    session.argv = ["copilot", "--resume", "old"]
    #expect(read(nil) == "old")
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

/// Droid and Qwen Code name their chat's file with each hook. Before the first, it is the newest of the chat's folder.
@Test(arguments: [("droid", ""), ("qwen", "chats/")])
func theNewestChatOfItsFolderIsFound(agent: String, inside: String) throws {
    let root = tmp()
    for (id, cwd, age) in [("mine", "/no such/p", 20.0), ("old", "/no such/p", 900), ("other", "/no such/q", 1)] {
        let file = root.appendingPathComponent("\(cwd.suffix(1))/\(inside)\(id).jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        try Data((#"{"type":"user","cwd":"\#(cwd)"}"# + "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: file.path)
    }
    var session = Session(cwd: "/no such/p", command: agent, agent: agent, argv: [agent])
    session.createdAt = Date() - 60
    #expect(Conversations.newestChat(of: session, root: root)?.lastPathComponent == "mine.jsonl")
    session.createdAt = Date()
    #expect(Conversations.newestChat(of: session, root: root) == nil)
    // The one its command names is its own, however long ago it was written.
    session.argv = [agent, "--resume", "old"]
    #expect(Conversations.newestChat(of: session, root: root)?.lastPathComponent == "old.jsonl")
}

/// Cursor's own chat among those it holds open, and once it ended the one it was opened again in, or else the newest of
/// its folder. A helper's has nothing beside it that says whose it is.
@Test func aCursorReadsTheChatItHasOpen() throws {
    let root = tmp()
    func chat(_ id: String) -> URL { root.appendingPathComponent("h/\(id)/store.db") }
    for (id, cwd, age) in [
        ("mine", "/no such/p", 20.0), ("old", "/no such/p", 900), ("other", "/no such/q", 1), ("helper", nil, 5)
    ] {
        try Paths.ensure(chat(id).deletingLastPathComponent())
        try Data().write(to: chat(id))
        try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: chat(id).path)
        let about = chat(id).deletingLastPathComponent().appendingPathComponent("meta.json")
        if let cwd { try Data(#"{"cwd":"\#(cwd)"}"#.utf8).write(to: about) }
    }
    func read(_ argv: [String] = [], open: [String]? = nil) -> String? {
        var session = Session(
            cwd: "/no such/p", command: "cursor-agent", agent: "cursor", argv: ["cursor-agent"] + argv)
        session.createdAt = Date() - 60
        return Conversations.cursorFile(of: session, open: open?.map(chat), root: root)?.deletingLastPathComponent()
            .lastPathComponent
    }
    #expect(read(open: ["helper", "old"]) == "old" && read(open: []) == nil)   // nothing asked yet
    #expect(read() == "mine" && read(["--resume", "old"]) == "old")
}
