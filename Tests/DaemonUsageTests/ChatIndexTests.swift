import AgentData
import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

// What was said in any chat, found from ⌘P.

/// Writes a Claude Code chat of messages and answers, a minute apart, and says where it lies.
@discardableResult
private func chat(
    _ root: URL, _ id: String, _ said: [(String, String)], at start: Double = 1_797_000_000, script: Bool = false,
    folder: String = "/work/app"
) throws -> URL {
    let dir = root.appendingPathComponent("projects/-work-app"), iso = ISO8601DateFormatter()
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let lines = try said.enumerated().map { at, one in
        let isUsers = one.0 == "user"
        let entry: [String: Any] = [
            "type": one.0, "uuid": "\(id)-\(at)", "sessionId": id, "cwd": folder,
            "entrypoint": script ? "sdk-cli" : "cli",
            "timestamp": iso.string(from: Date(timeIntervalSince1970: start + Double(at) * 60)),
            "message": [
                "role": one.0, "content": isUsers ? one.1 as Any : [["type": "text", "text": one.1]] as Any
            ]
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: entry), as: UTF8.self)
    }
    let file = dir.appendingPathComponent(id + ".jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
    return file
}

private func daemon(chats root: URL) throws -> Daemon {
    let d = try Daemon(root: root)
    d.agentUsage.conversations.homes.withLock {
        $0 = (root.appendingPathComponent("projects"), root.appendingPathComponent("sessions"))
    }
    d.agentUsage.conversations.otherPlaces.withLock { $0 = { [] } }
    return d
}

private func find(_ query: String, _ d: Daemon) async throws -> [ChatIndex.Found] {
    let usage = d.agentUsage
    #expect(await usage.chatIndex.catchUp(every: 0, within: nil) { usage.conversations.places() })
    return try usage.chatIndex.find(query)
}

@Test(arguments: [
    // Any case, a part of a word, any alphabet, and quotes as they are typed.
    ("LOST conn", ["…back to the front after a lost connection, so the order stays."]),
    ("потерян", ["Соединение ПОТЕРЯНО дважды"]), ("失われた", ["接続が失われた"]),
    (#"say "wait""#, [#"It should say "wait" here"#]),
    // The words as the chat shows them, without their marks.
    ("free the slot", ["Free the slot too"]),
    // Fewer than three letters would be in every chat, and what a query's own words mean elsewhere means nothing here.
    ("so", []), ("lost OR slot", []), ("never said", [])
])
func wordsSaidInAChatAreFound(query: String, lines: [String]) async throws {
    let root = tmp(), d = try daemon(chats: root)
    try chat(
        root, "c1",
        [
            ("user", "Соединение ПОТЕРЯНО дважды\nпочему?"),
            (
                "assistant",
                "# Why\nA file that failed on its way there goes back to the front after a lost connection, so the order stays."
            ),
            ("user", "接続が失われた"), ("assistant", #"**Free** the `slot` too"# + "\n" + #"It should say "wait" here"#)
        ])
    #expect(try await find(query, d).map(\.line) == lines)
}

/// One row for each chat, by its newest words: whose they are, and the chat with the newest first.
@Test func aChatIsFoundByItsNewestWords() async throws {
    let root = tmp(), d = try daemon(chats: root)
    try chat(root, "old", [("user", "The queue stands still"), ("assistant", "The queue runs again")])
    try chat(root, "new", [("assistant", "One queue"), ("user", "Two queues")], at: 1_797_900_000)
    let found = try await find("queue", d)
    #expect(found.map(\.id) == ["new", "old"])
    #expect(found.map(\.line) == ["Two queues", "The queue runs again"] && found.map(\.isUsers) == [true, false])
    #expect(found.map(\.at.timeIntervalSince1970) == [1_797_900_060, 1_797_000_060])
    #expect(found.last?.title == "The queue stands still" && found.last?.folder == "/work/app")
}

/// A chat that goes on is read again, one its agent deleted is forgotten, and a script's isn't anyone's chat.
@Test func whatIsFoundFollowsTheFiles() async throws {
    let root = tmp(), d = try daemon(chats: root)
    let gone = try chat(root, "gone", [("user", "a lantern")])
    try chat(root, "goes-on", [("user", "a lantern")])
    try chat(root, "script", [("user", "a lantern")], script: true)
    #expect(try await Set(find("lantern", d).map(\.id)) == ["gone", "goes-on"])
    try FileManager.default.removeItem(at: gone)
    try chat(root, "goes-on", [("user", "a candle"), ("assistant", "It burns")])
    #expect(try await find("lantern", d).isEmpty)
    #expect(try await find("candle", d).map(\.id) == ["goes-on"])
    #expect(try await find("burns", d).map(\.id) == ["goes-on"])
}

/// A chat at work may have hundreds of megabytes: what was read of it isn't read again. One that can't be read keeps no
/// other from being found.
@Test func aChatThatGoesOnIsReadFromWhereItStood() async throws {
    let root = tmp(), d = try daemon(chats: root)
    let file = try chat(root, "long", [("user", "a lantern"), ("assistant", "It hangs in the shed, by the door")])
    #expect(try await find("lantern", d).map(\.id) == ["long"])
    var text = try String(contentsOf: file, encoding: .utf8)
    text.replace("lantern", with: "candles")   // as long as it was: only a reading from the start would see it
    try chat(root, "next", [("user", "And the ladder?")])
    text += try String(contentsOf: root.appendingPathComponent("projects/-work-app/next.jsonl"), encoding: .utf8)
    try text.write(to: file, atomically: false, encoding: .utf8)
    let shut = try chat(root, "shut", [("user", "a ladder")])
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: shut.path)
    #expect(try await Set(find("ladder", d).map(\.id)) == ["long", "next"])
    let found = try await find("lantern", d)
    #expect(found.map(\.id) == ["long"] && found.first?.line == "a lantern")
    try FileManager.default.removeItem(at: file)   // both runs of its words go with it
    #expect(try await find("lantern", d).isEmpty)
    #expect(try await find("ladder", d).map(\.id) == ["next"])
}

/// A task's chat is found by the task and the user's words, not by what Kelp told its agent.
@Test func whatKelpToldAnAgentIsntFound() async throws {
    let root = tmp(), d = try daemon(chats: root)
    let brief = TaskBrief(title: "Hang the lantern", words: "By the shed door", wrote: "before it gets dark")
    try chat(root, "task", [("user", brief.message(telling: "Tick off each step with kelp task done"))])
    #expect(try await find("shed door", d).map(\.id) == ["task"])
    #expect(try await find("before it gets", d).map(\.id) == ["task"])
    #expect(try await find("Tick off", d).isEmpty)
}

/// The copy of what was said is the user's alone, and made again when it's gone.
@Test func theIndexIsTheUsersAlone() async throws {
    let root = tmp()
    try chat(root, "c1", [("user", "a lantern")])
    #expect(try await find("lantern", daemon(chats: root)).count == 1)
    for name in try FileManager.default.contentsOfDirectory(atPath: root.path) where name.hasPrefix("chats-") {
        let file = root.appendingPathComponent(name)
        let rights = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(rights.map { $0 & 0o077 } == 0, "\(name)")
        try FileManager.default.removeItem(at: file)
    }
    #expect(try await find("lantern", daemon(chats: root)).count == 1)
}

/// ↩ on a chat without a row gives it one that can be read, with its agent not started; the next time it is that row.
/// What is written there starts the agent, in that conversation.
@Test func aFoundChatOpensToBeRead() async throws {
    let (d, c, root) = try daemon()
    defer { d.stop() }
    d.agentUsage.conversations.homes.withLock {
        $0 = (root.appendingPathComponent("projects"), root.appendingPathComponent("sessions"))
    }
    d.agentUsage.conversations.otherPlaces.withLock { $0 = { [] } }
    let id = UUID().uuidString.lowercased(), folder = root.path
    var agent = AgentManifest(
        id: "claude", name: "Claude Code", command: "/bin/bash", args: ["-c", #"echo "began $*"; cat"#, "agent"],
        resumeArgs: [])
    agent.resumeIdFlag = "--resume"
    let agents = Paths.agents(in: root)
    try FileManager.default.createDirectory(at: agents, withIntermediateDirectories: true)
    try JSONEncoder().encode(agent).write(to: agents.appendingPathComponent("claude.json"))
    // Claude Code names a folder's chats after its real path.
    let file = try chat(root, id, [("user", "Where is the lantern?"), ("assistant", "In the shed")], folder: folder)
    let own = ClaudeHistory.folder(cwd: folder, root: root.appendingPathComponent("projects"))
    try FileManager.default.moveItem(at: file.deletingLastPathComponent(), to: own)

    let answer = try await c.call(ChatFind(query: "lantern", whole: true))
    let found = try #require(answer.chats.first)
    #expect(!answer.isReading && answer.chats.count == 1)
    #expect(found.id == id && found.session == nil && found.isUsers)
    let opened = try await c.call(ChatOpen(agent: found.agent, id: found.id))
    #expect(opened.status == .paused && opened.pid == 0 && opened.cwd == folder)
    #expect(opened.title == "Where is the lantern?" && !opened.titleManual)
    #expect(opened.argv.firstIndex(of: "--resume").map { opened.argv[$0 + 1] } == id)
    #expect(!opened.argv.contains("--session-id"))
    let read = try await c.call(SessionConversation(id: opened.id))
    #expect(read?.turns.last?.text == "In the shed")
    #expect(try await c.call(ChatFind(query: "lantern")).chats.first?.session == opened.id)
    #expect(try await c.call(ChatOpen(agent: found.agent, id: found.id)).id == opened.id)
    #expect(try await c.call(SessionList()).filter { $0.agent == Session.claudeAgent }.map(\.pid) == [0])

    _ = try await c.call(SessionSend(id: opened.id, text: "And the candle?", enter: true))
    let screen = { try await c.call(SessionRead(id: opened.id)) }
    #expect(try await waitFor(15) { try await screen().contains("And the candle?") })
    #expect(try await screen().contains("began --resume \(id)"))
    #expect(try await c.call(SessionList()).filter { $0.agent == Session.claudeAgent }.map { $0.pid > 0 } == [true])
}

/// Where each agent keeps its chats, and the folder one was in. A subagent's lies among them or deeper, and is nobody's.
@Test(arguments: [
    ("grok", ".grok/sessions/%2Fwork%2Fapp/g1/updates.jsonl", "{}", "g1"),
    ("pi", ".pi/agent/sessions/--work-app--/2026_p1.jsonl", #"{"type":"session","cwd":"/work/app"}"#, "2026_p1.jsonl"),
    ("omp", ".omp/agent/sessions/-work-app/2026_o1.jsonl", #"{"type":"session","cwd":"/work/app"}"#, "2026_o1.jsonl"),
    ("qwen", ".qwen/projects/-work-app/chats/q1.jsonl", #"{"cwd":"/work/app"}"#, "q1"),
    ("qwen", ".qwen/projects/-work-app/chats/archive/q2.jsonl", #"{"cwd":"/work/app"}"#, "q2"),
    ("droid", ".factory/sessions/-work-app/d1.jsonl", #"{"type":"session_start","cwd":"/work/app"}"#, "d1"),
    (
        "copilot", ".copilot/session-state/c1/events.jsonl",
        #"{"type":"session.start","data":{"context":{"cwd":"/work/app"}}}"#, "c1"
    ),
    (
        "muse", ".local/share/muse/sessions/2026/12/31/m1/session.jsonl",
        #"{"payload_type":"runtime.session.metadata","payload":{"record":{"workspace_root":"/work/app"}}}"#, "m1"
    ),
    ("fx", ".fx/sessions/v2/f1/log.jsonl", #"{"v":1,"kind":"session_created","workspace":"/work/app"}"#, "f1"),
    ("omp", ".omp/agent/sessions/-work-app/2026_o1/its.jsonl", #"{"type":"session","cwd":"/work/app"}"#, nil),
    ("fx", ".fx/sessions/v2/f2/log.jsonl", #"{"v":1,"kind":"session_created","workspace":"/w","parent":"f1"}"#, nil)
])
func eachAgentsChatsAreListed(agent: String, path: String, first: String, id: String?) throws {
    let home = tmp(), file = home.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data((first + "\n").utf8).write(to: file)
    let found = Conversations.placesInFiles(env: [:], home: home.path).filter { $0.facts() != nil }
    #expect(
        found.map(\.agent) == (id == nil ? [] : [agent])
            && found.first?.facts()?.folder == (id == nil ? nil : "/work/app"))
    #expect(id == nil || found.first?.id.hasSuffix(id ?? "-") == true)
}
