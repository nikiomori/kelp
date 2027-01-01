import Agents
import Core
import Foundation
import Testing

@testable import Daemon
@testable import DaemonTestKit

private func approvalClient(_ world: World, approvals: Bool? = true) async throws -> RPCClient {
    let made = try await world.c.call(ClientCreate(name: "assistant", repos: [world.repo.id], approvals: approvals))
    let bot = try client(world.root)
    let grant = try await bot.call(ClientAuth(token: made.token))
    #expect(grant.approvals == approvals)
    return bot
}

private func requestTool(_ world: World, _ id: String, _ command: String, at: Double) async throws {
    let notification = SessionHook.notification(
        of: .obj([
            "hook_event_name": "PermissionRequest", "tool_name": "Bash",
            "tool_input": .obj(["command": .string(command)])
        ]))
    _ = try await world.c.call(
        SessionHook(id: id, event: "waiting", notification: notification, hookName: "PermissionRequest", at: at))
}

private func decision(_ request: SessionApproval.Request, _ answer: SessionDecide.Answer) -> SessionDecide {
    SessionDecide(
        id: request.id, worktreeId: request.worktreeId, questionId: request.questionId,
        question: request.question, answer: answer)
}

/// These are the user's sessions, not created or owned by the client. No real agents are run.
@Test func delegatedApprovalGoesToOneOmpHookInOneProject() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let place = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: place.id, command: "cat"))
    let id = chat.id, live = try #require(w.d.sessions.existing(id)), waits = w.d.sessions.permissions
    _ = live.update { $0.agent = "omp" }
    w.d.sessions.publish(live)
    let bot = try await approvalClient(w), old = try await approvalClient(w, approvals: nil)
    defer {
        bot.close()
        old.close()
    }
    let lookup = SessionApproval(id: id, worktreeId: place.id)
    await expectRefusal { try await old.call(lookup) }
    try await requestTool(w, id, "pwd", at: 1)
    #expect(try await bot.call(lookup) == nil, "a hook that isn't listening cannot be answered")
    let first = Task { await waits.waitForPermission(id, at: 1, within: 10) }
    try #require(try await waitFor { waits.waits.withLock { $0[id] != nil } })
    let request = try #require(try await bot.call(lookup))
    #expect(request.agent == "omp" && request.command == "pwd" && request.question == "Allow pwd?")
    let allow = SessionDecide(
        id: id, worktreeId: place.id, questionId: request.questionId, question: request.question, answer: .allow)
    await expectRefusal { try await old.call(allow) }
    await expectRefusal { try await bot.call(SessionChoose(id: id, answer: "allow")) }
    await expectRefusal { try await bot.call(SessionWrite(id: id, text: "y")) }
    try expectRows(
        w.d, [(.typedAgent(id), allow, false, "not the agent itself"), (.detached, allow, false, "no grant")])
    let other = Repo(name: "other", path: tmp().path)
    let outside = Worktree(repoId: other.id, branch: "main", path: other.path)
    try w.d.store.save(other)
    try w.d.store.save(outside)
    var wrong = allow
    wrong.worktreeId = outside.id
    await expectRefusal { try await bot.call(wrong) }
    await expectRefusal { try await bot.call(SessionApproval(id: id, worktreeId: outside.id)) }
    let secondPlace = Worktree(repoId: w.repo.id, branch: "test", path: tmp().path)
    try w.d.store.save(secondPlace)
    wrong.worktreeId = secondPlace.id
    #expect(try await bot.call(wrong) == false)
    #expect(try await bot.call(SessionApproval(id: id, worktreeId: secondPlace.id)) == nil)
    wrong = allow
    wrong.question = "Allow ls?"
    #expect(try await bot.call(wrong) == false)
    wrong = allow
    wrong.id = UUID().uuidString
    #expect(try await bot.call(wrong) == false)
    #expect(try await bot.call(allow))
    #expect(await first.value == "allow")
    #expect(try await bot.call(allow) == false)
    #expect(try await bot.call(lookup) == nil)

    try await requestTool(w, id, "pwd", at: 2)
    let second = Task { await waits.waitForPermission(id, at: 2, within: 10) }
    try #require(try await waitFor { waits.waits.withLock { $0[id] != nil } })
    let repeated = try #require(try await bot.call(lookup))
    #expect(repeated.questionId != request.questionId && repeated.question == request.question)
    #expect(try await bot.call(allow) == false)
    #expect(try await bot.call(decision(repeated, .deny)))
    #expect(await second.value == "deny")
}

@Test func delegatedApprovalRequiresANativeCompletePromptAndAnUntouchedMenu() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let place = try await firstWorkspace(w), bot = try await approvalClient(w)
    defer { bot.close() }
    let chat = try await w.c.call(SessionCreate(worktreeId: place.id, command: "cat"))
    let id = chat.id, live = try #require(w.d.sessions.existing(id)), waits = w.d.sessions.permissions
    _ = live.update { $0.agent = "omp" }
    let lookup = SessionApproval(id: id, worktreeId: place.id)
    for (index, command) in ["pwd\nls", "cat ~/.ssh/id_rsa", "login", "ls …", String(repeating: "x", count: 121)]
        .enumerated()
    {
        let at = Double(index + 1)
        try await requestTool(w, id, command, at: at)
        waits.listen(id, at: at, within: 10) { _ in }
        #expect(try await bot.call(lookup) == nil)
        #expect(waits.answerPermission(id, nil))
        live.state.withLock { $0.nothingAsked() }
    }
    live.hook(.waiting, message: "Allow pwd?", asker: "", at: 10)
    waits.listen(id, at: 10, within: 10) { _ in }
    #expect(try await bot.call(lookup) == nil, "summary text is not a permission")
    live.state.withLock { $0.nothingAsked() }
    let inputs = [SessionWrite(id: id, text: "1"), SessionWrite(id: id, base64: Data("y".utf8).base64EncodedString())]
    for (index, input) in inputs.enumerated() {
        let at = Double(11 + index)
        try await requestTool(w, id, "pwd", at: at)
        waits.listen(id, at: at, within: 10) { _ in }
        let request = try #require(try await bot.call(lookup))
        _ = try await w.c.call(input)
        #expect(try await bot.call(decision(request, .allow)) == false, "a local answer wins")
        #expect(try await bot.call(lookup) == nil)
        live.state.withLock { $0.nothingAsked() }
    }
}

/// A second request heard before its own hook waits must not be shown over the first one's wait: the answer would go to
/// a command the client never saw.
@Test func delegatedApprovalNeverShowsOneRequestAndAnswersAnother() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let place = try await firstWorkspace(w), bot = try await approvalClient(w)
    defer { bot.close() }
    let id = try await w.c.call(SessionCreate(worktreeId: place.id, command: "cat")).id
    let live = try #require(w.d.sessions.existing(id)), waits = w.d.sessions.permissions
    _ = live.update { $0.agent = "omp" }
    let lookup = SessionApproval(id: id, worktreeId: place.id)
    try await requestTool(w, id, "pwd", at: 1)
    waits.listen(id, at: 1, within: 10) { _ in }
    #expect(try await bot.call(lookup)?.command == "pwd")
    try await requestTool(w, id, "ls", at: 2)
    #expect(try await bot.call(lookup) == nil, "the hook that waits is still the first one's")
    waits.listen(id, at: 2, within: 10) { _ in }
    #expect(try await bot.call(lookup)?.command == "ls")
}

@Test func delegatedApprovalChecksEveryCodexPatchDestination() throws {
    func source(_ operations: String) -> ApprovalSource? {
        let patch = "*** Begin Patch\n\(operations)\n*** End Patch"
        return ApprovalSource.hook(
            .obj([
                "tool_name": "apply_patch", "cwd": "/work", "tool_input": .obj(["command": .string(patch)])
            ]), agent: "codex")
    }
    #expect(source("*** Delete File: a") == .patch(path: "/work/a", action: "deleting"))
    #expect(source("*** Update File: a\n@@\n-old\n+new") == .patch(path: "/work/a", action: "editing"))
    #expect(source("*** Add File: a\n+ok\n*** Delete File: b") == nil)
    #expect(source("*** Update File: a\n*** Move to: b") == nil)
    #expect(source("*** Update File: .env") == nil)
}

private let codexScreen = """
    Would you like to run the following command?
    Environment: local
    Reason: Check the project root.
    $ pwd
    › 1. Yes, proceed (y)
      2. No, and tell Codex what to do differently (esc)
    Press enter to confirm or esc to cancel
    """
private let agyScreen = """
    Command
    ───────────────
    Requesting permission for:
       pwd
    Run this command?
    > 1. Yes, run command
      2. No, cancel
    ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command
    esc to cancel       Gemini 4 Hydrogen · medium
    """

/// The test program draws a real TUI and reports the byte received in hex. Neither an unverified transcript nor a
/// command that differs from the hook is enough. An unchanged question reissued by the program has a new identity.
@Test(arguments: ["codex", "antigravity"], SessionDecide.Answer.allCases)
func delegatedApprovalDeliversOnlyTheDisplayedShortcut(agent: String, answer: SessionDecide.Answer) async throws {
    let codex = agent == "codex"
    let screen = codex ? codexScreen : agyScreen
    let report = codex ? "" : "\u{1B}]7501;state=blocked:kind=permission:app=agy\u{1B}\\"
    let script = """
        stty -icanon -echo
        printf 'ready\n'
        IFS= read -r -n 1 start
        printf '%s' '\(report)\(screen)'
        IFS= read -r -n 1 key
        printf '\\r\\nKEY=%02x\\r\\n' "'$key"
        cat
        """
    let w = try await world(agents: [
        AgentManifest(id: "choice", name: "Menu", command: "/bin/bash", args: ["-c", script])
    ])
    defer { w.d.stop() }
    let place = try await firstWorkspace(w), bot = try await approvalClient(w)
    defer { bot.close() }
    let chat = try await w.c.call(SessionCreate(worktreeId: place.id, agent: "choice"))
    let id = chat.id, live = try #require(w.d.sessions.existing(id))
    let lookup = SessionApproval(id: id, worktreeId: place.id)
    _ = live.update { $0.agent = agent }
    try #require(try await waitFor { try await w.c.call(SessionRead(id: id)).contains("ready") })
    live.write(Data("a".utf8))
    try #require(try await waitFor { try await w.c.call(SessionRead(id: id)).contains("esc to cancel") })
    if codex {
        #expect(try await bot.call(lookup) == nil)
        try await requestTool(w, id, "ls", at: 1)
        #expect(try await bot.call(lookup) == nil, "hook and menu disagree")
        live.state.withLock { $0.nothingAsked() }
        try await requestTool(w, id, "pwd", at: 2)
    }
    // A question is told once its answers are read off the screen, or can't be.
    try #require(try await waitFor { live.snapshot.status == .waiting })
    let first = try #require(try await bot.call(lookup))
    #expect(first.agent == agent && first.command == "pwd")
    if codex {
        live.state.withLock { $0.nothingAsked() }
        try await requestTool(w, id, "pwd", at: 3)
    } else {
        _ = live.report(.init(state: "blocked", kind: "auth"))
        #expect(try await bot.call(lookup) == nil)
        _ = live.report(.init(state: "blocked", kind: "permission"))
    }
    let current = try #require(try await bot.call(lookup))
    #expect(current.questionId != first.questionId)
    #expect(try await bot.call(decision(first, answer)) == false)

    // Hold the PTY writer between checking the request and writing. A replacement must drop the queued shortcut.
    live.pty.writes.suspend()
    let queued = Task { try await bot.call(decision(current, answer)) }
    do {
        defer { live.pty.writes.resume() }
        try #require(try await waitFor { live.pty.queued.withLock { $0 == 1 } })
        if codex {
            live.state.withLock { $0.nothingAsked() }
            try await requestTool(w, id, "pwd", at: 4)
        } else {
            _ = live.report(.init(state: "blocked", kind: "permission"))
        }
    }
    #expect(try await queued.value == false)
    let latest = try #require(try await bot.call(lookup))
    #expect(try await bot.call(decision(latest, answer)))
    #expect(try await bot.call(decision(latest, answer)) == false)
    let key = codex ? (answer == .allow ? "79" : "1b") : (answer == .allow ? "31" : "32")
    #expect(try await waitFor { try await w.c.call(SessionRead(id: id)).contains("KEY=" + key) })
}

/// The chat asks the same question with its answers, read off the screen. Whoever answers first is the only one: the
/// other's answer would go to what the agent asks next.
@Test(arguments: [true, false])
func delegatedApprovalAndTheChatsAnswerNeverCross(clientFirst: Bool) async throws {
    let asks = "\u{1B}[2J\u{1B}[H\u{1B}]7501;state=blocked:kind=permission:app=agy\u{07}" + agyScreen
    let script = #"""
        stty -icanon -echo; printf '%s' "$0"
        while IFS= read -r -n 1 key; do n="$n${key:-R}"; sleep 0.5; printf '\033[2J\033[HKEYS=%s.' "$n"; done
        """#
    let w = try await world(agents: [
        AgentManifest(id: "choice", name: "Menu", command: "/bin/bash", args: ["-c", script, asks])
    ])
    defer { w.d.stop() }
    let place = try await firstWorkspace(w), bot = try await approvalClient(w)
    defer { bot.close() }
    let id = try await w.c.call(SessionCreate(worktreeId: place.id, agent: "choice")).id
    let live = try #require(w.d.sessions.existing(id))
    _ = live.update { $0.agent = "antigravity" }
    live.state.withLock { $0.typedYet = true }   // as if it asks amid the turn of a prompt
    func answers() -> Bool { live.snapshot.choices == ["Yes, run command", "No, cancel"] }
    try #require(try await waitFor(15, answers))
    // Asked for before the answers are read, the request is still the same one after.
    _ = live.report(.init(state: "blocked", kind: "permission"))
    let request = try #require(try await bot.call(SessionApproval(id: id, worktreeId: place.id)))
    try #require(try await waitFor(15, answers))
    let row = live.snapshot
    let picked = SessionChoose(id: id, answer: "Yes, run command", question: row.summary, whole: row.asksWhole)
    if clientFirst {
        #expect(try await bot.call(decision(request, .allow)))
        #expect(try await w.c.call(picked) == false)
    } else {
        #expect(try await w.c.call(picked))
        #expect(try await bot.call(decision(request, .allow)) == false)
    }
    #expect(live.snapshot.status == .working)
    // The next key it gets is the user's own.
    live.userInput(Data("z".utf8))
    #expect(try await waitFor(10) { try await w.c.call(SessionRead(id: id)).contains("z.") })
    #expect(try await w.c.call(SessionRead(id: id)).contains(clientFirst ? "KEYS=1z." : "KEYS=Rz."))
}
