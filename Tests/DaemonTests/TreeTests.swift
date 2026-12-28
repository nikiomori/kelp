import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon

// The tree of tasks at work: what starts, what a task's chat says of it, and what Agents Overview's agent may change.

private let fake = {
    var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    fake.quietSeconds = 3600   // it is done when the test says so, not when it falls quiet
    return fake
}()

private func chat(_ status: AgentStatus, follow: PRFollow.State? = nil, limit: Bool = false) -> Session {
    var chat = Session(cwd: "/", command: "fake", agent: "fake")
    chat.status = status
    if limit { chat.limitHit = LimitHit(kind: "5-hour", resets: "3pm") }
    if let follow {
        chat.follow = PRFollow(number: 12, title: "", url: "u", base: "main", project: "tide")
        chat.follow?.state = follow
    }
    return chat
}

@Test(
    arguments: [
        (chat(.idle), nil, TreeTask.Seen.nothing), (chat(.working), nil, .nothing), (chat(.waiting), nil, .nothing),
        (chat(.done), nil, .ended), (chat(.paused), nil, .ended),
        (chat(.done, limit: true), nil, .nothing),   // it goes on once the limit is back
        (chat(.exited), nil, .stuck("Its agent stopped before it had a pull request.")),
        (nil, nil, .stuck("Its chat is gone.")),
        (chat(.done, follow: .watching), nil, .followed(12, asks: false)),
        (chat(.done, follow: .ready), 12, .followed(12, asks: true)),
        (chat(.done), 12, .unfollowed(12)), (nil, 12, .unfollowed(12))   // merged, whether its chat is there or not
    ] as [(Session?, Int?, TreeTask.Seen)])
func whatATasksChatSaysOfIt(_ chat: Session?, _ number: Int?, _ seen: TreeTask.Seen) {
    var task = TreeTask(id: "dial", title: "Dial", words: "w", done: "d")
    task.number = number
    #expect(task.seen(chat) == seen)
}

/// The agent is woken for a task that is stuck and for the end, once each, and for nothing in between.
@Test func newsIsWhatTakesJudgement() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "w", done: "d"))
    try tree.allow(seen: tree.revision)
    var before = tree
    for state in [TreeTask.State.working, .ready] {
        tree.move("dial") { $0.state = state }
        #expect(tree.news(since: before) == nil)
        before = tree
    }
    tree.move("dial") { ($0.state, $0.note) = (.stuck, "No pull request.") }
    #expect(tree.news(since: before) == "“dial” is stuck: No pull request.")
    #expect(tree.news(since: tree) == nil)
    before = tree
    tree.move("dial") { $0.state = .merged }
    #expect(tree.news(since: before)?.contains("Every task is merged") == true)
}

/// From the user's words to a merged task: nothing starts before the OK, the second task waits for the first one's
/// merge, and the agent hears of the one that ends with no pull request.
@Test func aTreeWorksThroughItsTasks() async throws {
    _ = fakeGh
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    for (key, value) in [
        (SettingKeys.overviewTalk.key, "everywhere"), (SettingKeys.overviewAgent.key, "fake"),
        (SettingKeys.defaultAgent.key, "fake")
    ] { _ = try r.d.settings.set(key, .string(value)) }
    let path = r.repo.path, origin = tmp().path, trees = r.d.follows.trees
    func git(_ args: String...) throws { try Git.run(args, cwd: path, remotes: .none) }
    try "/.gh-says\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    try git("init", "-q", "--bare", origin)
    try git("remote", "add", "origin", origin)
    try git("push", "-q", "-u", "origin", "main")
    func says(_ what: String, _ answer: String, in folder: String) throws {
        let says = URL(fileURLWithPath: folder).appendingPathComponent(".gh-says")
        try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
        try answer.write(to: says.appendingPathComponent(what), atomically: true, encoding: .utf8)
    }
    func pull(_ state: String) -> String {
        """
        {"author":{"login":"ada"},"headRefName":"split","headRefOid":"abc","isDraft":false,"number":12,
        "state":"\(state)","title":"Split","url":"https://github.com/o/r/pull/12","body":"","baseRefName":"main",
        "mergeStateStatus":"CLEAN","statusCheckRollup":[]}
        """
    }

    let new = try await r.c.call(TreeNew(repoId: r.repo.id, words: "The best tide chart is a dial"))
    let overview = try #require(try r.d.store.overviewSession())
    #expect(
        try await waitFor(10) {
            try await r.c.call(SessionRead(id: overview.id)).contains(String(new.id.prefix(8)))
        })
    _ = try await r.c.call(SessionHook(id: overview.id, event: "done"))   // news waits for the end of its turn
    _ = try await r.c.call(TreePut(id: new.id, task: "split", title: "Split", words: "Split it.", done: "Two files."))
    let ready = try await r.c.call(
        TreePut(id: new.id, task: "dial", title: "Dial", words: "Draw it.", done: "A dial.", needs: ["split"]))
    func now(_ task: String) throws -> TreeTask { try #require(try r.d.store.tree(new.id)?[task]) }
    /// Kelp's own look, every few seconds, may come first.
    func until(_ task: String, _ state: TreeTask.State) async throws {
        #expect(
            try await waitFor(20) {
                await trees.look(new.id, following: r.d.follows)
                return try now(task).state == state && now(task).chat != nil
            }, "\(task) isn't \(state)")
    }
    await trees.look(new.id, following: r.d.follows)
    #expect(try now("split").state == .planned)

    try git("remote", "set-url", "origin", "https://nonexistent.invalid/r.git")
    _ = try await r.c.call(TreeAllow(id: new.id, revision: ready.revision))
    await trees.look(new.id, following: r.d.follows)
    #expect(try now("split").state == .planned)   // offline, it would start from an old base
    try git("remote", "set-url", "origin", origin)
    try await until("split", .working)
    let split = try now("split"), first = try #require(split.chat)
    #expect(try now("dial").state == .planned)
    let folder = try #require(try r.d.store.worktree(split.worktreeId ?? "")?.path)
    #expect(folder != path)
    #expect(
        try await waitFor(10) { try await r.c.call(SessionRead(id: first)).contains("It is done when: Two files.") })

    try says("pr-list", "[\(pull("OPEN"))]", in: folder)
    try says("pr-view", pull("OPEN"), in: folder)
    _ = try await r.c.call(SessionHook(id: first, event: "done"))
    #expect(try await waitFor(5) { r.d.sessions.existing(first)?.snapshot.status == .done })
    try await until("split", .ready)
    #expect(try now("split").number == 12)
    #expect(try now("dial").state == .planned)   // ready isn't merged

    for place in [folder, path] { try says("pr-view", pull("MERGED"), in: place) }
    await r.d.follows.look(first)
    try await until("split", .merged)
    try await until("dial", .working)

    let second = try #require(try now("dial").chat)
    try says("pr-list", "[]", in: try #require(try r.d.store.worktree(now("dial").worktreeId ?? "")?.path))
    _ = try await r.c.call(SessionHook(id: second, event: "done"))
    #expect(try await waitFor(5) { r.d.sessions.existing(second)?.snapshot.status == .done })
    try await until("dial", .stuck)
    #expect(
        try await waitFor(10) {
            try await r.c.call(SessionRead(id: overview.id)).contains("“dial” is stuck")
        })
}

/// Two looks at once start a task once, and a task Kelp took but never started, as it ended just then, is begun again.
@Test func aTaskIsStartedOnce() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.defaultAgent.key, .string("fake"))
    var tree = TaskTree(repoId: r.repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Draw it.", done: "It shows."))
    try tree.allow(seen: tree.revision)
    tree.move("dial") { $0.state = .working }
    let id = try r.d.store.save(tree).id
    @Sendable func look() async throws -> TreeTask? {
        await r.d.follows.trees.look(id, following: r.d.follows)
        return try r.d.store.tree(id)?["dial"]
    }
    // Making its folder takes a while, and all that time the others look on.
    try await withThrowingTaskGroup { group in
        for _ in 0..<4 { group.addTask { _ = try await waitFor(20) { try await look()?.chat != nil } } }
        try await group.waitForAll()
    }
    #expect(try await look()?.state == .working)
    #expect(try r.d.store.sessions().filter { $0.title == "Dial" }.count == 1)
}

/// The user holds a tree, answers its question, which the agent is told, and ends it. A goal nobody could split leaves
/// no tree behind.
@Test func theUserHoldsAnswersAndEndsATree() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    await #expect(throws: RPCError.self) {   // Agents Overview can't be talked to
        try await r.c.call(TreeNew(repoId: r.repo.id, words: "A dial"))
    }
    #expect(try await r.c.call(TreeList()).isEmpty)
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let id = try r.d.store.save(TaskTree(repoId: r.repo.id, words: "A dial")).id
    await #expect(throws: RPCError.self) { try await r.c.call(TreeTurn(id: id, state: .running)) }   // no OK yet
    for task in ["dial", "night"] {
        _ = try await r.c.call(TreePut(id: id, task: task, title: task, words: "Build it.", done: "It shows."))
    }
    let asked = try await r.c.call(
        TreeAsk(id: id, text: "Dark blue or black?", choices: ["Dark blue", "Black"], holds: ["night"]))
    #expect(try await r.c.call(TreeAllow(id: id, revision: asked.revision)).startable.map(\.id) == ["dial"])
    #expect(try await r.c.call(TreeTurn(id: id, state: .paused)).startable.isEmpty)
    #expect(try await r.c.call(TreeAnswer(id: id, question: 1, words: "Black")).questions.first?.answer == "Black")
    // Kelp may have started the other one by now.
    #expect(try await r.c.call(TreeTurn(id: id, state: .running)).startable.map(\.id).contains("night"))
    #expect(
        try await waitFor(10) {
            guard let overview = try r.d.store.overviewSession() else { return false }
            return try await r.c.call(SessionRead(id: overview.id)).contains("“Dark blue or black?”: Black")
        })
    #expect(try await r.c.call(TreeDrop(id: id, task: "night"))["night"]?.state == .dropped)
    #expect(try await r.c.call(TreeTell(id: id, words: "A dial.")).told == "A dial.")
    await #expect(throws: RPCError.self) { try await r.c.call(TreeTurn(id: id, state: .done)) }
    #expect(try await r.c.call(TreeTurn(id: id, state: .stopped)).state == .stopped)
    await #expect(throws: RPCError.self) { try await r.c.call(TreeTurn(id: id, state: .running)) }
}

/// Agents Overview's agent changes a tree in any turn, as nothing of it starts without the user's OK. The OK, the
/// answers and the end are the user's, and other agents only read.
@Test func theTreesOKIsTheUsersAlone() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let overview = try await r.c.call(OverviewSend(text: "hello"))
    let other = try await r.c.call(SessionCreate(worktreeId: try await firstWorkspace(r).id, agent: "fake"))
    func may(_ method: any Answered, _ id: String) -> Bool {
        (try? r.d.allow(method, conn: -1, caller: .session(id))) != nil
    }
    let changes: [any Answered] = [
        TreePut(id: "t", task: "dial"), TreeDrop(id: "t", task: "dial"), TreeAsk(id: "t", text: "Which?"),
        TreeTell(id: "t", words: "A dial.")
    ]
    let theUsers: [any Answered] = [
        TreeNew(repoId: r.repo.id, words: "More"), TreeAllow(id: "t", revision: 1),
        TreeTurn(id: "t", state: .running), TreeAnswer(id: "t", question: 1, words: "Yes")
    ]
    let live = try #require(r.d.sessions.existing(overview.id))
    for users in [true, false] {
        live.state.withLock { users ? $0.kept.turnRights.userSent() : $0.kept.turnRights.reportSent() }
        #expect(changes.filter { !may($0, overview.id) }.map { type(of: $0).name } == [])
        #expect(theUsers.filter { may($0, overview.id) }.map { type(of: $0).name } == [])
    }
    #expect((changes + theUsers).filter { may($0, other.id) }.map { type(of: $0).name } == [])
    #expect(may(TreeList(), other.id) && may(TreeList(), overview.id))
}
