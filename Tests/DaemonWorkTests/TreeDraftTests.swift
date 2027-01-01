import Agents
import Core
import Foundation
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// A task's draft in the daemon: who may show and answer one, what each of them is told, and where its files go.

/// A goal with one task that is drawn first, at work in a chat that is only a record.
private struct Drawing {
    let d: Daemon, trees: Trees, goal: String, chat: String, files: URL
    let told = OSAllocatedUnfairLock<[String]>(initialState: []),
        asked = OSAllocatedUnfairLock<[String]>(initialState: [])
    let refusesWords = OSAllocatedUnfairLock(initialState: false)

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
        (goal, chat) = (try d.store.save(tree).id, theirs.id)
        let (told, asked, refuses) = (told, asked, refusesWords)
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live, start: { _, _, _ in throw RPCError.updating },
                ask: { words in
                    if refuses.withLock({ $0 }) { throw RPCError.refused("Agents Overview asks you something.") }
                    asked.withLock { $0.append(words) }
                }, wake: { _ in }, hand: { words, chat in told.withLock { $0.append("\(chat): \(words)") } },
                drafts: files.appendingPathComponent("drafts")))
    }
    func task() throws -> TreeTask { try #require(try d.store.tree(goal)?["share"]) }
    func file(_ name: String, _ text: String = "x") throws -> String {
        let url = files.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url.path
    }
    @discardableResult func show(_ words: String = "Where does Share go?", from session: String? = nil) throws
        -> TaskTree
    {
        let options = [
            TreeDraft.Option(name: "At the top", picture: try file("top.png", "top")),
            .init(name: "In the menu", picture: try file("menu.png", "menu"))
        ]
        let draft = TreeDraft(
            words: words, options: options,
            views: [.init(name: "With a long name", picture: try file("long.png", "long"))],
            page: try file("share.html"))
        return try TreeShow(session: session ?? chat, draft: draft).handle(trees)
    }
    func edit(_ change: (inout Session) -> Void) throws {
        var theirs = try #require(try d.store.session(chat))
        change(&theirs)
        try d.store.save(theirs)
    }
}

/// From the draft to the OK: the user's words go to the manager, its own to the agent, and the OK says what to build.
@Test func aDraftGoesThroughTheManagerToItsAgent() throws {
    let r = try Drawing()
    try r.show()
    #expect(try r.task().state == .drafted)
    _ = try TreeSay(id: r.goal, words: "Under the title").say(about: "share", r.trees)
    let about = "Under the title\n\nThis is about draft 1 of “share”, a task of the tree \(r.goal.prefix(8))."
    #expect(r.asked.withLock { $0 } == [about])
    #expect(r.told.withLock { $0 }.isEmpty)

    _ = try TreeRevise(id: r.goal, task: "share", words: "Put it under the title.").handle(r.trees)
    #expect(
        r.told.withLock { $0.last }?.hasPrefix(
            """
            \(r.chat): Change the draft before anything is built. The user said: Under the title

            Put it under the title.

            Then show it
            """) == true, "its agent gets the user's own words, not only what the manager made of them")
    #expect(try r.task().state == .working)
    try r.show("It is under the title now")
    _ = try TreeApprove(id: r.goal, task: "share", draft: 2, option: "In the menu").handle(r.trees)
    let last = try #require(r.told.withLock { $0.last }), kept = try #require(try r.task().drafts?.last)
    #expect(
        last.hasPrefix(
            "\(r.chat): The user said OK to draft 2, “In the menu”. It is in \(kept.options[1].picture ?? "-")"))
    #expect(last.contains("open the pull request as a draft"))
    #expect(try r.task().state == .working)
}

/// The files of a draft are kept when the agent's own are gone, a file Kelp can't show is refused, and those of a goal
/// that no list has any more go.
@Test func aDraftKeepsItsFiles() throws {
    let r = try Drawing(), old = r.files.appendingPathComponent("drafts/gone")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try r.show()
    for name in ["top.png", "menu.png", "long.png", "share.html"] {
        try FileManager.default.removeItem(at: r.files.appendingPathComponent(name))
    }
    let draft = try #require(try r.task().draft)
    #expect(
        try (draft.options + draft.views).map { try String(contentsOfFile: $0.picture ?? "", encoding: .utf8) }
            == ["top", "menu", "long"])
    #expect(draft.page?.hasSuffix("/page.html") == true && draft.page?.contains("/drafts/\(r.goal)/") == true)
    #expect(!FileManager.default.fileExists(atPath: old.path))
    for path in ["/nowhere.png", try r.file("run.sh"), "/dev/zero"] {
        let odd = TreeDraft(words: "This?", options: [.init(name: "A", picture: path)])
        #expect(throws: RPCError.self) { try TreeShow(session: r.chat, draft: odd).handle(r.trees) }
    }
    #expect(try r.task().drafts?.count == 1)
}

/// The pictures and the video of a task's work are kept the same way, and only from its own chat.
@Test func aTasksWorkIsShownFromCopies() throws {
    let r = try Drawing()
    let proof = TreeProof(before: try r.file("old.png", "old"), after: nil, video: try r.file("share.mp4", "film"))
    _ = try TreeProve(session: r.chat, proof: proof).handle(r.trees)
    for path in [proof.before, proof.video] { try FileManager.default.removeItem(atPath: path ?? "") }
    let kept = try #require(try r.task().proof)
    #expect(
        try [kept.before, kept.video].map { try String(contentsOfFile: $0 ?? "", encoding: .utf8) } == ["old", "film"])
    #expect(kept.after == nil && kept.video?.hasSuffix("/video.mp4") == true)
    let other = try r.d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
    for (session, odd) in [
        (r.chat, TreeProof()), (r.chat, TreeProof(video: try r.file("run.sh"))),
        (other.id, TreeProof(after: try r.file("new.png")))
    ] {
        #expect(throws: RPCError.self) { try TreeProve(session: session, proof: odd).handle(r.trees) }
    }
    #expect(try r.task().proof == kept)
}

/// Only the task's own chat shows its draft.
@Test func anotherChatShowsNoDraft() throws {
    let r = try Drawing()
    let other = try r.d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
    #expect(throws: RPCError.self) { try r.show(from: other.id) }
    #expect(try r.task().drafts == nil)
}

/// Words that never reached the manager are not kept as said, so the draft still waits for the user.
@Test func wordsThatDidNotArriveAreTakenBack() throws {
    let r = try Drawing()
    try r.show()
    r.refusesWords.withLock { $0 = true }
    #expect(throws: RPCError.self) {
        try TreeSay(id: r.goal, words: "Under the title").say(about: "share", r.trees)
    }
    #expect(try r.task().talk?.isEmpty != false && r.task().state == .drafted)
}

/// When the chat is gone, what was said goes to a new one, which is told all of it.
@Test func aDraftIsBuiltAnewWhenItsChatIsGone() throws {
    let r = try Drawing()
    try r.show()
    try r.edit { $0.status = .exited }
    _ = try TreeApprove(id: r.goal, task: "share", draft: 1, option: "At the top").handle(r.trees)
    let tree = try #require(try r.d.store.tree(r.goal)), task = try r.task()
    #expect(task.state == .planned && task.chat == nil && tree.startable == [task])
    #expect(r.told.withLock { $0 }.isEmpty)
    let prompt = tree.prompt(for: task)
    #expect(
        prompt.contains("The user said OK to draft 1, “At the top”.")
            && prompt.contains("open the pull request as a draft"))
    #expect(!prompt.contains("change no code yet"))
}

/// A turn that ends with no draft is stuck. One that ends after the user's answer, but began before it, says nothing.
@Test(
    arguments: [
        (AgentStatus.working, 0, TreeTask.Seen.nothing), (.done, 10, .nothing),
        (.done, -10, .stuck("Its agent ended without showing a draft."))
    ] as [(AgentStatus, Double, TreeTask.Seen)])
func aTurnFromBeforeTheAnswerSaysNothing(status: AgentStatus, handed after: Double, seen: TreeTask.Seen) {
    var task = TreeTask(id: "share", title: "Share", words: "w", done: "d"),
        chat = Session(cwd: "/", command: "fake", agent: "fake")
    chat.status = .working
    chat.status = status
    (task.lands, task.handed) = (.draft, (chat.turnAt ?? Date()) + after)
    #expect(task.seen(chat) == seen)
    task.approved = TreeDraftOK(draft: 1, option: nil, parts: [])
    #expect(task.seen(chat) == (after < 0 ? .ended : .nothing))
}

/// What a task's agent is told at its start: to draw first, or to build.
@Test func aTaskIsDrawnOrBuiltAsItLands() throws {
    var tree = TaskTree(repoId: "r", words: "Share")
    try tree.add(.init(id: "share", title: "Share", words: "Draw it.", done: "It is shared."))
    let task = try #require(tree["share"])
    #expect(
        tree.prompt(for: task).contains("open the pull request as a draft")
            && !tree.prompt(for: task).contains("tree draft"))
    try tree.land("share", .draft)
    let drawn = try #require(tree["share"])
    #expect(tree.prompt(for: drawn).contains("change no code yet"))
    #expect(!tree.prompt(for: drawn).contains("open the pull request as a draft"))
}
