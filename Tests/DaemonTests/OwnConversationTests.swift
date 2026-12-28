import AgentData
import Agents
import Core
import Foundation
import SQLite3
import TestSupport
import Testing

@testable import Daemon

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
        try run("CREATE TABLE sessions (id TEXT PRIMARY KEY, parent_session_id TEXT, updated_at INTEGER)")
    }

    private func run(_ sql: String) throws {
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        try #require(sqlite3_open(folder.appendingPathComponent(".crush/crush.db").path, &handle) == SQLITE_OK)
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// Something was said in the chat `id`, `after` seconds from now.
    func write(_ id: String, after: Int = 0) throws {
        let at = Int(Date().timeIntervalSince1970) + after
        try run("INSERT OR REPLACE INTO sessions VALUES ('\(id)', NULL, \(at))")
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

/// "The latest here" is another chat's when nothing was said in this one, which starts over. One cut short in its first
/// turn, before its conversation was noted, takes the newest since it started.
@Test(arguments: [("", "options:"), ("Uploads", "options:--session ")])
func aChatNotNotedYetWakes(title: String, starts: String) async throws {
    let project = try CrushProject(), (d, c, _) = try daemon(agents: [project.agent])
    defer { d.stop() }
    let id = try await c.call(
        SessionCreate(cwd: project.folder.path, agent: "crush", title: title.isEmpty ? nil : title)
    ).id
    let conversation = UUID().uuidString
    try project.write(conversation)
    #expect(try await waitFor(10) { project.started.count == 1 })
    d.sessions.pauseOne(id)
    _ = try d.sessions.wake(id)
    #expect(try await waitFor(10) { project.started.count == 2 })
    #expect(project.started.last == (title.isEmpty ? starts : starts + conversation))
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

/// A Codex chat that sleeps shows the conversation its command names, however many began in its folder since.
@Test func aSleepingCodexShowsItsOwnConversation() async throws {
    let (d, _, _) = try daemon(), sessions = tmp()
    defer { d.stop() }
    d.agentUsage.conversations.homes.withLock { $0 = (tmp(), sessions) }
    let ids = (0..<2).map { _ in UUID().uuidString.lowercased() }
    for (day, id) in zip(["01", "02"], ids) {
        let folder = sessions.appendingPathComponent("2026/12/" + day)
        try Paths.ensure(folder)
        try Data().write(to: folder.appendingPathComponent("rollout-2026-12-\(day)T10-00-00-\(id).jsonl"))
    }
    let session = Session(cwd: "/p", command: "codex", agent: "codex", argv: ["codex", "resume", ids[0]])
    let shown = d.agentUsage.conversations.chatFile(of: session, live: nil)
    #expect(shown?.lastPathComponent == "rollout-2026-12-01T10-00-00-\(ids[0]).jsonl")
}

/// Every agent that isn't told its conversation has an option that opens one, and starting afresh drops it again.
@Test(arguments: [
    ("codex", "codex --no-daemon resume --last", "codex --no-daemon", "resume"),
    ("omp", "omp --continue", "omp", "--resume"),
    ("antigravity", "agy --mode plan", "agy --mode plan", "--conversation"),
    ("copilot", "copilot --resume OLD", "copilot", "--resume"),
    ("cursor", "cursor-agent resume", "cursor-agent", "--resume"),
    ("qwen", "qwen --continue --model a", "qwen --model a", "--resume"),
    ("droid", "droid --resume --last", "droid", "--resume"), ("droid", "droid --resume OLD", "droid", "--resume"),
    ("opencode", "opencode -m a --continue", "opencode -m a", "--session"),
    ("kilo", "kilo --session OLD", "kilo", "--session"), ("crush", "crush", "crush", "--session")
])
func anAgentOpensTheConversationItIsGiven(agent: String, argv: String, fresh: String, flag: String) throws {
    let manifest = try #require(AgentManifest.presets.first { $0.id == agent })
    let words = argv.split(separator: " ").map(String.init), afresh = fresh.split(separator: " ").map(String.init)
    let opened = try #require(manifest.opening("ID", words))
    #expect(opened == afresh + [flag, "ID"] && manifest.resuming(opened) == opened)
    #expect(manifest.afresh(words) == afresh && manifest.afresh(opened) == afresh)
    #expect(manifest.opening("--yolo", words) == nil && Conversations.found.contains(agent))
    let session = Session(cwd: "/p", command: agent, agent: agent, argv: opened)
    #expect(Conversations.named(session) == "ID")
}
