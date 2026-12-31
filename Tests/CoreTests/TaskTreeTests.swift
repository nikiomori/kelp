import Foundation
import Testing

@testable import Core

private func task(_ id: String, needs: [String] = []) -> TreeTask {
    TreeTask(id: id, title: id.capitalized, words: "Build \(id).", done: "\(id) shows.", needs: needs)
}

/// A tree with these tasks, each with what it needs, after the user's OK.
private func running(_ tasks: [(String, [String])]) throws -> TaskTree {
    var tree = TaskTree(repoId: "r", words: "The best tide chart is a dial")
    for (id, needs) in tasks { try tree.add(task(id, needs: needs)) }
    try tree.allow(seen: tree.revision)
    return tree
}

/// Another agent takes over with nothing but this.
@Test func theTreeInWordsSaysWhereEverythingStands() throws {
    var tree = try running([("split", []), ("dial", ["split"])])
    tree.move("split") { ($0.state, $0.number, $0.chat) = (.ready, 12, "0123456789") }
    try tree.add(task("night"))
    try tree.ask("Dark blue or black?", choices: ["Dark blue", "Black"], holds: ["night"])
    let lines = tree.asText.split(separator: "\n").map(String.init)
    #expect(lines.contains("- split  ready  Split  #12  chat 01234567"))
    #expect(lines.contains("- dial  planned  Dial  (after split)"))
    #expect(lines.contains("- night  planned  Night  (waits for the user's OK)"))
    #expect(lines.contains("? 1  Dark blue or black? [Dark blue / Black] (holds night): no answer yet"))
    #expect(lines.last == "The user starts it with: kelp tree ok \(tree.id.prefix(8)) \(tree.revision)")
}

private func refuses(_ body: () throws -> Void) -> Bool {
    do { try body() } catch { return error is RPCError }
    return false
}

@Test func nothingStartsBeforeTheOK() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    #expect(refuses { try tree.allow(seen: tree.revision) })   // no task yet
    try tree.add(task("dial"))
    #expect(tree.startable.isEmpty && tree.asksOK)
    try tree.allow(seen: tree.revision)
    #expect(tree.startable.map(\.id) == ["dial"] && !tree.asksOK)
}

@Test func anOKCoversOnlyWhatWasSeen() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    try tree.add(task("dial"))
    let seen = tree.revision
    try tree.add(task("night"))
    #expect(refuses { try tree.allow(seen: seen) })
    try tree.allow(seen: tree.revision)
    // What comes or changes after the OK waits for another one.
    try tree.add(task("sound"))
    try tree.change("night") { $0.words = "Build something else." }
    #expect(tree.startable.map(\.id) == ["dial"] && tree.asksOK)
    // One left as it was doesn't.
    try tree.change("dial") { _ in }
    #expect(tree.startable.map(\.id) == ["dial"])
}

@Test func aTaskWaitsForWhatItBuildsOn() throws {
    var tree = try running([("split", []), ("dial", ["split"]), ("night", ["split", "dial"])])
    #expect(tree.startable.map(\.id) == ["split"])
    tree.move("split") { $0.state = .ready }
    #expect(tree.startable.isEmpty)   // ready isn't merged
    tree.move("split") { $0.state = .merged }
    #expect(tree.startable.map(\.id) == ["dial"])
    #expect(tree.lacks(try #require(tree["night"])).map(\.id) == ["dial"])
    try tree.drop("dial")   // one taken out holds nobody back, but without it "night" isn't what the user saw
    #expect(tree.startable.isEmpty && tree.asks(in: nil) == .changed(1))
    try tree.allow(seen: tree.revision)
    #expect(tree.startable.map(\.id) == ["night"])
}

@Test func aTreeOnHoldStartsNothing() throws {
    var tree = try running([("a", []), ("b", [])])
    tree.move("a") { $0.state = .working }
    #expect(tree.startable.map(\.id) == ["b"])
    tree.state = .paused
    #expect(tree.startable.isEmpty)
}

@Test func aQuestionHoldsOnlyItsTasks() throws {
    var tree = try running([("dial", []), ("night", [])])
    try tree.ask("Dark blue or black?", choices: ["Dark blue", "Black"], holds: ["night"])
    #expect(tree.startable.map(\.id) == ["dial"])
    try tree.answer(1, "Black")
    #expect(tree.startable.map(\.id) == ["dial", "night"])
    #expect(refuses { try tree.answer(1, "Dark blue") } && refuses { try tree.answer(7, "Black") })
    #expect(refuses { try tree.ask("And?", choices: [], holds: ["nobody"]) })
}

@Test func theLastTaskEndsTheTree() throws {
    var tree = try running([("dial", []), ("night", [])])
    tree.move("dial") { $0.state = .merged }
    #expect(tree.state == .running)
    try tree.drop("night")
    #expect(tree.state == .done)
    #expect(refuses { try tree.add(task("more")) } && refuses { try tree.drop("night") })
}

/// A tree the user holds stays held through another OK, and ends with its last merge all the same.
@Test func aHeldTreeStaysHeldAndEnds() throws {
    var tree = try running([("dial", []), ("night", [])])
    tree.state = .paused
    try tree.change("night") { $0.words = "Darker." }
    try tree.allow(seen: tree.revision)
    #expect(tree.state == .paused && tree["night"]?.allowed == true && tree.startable.isEmpty)
    for id in ["dial", "night"] { tree.move(id) { $0.state = .merged } }
    #expect(tree.state == .done)
}

/// A tree whose agent took every task out asks the user for a word more, rather than standing there with nothing.
@Test func aTreeWithNothingLeftAsksAgain() throws {
    var tree = try running([("dial", [])])
    tree.move("dial") { $0.state = .stuck }
    try tree.drop("dial")
    #expect(tree.state == .running && tree.asks(in: nil) == .plan)
}

@Test func aTreeRefusesWhatCantWork() throws {
    var tree = try running([("dial", []), ("night", ["dial"])])
    #expect(refuses { try tree.add(task("dial")) })   // the id is taken
    #expect(refuses { try tree.add(task("sound", needs: ["nobody"])) })
    #expect(refuses { try tree.add(task(" ")) })
    #expect(refuses { try tree.change("dial") { $0.needs = ["night"] } })   // each would wait for the other
    #expect(refuses { try tree.change("dial") { $0.done = "" } })
    tree.move("dial") { $0.state = .working }
    #expect(refuses { try tree.change("dial") { $0.words = "Else." } })
    tree.move("dial") { ($0.state, $0.note, $0.chat) = (.stuck, "No pull request.", "c") }
    try tree.change("dial") { $0.words = "Build it smaller." }   // one that is stuck begins anew, with another OK
    #expect(tree["dial"]?.state == .planned && tree["dial"]?.chat == nil && tree.startable.isEmpty)
    tree.move("dial") { $0.state = .merged }
    #expect(refuses { try tree.drop("dial") })
    for number in tree.tasks.count..<TaskTree.most { try tree.add(task("t\(number)")) }
    #expect(refuses { try tree.add(task("more")) })
}

/// A plan is the user's to look at once its agent is through with it: not while it was only just asked, nor in the turn
/// that changes the tasks, a question in the middle of it or not. Later turns are about something else.
@Test(
    arguments: [
        // asked at 0; changed, the chat's status and since when; now
        (nil, nil, 5, true), (nil, AgentStatus.idle, 5, true), (nil, .idle, 31, false),   // it never began
        (nil, .working, 300, true), (nil, .waiting, 300, true), (100, .working, 300, true),
        (100, .waiting, 300, true), (100, .done, 300, false),
        (nil, .done, 300, false),   // it answered in words
        (nil, .done, 152, true)   // through with something else, it gets this one's news only now
    ] as [(TimeInterval?, AgentStatus?, TimeInterval, Bool)])
func aPlanIsShownOnceItIsWhole(changed: TimeInterval?, status: AgentStatus?, now: TimeInterval, planned: Bool) {
    let asked = Date(timeIntervalSince1970: 1_800_000_000)
    var tree = TaskTree(repoId: "r", words: "A dial")
    (tree.asked, tree.changed) = (asked, changed.map { asked + $0 })
    var chat = status.map { Session(cwd: "/", command: "claude", agent: "claude", status: $0) }
    chat?.turnAt = asked + 8
    chat?.statusAt = asked + (status == .idle ? -60 : 150)   // it asked something in the middle
    #expect(tree.isPlanned(in: chat, now: asked + now) == planned)
    chat?.turnAt = asked + 200   // a later turn
    if changed != nil { #expect(!tree.isPlanned(in: chat, now: asked + now)) }
    tree.state = .stopped
    #expect(!tree.isPlanned(in: chat, now: asked + now))
}

/// An answer its agent needed before there was any task has the plan made again. One given later doesn't: the tasks are
/// there, and the agent only hears of it.
@Test func anAnswerBeforeThereIsATaskIsPlannedFrom() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    for text in ["Which harbour?", "In feet?"] { try tree.ask(text, choices: [], holds: []) }
    var chat = Session(cwd: "/", command: "claude", agent: "claude", status: .idle)
    chat.status = .working
    chat.turnAt = Date() + 5
    try tree.answer(1, "Old mill")
    #expect(tree.isBehind && tree.isPlanned(in: chat) && tree.asks(in: chat) == nil)
    try tree.add(task("dial"))
    try tree.answer(2, "No")
    #expect(!tree.isBehind && !tree.isPlanned(in: chat) && tree.asks(in: chat) == .plan)
}

/// What was found out about a task counts only while the task is as it was then.
@Test func aTaskChangedMeanwhileStaysAsItIs() throws {
    var tree = try running([("dial", [])])
    let seen = try #require(tree["dial"])
    try tree.change("dial") { $0.words = "Build it smaller." }
    tree.move("dial", seen: seen) { $0.state = .stuck }
    #expect(tree["dial"]?.state == .planned)
    tree.move("dial", seen: tree["dial"]) { $0.state = .stuck }
    #expect(tree["dial"]?.state == .stuck)
}

/// A question in the middle of a turn, and going on after it, don't begin another.
@Test func aTurnGoesOnThroughItsQuestions() {
    var chat = Session(cwd: "/", command: "claude", agent: "claude", status: .idle)
    #expect(chat.turnAt == nil)
    chat.status = .working
    #expect(chat.turnAt != nil && chat.turnAt == chat.statusAt)
    (chat.turnAt, chat.statusAt) = (.distantPast, .distantPast)   // told apart from what comes, however soon it does
    for status in [AgentStatus.waiting, .working] { chat.status = status }
    #expect(chat.turnAt == .distantPast && chat.statusAt != .distantPast)
    #expect(chat.waited.map { $0 < 5 } == true)   // working before the question is no wait
    chat.status = .waiting
    chat.statusAt = Date() - 60
    chat.status = .working
    #expect(chat.waited.map { $0 >= 60 && $0 < 65 } == true)
    for status in [AgentStatus.done, .working] { chat.status = status }
    #expect(chat.turnAt != .distantPast && chat.waited == nil)
}

/// What stands under Needs You: the first plan, then only what is new, a question, and a task its agent left stuck.
@Test func aTreeAsksForOneThingAtATime() throws {
    var tree = TaskTree(repoId: "r", words: "A dial")
    (tree.asked, tree.changed) = (.distantPast, .distantPast)
    #expect(tree.asks(in: nil) == .plan)   // its agent answered in words alone
    for id in ["dial", "night", "sound"] { try tree.add(task(id)) }
    try tree.ask("Dark blue or black?", choices: [], holds: ["night"])
    #expect(tree.asks(in: nil) == .plan)
    let chat = Session(cwd: "/", command: "claude", agent: "claude", status: .working, createdAt: .distantPast)
    #expect(tree.asks(in: chat) == nil)   // it is still at it
    try tree.allow(seen: tree.revision, without: ["sound"])
    #expect(tree.asks(in: nil) == .answer && tree["sound"]?.state == .dropped)
    tree.move("dial") { $0.state = .stuck }
    try tree.change("dial") { $0.words = "Draw it smaller." }
    #expect(tree.asks(in: nil) == .changed(1))
    try tree.allow(seen: tree.revision, answers: [1: "Black"])
    #expect(tree.asks(in: nil) == nil && tree.questions.first?.answer == "Black")
    tree.move("dial") { $0.state = .stuck }
    #expect(tree.asks(in: nil) == .stuck(1))
    tree.move("night") { $0.state = .merged }
    try tree.change("dial") { $0.words = "Draw it round." }
    try tree.allow(seen: tree.revision, without: ["dial"])   // nothing is left to do
    #expect(tree.state == .done && tree.asks(in: nil) == nil)
}

/// Tasks that build on nothing are a list, whatever projects they are in. The user starts it now, or keeps it for
/// later, where it asks for nothing until they start it.
@Test func aListIsStartedNowOrKeptForLater() throws {
    var tree = TaskTree(repoId: "tide", words: "Share a station, and fix the typo")
    #expect(!tree.isList && tree.projects == ["tide"])
    #expect(throws: RPCError.self) { try tree.putOff() }   // there is nothing to keep
    try tree.add(task("share"))
    try tree.add(.init(id: "typo", title: "Typo", words: "Fix it.", done: "It reads well.", repoId: "site"))
    #expect(tree.isList && tree.projects == ["tide", "site"])
    #expect(tree.tasks.map(tree.project) == ["tide", "site"])

    (tree.asked, tree.changed) = (.distantPast, Date())
    #expect(tree.asks(in: nil) == .plan)
    try tree.putOff()
    #expect(tree.state == .later && tree.asks(in: nil) == nil && tree.startable.isEmpty)
    try tree.allow(seen: tree.revision)
    #expect(tree.state == .running && tree.startable.map(\.id) == ["share", "typo"])
    #expect(throws: RPCError.self) { try tree.putOff() }

    try tree.add(task("watch", needs: ["share"]))
    #expect(!tree.isList)
    try tree.drop("watch")
    #expect(tree.isList)
}
