import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

// A chat that worked on a goal's task closes by itself once the task is merged, unless the user stepped in.

private func stand(in id: String, resumes: Bool) -> AgentManifest {
    var agent = AgentManifest(id: id, name: id, command: "/bin/zsh", args: ["-c", "cat"])
    agent.quietSeconds = 3600   // it is done when the test says so, not when it falls quiet
    if resumes { agent.resumeArgs = ["-c", "cat"] }
    return agent
}
private let fake = stand(in: "fake", resumes: true), once = stand(in: "once", resumes: false)

private func isDone(_ r: World, _ id: String) async throws -> Bool {
    _ = try await r.c.call(SessionHook(id: id, event: "done"))
    return try await waitFor(5) { r.d.sessions.existing(id)?.snapshot.status == .done }
}

private func git(_ args: String..., at folder: String) throws {
    try Git.run(["-c", "user.name=t", "-c", "user.email=t@t"] + args, cwd: folder, remotes: .none)
}
/// Commits a file of that name on the group's branch.
private func commit(_ name: String, _ group: Worktree) throws {
    try "\(name)\n".write(toFile: group.path + "/" + name, atomically: true, encoding: .utf8)
    try git("add", name, at: group.path)
    try git("commit", "-qm", name, at: group.path)
}
/// Commits on the group's branch, and merges it into the project's own.
private func land(_ group: Worktree, _ r: World) throws {
    try commit("last", group)
    try git("merge", "-q", "--no-edit", group.branch, at: r.repo.path)
}

/// A goal whose one task is `chat`'s, on the branch of `group`, with its pull request waiting for the user.
private func goal(of chat: Session, on group: Worktree, _ r: World) throws -> TaskTree {
    var tree = TaskTree(repoId: r.repo.id, words: "A dial")
    try tree.add(.init(id: "split", title: "Split", words: "Split it.", done: "Two files."))
    try tree.allow(seen: tree.revision)
    tree.move("split") { ($0.state, $0.chat, $0.worktreeId, $0.number) = (.ready, chat.id, group.id, 12) }
    return try r.d.store.save(tree)
}

/// What there is about a task's chat when its pull request is merged.
enum AtTheMerge: String, CaseIterable, Sendable {
    /// Nobody but the task's agent was there, by itself or with a helper it started. Or it is an agent that Kelp can't
    /// resume, which ends when its chat closes.
    case alone, helped, once
    /// Its branch was squashed, and GitHub deleted it.
    case squashed
    /// The user wrote in it, has it open in a pane, or has its workspace on screen.
    case wrote, open, onScreen
    /// Something there isn't over: the agent works, or left changes that it didn't commit or push.
    case works, changes, unpushed
    /// The user started something of their own in the workspace.
    case beside
    var closes: Bool { [.alone, .helped, .once, .squashed].contains(self) }
}

/// The merge puts a task's chat away with its workspace, and nothing of it is lost. It stays when the user stepped in or
/// something there isn't over. Either way it is marked as finished, and once brought back it isn't put away again.
@Test(arguments: AtTheMerge.allCases)
func aTasksChatClosesOnceItIsMerged(_ now: AtTheMerge) async throws {
    _ = fakeGh
    let r = try await world(agents: [fake, once])
    defer { r.d.stop() }
    try "/.gh-says\n".write(toFile: r.repo.path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    let origin = tmp().path
    try git("init", "-q", "--bare", origin, at: r.repo.path)
    try git("remote", "add", "origin", origin, at: r.repo.path)
    try git("push", "-q", "origin", "main", at: r.repo.path)
    let group = try await workspace(r, "split")
    // Its head on GitHub is one that isn't here, as after GitHub's Update Branch.
    try says("pr-view", pull("MERGED"), in: r.repo.path)
    try commit("first", group)
    try git("push", "-q", "origin", "split", at: group.path)
    let chat = try await r.c.call(SessionCreate(worktreeId: group.id, agent: now == .once ? "once" : "fake"))
    if now == .wrote {
        _ = try await r.c.call(SessionSend(id: chat.id, text: "And the tests"))
        #expect(
            try await waitFor(10) { try await r.c.call(SessionRead(id: chat.id)).contains("And the tests") })
    }
    #expect(try await isDone(r, chat.id))
    switch now {
    case .alone, .once, .wrote: break
    case .helped, .beside:
        var other = Session(worktreeId: group.id, cwd: group.path, command: "zsh", status: .paused)
        other.origin = now == .helped ? chat.id : nil
        try r.d.store.save(other)
    case .open: _ = r.d.sessions.existing(chat.id)?.attach(4000)
    case .onScreen:
        let shown = ShownUI.Workspace(id: group.id, name: "Split", path: group.path, branch: "split")
        _ = try await r.c.call(UIPublish(state: ShownUI(workspace: shown)))
    case .works:
        _ = try await r.c.call(SessionHook(id: chat.id, event: "working"))
        #expect(try await waitFor(5) { r.d.sessions.existing(chat.id)?.snapshot.status == .working })
    case .changes: try "more\n".write(toFile: group.path + "/more", atomically: true, encoding: .utf8)
    case .unpushed: try commit("more", group)
    case .squashed:
        let head = try Git.line(["rev-parse", "HEAD"], cwd: group.path, remotes: .none)
        try says("pr-view", pull("MERGED", head: head), in: r.repo.path)
        try git("push", "-q", "origin", "--delete", "split", at: group.path)
    }
    let tree = try goal(of: chat, on: group, r)
    await r.d.follows.trees.look(tree.id, following: r.d.follows)
    func row() async throws -> Session? { try await r.c.call(SessionList()).first { $0.id == chat.id } }
    #expect(try await waitFor(10) { try await row()?.landed != nil })
    #expect(try r.d.store.tree(tree.id)?.state == .done)
    #expect(try r.d.store.worktree(group.id)?.archived == now.closes)
    let status: AgentStatus = now == .once ? .exited : now.closes ? .paused : now == .works ? .working : .done
    #expect(try await row()?.status == status)
    #expect(FileManager.default.fileExists(atPath: group.path))

    _ = try await r.c.call(WorktreeUnarchive(id: group.id))
    try land(group, r)   // only now does git show it here as well
    r.d.workspaces.headQueue.sync { r.d.workspaces.tidyBranches() }
    #expect(try r.d.store.worktree(group.id)?.archived == false)
}

/// Kelp puts a group away once it sees its branch in the base. It stays when the user wrote in its chat, a goal's task or
/// not, and a task's also when it was left to them before, until they close it.
@Test(
    arguments: [
        (true, nil, false, .paused, true), (true, true, false, .paused, false), (true, nil, true, .paused, false),
        (true, true, true, .exited, true), (false, nil, false, .paused, true), (false, true, false, .paused, false)
    ] as [(Bool, Bool?, Bool, AgentStatus, Bool)])
func aLandedGroupStaysForTheUser(
    isTask: Bool, wrote: Bool?, finished: Bool, now: AgentStatus, goes: Bool
) async throws {
    let r = try await world()
    defer { r.d.stop() }
    let group = try await workspace(r, "split")
    var chat = Session(worktreeId: group.id, cwd: group.path, command: "claude", agent: "claude", status: now)
    (chat.userWrote, chat.landed) = (wrote, finished ? Date(timeIntervalSinceNow: -60) : nil)
    chat.statusAt = Date()
    try r.d.store.save(chat)
    if isTask { _ = try goal(of: chat, on: group, r) }
    try land(group, r)   // last, because Kelp sees it by itself as well
    r.d.workspaces.headQueue.sync { r.d.workspaces.tidyBranches() }
    #expect(try (r.d.store.worktree(group.id)?.archived != false) == goes)
}

/// Keep Open takes the mark of a finished chat away for good, and is the user's to press.
@Test func keepOpenIsForGood() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    let group = try await workspace(r, "split")
    let chat = try await r.c.call(SessionCreate(worktreeId: group.id, agent: "fake"))
    #expect(try await isDone(r, chat.id))
    _ = try goal(of: chat, on: group, r)
    try r.d.sessions.edit(chat.id) { $0.landed = Date() }
    try land(group, r)
    func row() throws -> Session? { r.d.sessions.existing(chat.id)?.snapshot }
    #expect(try row()?.finishedAt != nil)
    #expect(throws: RPCError.self) {
        try r.d.allow(SessionKeep(id: chat.id), conn: -1, caller: .session(chat.id))
    }
    _ = try await r.c.call(SessionKeep(id: chat.id))
    #expect(try row()?.landed == nil && row()?.userWrote == true)
    r.d.workspaces.headQueue.sync { r.d.workspaces.tidyBranches() }
    #expect(try r.d.store.worktree(group.id)?.archived == false)
    await #expect(throws: RPCError.self) { try await r.c.call(SessionKeep(id: "nobody")) }
}

/// A finished chat says so only while it rests.
@Test func aFinishedChatThatWorksAgainDoesntSaySo() {
    var chat = Session(cwd: "/", command: "claude", agent: "claude", status: .done)
    #expect(chat.finishedAt == nil)
    chat.landed = Date()
    #expect(chat.finishedAt == chat.landed)
    for status in [AgentStatus.working, .waiting] {
        chat.status = status
        #expect(chat.finishedAt == nil)
    }
}

/// Text that reaches a chat, and by whom.
enum Written: String, CaseIterable, Sendable {
    /// Sent from the window or the phone, held for the turn's end, and typed in the terminal with Return in either form.
    case sent, held, typed, typedInKitty, attached
    /// Left in the field, begun and not sent, and the button that has an agent go on.
    case draft, begun, goOn
    /// The same from an agent.
    case sentByAgent, typedByAgent, attachedByAgent
    var isWriting: Bool { [.sent, .held, .typed, .typedInKitty, .attached].contains(self) }
}

/// Only what the user sends counts as writing in a chat: not a draft, or an agent's words.
@Test(arguments: Written.allCases) func whatCountsAsTheUsersWriting(_ how: Written) async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    let chat = try await r.c.call(SessionCreate(worktreeId: try await firstWorkspace(r).id, agent: "fake"))
    let live = try #require(r.d.sessions.existing(chat.id))
    func reads(_ words: String) async throws -> Bool {
        try await waitFor(10) { try await r.c.call(SessionRead(id: chat.id)).contains(words) }
    }
    #expect(try await isDone(r, chat.id))
    #expect(live.snapshot.userWrote == nil)

    let fd = try Unix.connect(r.d.socketPath)
    defer { close(fd) }
    #expect(try await waitFor(5) { (0..<64).count { r.d.clients.connection($0) != nil } == 2 })
    if [.sentByAgent, .typedByAgent, .attachedByAgent].contains(how) {
        for id in 0..<64 { r.d.clients.connection(id)?.owner.withLock { $0 = .session(chat.id) } }
    }
    func keys(_ text: String) async throws {
        _ = try await r.c.call(SessionWrite(id: chat.id, base64: Data(text.utf8).base64EncodedString()))
    }
    switch how {
    case .sent, .sentByAgent: _ = try await r.c.call(SessionSend(id: chat.id, text: "more"))
    case .draft: _ = try await r.c.call(SessionSend(id: chat.id, text: "more", enter: false))
    case .goOn: _ = try await r.c.call(SessionSend(id: chat.id, text: Session.goOnText))
    case .held: _ = try await r.c.call(SessionNext(id: chat.id, add: "more"))
    case .typed, .typedByAgent: try await keys("more\r")
    case .begun: try await keys("more")
    case .typedInKitty:
        try await keys("more")
        try await keys("\u{1B}[13u")
    case .attached, .attachedByAgent:
        let start = #"{"jsonrpc":"2.0","method":"session.stream","params":{"id":"\#(chat.id)"}}"# + "\nmore\r"
        #expect(Unix.writeAll(fd, Data(start.utf8)))
    }
    #expect(try await reads(how == .goOn ? Session.goOnText : "more"))
    if how.isWriting { #expect(try await waitFor(5) { live.snapshot.userWrote == true }) }
    live.waitInOrder()
    #expect(try r.d.store.session(chat.id)?.userWrote == (how.isWriting ? true : nil))
}

/// A chat begun with the user's message is one they wrote in: a new one, or a copy asked something else. One begun
/// empty, with a draft or by an agent isn't, until they send something.
@Test(
    arguments: [
        ("Split it.", nil, false, true), ("Split it.", true, false, nil), (nil, nil, false, nil), ("", nil, false, nil),
        ("Split it.", nil, true, nil)
    ] as [(String?, Bool?, Bool, Bool?)])
func aChatBegunWithTheUsersWordsIsTheirs(_ words: String?, draft: Bool?, byAgent: Bool, wrote: Bool?) async throws {
    var agent = fake
    agent.transcript = .codex   // one whose chats can be copied
    let r = try await world(agents: [agent])
    defer { r.d.stop() }
    let place = try await firstWorkspace(r).id
    let first = try await r.c.call(SessionCreate(worktreeId: place, agent: "fake"))
    if byAgent { for id in 0..<64 { r.d.clients.connection(id)?.owner.withLock { $0 = .session(first.id) } } }
    let chat = try await r.c.call(SessionCreate(worktreeId: place, agent: "fake", prompt: words, draft: draft))
    let live = try #require(r.d.sessions.existing(chat.id))
    live.waitInOrder()
    #expect(try r.d.store.session(chat.id)?.userWrote == wrote)
    guard !byAgent, draft == nil else { return }
    let copy = try await r.c.call(SessionFork(id: first.id, fromStart: true, prompt: words))
    r.d.sessions.existing(copy.id)?.waitInOrder()
    #expect(try r.d.store.session(copy.id)?.userWrote == wrote)
}
