import Foundation
import Testing

@testable import Core

// The manager's look at a task's pull request: what it may say, of which commit, and what that does to the task.

/// A goal at work whose one task's pull request the manager was asked to look at, as of commit "abcdef0123".
private func looking() throws -> TaskTree {
    var tree = TaskTree(repoId: "r", words: "Let people share a station")
    try tree.add(TreeTask(id: "share", title: "Share", words: "Build it.", done: "It is shared."))
    try tree.allow(seen: tree.revision)
    tree.move("share") { ($0.state, $0.number, $0.check) = (.merging, 141, TreeCheck(head: "abcdef0123")) }
    return tree
}

/// Found right, a pull request stands in the line. Found wrong, the work is its agent's again, and that is counted.
@Test(arguments: [(true, TreeTask.State.merging, 0), (false, .working, 1)])
func whatTheManagerSawIsKept(right: Bool, state: TreeTask.State, tries: Int) throws {
    var tree = try looking()
    #expect(tree["share"]?.isInLine == false && tree["share"]?.isAtWork == true)
    try tree.judge("share", commit: "abcdef0", right: right, words: "All 3 points are there")
    let task = try #require(tree["share"]), check = try #require(task.check)
    #expect(task.state == state && check.tries == tries && task.isInLine == right && task.isAtWork)
    #expect(check.words == (right ? "All 3 points are there" : nil) && (check.at != nil) == right)
    #expect((check.back != nil) == !right)
    // It was asked once.
    #expect(throws: RPCError.self) { try tree.judge("share", commit: "abcdef0", right: true, words: "Again") }
}

/// Only the commit it was asked about counts, said so that no other one is meant, and with words.
@Test(
    arguments: [
        ("abcdef9", "Fine", TreeTask.State.merging), ("abc", "Fine", .merging), ("abcdef0", " ", .merging),
        ("abcdef0", "Fine", .ready), ("abcdef0", "Fine", .working)
    ])
func aLookAtSomethingElseIsRefused(commit: String, words: String, state: TreeTask.State) throws {
    var tree = try looking()
    tree.move("share") { $0.state = state }
    let before = tree
    #expect(throws: RPCError.self) { try tree.judge("share", commit: commit, right: true, words: words) }
    #expect(tree == before)
}
