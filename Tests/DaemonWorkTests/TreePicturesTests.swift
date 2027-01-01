import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// The pictures the user shows with their words: kept by Kelp, given to the manager, and to the agents of the tasks.

private let fake = {
    var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    fake.quietSeconds = 3600   // it is done when the test says so, not when it falls quiet
    return fake
}()

/// A goal whose task has a draft waiting, with hands that note what they were given.
private struct Shown {
    let d: Daemon, trees: Trees, goal: String, files: URL
    let asked = OSAllocatedUnfairLock<[String]>(initialState: []),
        told = OSAllocatedUnfairLock<[String]>(initialState: []),
        news = OSAllocatedUnfairLock<[String]>(initialState: [])
    let refuses = OSAllocatedUnfairLock(initialState: false)

    init() throws {
        d = try Daemon(root: tmp())
        files = tmp()
        let repo = try d.store.save(Repo(name: "tide", path: try makeRepo()))
        let theirs = try d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
        var tree = TaskTree(repoId: repo.id, words: "Let people share a station")
        try tree.add(.init(id: "share", title: "Share", words: "Draw it.", done: "It is shared."))
        try tree.land("share", .draft)
        try tree.allow(seen: tree.revision)
        tree.move("share") { ($0.state, $0.chat, $0.worktreeId) = (.working, theirs.id, "w") }
        try tree.show(TreeDraft(words: "Where?", options: [.init(name: "At the top")]), of: "share")
        goal = try d.store.save(tree).id
        let (asked, told, news, refuses) = (asked, told, news, refuses)
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live, start: { _, _, _ in throw RPCError.updating },
                ask: { words in
                    if refuses.withLock({ $0 }) { throw RPCError.refused("Agents Overview asks you something.") }
                    asked.withLock { $0.append(words) }
                }, wake: { words in news.withLock { $0.append(words) } },
                hand: { words, _ in told.withLock { $0.append(words) } },
                drafts: files.appendingPathComponent("drafts")))
    }
    func tree() throws -> TaskTree { try #require(try d.store.tree(goal)) }
    func file(_ name: String) throws -> String {
        let url = files.appendingPathComponent(name)
        try Data(name.utf8).write(to: url)
        return url.path
    }
    /// The files there are in Kelp's folder for this goal.
    func kept() -> [String] {
        let all = FileManager.default.enumerator(atPath: files.appendingPathComponent("drafts/\(goal)").path)
        return (all?.allObjects as? [String] ?? []).filter { $0.contains(".") }
    }
    func say(_ words: String, _ files: [String]) throws {
        _ = try TreeSay(id: goal, words: words, task: "share", files: files).say(about: "share", trees)
    }
}

/// What the user says of a draft goes with its pictures to the manager and on to the task's agent, from Kelp's copies,
/// once each. They may send pictures alone.
@Test func picturesGoWithWhatIsSaidOfADraft() throws {
    let r = try Shown()
    let sea = try r.file("the sea.png"), photo = try r.file("photo.heic")
    try r.say("Like this", [sea, photo])
    for path in [sea, photo] { try FileManager.default.removeItem(atPath: path) }
    let kept = try #require(try r.tree()["share"]?.talk?.last?.files)
    #expect(try kept.map { try String(contentsOfFile: $0, encoding: .utf8) } == ["the sea.png", "photo.heic"])
    let asked = SentPictures(try #require(r.asked.withLock { $0.last }))
    #expect(asked.files == kept && asked.words.hasPrefix("Like this\n\nThis is about draft 1 of “share”"))

    _ = try TreeRevise(id: r.goal, task: "share", words: "As blue as that.").handle(r.trees)
    let told = SentPictures(try #require(r.told.withLock { $0.last }))
    #expect(told.files == kept && told.words.contains("The user said: Like this\n\nAs blue as that."))
    #expect(told.words.hasSuffix("The pictures this begins with came from the user."))

    _ = try r.trees.change(r.goal) {
        try $0.show(TreeDraft(words: "Now?", options: [.init(name: "Blue")]), of: "share")
    }
    try r.say(" ", [try r.file("more.png")])
    #expect(SentPictures(r.asked.withLock { $0.last } ?? "").words.hasPrefix("(They sent only the picture.)\n\n"))
    _ = try TreeRevise(id: r.goal, task: "share", words: "Look.").handle(r.trees)
    let last = SentPictures(try #require(r.told.withLock { $0.last }))
    #expect(try last.files == r.tree()["share"]?.talk?.compactMap(\.files).last && last.files != kept)
}

/// Nothing stays behind of words that weren't taken: not the words, and no copy of their pictures.
@Test func picturesOfRefusedWordsAreNotKept() throws {
    let r = try Shown(), sea = try r.file("sea.png")
    for odd in [["/nowhere.png"], [sea, try r.file("run.sh")], [sea, "/dev/zero"]] {
        #expect(throws: RPCError.self) { try r.say("Like this", odd) }
    }
    #expect(throws: RPCError.self) { try r.say(" ", []) }
    #expect(r.asked.withLock { $0 }.isEmpty)
    r.refuses.withLock { $0 = true }
    #expect(throws: RPCError.self) { try r.say("Like this", [sea]) }
    #expect(try r.tree()["share"]?.talk?.isEmpty != false && r.kept() == [])
}

/// An answer to the manager's question is the user's own message to it, with the pictures, and it stays with the tasks
/// that waited for it. While the manager can't be written to, the answer comes as news.
@Test(arguments: [false, true]) func anAnswerIsTheUsersOwnMessage(refused: Bool) throws {
    let r = try Shown(), sea = try r.file("sea.png")
    _ = try r.trees.change(r.goal) { try $0.ask("Which blue?", choices: [], holds: ["share"]) }
    r.refuses.withLock { $0 = refused }
    let kept = try r.trees.keeping([sea], in: r.goal) { try $0.answer(1, "This one", $1) }
    r.trees.tellAnswer(1, of: kept.tree)
    let said = SentPictures((refused ? r.news : r.asked).withLock { $0.last } ?? "")
    #expect(said.files == kept.kept && said.files.count == 1)
    #expect(
        said.words.hasPrefix(
            refused
                ? "<kelp from=\"Task tree \(r.goal.prefix(8))\" status=\"news\">\nThe user answered “Which blue?”: This one"
                : "This one\n\nThis answers “Which blue?”, about “share” in the task tree \(r.goal.prefix(8))."))
    #expect((refused ? r.asked : r.news).withLock { $0 }.isEmpty)
    let tree = try r.tree(), task = try #require(tree["share"])
    #expect(tree.pictures(for: task) == said.files, "once, though it is said of the draft as well")
    #expect(tree.prompt(for: task).contains("The user was asked “Which blue?” and answered: This one"))
    var other = task
    other.id = "dial"
    (other.talk, other.drafts) = (nil, nil)
    #expect(tree.pictures(for: other) == [])
}

/// A task's agent is shown the pictures with what it is told. One on a server only hears that there are some.
@Test(
    arguments: [
        ([], false, "Draw it."), (["/a b.png"], false, #"/a\ b.png Draw it."#), (["/a.png"], true, "Draw it.")
    ] as [([String], Bool, String)])
func aTasksAgentIsShownThem(files: [String], onHost: Bool, begins: String) {
    let text = Trees.showing(files, "Draw it.", onHost: onHost)
    #expect(text.hasPrefix(begins) && text.contains("can't be opened on this server") == onHost)
    #expect(files.isEmpty == (text == begins))
}

/// The pictures of a wish wait for the goal made of it, also while the manager first asks something. Once a goal has
/// them, the next message begins with none.
@Test func theWishsPicturesWaitForItsGoal() throws {
    let file = tmp().appendingPathComponent("sea.png")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: file)
    let now = Date(), wish = "\(ShellQuote.escapedPath(file.path)) Make it like this"
    var shown = ShownPictures()
    shown.sent(wish, now: now)
    shown.sent("In the tide project", now: now + 60)
    #expect(shown.take(now: now + 70) == [file.path] && shown.take(now: now + 80) == [file.path])
    shown.sent("And fix the typo", now: now + 90)
    #expect(shown.take(now: now + 95) == [])
    shown.sent(wish, now: now + 100)
    #expect(shown.take(now: now + 100 + ShownPictures.most + 1) == [])
    shown.sent(wish, now: now)
    shown.sent("Something else", now: now + ShownPictures.most + 1)
    #expect(shown.take(now: now + ShownPictures.most + 2) == [])
}

/// From the first message on, which starts the manager's chat: the goal it makes has the pictures of the wish, whatever
/// it writes down, and the task's agent begins with them. A goal the user begins in the window keeps theirs as well.
@Test func aGoalHasThePicturesOfItsWish() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    for (key, value) in [
        (SettingKeys.overviewTalk.key, "everywhere"), (SettingKeys.overviewAgent.key, "fake"),
        (SettingKeys.defaultAgent.key, "fake")
    ] { _ = try r.d.settings.set(key, .string(value)) }
    _ = try r.d.settings.set(SettingKeys.overviewLoad.key, .bool(false))   // however busy this Mac is
    let sea = r.root.appendingPathComponent("sea.png")
    try writePicture(to: sea, .png)
    let wish = "\(ShellQuote.escapedPath(sea.path)) Make it like this"
    let manager = try await r.c.call(OverviewSend(text: wish))
    #expect(
        try await waitFor(10) { try await r.c.call(SessionRead(id: manager.id)).contains("Make it like this") })
    let tree = try await r.c.call(TreeBegin(repoId: r.repo.id, title: "A sea", words: wish))
    #expect(tree.words == "Make it like this" && tree.files?.count == 1)
    let kept = try #require(tree.files?.first)
    #expect(kept.hasPrefix(Paths.drafts(in: r.d.root).path) && kept != sea.path)
    #expect(try Data(contentsOf: URL(fileURLWithPath: kept)) == Data(contentsOf: sea))
    #expect(try await r.c.call(TreeBegin(repoId: r.repo.id, title: "Alone", words: sea.path)).words == "Alone")

    let made = try await r.c.call(TreePut(id: tree.id, task: "sea", title: "Sea", words: "Draw it.", done: "It shows."))
    _ = try await r.c.call(TreeAllow(id: tree.id, revision: made.revision))
    #expect(
        try await waitFor(20) {
            await r.d.follows.trees.look(tree.id, following: r.d.follows)
            guard let chat = try r.d.store.tree(tree.id)?["sea"]?.chat else { return false }
            return try await r.c.call(SessionRead(id: chat)).contains(
                "The picture this begins with came from the user.")
        })

    let new = try await r.c.call(TreeNew(repoId: r.repo.id, words: "A dial", files: [sea.path]))
    #expect(new.words == "A dial" && new.files?.count == 1)
    let count = try r.d.store.trees().count
    await #expect(throws: RPCError.self) {
        try await r.c.call(TreeNew(repoId: r.repo.id, words: "A dial", files: ["/nowhere.png"]))
    }
    #expect(try r.d.store.trees().count == count)
}

/// After an answer the manager may have the draft drawn again, which a report never lets it.
@Test func anAnswerLetsTheManagerAct() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.overviewTalk.key, .string("everywhere"))
    _ = try r.d.settings.set(SettingKeys.overviewAgent.key, .string("fake"))
    let manager = try await r.c.call(OverviewSend(text: "hello"))
    var tree = TaskTree(repoId: r.repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Draw it.", done: "It shows."))
    try tree.ask("How dark?", choices: [], holds: ["dial"])
    try r.d.store.save(tree)
    func may() -> Bool {
        let revise = TreeRevise(id: tree.id, task: "dial", words: "Darker")
        return (try? r.d.allow(revise, conn: -1, caller: .session(manager.id))) != nil
    }
    let live = try #require(r.d.sessions.existing(manager.id))
    #expect(try await waitFor(10) { try await r.c.call(SessionRead(id: manager.id)).contains("hello") })
    live.state.withLock { $0.kept.turnRights.reportSent() }
    #expect(!may())
    _ = try await r.c.call(TreeAnswer(id: tree.id, question: 1, words: "As the sea"))
    #expect(try await waitFor(10) { may() })
}
