import Core
import Foundation
import TestSupport
import Testing

@testable import Agents
@testable import Daemon
@testable import DaemonTestKit

// What was typed into an agent that stopped before it began a conversation with it.

/// A chat with a stand-in for Codex, which begins a conversation only when a test does it for it.
private struct ToldChat {
    let w: (d: Daemon, c: RPCClient, root: URL), id: String
    private let sessions = tmp()

    init(_ script: String) async throws {
        let codex = AgentManifest(
            id: Session.codexAgent, name: "Codex", command: "/bin/sh", args: ["-c", "echo up; \(script)"],
            quietSeconds: 600, resumeArgs: ["resume", "--last"], resumeIdFlag: "resume")
        w = try daemon(agents: [codex])
        w.d.agentUsage.conversations.homes.withLock { [sessions] in $0 = (tmp(), sessions) }
        id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: codex.id)).id
    }

    /// Sends `text`, which is typed at once: the agent counts as started.
    func say(_ text: String) async throws {
        try #require(w.d.sessions.existing(id)).state.withLock { $0.startedUp = true }
        _ = try await w.c.call(SessionSend(id: id, text: text, enter: true))
    }

    /// The agent has begun a conversation with `text`, which has the id this returns.
    func begin(_ text: String) throws -> String {
        let thread = UUID().uuidString.lowercased()
        let lines = [
            #"{"type":"session_meta","payload":{"id":"\#(thread)","cwd":"\#(w.root.path)"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"text":"\#(text)"}]}}"#
        ]
        try lines.joined(separator: "\n").appending("\n").write(
            to: sessions.appendingPathComponent("rollout-2099-12-01T10-00-00-\(thread).jsonl"), atomically: true,
            encoding: .utf8)
        return thread
    }

    /// What the agent does with what was typed.
    func goOn(_ then: String) async throws {
        let live = try #require(w.d.sessions.existing(id))
        switch then {
        case "done", "stopped":
            _ = try await w.c.call(SessionHook(id: id, event: "working"))
            if then == "done" { _ = try await w.c.call(SessionHook(id: id, event: "done")) }
            if then == "stopped" { _ = try await w.c.call(SessionStop(id: id)) }
        case "came up", "quiet", "quiet, its screen up":
            #expect(try await waitFor(20) { live.snapshot.status == .working })   // a guess: its terminal printed words
            if then == "came up" { _ = try await w.c.call(SessionReport(id: id, state: "idle")) }
            live.state.withLock {
                $0.kept.pasteMode = then == "quiet, its screen up"
                if then != "came up" { $0.detector.tick(at: .distantFuture) }
                _ = $0.sync()
            }
            #expect(live.snapshot.status == .done)
        default: break
        }
    }

    /// What the chat shows as said and in no conversation.
    func waiting() async throws -> [String] { try await w.c.call(SessionConversation(id: id))?.waiting ?? [] }
}

/// A message goes in again when the chat wakes, if its agent was paused before it began a conversation with it. Until
/// then the chat shows it. It doesn't when it is in a conversation, which the chat goes on with, however short the
/// message, or when its turn ended or was stopped. An agent that only came up ended none: it says that it is idle for
/// the first time, or its terminal goes quiet before its screen is up. A command by itself isn't typed again either: it
/// began nothing, or ended the agent.
/// The same whether the woken agent still starts, so that the words wait, or is `ready`, so that they are typed.
@Test(
    arguments: [
        ("Look at the queue", "", true), ("Look at the queue", "begun", false), ("Look at the queue", "done", false),
        ("Look at the queue", "stopped", false), ("Look at the queue", "came up", true),
        ("Look at the queue", "quiet", true), ("Look at the queue", "quiet, its screen up", false), ("Go on", "", true),
        ("Go on", "begun", false), ("/review 12", "", true), ("/clear", "", false), ("!make", "", false)
    ], [false, true])
func whatBeganNoConversationIsTypedAgain(of said: (text: String, then: String, again: Bool), ready: Bool) async throws {
    let (text, then, again) = said
    let chat = try await ToldChat("exec cat"), d = chat.w.d
    defer { d.stop() }
    try await chat.say(text)
    let thread = then == "begun" ? try chat.begin(text) : nil
    try await chat.goOn(then)
    d.sessions.pauseOne(chat.id)
    #expect(try await chat.waiting() == (again ? [text] : []))
    let woken = try d.sessions.wake(chat.id)
    #expect(woken.state.withLock { $0.owed.map(\.text) } == (again ? [text] : []))
    #expect(try await chat.waiting() == (again ? [text] : []))
    #expect(try Conversations.named(woken.snapshot) == thread && d.store.owed(chat.id).isEmpty)
    if ready { woken.state.withLock { $0.startedUp = true } }
    try woken.submit(Session.goOnText, enter: true)   // Continue, for a chat with nothing else to go on with
    // Limit: on a slow Mac the message went in by itself before "Continue", which then follows it.
    let owed = woken.state.withLock { $0.owed.map(\.text) }
    #expect(owed == [again ? text : Session.goOnText] || again && owed == [text, Session.goOnText])
}

/// An agent that ends with an error before it begins a conversation gets its message again from each restart, once, and
/// nothing else starts it. One that ended without an error did what it was told.
@Test(arguments: [(1, false, true), (1, true, false), (0, false, false)])
func aMessageItsAgentFailedOnGoesToTheNext(code: Int, begun: Bool, again: Bool) async throws {
    let text = "Look at the queue", chat = try await ToldChat("read line; exit \(code)"), d = chat.w.d
    defer { d.stop() }
    if begun { _ = try chat.begin(text) }
    try await chat.say(text)
    var ended = chat.id
    for _ in 0..<(again ? 2 : 1) {
        #expect(try await waitFor(20) { d.sessions.existing(ended) == nil })
        #expect(try d.store.owed(ended).map(\.text) == (code == 0 ? [] : [text]))
        ended = try await chat.w.c.call(SessionRestart(id: ended)).id
        let live = try #require(d.sessions.existing(ended))
        #expect(live.state.withLock { $0.owed.map(\.text) } == (again ? [text] : []))
    }
}

/// A restart that can't start leaves the message for the next one.
@Test func aFailedRestartKeepsTheMessage() async throws {
    let text = "Look at the queue", chat = try await ToldChat("exec cat"), d = chat.w.d
    defer { d.stop() }
    try await chat.say(text)
    _ = try #require(d.sessions.existing(chat.id)).update { $0.argv[0] = "/nope/codex" }
    await #expect(throws: (any Error).self) { _ = try await chat.w.c.call(SessionRestart(id: chat.id)) }
    #expect(try await chat.waiting() == [text])
}

/// A conversation that can't be looked at has the message: one on a host, whose agent may still run there, and one the
/// chat names that isn't found. Better a message lost than one said twice.
@Test func aConversationNotLookedAtHasTheMessage() async throws {
    _ = localSSH
    let (d, c, root) = try daemon()
    defer { d.stop() }
    let repo = try await c.call(RepoAddRemote(host: "box", path: try makeRepo()))
    let host = try #require(try await c.call(WorktreeList()).first { $0.repoId == repo.id })
    for (cwd, argv, again) in [
        (root.path, ["codex"], true), (root.path, ["codex", "resume", "gone"], false), (host.path, ["codex"], false)
    ] {
        let chat = try d.store.save(
            Session(worktreeId: "w", cwd: cwd, command: "codex", agent: Session.codexAgent, argv: argv))
        try d.store.owe([OwedInput(session: chat.id, text: "Look at the queue", typed: true)])
        #expect(try WorkReader.of(d).waiting(in: chat).isEmpty != again)
        try d.agentUsage.conversations.forgetHeard(chat)
        #expect(try d.store.owed(chat.id).isEmpty != again)
    }
}
