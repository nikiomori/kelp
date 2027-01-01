import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// Each turn is kept, named by the prompt that started it, and any one of them reads as its own diff: up to where the
/// next one began.
@Test func everyTurnIsKeptAndReadsAsItsOwnDiff() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    // Told by hooks from the start, as an agent does: the look at its screen took the typed prompt for a turn, and ended
    // one that was slow to write its file.
    live.hook(.done)
    func turn(_ prompt: String, writes file: String) async throws {
        _ = try await w.c.call(SessionSend(id: s.id, text: prompt, enter: true))   // typed once the program is ready
        #expect(
            try await waitFor(5) {
                try await w.c.call("session.read", .obj(["id": .string(s.id)])).string?.contains(prompt) == true
            })
        live.hook(.working)
        #expect(try await waitFor(5) { try await w.c.call(SessionTurns(id: s.id)).first?.prompt == prompt })
        try "\(prompt)\n".write(toFile: wt.path + "/" + file, atomically: true, encoding: .utf8)
        live.hook(.done)
    }
    try await turn("write the first file", writes: "one.txt")
    try await turn("now the second one", writes: "two.txt")
    let marks = try await w.c.call(SessionTurns(id: s.id))
    #expect(marks.map(\.prompt) == ["now the second one", "write the first file"])
    var first = GitDiff(id: wt.id, source: .turn, session: s.id)
    first.turn = marks[1].id
    #expect(try await w.c.call(first).map(\.path) == ["one.txt"])   // not the second turn's file
    var last = GitDiff(id: wt.id, source: .turn, session: s.id)
    last.turn = marks[0].id
    #expect(try await w.c.call(last).map(\.path) == ["two.txt"])
    #expect(try Git.run(["log", "--all", "--oneline"], cwd: wt.path, remotes: .none).split(separator: "\n").count == 1)   // nothing in the project's history
    // A line names the turn that wrote it, its agent the author; the commits made to tell are on no branch.
    let one = try #require(try await w.c.call(GitLineOrigin(worktreeId: wt.id, file: "one.txt", line: 1)))
    #expect(one.turn?.prompt == "write the first file" && one.author == "Agent" && one.commit != nil)
    // Its changes read as that commit's: the turn's file, not the next one's.
    #expect(try await w.c.call(GitDiff(id: wt.id, source: .commit, commit: one.commit)).map(\.path) == ["one.txt"])
    let two = try await w.c.call(GitLineOrigin(worktreeId: wt.id, file: "two.txt", line: 1))
    #expect(two?.turn?.id == marks[0].id)
    #expect(try Git.run(["log", "--all", "--oneline"], cwd: wt.path, remotes: .none).split(separator: "\n").count == 1)
    // Paused, its turns still read, and it isn't woken for that.
    try w.d.sessions.pauseSessions(of: wt.id)
    #expect(w.d.sessions.existing(s.id) == nil)
    #expect(try await w.c.call(last).map(\.path) == ["two.txt"])
    #expect(try await w.c.call(GitDiff(id: wt.id, source: .turn, session: s.id)).map(\.path) == ["two.txt"])
    #expect(w.d.sessions.existing(s.id) == nil)
}

/// A turn undone puts its folder back as the turn found it: after a look at what goes, only while nothing changed since
/// the look, with .env files left alone, and never past a commit or beside another agent at work in the folder.
@Test func aTurnIsUndoneOnlyAsPreviewed() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await workspace(w, "undo")
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    let file = { (name: String) in try? String(contentsOfFile: wt.path + "/" + name, encoding: .utf8) }
    let before = file("a.txt")
    let turn = try await beginTurn(w, live)
    try "agent's\n".write(toFile: wt.path + "/a.txt", atomically: true, encoding: .utf8)
    try "made\n".write(toFile: wt.path + "/new.txt", atomically: true, encoding: .utf8)
    try "KEY=1\n".write(toFile: wt.path + "/.env", atomically: true, encoding: .utf8)
    try Git.run(["add", "new.txt"], cwd: wt.path, remotes: .none)   // the agent staged its new file
    live.noteTurn(.idle)
    let plan = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    #expect(plan.files.sorted() == ["a.txt", "new.txt"])   // .env stays out
    try "later\n".write(toFile: wt.path + "/a.txt", atomically: true, encoding: .utf8)   // changed after the look
    for apply in [nil, true] {
        await expectRefusal(says: "nothing was put back") {
            try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id, apply: apply, state: plan.state))
        }
    }
    #expect(file("a.txt") == "later\n" && file("new.txt") == "made\n")
    // The turn's snapshot is reachable, so git gc keeps it while the turn is listed.
    #expect(
        try Git.run(["rev-parse", "refs/kelp/turns/" + turn.id], cwd: wt.path, remotes: .none).trimmingCharacters(
            in: .whitespacesAndNewlines) == turn.tree)
    let fresh = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    var after = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id, apply: true, state: fresh.state))
    #expect(file("a.txt") == before && file("new.txt") == nil && file(".env") == "KEY=1\n")
    #expect(try Git.run(["diff", "--cached", "--name-only"], cwd: wt.path, remotes: .none).isEmpty)   // nothing of the turn left to commit
    // Redo: what the undo took (the user's own "later" too) comes back, only while the folder is as the undo left it.
    _ = try await w.c.call(SessionTurnRedo(id: s.id, turn: turn.id, state: after.state))
    #expect(file("a.txt") == "later\n" && file("new.txt") == "made\n")
    await expectRefusal(says: "no undo to take back") {
        try await w.c.call(SessionTurnRedo(id: s.id, turn: turn.id, state: after.state))
    }   // once
    after = try await w.c.call(
        SessionTurnUndo(
            id: s.id, turn: turn.id, apply: true,
            state: try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id)).state))
    try "mine\n".write(toFile: wt.path + "/b.txt", atomically: true, encoding: .utf8)
    await expectRefusal(says: "nothing was put back") {
        try await w.c.call(SessionTurnRedo(id: s.id, turn: turn.id, state: after.state))
    }
    #expect(file("a.txt") == before && file("b.txt") == "mine\n")
    try FileManager.default.removeItem(atPath: wt.path + "/b.txt")
    // Another agent at work in the folder, or a commit since: no.
    let other: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    try #require(w.d.sessions.existing(other.id)).hook(.working)
    await expectRefusal(says: "Another agent has worked in this folder since that turn began") {
        try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    }
    _ = try await w.c.call("session.kill", .obj(["id": .string(other.id)]))
    #expect(try await waitFor(5) { w.d.sessions.existing(other.id)?.snapshot.status ?? .exited == .exited })
    try Git.run(["commit", "-q", "--allow-empty", "-m", "moved on"], cwd: wt.path, remotes: .none)
    await expectRefusal(says: "Commits were made since that turn began") {
        try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    }
    // The session gone, its turns' snapshots and its undone state are no longer kept from git gc.
    #expect(try !Git.run(["for-each-ref", "refs/kelp/"], cwd: wt.path, remotes: .none).isEmpty)
    w.d.sessions.discard(try #require(try w.d.sessions.store.session(s.id)))
    #expect(try Git.run(["for-each-ref", "refs/kelp/"], cwd: wt.path, remotes: .none).isEmpty)
}

/// An agent that worked from a subfolder: its turn is undone across the checkout, paths counted from the top.
@Test func aTurnFromASubfolderIsUndoneFromTheTop() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    try FileManager.default.createDirectory(atPath: wt.path + "/pkg", withIntermediateDirectories: true)
    try "pkg\n".write(toFile: wt.path + "/pkg/p.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "pkg"], cwd: wt.path, remotes: .none)
    try Git.run(["commit", "-qm", "pkg"], cwd: wt.path, remotes: .none)
    let s: Session = try await w.c.call(
        "session.create",
        .obj([
            "worktreeId": .string(wt.id), "agent": "claude-like",
            "cwd": .string(wt.path + "/pkg")
        ]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    let turn = try await beginTurn(w, live)
    try "changed\n".write(toFile: wt.path + "/pkg/p.txt", atomically: true, encoding: .utf8)
    try "top\n".write(toFile: wt.path + "/top.txt", atomically: true, encoding: .utf8)
    live.noteTurn(.idle)
    let plan = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    #expect(plan.files.sorted() == ["pkg/p.txt", "top.txt"])
    _ = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id, apply: true, state: plan.state))
    #expect(try String(contentsOfFile: wt.path + "/pkg/p.txt", encoding: .utf8) == "pkg\n")
    #expect(!FileManager.default.fileExists(atPath: wt.path + "/top.txt"))
}

/// A session sees its folder's ports in KELP_PORT.
@Test func aSessionKnowsItsFoldersPorts() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "ports")
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "command": "echo port=$KELP_PORT; sleep 5"]),
        as: Session.self)
    let want = PortBlocks.port(for: wt.path, among: try w.d.store.worktrees().map(\.path))
    #expect(
        try await waitFor(5) {
            try await w.c.call("session.read", .obj(["id": .string(s.id)])).string?.contains("port=\(want)") == true
        })
}

/// With a folder for worktrees set, a branch's worktree goes there, in a subfolder named after the project.
@Test func worktreesGoToTheChosenFolder() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let chosen = tmp().path
    _ = try w.d.settings.set("worktrees.folder", .string(chosen))
    let wt: Worktree = try await w.c.call(
        "worktree.create", .obj(["repoId": .string(w.repo.id), "branch": "feat/here", "setup": false]),
        as: Worktree.self)
    let name = Git.slug(w.repo.name).replacingOccurrences(of: ".", with: "-")
    #expect(
        URL(fileURLWithPath: wt.path).resolvingSymlinksInPath().path.hasPrefix(
            URL(fileURLWithPath: chosen + "/" + name).resolvingSymlinksInPath().path))
}

/// Working with no news for five minutes is said as quiet since the last news; news, or another status, ends it.
@Test func aWorkingAgentWithNoNewsIsQuiet() {
    var s = LiveSession.State(
        record: Session(cwd: "/", command: "x"), manifest: AgentManifest(id: "x", name: "x", command: "x"),
        logSize: 0, callbacks: .init(), trail: .init(history: tmp(), session: "q"))
    let now = Date(), then = now.addingTimeInterval(-600)
    s.record.status = .working
    s.record.statusAt = then
    s.lastOutputAt = now.addingTimeInterval(-60)
    var changed = s.noteQuiet(now: now)
    #expect(!changed && s.record.quietSince == nil)   // a minute: not yet
    s.lastOutputAt = then
    changed = s.noteQuiet(now: now)
    #expect(changed && s.record.quietSince == then)
    changed = s.noteQuiet(now: now)
    #expect(!changed)   // said once
    s.lastOutputAt = now
    changed = s.noteQuiet(now: now)
    #expect(changed && s.record.quietSince == nil)
}

/// A session deleted while its turn's snapshot was being taken: the turn that comes after isn't kept, nor its ref.
@Test func aTurnOfADeletedSessionLeavesNoRef() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s = try await w.c.call(SessionCreate(worktreeId: wt.id, command: "exec cat"))
    let tree = try Git.snapshotTree(wt.path, remotes: .none)
    w.d.sessions.discard(try #require(try w.d.store.session(s.id)))
    w.d.sessions.turns.keep(
        SessionTurns.Mark(session: s.id, tree: tree, head: nil, folder: wt.path, prompt: "p"), staged: tree)
    #expect(try w.d.store.turns(session: s.id).isEmpty)
    #expect(try Git.run(["for-each-ref", "refs/kelp/"], cwd: wt.path, remotes: .none).isEmpty)
}

/// A new branch given a name is named after it, "-2" when that's taken.
@Test func aNewBranchIsNamedAfterTheNameGiven() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let first: WorktreeCreate.Result = try await w.c.call(
        WorktreeCreate(repoId: w.repo.id, note: "Fix the login page", setup: false))
    #expect(first.worktree.branch.hasSuffix("login-page") && first.worktree.note == "Fix the login page")
    let again: WorktreeCreate.Result = try await w.c.call(
        WorktreeCreate(repoId: w.repo.id, note: "Fix the login page", setup: false))
    #expect(again.worktree.branch == first.worktree.branch + "-2")
}

/// Allow given in Kelp goes to the question's waiting hook, not into the menu; once it's answered otherwise, the hook
/// goes with no answer.
@Test func allowGoesToTheWaitingHook() async throws {
    let w = try daemon(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "agent": "claude-like"]), as: Session.self)
    let c = w.c, id = s.id
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    #expect(try await c.call(SessionChoose(id: id, answer: "allow")))
    #expect(try await waiting.value == "allow")
    #expect(w.d.sessions.existing(id)?.snapshot.status == .working)
    let again = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    w.d.sessions.permissions.answerPermission(id, nil)   // as when it's answered in the terminal and stops waiting
    #expect(try await again.value == nil)
    // A banner left from an earlier question doesn't answer the one whose hook waits now.
    let third = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    let ls = try #require(w.d.sessions.existing(id))
    ls.hook(.waiting, message: "Allow git push --force?", asker: "")
    #expect(try await c.call(SessionChoose(id: id, answer: "allow", question: "Allow ls?")) == false)

    #expect(w.d.sessions.permissions.waits.withLock { $0[id] != nil })
    #expect(try await c.call(SessionChoose(id: id, answer: "deny", question: "Allow git push --force?")))
    #expect(try await third.value == "deny")
    // Claude Code gives the hook longer than the daemon waits, so the hook hears "no answer" instead of being stopped.
    let settings = try JSONDecoder().decode(JSONValue.self, from: Data(Hooks.settingsJSON().utf8))
    let permission = settings["hooks"]?["PermissionRequest"]?.array?.first?["hooks"]?.array?.first
    #expect(permission?["timeout"]?.int.map { TimeInterval($0) > SessionPermissionWait.within } == true)
}

/// A hook registers its wait in a second RPC. An old registration or phone tap cannot take a newer identical question.
@Test func aPhoneDecisionStaysWithItsPermissionHook() async throws {
    let w = try daemon(agents: [AgentManifest(id: "menu", name: "Menu", command: "/bin/cat")])
    defer { w.d.stop() }
    let session = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "menu"))
    let id = session.id, live = try #require(w.d.sessions.existing(id)), waits = w.d.sessions.permissions
    let question = "Allow swift test?"
    live.hook(.waiting, message: question, asker: "", at: 1)
    let first = Task { await waits.waitForPermission(id, at: 1, within: 5) }
    try #require(try await waitFor { waits.waits.withLock { $0[id] != nil } })
    let old = try #require(live.snapshot.questionId)

    live.state.withLock { $0.nothingAsked() }   // The agent's first dialog was settled on the Mac.
    live.hook(.waiting, message: question, asker: "", at: 2)
    #expect(live.snapshot.questionId != old)
    #expect(
        try await w.c.call(SessionChoose(id: id, answer: "allow", question: question, questionId: old))
            == false)
    let second = Task { await waits.waitForPermission(id, at: 2, within: 5) }
    let shown = live.state.withLock(\.front)?.id
    try #require(try await waitFor { waits.waits.withLock { $0[id]?.map(\.question) == [shown] } })
    #expect(await first.value == nil)
    #expect(try await w.c.call(SessionPermissionWait(id: id, at: 1)) == nil)
    let current = try #require(live.snapshot.questionId)
    #expect(
        try await w.c.call(SessionChoose(id: id, answer: "deny", question: question, questionId: current)))
    #expect(await second.value == "deny")
}

/// Claude Code repeats an open dialog as a Notification six seconds after PermissionRequest: a phone that answers
/// later still answers that dialog.
@Test func aPermissionNotificationKeepsThePhonesQuestion() async throws {
    let w = try daemon(agents: [AgentManifest(id: "menu", name: "Menu", command: "/bin/cat")])
    defer { w.d.stop() }
    let session = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "menu"))
    let id = session.id, live = try #require(w.d.sessions.existing(id)), waits = w.d.sessions.permissions
    let question = "Allow swift test?"
    live.hook(.waiting, message: question, asker: "", at: 1)
    let wait = Task { await waits.waitForPermission(id, at: 1, within: 5) }
    try #require(try await waitFor { waits.waits.withLock { $0[id] != nil } })
    let shown = try #require(live.snapshot.questionId)
    live.hook(.waiting, message: nil, at: 2)   // "permission_prompt", while already waiting
    #expect(
        try await w.c.call(SessionChoose(id: id, answer: "allow", question: question, questionId: shown)))
    #expect(await wait.value == "allow")
}

@Test func aQueuedPhoneKeyIsDroppedWhenTheMenuChanges() async throws {
    let w = try daemon(agents: [AgentManifest(id: "menu", name: "Menu", command: "/bin/cat")])
    defer { w.d.stop() }
    let session = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "menu"))
    let live = try #require(w.d.sessions.existing(session.id))
    live.pty.writes.suspend()
    live.write(Data("old menu key\n".utf8), menuID: live.state.withLock { $0.menuID })
    live.sends.sync {}
    live.hook(.waiting, message: "Allow new command?", asker: "")
    live.pty.writes.resume()
    live.write(Data("new menu key\n".utf8), menuID: live.state.withLock { $0.menuID })
    try #require(try await waitFor { try await w.c.call(SessionRead(id: session.id)).contains("new menu key") })
    #expect(try await w.c.call(SessionRead(id: session.id)).contains("old menu key") == false)
}

/// A question that doesn't show all it would allow (a command of more lines) isn't answered from a banner, even its own.
@Test func aQuestionCutShortIsntAnsweredFromABanner() async throws {
    let w = try daemon(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "agent": "claude-like"]), as: Session.self)
    let c = w.c, id = s.id
    let waiting = Task { try await c.call(SessionPermissionWait(id: id)) }
    #expect(try await waitFor(5) { w.d.sessions.permissions.waits.withLock { $0[id] != nil } })
    try #require(w.d.sessions.existing(id)).hook(.waiting, message: "Allow npm test …?", asker: "")
    #expect(try await c.call(SessionChoose(id: id, answer: "allow", question: "Allow npm test …?")) == false)
    #expect(w.d.sessions.permissions.waits.withLock { $0[id] != nil })   // still the dialog's to answer
    w.d.sessions.permissions.answerPermission(id, nil)
    #expect(try await waiting.value == nil)
}

/// A recap is asked only of Claude Code with a conversation to fork; any other session gets none and keeps its summary.
@Test func aRecapIsOnlyForClaudeCode() async throws {
    let w = try daemon(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let s: Session = try await w.c.call(
        "session.create", .obj(["cwd": .string(w.root.path), "agent": "claude-like"]), as: Session.self)
    #expect(try await w.c.call(SessionRecap(id: s.id)) == nil)
    #expect(try await w.c.call(SessionRecap(id: "gone")) == nil)
    let args = SessionRecap.arguments("claude", conversation: "c")
    // Every tool is refused, but none is taken out of the request: that would miss the conversation's cache.
    #expect(!args.contains("--tools") && !args.contains("--disallowedTools"))
    #expect(
        args.suffix(6) == [
            "--permission-prompts", "none", "--permission-mode", "dontAsk", "--settings",
            #"{"disableAllHooks":true,"permissions":{"ask":["*"]}}"#
        ])
    let t = "/Users/me/.claude/projects/-Users-me-code-app-v2/abc.jsonl"   // began in the project, works in its worktree now
    #expect(
        SessionRecap.folder(of: t, among: ["/Users/me/code/app.v2", "/Users/me/code/app.v2/.claude/worktrees/x"])
            == "/Users/me/code/app.v2")
}

/// It is asked for without Markdown, and comes in it all the same. The rows that show it draw none.
@Test func aRecapHasNoMarkdown() async throws {
    let program = tmp().appendingPathComponent("claude")
    try "#!/bin/sh\n[ \"$1\" = -p ] || exec cat\necho '**Fixed** the `queue`, see [it](a.swift).'\n".write(
        to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let w = try daemon(agents: [
        AgentManifest(id: "claude-like", name: "Agent", command: program.path, transcript: .claude)
    ])
    defer { w.d.stop() }
    let id = try await w.c.call(SessionCreate(cwd: w.root.path, agent: "claude-like")).id
    let live = try #require(w.d.sessions.existing(id))
    live.transcriptPath = "/p/abc.jsonl"
    live.overrideStatus(.done)
    #expect(try await w.c.call(SessionRecap(id: id)) == "Fixed the queue, see it.")
    #expect(live.snapshot.summary == "Fixed the queue, see it.")
}

/// A Claude Code that doesn't know the flag that comes with the refusing rule is asked again with no tools at all; any
/// other failure, and an answer, are taken as they are.
@Test func aRecapTakesTheToolsFromAnOlderClaudeCode() throws {
    let rows: [(says: String, code: Int, asked: [Bool])] = [
        ("error: unknown option '--permission-prompts'", 1, [false, true]),
        ("error: unknown option '--fork-session'", 1, [false]), ("API Error: overloaded", 1, [false]),
        ("unknown option '--permission-prompts'", 0, [false])
    ]
    for row in rows {
        var asked: [Bool] = []
        _ = try SessionRecap.ask { older in
            asked.append(older)
            return try Subprocess.run(
                ["/bin/sh", "-c", "printf '%s' \"$1\" >&2; exit \(row.code)", "sh", row.says], cwd: "/", env: [:],
                timeLimit: 10)
        }
        #expect(asked == row.asked, "\(row.says)")
    }
    let older = SessionRecap.arguments("claude", conversation: "c", older: true)
    #expect(older.suffix(4) == ["--tools", "", "--settings", #"{"disableAllHooks":true}"#])
    #expect(!older.contains("--permission-prompts"))
}

/// An undo that stops part way (the Trash refuses a file the turn made) puts back what it had changed: no folder is
/// left half undone.
@Test func anUndoThatStopsPartWayPutsItsFilesBack() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    let turn = try await beginTurn(w, live)
    try "agent's\n".write(toFile: wt.path + "/a.txt", atomically: true, encoding: .utf8)
    try FileManager.default.createDirectory(atPath: wt.path + "/ro", withIntermediateDirectories: true)
    try "made\n".write(toFile: wt.path + "/ro/new.txt", atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: wt.path + "/ro")   // nothing leaves it
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wt.path + "/ro") }
    live.noteTurn(.idle)
    let plan = try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id))
    await expectRefusal(says: "The turn wasn't undone") {
        try await w.c.call(SessionTurnUndo(id: s.id, turn: turn.id, apply: true, state: plan.state))
    }
    #expect(try String(contentsOfFile: wt.path + "/a.txt", encoding: .utf8) == "agent's\n")
    #expect(FileManager.default.fileExists(atPath: wt.path + "/ro/new.txt"))
}

/// A turn whose changes couldn't be read, or that had no snapshot to read them against, has no result: "changed no
/// files" was a claim nobody checked, and the turn before's stood as the last.
@Test func aTurnThatCouldntBeReadHasNoResult() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w), index = wt.path + "/.git/index"
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    let breakGit = { try "junk".write(toFile: index, atomically: true, encoding: .utf8) }   // it can't read the folder
    /// One turn; `meanwhile` runs once its snapshot is taken (or wasn't).
    func turn(_ meanwhile: () throws -> Void = {}) async throws {
        live.noteTurn(.working)
        await live.turnWorkDone()
        try meanwhile()
        live.noteTurn(.idle)
        await live.turnWorkDone()
    }
    try await turn()
    #expect(live.lastTurn?.files.isEmpty == true)   // read, and nothing changed: that it may say
    try await turn(breakGit)
    #expect(live.lastTurn == nil, "a diff that failed read as \(live.lastTurn?.files.count ?? -1) files changed")
    try FileManager.default.removeItem(atPath: index)   // git reads it again
    try await turn()
    #expect(live.lastTurn != nil)
    try breakGit()
    try await turn()   // no snapshot this time
    #expect(live.turnBase == nil && live.lastTurn == nil, "the turn before's result stood as this one's")
}

/// A turn's diff ends where the turn stopped: what changes in the folder afterwards (the user's edit, another chat's)
/// isn't the agent's, whether the turn is read as the last one, by its id, or after the agent was paused.
@Test func aTurnsDiffEndsWhereItStopped() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let s: Session = try await w.c.call(
        "session.create", .obj(["worktreeId": .string(wt.id), "agent": "claude-like"]), as: Session.self)
    let live = try #require(w.d.sessions.existing(s.id))
    try await beginTurn(w, live)
    try "agent\n".write(toFile: wt.path + "/agent.txt", atomically: true, encoding: .utf8)
    live.noteTurn(.idle)
    await live.turnWorkDone()
    try "mine\n".write(toFile: wt.path + "/mine.txt", atomically: true, encoding: .utf8)   // after the turn
    let mark = try #require(try await w.c.call(SessionTurns(id: s.id)).first)
    #expect(mark.endTree != nil)
    var byId = GitDiff(id: wt.id, source: .turn, session: s.id)
    byId.turn = mark.id
    for diff in [GitDiff(id: wt.id, source: .turn, session: s.id), byId] {
        #expect(try await w.c.call(diff).map(\.path) == ["agent.txt"])
    }
    #expect(try Git.resolve(Turns.endRef(mark.id), cwd: wt.path, remotes: .none) != nil)   // kept from git gc
    try w.d.sessions.pauseSessions(of: wt.id)
    #expect(try await w.c.call(GitDiff(id: wt.id, source: .turn, session: s.id)).map(\.path) == ["agent.txt"])
}

/// A turn that ended just now is listed with its end, though its snapshot takes a moment: the chat asks as the agent
/// comes to rest.
@Test func theTurnsAreReadWithTheLastOnesEnd() async throws {
    let w = try await world(agents: [AgentManifest(id: "claude-like", name: "Agent", command: "/bin/cat")])
    defer { w.d.stop() }
    let wt = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: wt.id, agent: "claude-like"))
    let live = try #require(w.d.sessions.existing(chat.id))
    live.hook(.working)
    live.inOrder { _ = DispatchSemaphore(value: 0).wait(timeout: .now() + 0.3) }   // a busy Mac
    live.hook(.done)
    let turn = try #require(try await w.c.call(SessionTurns(id: chat.id)).first)
    #expect(turn.endTree == turn.tree && turn.databases == false)
}
