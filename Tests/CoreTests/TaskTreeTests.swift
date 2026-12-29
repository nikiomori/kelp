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
    try tree.drop("dial")   // one taken out holds nobody back
    #expect(tree.startable.map(\.id) == ["night"])
}

@Test func onlySoManyWorkAtOnce() throws {
    var tree = try running(["a", "b", "c", "d", "e"].map { ($0, []) })
    #expect(tree.startable.map(\.id) == ["a", "b", "c"])
    for id in ["a", "b", "c"] { tree.move(id) { $0.state = .working } }
    #expect(tree.startable.isEmpty)
    tree.move("a") { $0.state = .ready }   // waits for the user and takes no place
    #expect(tree.startable.map(\.id) == ["d"])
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
