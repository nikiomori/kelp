import Foundation
import Testing

@testable import Core

// A task's draft: what its agent may show, and what each answer of the user's does to it.

/// A goal at work whose one task is drawn first.
private func drawing() throws -> TaskTree {
    var tree = TaskTree(repoId: "r", words: "Let people share a station")
    try tree.add(TreeTask(id: "share", title: "Share", words: "Draw it.", done: "It is shared."))
    try tree.land("share", .draft)
    try tree.allow(seen: tree.revision)
    tree.move("share") { ($0.state, $0.chat) = (.working, "c") }
    return tree
}
private func draft(_ words: String = "Where does Share go?") -> TreeDraft {
    TreeDraft(
        words: words,
        options: [.init(name: "At the top", why: "People look there first"), .init(name: "In the menu")],
        parts: [.init(name: "Also as a picture", isOn: true), .init(name: "Copy the times", isOn: false)])
}
private func refuses(_ tree: TaskTree, _ body: (inout TaskTree) throws -> Void) -> Bool {
    var tree = tree
    do { try body(&tree) } catch { return error is RPCError }
    return false
}

/// A draft is drawn, talked over and drawn again, and only the newest one can be built.
@Test func aDraftIsAnsweredAndBuilt() throws {
    var tree = try drawing()
    #expect(tree["share"]?.isDrawn == true && tree.startable.isEmpty)
    #expect(refuses(tree) { try $0.approve("share", draft: 1, option: "At the top", parts: []) })   // none is there
    let revision = tree.revision
    try tree.show(draft(), of: "share")
    #expect(tree["share"]?.state == .drafted && tree["share"]?.draft?.number == 1)

    #expect(try tree.say("Under the title", aboutDraftOf: "share") == 1)
    try tree.revise("share", "Put it under the title.")
    #expect(tree["share"]?.state == .working && tree["share"]?.handed != nil && tree["share"]?.isDrawn == true)
    #expect(tree["share"]?.talk?.map(\.who) == [.user, .manager])
    try tree.show(draft("It is under the title now"), of: "share")
    #expect(tree["share"]?.drafts?.map(\.number) == [1, 2])

    #expect(refuses(tree) { try $0.approve("share", draft: 1, option: "At the top", parts: []) })
    #expect(refuses(tree) { try $0.approve("share", draft: 2, option: "Elsewhere", parts: []) })
    #expect(refuses(tree) { try $0.approve("share", draft: 2, option: nil, parts: []) })   // there are two
    #expect(refuses(tree) { try $0.approve("share", draft: 2, option: "At the top", parts: ["A film"]) })
    try tree.approve("share", draft: 2, option: "At the top", parts: ["Copy the times"])
    let task = try #require(tree["share"])
    #expect(task.state == .working && !task.isDrawn)
    #expect(task.approved?.asText == "draft 2, “At the top”, with “Copy the times”, without “Also as a picture”")
    #expect(refuses(tree) { try $0.show(draft(), of: "share") })   // it is being built
    #expect(tree.revision == revision)   // so an OK for the goal's other tasks still counts
}

/// A draft with one way, only a picture or only a page needs no pick.
@Test(
    arguments: [
        ([.init(name: "The page", picture: "/a.png")], [], nil), ([], [.init(name: "", picture: "/a.png")], nil),
        ([], [], "/a.html")
    ] as [([TreeDraft.Option], [TreeDraft.Option], String?)])
func aDraftWithNothingToPickIsBuiltAsItIs(
    options: [TreeDraft.Option], views: [TreeDraft.Option], page: String?
) throws {
    var tree = try drawing()
    try tree.show(TreeDraft(words: "Like this?", options: options, views: views, page: page), of: "share")
    try tree.approve("share", draft: 1, option: nil, parts: [])
    #expect(tree["share"]?.approved?.option == options.first?.name)
}

@Test(
    arguments: [
        ("", [.init(name: "A")], [], nil), ("Which?", [], [], nil), ("Which?", [.init(name: " ")], [], nil),
        ("Which?", [.init(name: "A"), .init(name: "A")], [], nil),
        ("Which?", [.init(name: "A")], [.init(name: "A", isOn: true)], nil),
        ("Which?", (1...5).map { .init(name: "\($0)") }, [], nil)
    ] as [(String, [TreeDraft.Option], [TreeDraft.Part], String?)])
func aDraftNobodyCouldAnswerIsRefused(
    words: String, options: [TreeDraft.Option], parts: [TreeDraft.Part], page: String?
) throws {
    let bad = TreeDraft(words: words, options: options, parts: parts, page: page)
    #expect(refuses(try drawing()) { try $0.show(bad, of: "share") })
}

/// The user picks how a task lands until it starts, and that takes no other OK of theirs back.
@Test func howATaskLandsIsPickedUntilItStarts() throws {
    var tree = TaskTree(repoId: "r", words: "Share")
    try tree.add(TreeTask(id: "share", title: "Share", words: "Draw it.", done: "It is shared."))
    let revision = tree.revision
    try tree.land("share", .draft)
    #expect(tree["share"]?.lands == .draft && tree.revision == revision)
    try tree.allow(seen: revision)
    try tree.land("share", .pull)
    #expect(tree["share"]?.allowed == true && tree["share"]?.isDrawn == false)
    tree.move("share") { $0.state = .working }
    #expect(refuses(tree) { try $0.land("share", .draft) })
}

/// What the user said about a draft is with the manager until it is through. If it asked for no other draft by then,
/// the draft waits for the user again.
@Test(
    arguments: [
        (nil, nil, 0, true), (1, AgentStatus.working, 60, false), (1, .done, 60, true), (1, .done, 5, false),
        (1, nil, 60, true)
    ] as [(Int?, AgentStatus?, Double, Bool)])
func aDraftWaitsForTheUserUnlessTheManagerIsAtTheirWords(
    said: Int?, manager: AgentStatus?, after: Double, waits: Bool
) throws {
    var tree = try drawing()
    try tree.show(draft(), of: "share")
    if said != nil { _ = try tree.say("Under the title", aboutDraftOf: "share") }
    let chat = manager.map { Session(cwd: "/", command: "claude", agent: "claude", status: $0) }
    let task = try #require(tree["share"])
    #expect(tree.asksDraft(task, in: chat, now: Date() + after) == waits)
}

/// A question of the manager's about a draft is what waits in the draft's place, and the answer is what the user says of
/// the draft: it goes with the pictures they put with it, and the draft waits again only if nothing comes of that.
@Test func aQuestionAboutADraftStandsForIt() throws {
    var tree = try drawing(), later = Date() + 60
    try tree.show(draft(), of: "share")
    try tree.ask("How dark?", choices: [], holds: ["share"])
    #expect(tree.asksDraft(try #require(tree["share"]), in: nil, now: later), "a look at the draft doesn't wait for it")
    _ = try tree.say("Like this", aboutDraftOf: "share")
    #expect(!tree.asksDraft(try #require(tree["share"]), in: nil, now: later))
    #expect(tree.asks(in: nil, now: later) == .answer)
    try tree.answer(1, "Like the sea", ["/sea.png"])
    let said = try #require(tree["share"]?.talk?.last)
    #expect(said.who == .user && said.words == "Like the sea" && said.files == ["/sea.png"] && said.draft == 1)
    #expect(tree.questions.first?.files == ["/sea.png"] && tree.asks(in: nil, now: later) == nil)
    #expect(!tree.asksDraft(try #require(tree["share"]), in: nil, now: said.at + 10))
    later = said.at + 60
    #expect(tree.asksDraft(try #require(tree["share"]), in: nil, now: later))
    try tree.revise("share", "Dark blue.")
    #expect(tree["share"]?.state == .working)
}

/// A task written anew begins at its first draft.
@Test func aTaskWrittenAnewForgetsItsDrafts() throws {
    var tree = try drawing()
    try tree.show(draft(), of: "share")
    try tree.approve("share", draft: 1, option: "At the top", parts: [])
    tree.move("share") { $0.state = .stuck }
    try tree.change("share") { $0.words = "Draw it smaller." }
    let task = try #require(tree["share"])
    #expect(task.drafts == nil && task.approved == nil && task.handed == nil && task.isDrawn)
}
