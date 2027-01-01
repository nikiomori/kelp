import AgentData
import Agents
import Core
import Foundation
import SQLite3
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A project with a stand-in for Crush, which keeps its chats in a database there and says nothing of which it shows.
private struct CrushProject {
    let folder = tmp(), agent: AgentManifest
    private let starts: URL
    /// The options of each start so far.
    var started: [String] {
        FileManager.default.contents(atPath: starts.path)
            .map { String(decoding: $0, as: UTF8.self).split(separator: "\n").map(String.init) } ?? []
    }

    init() throws {
        starts = folder.appendingPathComponent("starts")
        let program = folder.appendingPathComponent("crush")
        try "#!/bin/sh\necho \"options:$*\" >> '\(starts.path)'\necho ready\nexec cat\n"
            .write(to: program, atomically: true, encoding: .utf8)
        chmod(program.path, 0o755)
        agent = AgentManifest(
            id: "crush", name: "Crush", command: program.path, resumeArgs: ["--continue"], resumeIdFlag: "--session")
        try Paths.ensure(folder.appendingPathComponent(".crush"))
        try run("CREATE TABLE sessions (id TEXT PRIMARY KEY, parent_session_id TEXT, created_at INT, updated_at INT)")
    }

    private func run(_ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(folder.appendingPathComponent(".crush/crush.db").path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// Something was said in the chat `id`, `after` seconds from now, and it was `begun` then, or that long from now.
    func write(_ id: String, after: Int = 0, begun: Int? = nil) throws {
        let now = Int(Date().timeIntervalSince1970)
        try run("INSERT OR REPLACE INTO sessions VALUES ('\(id)', NULL, \(now + (begun ?? after)), \(now + after))")
    }

    /// A chat that sleeps, started that many seconds from now.
    func chat(_ argv: [String] = [], title: String = "Uploads", started: Double = 0) -> Session {
        var chat = Session(cwd: folder.path, command: "crush", agent: "crush", argv: ["crush"] + argv)
        (chat.title, chat.createdAt) = (title, Date() + started)
        return chat
    }
}

/// Two chats of an agent in one folder each wake in their own conversation, not in the one last written to.
@Test func eachChatWakesInItsOwnConversation() async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let one = UUID().uuidString, two = UUID().uuidString
    var chats: [String] = []
    for (conversation, after) in [(one, 0), (two, 5)] {
        let id = try await c.call(SessionCreate(cwd: project.folder.path, agent: "crush")).id
        #expect(try await waitFor(10) { project.started.count == chats.count + 1 })
        _ = try await c.call(SessionHook(id: id, event: "working"))
        try project.write(conversation, after: after)
        _ = try await c.call(SessionHook(id: id, event: "done"))
        #expect(
            try await waitFor(10) {
                d.sessions.existing(id)?.snapshot.argv.suffix(2) == ["--session", conversation]
            })
        chats.append(id)
    }
    for (id, conversation) in zip(chats, [one, two]) {
        d.sessions.pauseOne(id)
        let paused = try #require(try d.store.session(id))
        #expect(d.agentUsage.conversations.chatFile(of: paused, live: nil)?.fragment == conversation)   // what it shows
        let count = project.started.count
        _ = try d.sessions.wake(id)
        #expect(try await waitFor(10) { project.started.count > count })
        #expect(project.started.last == "options:--session \(conversation)")
    }
}

/// The options and title of a chat that names no conversation, the chats beside it, and the conversation it takes.
private let unnamed: [(argv: [String], title: String, others: [String], own: String?)] = [
    ([], "Uploads", [], "mine"), ([], "", [], nil), ([], "Uploads", ["itself"], "mine"),
    ([], "Uploads", ["mine"], "next"), ([], "Uploads", ["mine", "next"], nil),
    (["-c", "/p"], "Uploads", ["mine", "next"], nil),   // Crush's option for the folder
    (["--continue"], "Uploads", [], "mine"), (["--continue"], "", [], nil),
    (["--continue"], "Uploads", ["mine", "next"], "old"), (["-C"], "Uploads", ["mine", "next"], "old"),
    (["restarted", "--continue"], "Uploads", [], "next"),
    (["restarted", "--continue"], "Uploads", ["beside"], "old"),
    (["restarted", "--continue"], "Uploads", ["blank beside"], "next"),
    (["restarted", "--continue"], "Uploads", ["restarted beside"], "next")
]

/// A chat that names no conversation takes the first begun since it started that no other chat names, and none when
/// nothing was said in it. One told to go on with the latest may have gone on with an older one, as one does that an
/// older Kelp restarted. What a chat beside it takes by the rule stays that one's.
@Test(arguments: unnamed)
func aChatTakesItsOwnConversation(argv: [String], title: String, others: [String], own: String?) throws {
    let project = try CrushProject(), (d, _, _) = try daemon()
    defer { d.stop() }
    var ids: [String: String] = [:]
    for (name, begun, written) in [("old", -900, -10), ("mine", -100, -40), ("next", -20, -1)] {
        ids[name] = UUID().uuidString
        try project.write(ids[name] ?? "", after: written, begun: begun)
    }
    var chat = project.chat(argv.filter { $0 != "restarted" }, title: title, started: -200)
    chat.was = argv.first == "restarted" ? ["before"] : nil
    for other in others {
        // One that names its own, this one a moment later, or one beside it that names none.
        var record = project.chat(title: other == "blank beside" ? "" : "Tests", started: -60)
        if let id = ids[other == "itself" ? "mine" : other] { record.argv += ["--session", id] }
        if other == "itself" { record.id = chat.id }
        if other == "restarted beside" { record.was = ["before"] }
        try d.store.save(record)
    }
    let conversations = d.agentUsage.conversations
    #expect(conversations.chatFile(of: chat, live: nil)?.fragment == own.flatMap { ids[$0] })
    #expect(conversations.conversationFile(of: chat, live: nil) == nil, "a database has no lines a work map can read")
}

/// "The latest here" is another chat's when nothing was said in this one, or when that one names it: this one shows
/// none and starts over, also when an older Kelp had it go on with the latest. One cut short in its first turn, before
/// its conversation was noted, wakes in the first begun since.
@Test(arguments: [
    ("", false, false), ("", false, true), ("Uploads", false, false), ("Uploads", false, true),
    ("Uploads", true, false), ("Uploads", true, true)
])
func aChatNotNotedYetWakes(title: String, isOthers: Bool, wentOn: Bool) async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let id = try await c.call(
        SessionCreate(cwd: project.folder.path, agent: "crush", title: title.isEmpty ? nil : title)
    ).id
    let conversation = UUID().uuidString, own = title.isEmpty || isOthers ? nil : conversation
    try project.write(conversation)
    if isOthers { try d.store.save(project.chat(["--session", conversation])) }
    #expect(try await waitFor(10) { project.started.count == 1 })
    d.sessions.pauseOne(id)
    if wentOn { try d.sessions.edit(id) { $0.argv.append("--continue") } }
    let paused = try #require(try d.store.session(id))
    #expect(d.agentUsage.conversations.chatFile(of: paused, live: nil)?.fragment == own)
    _ = try d.sessions.wake(id)
    #expect(try await waitFor(10) { project.started.count == 2 })
    #expect(project.started.last == "options:" + (own.map { "--session " + $0 } ?? ""))
}

/// The newest conversation of its folder is another chat's as long as nothing was said in this one. From its first
/// message on, also one too short to name it by, it is its own.
@Test func aNewChatShowsNoOthersConversation() async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let id = try await c.call(SessionCreate(cwd: project.folder.path, agent: "crush")).id
    let conversation = UUID().uuidString, live = try #require(d.sessions.existing(id))
    try project.write(conversation)
    let shown = { d.agentUsage.conversations.chatFile(of: live.snapshot, live: live)?.fragment }
    #expect(shown() == nil)
    _ = try await c.call(SessionSend(id: id, text: "hi"))
    #expect(try await waitFor(10) { shown() == conversation })
}

/// One that was started to go on with the latest shows that, whichever chat's it is.
@Test func aChatThatGoesOnShowsTheLatest() async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let conversation = UUID().uuidString
    try project.write(conversation, begun: -900)
    try d.store.save(project.chat(["--session", conversation]))
    var create = SessionCreate(cwd: project.folder.path, agent: "crush")
    create.args = ["--continue"]
    let live = try #require(d.sessions.existing(try await c.call(create).id))
    #expect(live.snapshot.argv.last == "--continue")
    #expect(d.agentUsage.conversations.chatFile(of: live.snapshot, live: live)?.fragment == conversation)
}

/// What was said earlier in its terminal isn't a typed agent's: its conversation begins after it was typed.
@Test func aTypedAgentShowsNoConversationFromBefore() async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let id = try await c.call(SessionCreate(cwd: project.folder.path, agent: "crush")).id
    let live = try #require(d.sessions.existing(id)), own = UUID().uuidString
    try project.write(UUID().uuidString, after: -600)
    _ = live.change {
        $0.createdAt = Date() - 900
        $0.typed = TypedAgent(pid: $0.pid, argv: ["zsh"], cwd: "/")
    }
    _ = try await c.call(SessionSend(id: id, text: "Fix the uploads"))
    let shown = { d.agentUsage.conversations.chatFile(of: live.snapshot, live: live)?.fragment }
    #expect(try await waitFor(10) { !live.snapshot.title.isEmpty } && shown() == nil)
    try project.write(own)
    #expect(shown() == own)
}

/// The conversation last written to may be another Crush's while that is at work in the folder.
@Test func aConversationIsNotNotedWhileAnotherIsWritten() async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let mine = try await c.call(SessionCreate(cwd: project.folder.path, agent: "crush")).id
    let other = try await c.call(SessionCreate(cwd: project.folder.path, agent: "crush")).id
    for id in [mine, other] { _ = try await c.call(SessionHook(id: id, event: "working")) }
    try project.write(UUID().uuidString)
    _ = try await c.call(SessionHook(id: mine, event: "done"))
    let live = try #require(d.sessions.existing(mine))
    #expect(try await waitFor(10) { live.turnStarted == nil })
    await live.turnWorkDone()
    #expect(!live.snapshot.argv.contains("--session"))
}

/// A Codex chat that sleeps shows the conversation its command names, whichever began in its folder since. One that
/// names none shows the first that no other chat names, on whichever day it was begun, and what reads its work finds
/// the same.
@Test func aSleepingCodexShowsItsOwnConversation() async throws {
    let (d, _, _) = try daemon(), sessions = tmp()
    defer { d.stop() }
    d.agentUsage.conversations.homes.withLock { $0 = (tmp(), sessions) }
    let ids = (0..<3).map { _ in UUID().uuidString.lowercased() }
    for (day, id) in zip(["01", "05", "06"], ids) {
        let folder = sessions.appendingPathComponent("2026/12/" + day)
        try Paths.ensure(folder)
        try Data(#"{"type":"session_meta","payload":{"id":"\#(id)","cwd":"/no such/p"}}"#.utf8)
            .write(to: folder.appendingPathComponent("rollout-2026-12-\(day)T10-00-00-\(id).jsonl"))
    }
    func codex(_ argv: [String], title: String = "Uploads") throws -> Session {
        var session = Session(cwd: "/no such/p", command: "codex", agent: "codex", title: title, argv: ["codex"] + argv)
        // Codex names a conversation by the second it began in.
        let calendar = Calendar(identifier: .gregorian)
        let began = DateComponents(calendar: calendar, year: 2026, month: 12, day: 5, hour: 10).date
        session.createdAt = try #require(began) + 0.5
        return session
    }
    func shown(_ argv: [String] = [], title: String = "Uploads") throws -> String? {
        let chat = try codex(argv, title: title), conversations = d.agentUsage.conversations
        let file = conversations.chatFile(of: chat, live: nil)
        #expect(conversations.conversationFile(of: chat, live: nil) == file)
        return file.map { String($0.deletingPathExtension().lastPathComponent.suffix(36)) }
    }
    #expect(try shown(["resume", ids[2]]) == ids[2] && shown(title: "") == nil)
    #expect(try shown() == ids[1])
    try d.store.save(codex(["resume", ids[1]]))
    #expect(try shown() == ids[2])
    try d.store.save(codex(["resume", ids[2]]))
    #expect(try shown() == nil)
    #expect(try shown(["resume", "--last"]) == ids[0])
}

/// A running Codex that holds no file open answered last in its own conversation, not in a newer one of another chat.
@Test func aCodexAnsweredLastInItsOwnConversation() async throws {
    let codex = AgentManifest(id: "codex", name: "Codex", command: "/bin/bash", args: ["-c", "echo up; cat"])
    let (d, c, _) = try daemon(agents: [codex]), sessions = tmp(), cwd = tmp().path
    defer { d.stop() }
    d.agentUsage.conversations.homes.withLock { $0 = (tmp(), sessions) }
    let id = try await c.call(SessionCreate(cwd: cwd, agent: "codex", title: "Uploads")).id
    for (time, reply) in [("2099-12-01T10-00-00", "Mine."), ("2099-12-01T11-00-00", "Another's.")] {
        let meta = #"{"type":"session_meta","payload":{"id":"\#(UUID().uuidString)","cwd":"\#(cwd)"}}"#
        let done = #"{"type":"event_msg","payload":{"type":"task_complete","last_agent_message":"\#(reply)"}}"#
        try Data((meta + "\n" + done + "\n").utf8)
            .write(to: sessions.appendingPathComponent("rollout-\(time)-\(UUID().uuidString).jsonl"))
    }
    #expect(try await c.call(SessionLastReply(id: id)) == "Mine.")
}

/// Every agent that isn't told its conversation has an option that opens one, and starting afresh drops it again, as it
/// drops "the latest here", in whichever form a person typed that.
@Test(arguments: [
    ("codex", "codex --no-daemon resume --last", "codex --no-daemon", "resume", true),
    ("codex", "codex -c a=b resume", "codex -c a=b", "resume", false),   // asks which
    ("omp", "omp --continue", "omp", "--resume", true), ("omp", "omp -c", "omp", "--resume", true),
    ("antigravity", "agy --mode plan", "agy --mode plan", "--conversation", false),
    ("copilot", "copilot --resume OLD", "copilot", "--resume", false),
    ("cursor", "cursor-agent resume", "cursor-agent", "--resume", true),
    ("qwen", "qwen --continue --model a", "qwen --model a", "--resume", true),
    ("droid", "droid --resume --last", "droid", "--resume", true),
    ("droid", "droid --resume OLD", "droid", "--resume", false),
    ("opencode", "opencode -m a --continue", "opencode -m a", "--session", true),
    ("opencode", "opencode -c", "opencode", "--session", true),
    ("kilo", "kilo --session OLD", "kilo", "--session", false), ("crush", "crush", "crush", "--session", false),
    ("crush", "crush -C", "crush", "--session", true), ("crush", "crush -c /p", "crush -c /p", "--session", false),
    ("muse", "muse --model a resume --last", "muse --model a", "resume", true),
    ("muse", "muse resume OLD", "muse", "resume", false),
    ("fx", "fx --ask --continue", "fx --ask", "--resume", true), ("fx", "fx -c", "fx", "--resume", true),
    ("fx", "fx --resume OLD --model a", "fx --model a", "--resume", false),
    ("hermes", "hermes --continue", "hermes", "--resume", true),
    ("hermes", "hermes -c Uploads --yolo", "hermes --yolo", "--resume", true)
])
func anAgentOpensTheConversationItIsGiven(
    agent: String, argv: String, fresh: String, flag: String, goesOn: Bool
) throws {
    let manifest = try #require(AgentManifest.presets.first { $0.id == agent })
    let words = argv.split(separator: " ").map(String.init), afresh = fresh.split(separator: " ").map(String.init)
    let opened = try #require(manifest.opening("ID", words))
    #expect(opened == afresh + [flag, "ID"] && manifest.resuming(opened) == opened)
    #expect(manifest.afresh(words) == afresh && manifest.afresh(opened) == afresh && manifest.goesOn(words) == goesOn)
    #expect(!manifest.goesOn([agent, "--"] + manifest.resumeArgs), "what follows is the first message")
    #expect(manifest.opening("--yolo", words) == nil && Conversations.found.contains(agent))
    let session = Session(cwd: "/p", command: agent, agent: agent, argv: opened)
    #expect(Conversations.named(session) == "ID")
}

/// Hermes goes on with the model that a conversation has now, and refuses to start with one it didn't begin with.
@Test func hermesOpensAConversationWithItsOwnModel() throws {
    let hermes = try #require(AgentManifest.presets.first { $0.id == "hermes" })
    let opened = hermes.opening("ID", hermes.argv(model: "a") + ["--yolo"])
    #expect(opened == ["hermes", "--yolo", "--resume", "ID"])
}
