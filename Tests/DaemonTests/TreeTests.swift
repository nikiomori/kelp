import Agents
import Core
import Foundation
import GitKit
import Testing
import os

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

private let followed = chat(.done, follow: .watching)

/// Whether the agent in Agents Overview gets to read `words`.
private func managerReads(_ words: String, _ r: World) async throws -> Bool {
    try await waitFor(10) {
        guard let manager = try r.d.store.overviewSession() else { return false }
        return try await r.c.call(SessionRead(id: manager.id)).contains(words)
    }
}

/// What `gh` answers in `folder`, for one of its commands ("pr-view").
func says(_ what: String, _ answer: String, in folder: String) throws {
    let says = URL(fileURLWithPath: folder).appendingPathComponent(".gh-says")
    try FileManager.default.createDirectory(at: says, withIntermediateDirectories: true)
    try answer.write(to: says.appendingPathComponent(what), atomically: true, encoding: .utf8)
}
func pull(_ state: String, made: String = "2100-01-01T00:00:00Z", head: String = "abc") -> String {
    """
    {"author":{"login":"ada"},"headRefName":"split","headRefOid":"\(head)","isDraft":false,"number":12,
    "state":"\(state)","title":"Split","url":"https://github.com/o/r/pull/12","body":"","baseRefName":"main",
    "mergeStateStatus":"CLEAN","statusCheckRollup":[],"createdAt":"\(made)"}
    """
}

@Test(
    arguments: [
        (chat(.idle), nil, TreeTask.Seen.nothing), (chat(.working), nil, .nothing), (chat(.waiting), nil, .nothing),
        (chat(.done), nil, .ended), (chat(.paused), nil, .ended),
        (chat(.done, limit: true), nil, .nothing),   // it goes on once the limit is back
        (chat(.exited), nil, .stuck("Its agent stopped before it had a pull request.")),
        (nil, nil, .stuck("Its chat is gone.")),
        (followed, nil, .followed(followed.follow!)), (followed, 12, .followed(followed.follow!)),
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
    _ = try r.d.settings.set(SettingKeys.overviewMerges.key, .bool(false))   // the user merges here
    let path = r.repo.path, origin = tmp().path, trees = r.d.follows.trees
    func git(_ args: String...) throws { try Git.run(args, cwd: path, remotes: .none) }
    try "/.gh-says\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    try git("init", "-q", "--bare", origin)
    try git("remote", "add", "origin", origin)
    try git("push", "-q", "-u", "origin", "main")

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
    _ = try await r.c.call(ProjectKnow(repoId: r.repo.id, told: "Never change the colours"))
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
        try await waitFor(10) {
            let told = try await r.c.call(SessionRead(id: first))
            return told.contains("It is done when: Two files.") && told.contains("- Never change the colours")
        })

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

/// A tree with one task, stuck, whose chat is `theirs`, in a daemon that isn't started, so only the test looks at it.
private func stuck(on theirs: Session, number: Int? = nil) throws -> (d: Daemon, tree: TaskTree, path: String) {
    let d = try Daemon(root: tmp()), path = try makeRepo()
    let repo = try d.store.save(Repo(name: "tide", path: path))
    try d.store.save(theirs)
    var tree = TaskTree(repoId: repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Draw it.", done: "It shows."))
    try tree.allow(seen: tree.revision)
    tree.move("dial") {
        ($0.state, $0.note, $0.chat, $0.number) = (.stuck, "It has no open pull request.", theirs.id, number)
    }
    return (d, try d.store.save(tree), path)
}
/// `d`'s trees with nobody to start or to tell, as they are when it has just begun.
private func quiet(_ d: Daemon) -> Trees {
    Trees(
        d.forges,
        .init(live: d.sessions.live, start: { _, _, _ in throw RPCError.updating }, ask: { _ in }, wake: { _ in }))
}

/// A stuck task goes on by itself once its chat has a pull request after all, or somebody opened that again or merged
/// it, and no longer says why it was stuck.
@Test(
    arguments: [
        (PRFollow.State.watching, nil, TreeTask.State.working), (.ready, nil, .ready), (nil, "OPEN", .ready),
        (nil, "MERGED", .merged)
    ] as [(PRFollow.State?, String?, TreeTask.State)])
func aStuckTaskGoesOnWithItsPullRequest(follow: PRFollow.State?, onGitHub: String?, state: TreeTask.State) async throws
{
    _ = fakeGh
    let (d, tree, path) = try stuck(on: chat(.done, follow: follow), number: onGitHub.map { _ in 12 })
    if let onGitHub { try says("pr-view", pull(onGitHub), in: path) }
    await quiet(d).look(tree.id, following: d.follows)
    let task = try #require(try d.store.tree(tree.id)?["dial"])
    #expect(task.state == state && task.number == 12 && task.note == nil)
}

/// The user may merge a task's pull request before Kelp's next look, or before Kelp saw it at all. The task is merged
/// either way, and not stuck for want of an open one. One from before its folder was made is another task's.
@Test(
    arguments: [
        ("OPEN", "2100-01-01T00:00:00Z", TreeTask.State.ready), ("MERGED", "2100-01-01T00:00:00Z", .merged),
        ("MERGED", "2026-01-01T00:00:00Z", .stuck), ("CLOSED", "2100-01-01T00:00:00Z", .stuck)
    ])
func aTaskMergedAtOnceIsMerged(onGitHub: String, made: String, state: TreeTask.State) async throws {
    _ = fakeGh
    var theirs = chat(.done)
    let (d, tree, path) = try stuck(on: theirs), trees = quiet(d)
    theirs.worktreeId = try d.store.save(Worktree(repoId: tree.repoId, branch: "main", path: path)).id
    try d.store.save(theirs)
    func looked() async throws -> TreeTask? {
        await trees.look(tree.id, following: d.follows)
        return try d.store.tree(tree.id)?["dial"]
    }
    for (what, said) in [("pr-list", "[\(pull(onGitHub, made: made))]"), ("pr-view", pull(onGitHub, made: made))] {
        try says(what, said, in: path)
    }
    let task = try await looked()
    #expect(task?.state == state && task?.number == (state == .stuck ? nil : 12))
    guard state == .ready else { return }
    try says("pr-view", pull("MERGED"), in: path)
    d.follows.stop(theirs.id)   // as Merge in the window ends it
    #expect(try await looked()?.state == .merged)
}

/// Merge ends the following, and the goal is looked at then: what was built on the task starts without waiting for the
/// next round.
@Test func aGoalIsLookedAtAsSoonAsAFollowingEnds() async throws {
    _ = fakeGh
    var theirs = chat(.done, follow: .ready)
    var (d, tree, path) = try stuck(on: theirs)
    theirs.worktreeId = try d.store.save(Worktree(repoId: tree.repoId, branch: "main", path: path)).id
    try d.store.save(theirs)
    tree.move("dial") { ($0.state, $0.note) = (.working, nil) }
    try tree.add(.init(id: "later", title: "Later", words: "Draw more.", done: "It shows."))   // so the goal isn't over
    try d.store.save(tree)
    try says("pr-view", pull("MERGED"), in: path)
    let now = Date(), goal = tree.id
    func reaches(_ state: TreeTask.State, at time: Date) async throws -> Bool {
        try await waitFor(10) {
            d.follows.trees.tick(now: time, following: d.follows)
            return try d.store.tree(goal)?["dial"]?.state == state
        }
    }
    #expect(try await reaches(.ready, at: now))
    d.follows.stop(theirs.id)
    #expect(try await reaches(.merged, at: now.addingTimeInterval(1)))
}

/// GitHub may stop answering between the two questions Kelp asks it. That says nothing of the task: the next look asks.
@Test func aMergedTaskIsNotStuckBecauseGitHubWentQuiet() async throws {
    _ = fakeGh
    var theirs = chat(.done)
    var (d, tree, path) = try stuck(on: theirs)
    let trees = quiet(d), merged = "[\(pull("MERGED"))]"
    tree.move("dial") { ($0.state, $0.note) = (.working, nil) }
    tree = try d.store.save(tree)
    theirs.worktreeId = try d.store.save(Worktree(repoId: tree.repoId, branch: "main", path: path)).id
    try d.store.save(theirs)
    try says("pr-list", merged, in: path)
    try says("pr-list-then", "the line went dead", in: path)
    await trees.look(tree.id, following: d.follows)
    #expect(try d.store.tree(tree.id)?["dial"]?.state == .working)
    try says("pr-list", merged, in: path)
    await trees.look(tree.id, following: d.follows)
    #expect(try d.store.tree(tree.id)?["dial"]?.state == .merged)
}

/// A stuck task costs GitHub a look now and then, not one every few seconds.
@Test func aStuckTaskIsLookedAtLessOften() async throws {
    var theirs = chat(.waiting)
    let (d, tree, _) = try stuck(on: theirs), trees = quiet(d)
    func state(_ trees: Trees) async throws -> TreeTask.State? {
        await trees.look(tree.id, following: d.follows)
        return try d.store.tree(tree.id)?["dial"]?.state
    }
    #expect(try await state(trees) == .stuck)
    theirs.follow = chat(.done, follow: .ready).follow
    try d.store.save(theirs)
    #expect(try await state(trees) == .stuck)
    #expect(try await state(quiet(d)) == .ready)   // one that hasn't looked yet does
}

/// A task's agent knows what the user answered about its part and about the whole, and nothing of the others' parts.
@Test func aTasksAgentIsToldTheAnswers() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    for id in ["dial", "night"] { try tree.add(.init(id: id, title: id, words: "Build it.", done: "It shows.")) }
    let night = try #require(tree["night"])
    #expect(
        tree.prompt(for: night).contains(
            "The user wrote: “A dial”\n\n<kelp-told>\nIt is done when: It shows.\n\nThis is one part of"))
    for (text, holds) in [
        ("Dark blue or black?", ["night"]), ("Which font?", ["dial"]), ("Seconds too?", []), ("A sound?", [])
    ] as [(String, [String])] { try tree.ask(text, choices: [], holds: holds) }
    for (question, words) in [(1, "Black"), (2, "Thin"), (3, "No")] { try tree.answer(question, words) }
    let told = tree.prompt(for: night)
    #expect(told.contains("The user was asked “Dark blue or black?” and answered: Black\n"))
    #expect(told.contains("The user was asked “Seconds too?” and answered: No\n\n"))
    #expect(!told.contains("Which font?") && !told.contains("A sound?"))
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
    let drawn = try await r.c.call(TreeLand(id: id, task: "dial", lands: .draft))
    #expect(drawn["dial"]?.lands == .draft && drawn["night"]?.lands == nil && drawn.revision == asked.revision)
    // With the OK, in one step, one task goes out and one question gets its answer.
    _ = try await r.c.call(TreePut(id: id, task: "sound", title: "Sound", words: "Play it.", done: "It rings."))
    let more = try await r.c.call(TreeAsk(id: id, text: "Seconds too?"))
    await #expect(throws: RPCError.self) {
        try await r.c.call(TreeAllow(id: id, revision: asked.revision, without: ["sound"]))   // it changed since
    }
    let begun = try await r.c.call(
        TreeAllow(id: id, revision: more.revision, without: ["sound"], answers: [2: "No"]))
    #expect(begun.startable.map(\.id) == ["dial"] && begun["sound"]?.state == .dropped)
    #expect(try await r.c.call(TreeTurn(id: id, state: .paused)).startable.isEmpty)
    #expect(try await r.c.call(TreeAnswer(id: id, question: 1, words: "Black")).questions.first?.answer == "Black")
    // Kelp may have started the other one by now.
    #expect(try await r.c.call(TreeTurn(id: id, state: .running)).startable.map(\.id).contains("night"))
    // An answer comes as the user's own message, and says what it is about.
    for answer in [
        "This answers “Seconds too?”, about the task tree", "This answers “Dark blue or black?”, about “night”"
    ] { #expect(try await managerReads(answer, r)) }
    #expect(try await r.c.call(TreeDrop(id: id, task: "night"))["night"]?.state == .dropped)
    #expect(try await r.c.call(TreeTell(id: id, words: "A dial.")).told == "A dial.")
    await #expect(throws: RPCError.self) { try await r.c.call(TreeTurn(id: id, state: .done)) }
    #expect(try await r.c.call(TreeTurn(id: id, state: .stopped)).state == .stopped)
    await #expect(throws: RPCError.self) { try await r.c.call(TreeTurn(id: id, state: .running)) }
}

/// Agents Overview's agent changes a tree in any turn, as nothing of it starts without the user's OK. It begins one,
/// and has a draft drawn again, only when the user has just written. The OKs, the answers and the end are the user's.
/// Other agents only read, but for the draft of their own task.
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
        TreeTell(id: "t", words: "A dial."), TreeName(id: "t", title: "A dial"), TreeReview(id: "t", task: "dial"),
        TreeJudge(id: "t", task: "dial", commit: "0123456", right: true, words: "It is there"),
        OverviewSuggest(repoId: r.repo.id, title: "A dial", why: "It reads faster.", words: "Draw a dial")
    ]
    let theUsers: [any Answered] = [
        TreeNew(repoId: r.repo.id, words: "More"), TreeAllow(id: "t", revision: 1),
        TreeTurn(id: "t", state: .running), TreeAnswer(id: "t", question: 1, words: "Yes"),
        TreeSay(id: "t", words: "Bigger"), TreeLand(id: "t", task: "dial", lands: .pull),
        TreeApprove(id: "t", task: "dial", draft: 1), OverviewSettle(id: "i", yes: true)
    ]
    let onTheirWord: [any Answered] = [
        TreeBegin(repoId: r.repo.id, title: "Two things", words: "Do both"),
        TreeRevise(id: "t", task: "dial", words: "Smaller"),
        ProjectKnow(repoId: r.repo.id, told: "Never change the colours")
    ]
    let draft = TreeDraft(words: "This?", options: [.init(name: "A")])
    let live = try #require(r.d.sessions.existing(overview.id))
    for users in [true, false] {
        live.state.withLock { users ? $0.kept.turnRights.userSent() : $0.kept.turnRights.reportSent() }
        #expect(changes.filter { !may($0, overview.id) }.map { type(of: $0).name } == [])
        #expect(theUsers.filter { may($0, overview.id) }.map { type(of: $0).name } == [])
        #expect(onTheirWord.filter { may($0, overview.id) }.count == (users ? onTheirWord.count : 0))
    }
    #expect(may(TreeShow(session: other.id, draft: draft), other.id))   // its own, which the task is looked up by
    #expect(!may(TreeShow(session: other.id, draft: draft), overview.id))
    let proof = TreeProof(after: "/after.png")
    #expect(may(TreeProve(session: other.id, proof: proof), other.id))
    #expect(!may(TreeProve(session: other.id, proof: proof), overview.id))
    #expect(may(TreeMain(session: other.id), other.id) && !may(TreeMain(session: other.id), overview.id))
    #expect((changes + theUsers + onTheirWord).filter { may($0, other.id) }.map { type(of: $0).name } == [])
    #expect(may(TreeList(), other.id) && may(TreeList(), overview.id))
    #expect(may(ProjectPage(repoId: r.repo.id), other.id) && may(ProjectPage(repoId: r.repo.id), overview.id))
}

/// The window hears of each change, whoever made it, and the user's words about a tree reach its agent with the tree's
/// number. A goal that goes on from one that is over names that one.
@Test func theWindowHearsOfATreeAndItsAgentOfTheUsersWords() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let heard = OSAllocatedUnfairLock<[TaskTree]>(initialState: [])
    r.c.onEvent = { event in if let event = event as? TreesEvent { heard.withLock { $0 = event.trees } } }
    func agentReads(_ words: String) async throws -> Bool { try await managerReads(words, r) }
    let id = try await r.c.call(TreeNew(repoId: r.repo.id, words: "The best tide chart is a dial")).id
    #expect(try await waitFor(5) { heard.withLock { $0.map(\.name) } == ["The best tide chart is a dial"] })
    #expect(try await agentReads(String(id.prefix(8))))
    #expect(try await r.c.call(TreeName(id: id, title: "A dial")).name == "A dial")
    #expect(try await waitFor(5) { heard.withLock { $0.map(\.name) } == ["A dial"] })
    await #expect(throws: RPCError.self) { try await r.c.call(TreeName(id: id, title: " ")) }

    let asked = try await r.c.call(TreeSay(id: id, words: "Bigger numbers")).asked
    #expect(asked != nil)
    #expect(try await agentReads("Bigger numbers"))
    // Its number and no more: the name is the agent's own, and would read as the user's words.
    #expect(try await agentReads("This is about the task tree \(id.prefix(8))."))
    // A name is a line that fits a row, whatever the agent gave it.
    let long = try await r.c.call(TreeName(id: id, title: "A dial\nwith " + String(repeating: "9", count: 100)))
    #expect(long.name == "A dial with " + String(repeating: "9", count: 68))
    _ = try await r.c.call(TreeSay(id: id, words: ""))
    #expect(try await agentReads("Plan again what hasn't started."))
    _ = try await r.c.call(TreeTurn(id: id, state: .stopped))
    await #expect(throws: RPCError.self) { try await r.c.call(TreeSay(id: id, words: "More")) }
    _ = try await r.c.call(TreeNew(repoId: r.repo.id, words: "Seconds too", after: id))
    #expect(try await agentReads("It goes on from the tree \(id.prefix(8))"))
}

/// The window hears that a goal is gone: one its agent couldn't be asked to plan, and those of a project taken out of
/// Kelp. A look that finds nothing new tells it nothing.
@Test func theWindowHearsOnlyOfWhatChanged() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    let heard = OSAllocatedUnfairLock<[[String]]>(initialState: [])
    r.c.onEvent = { event in
        if let event = event as? TreesEvent { heard.withLock { $0.append(event.trees.map(\.name)) } }
    }
    await #expect(throws: RPCError.self) {   // Agents Overview can't be talked to
        try await r.c.call(TreeNew(repoId: r.repo.id, words: "A dial"))
    }
    #expect(try await waitFor(5) { heard.withLock(\.self) == [[]] })

    let theirs = try r.d.store.save(chat(.done, follow: .watching))
    var tree = TaskTree(repoId: r.repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Draw it.", done: "It shows."))
    try tree.allow(seen: tree.revision)
    tree.move("dial") { ($0.state, $0.chat, $0.number) = (.working, theirs.id, 12) }
    let id = try r.d.store.save(tree).id
    for _ in 0..<2 { await r.d.follows.trees.look(id, following: r.d.follows) }
    _ = try await r.c.call(TreeName(id: id, title: "Harbour"))   // had the looks told, that would have come first
    #expect(try await waitFor(5) { heard.withLock(\.count) > 1 })
    #expect(heard.withLock(\.self) == [[], ["Harbour"]])

    _ = try await r.c.call(RepoRemove(id: r.repo.id))
    #expect(try await waitFor(5) { heard.withLock(\.self) == [[], ["Harbour"], []] })
}
