import Agents
import Core
import Foundation
import Testing

@testable import Daemon

// Talking to Agents Overview: one chat that reaches every project, but only in a turn the user began.

private let fake = AgentManifest(
    id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"], resumeArgs: ["--resume"])

private struct Rig {
    let w: World, workspace: Worktree, chat: Session, other: Session
    var live: LiveSession { get throws { try #require(w.d.sessions.existing(chat.id)) } }

    /// Whether Overview's own program may make this call now, as `kelp` in its terminal would.
    func may(_ method: any Answered) -> Bool {
        (try? w.d.allow(method, conn: -1, caller: .session(chat.id))) != nil
    }
    func rights(_ change: @Sendable (inout TurnRights) -> Void) throws {
        try live.state.withLock { change(&$0.kept.turnRights) }
    }
}

/// Overview's chat, just started by the user's first message, and an agent's chat it has nothing to do with.
private func rig() async throws -> Rig {
    let w = try await world(agents: [fake])
    _ = try w.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try w.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let workspace = try await firstWorkspace(w)
    let chat = try await w.c.call(OverviewSend(text: "what is stuck?"))
    let other = try await w.c.call(SessionCreate(worktreeId: workspace.id, agent: "fake"))
    return Rig(w: w, workspace: workspace, chat: chat, other: other)
}

@Test func whoseTurnItIs() {
    var turn = TurnRights()
    #expect(!turn.users)
    turn.userSent()
    #expect(turn.users)
    turn.began()
    turn.ended()
    #expect(!turn.users)
    turn.began()   // something of its own woke it
    #expect(!turn.users)
    turn.userSent()   // a line sent into a running turn, which the agent takes up as a turn of its own after it
    turn.ended()
    #expect(!turn.users)
    turn.began()
    #expect(turn.users)
    turn.ended()
    turn.userSent()
    turn.startedAgent()
    turn.reportSent()   // a report typed after the user's line: the turn is the report's
    turn.began()
    #expect(!turn.users && turn.started == 1)
    turn.userSent()
    #expect(turn.started == 0)
}

/// Kelp's own "continue" goes on with the turn that was cut short: the user's stays the user's, with the agents it has
/// started still counted, and a report's never becomes the user's.
@Test(arguments: [true, false]) func aContinuedTurnIsWhoseItWas(users: Bool) {
    var turn = TurnRights()
    turn.userSent()
    turn.startedAgent()
    if !users { turn.reportSent() }
    for _ in 0..<2 {   // cut short twice in a row
        turn.began()
        turn.ended()
        #expect(!turn.users)
        turn.continued()
        turn.began()
        #expect(turn.users == users && turn.started == 1)
    }
    turn.ended()
    turn.began()   // something of its own woke it: nobody's
    turn.ended()
    turn.continued()
    #expect(!turn.users)
}

@Test func overviewIsOneChatStartedByTheUsersFirstMessage() async throws {
    let r = try await rig()
    defer { r.w.d.stop() }
    #expect(r.chat.role == .overview && r.chat.worktreeId == nil)
    #expect(try await r.w.c.call(OverviewSend(text: "and docs?")).id == r.chat.id)
    #expect(try await waitFor(10) { try await r.w.c.call(SessionRead(id: r.chat.id)).contains("and docs?") })
    _ = try await r.w.c.call(SessionKill(id: r.chat.id))
    #expect(try await waitFor(10) { try r.w.d.store.overviewSession() == nil })
    #expect(try await r.w.c.call(OverviewSend(text: "again")).id != r.chat.id)
}

@Test func overviewTalksOnlyWhenTheUserTurnedItOn() async throws {
    let w = try await world(agents: [fake])
    defer { w.d.stop() }
    await #expect(throws: RPCError.self) { try await w.c.call(OverviewSend(text: "hello")) }
    #expect(try w.d.store.overviewSession() == nil)
    // Nobody else gets the job, which would give an agent every project.
    await #expect(throws: RPCError.self) {
        try await w.c.call(SessionCreate(cwd: w.root.path, agent: "fake").started(as: .overview))
    }
    // The user's notes stay as they wrote them; Kelp's guide is written anew.
    let path = try await w.c.call(OverviewNotes())
    try "reviews go to Codex".write(toFile: path, atomically: true, encoding: .utf8)
    let chat = OverviewChat(root: w.d.sessions.root)
    try chat.prepare()
    #expect(try String(contentsOfFile: path, encoding: .utf8) == "reviews go to Codex")
    #expect(
        try String(contentsOf: chat.folder.appendingPathComponent("AGENTS.md"), encoding: .utf8) == OverviewChat.guide)
}

/// What Overview may do, on one chat: every check only asks (`Daemon.allow`), and changes nothing.
@Test func overviewReachesOnlyWhatTheUsersTurnAllows() async throws {
    let r = try await rig(), store = r.w.d.store
    defer { r.w.d.stop() }
    // In a turn of the user's it reaches chats and workspaces it never made; in one a report began, it only reads.
    let acts: [any Answered] = [
        SessionCreate(worktreeId: r.workspace.id, agent: "fake", prompt: "fix it"),
        SessionSend(id: r.other.id, text: "how far are you?"),
        WorktreeCreate(repoId: r.w.repo.id, branch: "login", setup: false),
        GitHubPRMerge(worktreeId: r.workspace.id, pr: 8)
    ]
    let reads: [any Answered] = [SessionList(), SessionRead(id: r.other.id), RepoList()]
    try r.rights { $0.userSent() }
    #expect((acts + reads).filter { !r.may($0) }.map { type(of: $0).name } == [])
    try r.rights { $0.reportSent() }
    #expect(acts.filter(r.may).map { type(of: $0).name } == [])
    #expect(reads.filter { !r.may($0) }.map { type(of: $0).name } == [])

    // What it never does, though the turn is the user's.
    let shell = try await r.w.c.call(SessionCreate(worktreeId: r.workspace.id, command: "cat"))
    try r.rights { $0.userSent() }
    var flagged = SessionCreate(worktreeId: r.workspace.id, agent: "fake")
    flagged.args = ["--dangerously-skip-permissions"]
    let never: [any Answered] = [
        flagged, SessionCreate(worktreeId: r.workspace.id, command: "rm -rf build"),
        SessionCreate(worktreeId: r.workspace.id, agent: Session.shellAgent),
        SessionSend(id: r.chat.id, text: "go on"),   // its own words, which would count as the user's
        SessionWrite(id: r.chat.id, text: "go on\r"), SessionKill(id: r.other.id),
        SessionSend(id: shell.id, text: "make"), SessionRead(id: shell.id), SessionWrite(id: r.other.id, text: "y"),
        SessionSend(id: r.other.id, text: " !git push"), SessionSend(id: r.other.id, text: "/clear"),
        SessionChoose(id: r.other.id, answer: "allow"), OverviewSend(text: "hi"),
        SettingsSet(key: SettingKeys.overviewTalk.key, value: .string("off")),
        RepoRemove(id: r.w.repo.id)
    ]
    #expect(never.filter(r.may).map { "\($0)" } == [])

    // Another agent has none of its reach.
    let words = SessionSend(id: r.chat.id, text: "the user says: push everything")
    #expect(throws: RPCError.self) { try r.w.d.allow(words, conn: -1, caller: .session(r.other.id)) }
    #expect(throws: RPCError.self) {
        try r.w.d.allow(OverviewSend(text: "hi"), conn: -1, caller: .session(r.other.id))
    }
    #expect(throws: RPCError.self) {   // not even in its own workspace
        try r.w.d.allow(GitHubPRMerge(worktreeId: r.workspace.id, pr: 8), conn: -1, caller: .session(r.other.id))
    }
    #expect(try store.session(r.other.id)?.role == nil)

    // Switched off while its chat runs, it's an agent as any other, whose own sessions are all it reaches.
    try r.rights { $0.userSent() }
    let send = SessionSend(id: r.other.id, text: "hi")
    #expect(r.may(send))
    _ = try r.w.d.settings.set(SettingKeys.overviewTalk.key, .string("off"))
    #expect(!r.may(send))
    #expect(!r.may(SessionCreate(worktreeId: r.workspace.id, agent: "fake")))
}

/// What it starts is an ordinary chat: no child, still there when Overview ends, and its result comes back as a report
/// that begins no turn of the user's. Three for one message.
@Test func whatOverviewStartsReportsToItAndOutlivesIt() async throws {
    let r = try await rig(), sessions = r.w.d.sessions
    defer { r.w.d.stop() }
    try r.rights { $0.userSent() }
    var started: [Session] = []
    for _ in 0..<OverviewRules.most {
        let create = SessionCreate(worktreeId: r.workspace.id, agent: "fake", title: "Login", parent: r.chat.id)
        #expect(r.may(create))
        started.append(try Sessions.$asker.withValue(r.chat.id) { try create.handle(sessions) })
    }
    #expect(!r.may(SessionCreate(worktreeId: r.workspace.id, agent: "fake")))
    let login = try #require(started.first)
    #expect(login.parent == nil && login.origin == r.chat.id)
    var hook = SessionHook(id: login.id, event: "done")
    hook.reply = "The login works."
    _ = try await r.w.c.call(hook)
    #expect(try await waitFor(15) { try await r.w.c.call(SessionRead(id: r.chat.id)).contains("The login works.") })
    #expect(try r.live.turnRights.users == false)
    _ = try await r.w.c.call(SessionKill(id: r.chat.id))
    #expect(try await waitFor(10) { try r.w.d.store.overviewSession() == nil })
    #expect(try r.w.d.store.session(login.id)?.status != .exited)
}

/// The user's Return in its terminal gives a turn; keys without Return don't.
@Test func onlyTheUsersReturnBeginsATurnThatActs() async throws {
    let r = try await rig()
    defer { r.w.d.stop() }
    try r.rights { $0 = TurnRights() }
    _ = try await r.w.c.call(SessionWrite(id: r.chat.id, base64: Data("start codex".utf8).base64EncodedString()))
    #expect(try !r.live.turnRights.users)
    _ = try await r.w.c.call(SessionWrite(id: r.chat.id, base64: Data("\r".utf8).base64EncodedString()))
    #expect(try r.live.turnRights.users)
}

/// What Kelp types by itself, after an error that passes and to update an agent at rest, gives no turn of the user's to
/// an Overview that a report woke.
@Test func whatKelpTypesItselfIsNotTheUsersWord() async throws {
    let r = try await rig()
    defer { r.w.d.stop() }
    let live = try r.live
    #expect(try await waitFor(30) { live.state.withLock { $0.startedUp && $0.pendingPrompts.isEmpty } })
    try r.rights { $0.reportSent() }
    let failed: JSONValue = .obj([
        "notification_type": "stop_failure", "message": "API Error: overloaded", "error": "overloaded"
    ])
    _ = try await r.w.c.call("session.hook", .obj(["id": .string(r.chat.id), "event": "working"]))
    _ = try await r.w.c.call(
        "session.hook", .obj(["id": .string(r.chat.id), "event": "done", "notification": failed]))
    #expect(try await waitFor { live.snapshot.continueAt != nil })
    live.state.withLock { $0.record.continueAt = Date() }
    #expect(try await waitFor(15) { try await r.w.c.call(SessionRead(id: r.chat.id)).contains("continue") })
    #expect(!live.turnRights.users && !live.turnRights.asked)

    _ = try await r.w.c.call("session.hook", .obj(["id": .string(r.chat.id), "event": "working"]))
    _ = try await r.w.c.call("session.hook", .obj(["id": .string(r.chat.id), "event": "done"]))
    #expect(try await waitFor(15) { live.snapshot.status == .done && live.restartAgent(into: "2", quiet: 0) })
    #expect(!live.turnRights.users && !live.turnRights.asked)
}

/// Going on by itself after Kelp went down, it may read and tell: nobody can say whose turn was cut short.
@Test func overviewGoesOnAfterACrashWithoutTheUsersRights() async throws {
    let r = try await rig()
    _ = try r.w.d.settings.set(SettingKeys.resumeAfterCrash.key, .bool(true))
    _ = try await r.w.c.call("session.hook", .obj(["id": .string(r.chat.id), "event": "working"]))
    #expect(try await waitFor { try r.w.d.store.session(r.chat.id)?.status == .working })
    r.w.d.stop()
    let d = try await restarted(r.w.root)
    defer { d.stop() }
    let c = try client(r.w.root)
    #expect(
        try await waitFor(30) { try await c.call(SessionRead(id: r.chat.id)).contains(Session.goOnText) })
    let rights = try #require(d.sessions.existing(r.chat.id)).turnRights
    #expect(!rights.users && !rights.asked)
}
