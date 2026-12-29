import AgentData
import Agents
import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon

// What a chat shows, and wakes in, once its agent went on in another conversation (/new, /clear).

/// A folder with a stand-in for an agent, which writes down the options of each start and each line it gets, and the
/// conversations the agent keeps, as it keeps them.
private struct Chats {
    let folder = tmp(), agent: AgentManifest
    private let root: URL
    var notes: [String] {
        let notes = FileManager.default.contents(atPath: folder.appendingPathComponent("notes").path)
        return notes.map { String(decoding: $0, as: UTF8.self).split(separator: "\n").map(String.init) } ?? []
    }
    var started: [String] { notes.filter { $0.hasPrefix("options:") } }

    init(_ id: String) throws {
        let preset = try #require(AgentManifest.presets.first { $0.id == id }), program = folder.path + "/" + id
        let script = """
            #!/bin/sh
            echo "options: $*" >> '\(folder.path)/notes'
            echo ready
            while read -r line; do echo "$line" >> '\(folder.path)/notes'; done
            """
        try script.write(toFile: program, atomically: true, encoding: .utf8)
        chmod(program, 0o755)
        agent = AgentManifest(
            id: id, name: preset.name, command: program, resumeArgs: preset.resumeArgs,
            sessionIdFlag: preset.sessionIdFlag, resumeIdFlag: preset.resumeIdFlag)
        root = try #require(UsageFormat(rawValue: id)?.defaultRoot)
    }

    func file(_ conversation: String) -> URL {
        let own = root.appendingPathComponent(folder.lastPathComponent)
        return switch agent.id {
        case "grok": own.appendingPathComponent(conversation + "/updates.jsonl")
        case "qwen": own.appendingPathComponent("chats/\(conversation).jsonl")
        default: own.appendingPathComponent("2026-12-29T10-00-00-000Z_\(conversation).jsonl")
        }
    }

    /// `words` are all that the user said in `conversation`. Each got an answer.
    func write(_ words: [String], in conversation: String) throws {
        let file = file(conversation)
        let lines = words.flatMap { [($0, true), ("Yes.", false)] }.map { text, isUsers in
            switch agent.id {
            case "grok":
                #"{"method":"session/update","params":{"update":{"sessionUpdate":"\#(isUsers ? "user" : "agent")"#
                    + #"_message_chunk","content":{"type":"text","text":"\#(text)"}}}}"#
            case "qwen":
                #"{"type":"\#(isUsers ? "user" : "assistant")","timestamp":"2026-12-29T10:00:00.000Z","#
                    + #""cwd":"\#(folder.path)","message":{"parts":[{"text":"\#(text)"}]}}"#
            default:
                #"{"type":"message","message":{"role":"\#(isUsers ? "user" : "assistant")","#
                    + #""content":[{"type":"text","text":"\#(text)"}]}}"#
            }
        }
        try Paths.ensure(file.deletingLastPathComponent())
        try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: file)
    }

    /// Grok's note of the conversations a process has open.
    func note(_ open: [String], of pid: Int32) throws {
        for one in open { try Paths.ensure(file(one).deletingLastPathComponent()) }
        let list = open.map { ["session_id": $0, "pid": Int(pid)] as [String: Any] }
        try JSONSerialization.data(withJSONObject: list)
            .write(to: root.deletingLastPathComponent().appendingPathComponent("active_sessions.json"))
    }
}

/// The old conversation is the chat's until something is said in the new one. From then on the page, the phone and
/// the next wake have the new one. pi's extension names its file as a turn begins, Grok notes what it has open, and
/// Qwen Code's hooks name the new one at once.
@Test(arguments: ["pi", "omp", "grok", "qwen"])
func aChatGoesOnInTheConversationBegunWithNew(agent: String) async throws {
    let chats = try Chats(agent), (d, c, _) = try daemon(agents: [chats.agent])
    defer { d.stop() }
    let id = try await c.call(SessionCreate(cwd: chats.folder.path, agent: agent)).id
    #expect(try await waitFor(10) { chats.started.count == 1 })
    let argv = try #require(d.sessions.existing(id)).snapshot.argv, new = UUID().uuidString.lowercased()
    let old = argv.firstIndex(of: "--session-id").map { argv[$0 + 1].lowercased() } ?? UUID().uuidString.lowercased()
    var open = [old]

    func say(_ words: [String], in conversation: String) async throws {
        let live = try #require(d.sessions.existing(id)), file = chats.file(conversation).path
        if agent == "grok" { try chats.note(open, of: live.snapshot.pid) }
        if ["pi", "omp"].contains(agent) {
            _ = try await c.call(
                SessionHook(id: id, event: "saying", transcript: file, hookName: "UserPromptSubmit"))
        }
        let told = agent == "qwen" ? file : nil
        _ = try await c.call(SessionHook(id: id, event: "working", transcript: told))
        try chats.write(words, in: conversation)
        _ = try await c.call(SessionHook(id: id, event: "done", transcript: told))
        #expect(try await waitFor(10) { d.sessions.existing(id)?.snapshot.argv.last?.contains(conversation) == true })
    }
    func shows(_ words: [String]) async throws {
        let page = try #require(try await c.call(SessionConversation(id: id)))
        #expect(page.turns.filter { $0.role == .user }.map(\.text) == words)
        let live = try #require(d.sessions.existing(id))
        let phone = d.agentUsage.conversations.phoneConversation(of: live.snapshot, live: live)
        #expect(phone.turns.filter { $0.role == .user }.map(\.text) == words)
    }
    func wakes(in conversation: String) async throws {
        let count = chats.started.count
        d.sessions.pauseOne(id)
        _ = try d.sessions.wake(id)
        #expect(try await waitFor(10) { chats.started.count > count })
        #expect(chats.started.last?.contains(conversation) == true)
    }

    try await say(["One"], in: old)
    try await shows(["One"])
    open.append(new)
    if agent == "grok" { try chats.note(open, of: try #require(d.sessions.existing(id)).snapshot.pid) }
    if agent == "qwen" {
        _ = try await c.call(SessionHook(id: id, event: "idle", transcript: chats.file(new).path))
    }
    try await shows(["One"])
    try await wakes(in: old)
    try await say(["Two"], in: new)
    try await shows(["Two"])
    try await wakes(in: new)
    try await shows(["Two"])
    try await say(["Two", "Three"], in: new)
    try await shows(["Two", "Three"])
}

/// Of the conversations Grok notes as open its own is the one last written to: not another Grok's, and none that
/// nothing was said in.
@Test func aGrokReadsTheChatItIsInNow() async throws {
    let root = tmp(), sessions = root.appendingPathComponent("sessions"), (d, c, _) = try daemon()
    defer { d.stop() }
    let pid = try await c.call(SessionCreate(cwd: root.path, command: "exec cat")).pid
    let other = try await c.call(SessionCreate(cwd: root.path, command: "exec cat")).pid
    var ids: [String: String] = [:], open: [[String: Any]] = []
    for (name, pid, age) in [("before", pid, 60.0), ("now", pid, 20), ("another's", other, 0), ("empty", pid, nil)] {
        let id = UUID().uuidString.lowercased(), file = sessions.appendingPathComponent("%2Fp/\(id)/updates.jsonl")
        try Paths.ensure(file.deletingLastPathComponent())
        if let age {
            try Data("{}\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date() - age], ofItemAtPath: file.path)
        }
        ids[name] = id
        open.append(["session_id": id, "pid": Int(pid)])
    }
    var grok = Session(cwd: "/p", command: "grok", agent: "grok", argv: ["grok", "--session-id", ids["before"] ?? ""])
    grok.pid = pid
    func reads(_ noted: [[String: Any]], runs: Bool = true) throws -> String? {
        let note = root.appendingPathComponent("active_sessions.json")
        try JSONSerialization.data(withJSONObject: noted).write(to: note)
        let file = Conversations.grokFile(of: grok, runs: runs, root: sessions)
        return ids.first { $0.value == file?.deletingLastPathComponent().lastPathComponent }?.key
    }
    #expect(try reads(open) == "now")
    #expect(try reads(open, runs: false) == "before")   // asleep, it is the one it wakes in
    #expect(try reads(Array(open.suffix(2))) == "before")
}
