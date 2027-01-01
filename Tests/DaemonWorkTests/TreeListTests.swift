import Agents
import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Tasks the manager makes of what the user wrote, in whatever projects they are about.

private let fake = {
    var fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    fake.quietSeconds = 3600   // it is done when the test says so, not when it falls quiet
    return fake
}()

/// One message about two projects is one tree. Kept for later nothing of it starts, and once the user starts it each
/// task gets a chat in its own project, told only of itself.
@Test func aListStartsEachTaskInItsProject() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.defaultAgent.key, .string("fake"))
    _ = try r.d.settings.set(SettingKeys.overviewLoad.key, .bool(false))   // however busy this Mac is
    let site = try r.d.store.save(Repo(name: "site", path: try makeRepo())), trees = r.d.follows.trees
    await #expect(throws: RPCError.self) { try await r.c.call(TreeBegin(repoId: "none", title: "Two", words: "Do")) }
    await #expect(throws: RPCError.self) { try await r.c.call(TreeBegin(repoId: site.id, title: " ", words: "Do")) }
    let id = try await r.c.call(TreeBegin(repoId: r.repo.id, title: "Two  things", words: "Share, and the typo")).id
    _ = try await r.c.call(TreePut(id: id, task: "share", title: "Share", words: "Share it.", done: "It shares."))
    await #expect(throws: RPCError.self) {
        try await r.c.call(TreePut(id: id, task: "typo", title: "Typo", words: "Fix.", done: "Fixed.", repoId: "none"))
    }
    let made = try await r.c.call(
        TreePut(id: id, task: "typo", title: "Typo", words: "Fix it.", done: "It reads well.", repoId: site.id))
    #expect(made.name == "Two things" && made.isList && made.projects == [r.repo.id, site.id])
    for repo in made.projects { #expect(try await r.c.call(TreeList(repoId: repo)).map(\.id) == [id]) }

    #expect(try await r.c.call(TreeTurn(id: id, state: .later)).state == .later)
    await trees.look(id, following: r.d.follows)
    #expect(try r.d.store.tree(id)?.tasks.allSatisfy { $0.chat == nil && $0.state == .planned } == true)

    _ = try await r.c.call(TreeAllow(id: id, revision: made.revision))
    #expect(
        try await waitFor(20) {
            await trees.look(id, following: r.d.follows)
            return try r.d.store.tree(id)?.tasks.allSatisfy { $0.chat != nil } == true
        })
    let tree = try #require(try r.d.store.tree(id))
    for task in tree.tasks {
        let folder = try #require(try r.d.store.worktree(task.worktreeId ?? ""))
        #expect(folder.repoId == tree.project(of: task), "\(task.id)")
    }
}

/// A project taken out of Kelp before its task began leaves that task stuck, and the others go on.
@Test func aTaskWhoseProjectIsGoneSaysSo() async throws {
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    _ = try r.d.settings.set(SettingKeys.defaultAgent.key, .string("fake"))
    _ = try r.d.settings.set(SettingKeys.overviewLoad.key, .bool(false))   // however busy this Mac is
    var tree = TaskTree(repoId: r.repo.id, words: "Share, and the typo")
    try tree.add(.init(id: "share", title: "Share", words: "Share it.", done: "It shares."))
    try tree.add(.init(id: "typo", title: "Typo", words: "Fix it.", done: "It reads well.", repoId: "gone"))
    try tree.allow(seen: tree.revision)
    let id = try r.d.store.save(tree).id
    #expect(
        try await waitFor(20) {
            await r.d.follows.trees.look(id, following: r.d.follows)
            return try r.d.store.tree(id)?["share"]?.chat != nil
        })
    let typo = try r.d.store.tree(id)?["typo"]
    #expect(typo?.state == .stuck && typo?.note == "Its project isn't in Kelp.")
}

/// The agent of a task that stands alone gets the user's words, and hears of no others.
@Test func aTaskAloneIsNoPartOfAnything() throws {
    var tree = TaskTree(repoId: "r", words: "Fix the typo on the pricing page")
    try tree.add(.init(id: "typo", title: "Typo", words: "Fix it.", done: "It reads well."))
    let alone = tree.prompt(for: tree.tasks[0])
    #expect(alone.contains("The user wrote: “Fix the typo on the pricing page”") && !alone.contains("one part of"))
    try tree.add(.init(id: "share", title: "Share", words: "Share it.", done: "It shares."))
    #expect(tree.prompt(for: tree.tasks[0]).contains("This is one part of"))

    // One that begins in the middle hears what the user said of the draft, not only what the manager made of it.
    tree.tasks[0].talk = [
        .init(who: .user, words: "Show the page itself", draft: 1), .init(who: .manager, words: "Smaller.", draft: 1)
    ]
    #expect(tree.prompt(for: tree.tasks[0]).contains("wants it different: “Show the page itself” Smaller."))
}
