import Core
import Foundation
import GitKit
import TestSupport
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// The tasks of a project on a server: when Kelp connects to it, whom it asks, and what an agent there can tell it. The
// server is this Mac behind a stand-in ssh (`localSSH`), each with a name of its own, because the tests share one ssh.

private func beside(_ name: String) -> URL {
    URL(fileURLWithPath: localSSH).deletingLastPathComponent().appendingPathComponent(name)
}

/// A goal with one task in a project on a server, whose agents are only records.
private struct Afar {
    let d: Daemon, trees: Trees, host = "s" + UUID().uuidString.prefix(8).lowercased(), goal: String, place: String
    let attached = OSAllocatedUnfairLock<[String]>(initialState: []),
        told = OSAllocatedUnfairLock<[String]>(initialState: [])

    /// `today`: a chat began there today, `down`: no connection is open, `reachable`: one could be.
    init(today: Bool = true, down: Bool = true, reachable: Bool = true) throws {
        _ = localSSH
        d = try Daemon(root: tmp())
        let there = try makeRepo(), name = host
        if down { try Data().write(to: beside("down-" + name)) }
        if !reachable { try Data().write(to: beside("unreachable-" + name)) }
        let folder = d.root.appendingPathComponent("remote/\(name)/tide")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(RemoteHost(host: name, path: there)).write(
            to: folder.appendingPathComponent(RemoteHost.marker))
        let repo = try d.store.save(Repo(name: "tide", path: folder.path))
        let main = try d.store.save(Worktree(repoId: repo.id, branch: "main", path: folder.path))
        place = main.id
        var earlier = Session(cwd: folder.path, command: "fake", agent: "fake", status: .done)
        earlier.worktreeId = main.id
        if !today { earlier.createdAt = Date() - 2 * 86400 }
        try d.store.save(earlier)
        var tree = TaskTree(repoId: repo.id, words: "Rename the stations")
        try tree.add(.init(id: "names", title: "Names", words: "Rename.", done: "All are."))
        try tree.allow(seen: tree.revision)
        goal = try d.store.save(tree).id
        let (d, attached, told) = (d, attached, told)
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live,
                start: { _, _, _ in
                    try d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
                }, ask: { _ in }, wake: { words in told.withLock { $0.append(words) } },
                attach: { id in attached.withLock { $0.append(id) } }))
    }
    func end() {
        d.stop()
        for name in ["down-", "unreachable-"] {
            let file = beside(name + host)
            if FileManager.default.fileExists(atPath: file.path) { #expect(unlink(file.path) == 0) }
        }
    }
    @discardableResult func looked() async throws -> TaskTree {
        await trees.look(goal, following: d.follows)
        return try #require(try d.store.tree(goal))
    }
    /// Gives the task to a chat whose connection dropped.
    func lose() throws -> String {
        var chat = Session(cwd: "/", command: "fake", agent: "fake", status: .exited)
        (chat.tmux, chat.exitCode, chat.worktreeId) = ("t", 255, place)
        chat.createdAt = Date() - 2 * 86400
        try d.store.save(chat)
        #expect(chat.connectionLost)
        try d.store.change(tree: goal) { $0.move("names") { [chat] in ($0.state, $0.chat) = (.working, chat.id) } }
        return chat.id
    }
}

/// Kelp connects by itself only to a server that was connected today, and asks about any other. Without a network it
/// neither starts nor asks.
@Test(arguments: [
    // today, no connection open, reachable: the task starts, the user is asked
    (true, false, true, true, false), (false, false, true, true, false), (true, true, true, true, false),
    (false, true, true, false, true), (true, true, false, false, false)
])
func aTaskOnAServerStartsOnceItIsReached(
    today: Bool, down: Bool, reachable: Bool, starts: Bool, asks: Bool
) async throws {
    let afar = try Afar(today: today, down: down, reachable: reachable)
    defer { afar.end() }
    let tree = try await afar.looked()
    #expect((tree["names"]?.state == .working) == starts)
    #expect(tree.openQuestions.compactMap(\.connects) == (asks ? [afar.host] : []))
    #expect(try await afar.looked().questions.count == (asks ? 1 : 0))   // asked once
}

/// A yes connects at once. When that fails ssh's reason is the answer, and the question stays. Not Now starts nothing
/// and asks nothing more, and only that is told to the manager.
@Test func theUsersAnswerConnects() async throws {
    let afar = try Afar(today: false)
    defer { afar.end() }
    try await afar.looked()
    let away = beside("unreachable-" + afar.host)
    try Data().write(to: away)
    let error = #expect(throws: RPCError.self) {
        try TreeAnswer(id: afar.goal, question: 1, words: TaskTree.connect).handle(afar.d.follows)
    }
    #expect(error?.message.hasPrefix("Can't reach \(afar.host): ssh: Could not resolve") == true)
    #expect(try afar.d.store.tree(afar.goal)?.openQuestions.count == 1)
    #expect(unlink(away.path) == 0)
    _ = try TreeAnswer(id: afar.goal, question: 1, words: TaskTree.connect).handle(afar.d.follows)
    #expect(unlink(beside("down-" + afar.host).path) == 0)   // as it is with a real ssh once that connected
    #expect(try await afar.looked()["names"]?.state == .working)

    let no = try Afar(today: false)
    defer { no.end() }
    var tree = try await no.looked()
    _ = try no.trees.change(no.goal) { try $0.answer(1, TaskTree.notNow) }
    tree = try await no.looked()
    #expect(tree["names"]?.state == .planned && tree.openQuestions.isEmpty && tree.asksOK)
    no.trees.tellAnswer(1, of: tree)
    #expect(no.told.withLock { $0.count } == 1)
    tree.questions[0].answer = TaskTree.connect
    no.trees.tellAnswer(1, of: tree)
    #expect(no.told.withLock { $0.count } == 1)
}

/// The question goes by itself once the server is connected some other way.
@Test func aServerConnectedOtherwiseNeedsNoAnswer() async throws {
    let afar = try Afar(today: false)
    defer { afar.end() }
    #expect(try await afar.looked().openQuestions.count == 1)
    #expect(unlink(beside("down-" + afar.host).path) == 0)
    let tree = try await afar.looked()
    #expect(tree.questions.isEmpty)
    #expect(try await afar.looked()["names"]?.state == .working)
}

/// An agent whose connection dropped goes on there, so its task isn't stuck: it is attached to again as soon as the
/// server is connected, or once the user lets Kelp connect. After a Not Now nobody asks again.
@Test(arguments: [(true, 1, 0), (false, 0, 1)])
func anAgentWhoseConnectionDroppedIsTakenUpAgain(today: Bool, attached: Int, asked: Int) async throws {
    let afar = try Afar(today: today)
    defer { afar.end() }
    let chat = try afar.lose()
    let tree = try await afar.looked()
    #expect(tree["names"]?.state == .working && tree["names"]?.note == nil)
    #expect(afar.attached.withLock { $0 } == Array(repeating: chat, count: attached))
    #expect(tree.openQuestions.count == asked)
    #expect(afar.trees.places().first { $0.host == afar.host }?.working == 1)
    guard asked > 0 else { return }
    _ = try afar.trees.change(afar.goal) { try $0.answer(1, TaskTree.notNow) }
    #expect(try await afar.looked().questions.count == 1)
}

/// What is said to a chat whose connection dropped is kept for it, and what is said to one that ended isn't.
@Test func wordsForALostChatAreKept() async throws {
    let afar = try Afar()
    defer { afar.end() }
    let lost = try afar.lose()
    var over = Session(cwd: "/", command: "fake", agent: "fake", status: .exited)
    over.exitCode = 0
    try afar.d.store.save(over)
    for id in [over.id, lost] { afar.d.sessions.hand("Put it at the top", to: id) }
    #expect(try await waitFor(10) { try afar.d.store.db.read { try OwedInput.fetchCount($0) } == 1 })
    #expect(try afar.d.store.takeOwed(lost).map(\.text) == ["Put it at the top"])
    #expect(try afar.d.store.takeOwed(over.id).isEmpty)
}

/// A task's agent on a server shows its draft: its pictures are read there, and Kelp's copies go once it has its own.
@Test func anAgentOnAServerShowsItsDraft() async throws {
    let read = OSAllocatedUnfairLock<[String: String]>(initialState: [:])
    let page = try HostPage { method in
        let draft = (method as? TreeShow)?.draft, proof = (method as? TreeProve)?.proof
        let paths = [
            "option": draft?.options.first?.picture, "page": draft?.page, "after": proof?.after, "video": proof?.video
        ]
        for (name, path) in paths.compactMapValues(\.self) {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            read.withLock { $0[name] = URL(fileURLWithPath: path).pathExtension + " " + text }
        }
        return try .from(TaskTree(repoId: "r", words: "Let people share a station"))
    }
    defer { page.browser.end(page.session) }
    for (name, text) in ["top.png": "top", "it's.html": "whole", "after.png": "after", "share.mp4": "film"] {
        try Data(text.utf8).write(to: page.home.appendingPathComponent(name))
    }
    let shown = try await page.kelp([
        "tree", "draft", "Where does Share go?", "--option", "At the top", "--picture", "top.png", "--page", "it's.html"
    ])
    #expect(shown.status == 0 && shown.out.contains("Let people share a station"), "\(shown)")
    let proved = try await page.kelp(["tree", "prove", "--after", "after.png", "--video", "share.mp4"])
    #expect(proved.status == 0 && proved.out.isEmpty, "\(proved)")
    #expect(
        read.withLock { $0 } == [
            "option": "png top", "page": "html whole", "after": "png after", "video": "mp4 film"
        ])
    let calls = page.asked.withLock { $0.map(\.method) }
    let show = try #require(calls.first as? TreeShow), copy = try #require(show.draft.page)
    #expect(show.session == page.session && show.draft.words == "Where does Share go?")
    #expect(!FileManager.default.fileExists(atPath: copy))
    // A file that isn't there, words that make no draft, and what isn't a task's to do.
    for words in [["draft", "This?", "--picture", "none.png"], ["draft", "--picture", "top.png"], ["list"]] {
        let run = try await page.kelp(["tree"] + words)
        #expect(run.status != 0 && !run.err.isEmpty, "\(run)")
    }
    #expect(page.asked.withLock { $0.count } == 2)
}

/// `kelp tree main` on a server runs the tests there, in the agent's folder, and only what passed goes in.
@Test(arguments: [
    // the tests, what is printed, how often Kelp is asked, how it ends
    ("test -f here", "It is in main and pushed: 22222", 3, Int32(0)), ("false | cat", "The tests didn't pass", 1, 1),
    ("clash", "main changed the same lines. Resolve a.txt", 1, 1)
])
func anAgentOnAServerPutsItsWorkInMain(tests: String, says: String, asked: Int, status: Int32) async throws {
    let page = try HostPage { method in
        guard let main = method as? TreeMain else { throw RPCError.methodNotFound }
        guard tests != "clash" else { return try .from(TreeMain.Result(base: "main", conflicts: ["a.txt"])) }
        // Other work got in while the first commit was tested.
        let next = main.tested == nil ? "11111" : "22222"
        return try .from(TreeMain.Result(base: "main", commit: next, isIn: main.tested == next))
    }
    defer { page.browser.end(page.session) }
    try Data().write(to: page.home.appendingPathComponent("here"))
    let run = try await page.kelp(["tree", "main", tests])
    #expect(run.status == status && (run.out + run.err).contains(says), "\(run)")
    #expect(
        page.asked.withLock { $0.compactMap { $0.method as? TreeMain } }.map(\.tested)
            == [
                nil, "11111", "22222"
            ].prefix(asked).map(\.self))
}

/// kelpd answers a host's agent as its session's, so it may show its own task's work and nobody else's.
@Test func aServersAgentIsHeldToItsOwnTask() async throws {
    let (d, _, _) = try daemon()
    defer { d.stop() }
    let theirs = try d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
    let mine = try d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
    let proof = TreeProof(after: "/after.png")
    await expectRefusal { _ = try await d.answerFromHost(mine.id, TreeProve(session: theirs.id, proof: proof)) }
    await expectRefusal(says: "works on no task") {
        _ = try await d.answerFromHost(mine.id, TreeProve(session: mine.id, proof: proof))
    }
    await expectRefusal(says: "works on no task") {
        _ = try await d.answerFromHost(mine.id, TreeMain(session: mine.id))
    }
}

/// A finished task's workspace on a server is put away as one here is, while the server is connected.
@Test(arguments: [true, false]) func aFinishedWorkspaceOnAServerIsPutAway(connected: Bool) async throws {
    let (d, c, _) = try daemon(), host = "s" + UUID().uuidString.prefix(8).lowercased()
    defer { d.stop() }
    let (repo, _, there) = try await remoteProject(c, host: host)
    func git(_ args: String..., at folder: String) throws {
        try Git.run(["-c", "user.name=t", "-c", "user.email=t@t"] + args, cwd: folder, remotes: .none)
    }
    let origin = tmp().path
    try git("init", "-q", "--bare", origin, at: there)
    try git("remote", "add", "origin", origin, at: there)
    let made = try await c.call(WorktreeCreate(repoId: repo.id, branch: "names")).worktree
    let folder = try #require(d.remotes.of(made.path)?.path)
    try "names\n".write(toFile: folder + "/names", atomically: true, encoding: .utf8)
    try git("add", "names", at: folder)
    try git("commit", "-qm", "names", at: folder)
    try git("push", "-q", "origin", "names", at: folder)
    var chat = Session(worktreeId: made.id, cwd: made.path, command: "fake", agent: "fake", status: .paused)
    chat.argv = ["fake"]
    try d.store.save(chat)
    let down = beside("down-" + host)
    if !connected { try Data().write(to: down) }
    d.workspaces.headQueue.sync { d.workspaces.tidyBranch(made.id, finished: true) }
    #expect(try d.store.worktree(made.id)?.archived == connected)
    if !connected { #expect(unlink(down.path) == 0) }
}

/// The agent on a server can't open the draft's files, which are on this Mac.
@Test(arguments: [true, false]) func anAgentOnAServerIsToldNoPathOfThisMac(onHost: Bool) {
    var task = TreeTask(id: "share", title: "Share", words: "Draw it.", done: "It is shared.")
    var draft = TreeDraft(words: "Where?", options: [.init(name: "At the top", picture: "/drafts/top.png")])
    draft.number = 1
    task.drafts = [draft]
    let words = task.built(TreeDraftOK(draft: 1, option: "At the top", parts: []), onHost: onHost)
    #expect(words.contains("At the top") && words.contains("/drafts/top.png") != onHost)
}
