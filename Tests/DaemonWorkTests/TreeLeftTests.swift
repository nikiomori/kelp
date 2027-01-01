import Core
import Foundation
import TestSupport
import Testing

@testable import Daemon
@testable import DaemonTestKit

/// A tree its agent was asked about and left as it is waits for the user from then on, whatever the agent turns to
/// next. While the agent is still at it, was asked only now, or rests only now and hasn't been given the news, nothing
/// is noted.
@Test(arguments: [
    (AgentStatus.idle, 60, 40, true), (.idle, 5, 40, false), (.idle, 60, 1, false), (.working, 60, 40, false)
])
func aTreeLeftAsItIsWaitsForTheUser(
    status: AgentStatus, asked: TimeInterval, rested: TimeInterval, left: Bool
) async throws {
    let d = try Daemon(root: tmp()), repo = try d.store.save(Repo(name: "tide", path: try makeRepo()))
    var manager = Session(cwd: "/", command: "claude", agent: "claude", status: status)
    (manager.role, manager.turnAt, manager.statusAt) = (.overview, Date() - 50, Date() - rested)
    try d.store.save(manager)
    var tree = TaskTree(repoId: repo.id, words: "A dial")
    try tree.add(.init(id: "dial", title: "Dial", words: "Draw it.", done: "It shows."))
    try tree.allow(seen: tree.revision)
    tree.move("dial") { ($0.state, $0.note) = (.stuck, "It has no open pull request.") }
    (tree.asked, tree.changed) = (Date() - asked, Date() - 300)
    tree = try d.store.save(tree)
    let trees = Trees(
        d.forges,
        .init(live: d.sessions.live, start: { _, _, _ in throw RPCError.updating }, ask: { _ in }, wake: { _ in }))
    await trees.look(tree.id, following: d.follows)
    let now = try #require(try d.store.tree(tree.id))
    #expect(now.isBehind != left && now.revision == tree.revision)
    // The agent's next turn is about something else.
    (manager.status, manager.turnAt) = (.working, Date() + 60)
    #expect((now.asks(in: manager) == .stuck(1)) == left)
}

/// A goal stays in the list for two weeks after its end, however long ago it was begun.
@Test func aTreeIsListedForTwoWeeksAfterItsEnd() throws {
    let d = try Daemon(root: tmp()), day: TimeInterval = 86400
    let repo = try d.store.save(Repo(name: "tide", path: try makeRepo()))
    var tree = TaskTree(repoId: repo.id, words: "A dial")
    (tree.made, tree.changed) = (Date() - 30 * day, Date() - 29 * day)
    try d.store.save(tree)
    _ = try TreeTurn(id: tree.id, state: .stopped).handle(d.follows)
    #expect(try d.store.trees(now: Date() + 13 * day).map(\.id) == [tree.id])
    #expect(try d.store.trees(now: Date() + 15 * day).isEmpty)
}
