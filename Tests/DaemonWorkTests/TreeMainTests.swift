import Agents
import Core
import Foundation
import GitKit
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// A task that lands in main by itself, in the daemon: whose may, and what becomes of the task and its chat.

/// A goal with one task at work in a branch of its own with a commit, in a project whose origin is a folder.
private struct Small {
    let d: Daemon, trees: Trees, goal: String, chat: String, origin: String, folder: String
    let closed = OSAllocatedUnfairLock<[String]>(initialState: [])

    init(_ lands: TreeTask.Landing) throws {
        _ = fakeGh
        d = try Daemon(root: tmp())
        let path = try makeRepo(), bare = tmp().path + "/origin.git"
        func git(_ args: String..., at folder: String) throws {
            try Git.run(["-c", "user.name=t", "-c", "user.email=t@t"] + args, cwd: folder, remotes: .none)
        }
        try git("clone", "-q", "--bare", path, bare, at: path)
        try git("remote", "add", "origin", bare, at: path)
        folder = try Git.addWorktree(
            repo: path, branch: "typo", base: "main", into: tmp(), copyFiles: [], remotes: .none)
        try "typo\n".write(toFile: folder + "/typo", atomically: true, encoding: .utf8)
        try git("add", "typo", at: folder)
        try git("commit", "-qm", "typo", at: folder)
        let repo = try d.store.save(Repo(name: "site", path: path))
        let place = try d.store.save(Worktree(repoId: repo.id, branch: "typo", path: folder))
        var theirs = Session(cwd: folder, command: "fake", agent: "fake", status: .working)
        theirs.worktreeId = place.id
        try d.store.save(theirs)
        var tree = TaskTree(repoId: repo.id, words: "Fix the typo")
        try tree.add(.init(id: "typo", title: "Typo", words: "Fix it.", done: "It is right."))
        try tree.land("typo", lands)
        try tree.allow(seen: tree.revision)
        tree.move("typo") { ($0.state, $0.chat, $0.worktreeId) = (.working, theirs.id, place.id) }
        (goal, chat, origin) = (try d.store.save(tree).id, theirs.id, bare)
        trees = Trees(
            d.forges,
            .init(
                live: d.sessions.live, start: { _, _, _ in throw RPCError.updating }, ask: { _ in }, wake: { _ in },
                close: { [closed] id, pr, _ in closed.withLock { $0.append("\(id) \(pr?.number ?? 0)") } }))
    }
    func land(_ tested: String? = nil, from session: String? = nil) throws -> TreeMain.Result {
        try TreeMain(session: session ?? chat, tested: tested).handle(trees)
    }
    func looked() async throws -> TreeTask {
        await trees.look(goal, following: d.follows)
        return try #require(try d.store.tree(goal)?["typo"])
    }
    func turn(_ status: AgentStatus) throws {
        var theirs = try #require(try d.store.session(chat))
        theirs.status = status
        try d.store.save(theirs)
    }
}

/// It is pushed once it is tested. The task is over when its agent is, so what it says last isn't cut off, and then its
/// chat closes as after any merge.
@Test func aSmallTaskGoesStraightToMain() async throws {
    let r = try Small(.main), first = try r.land(), commit = try #require(first.commit)
    #expect(first == .init(base: "main", commit: commit))
    #expect(try r.land(commit) == .init(base: "main", commit: commit, isIn: true))
    #expect(try Git.line(["rev-parse", "main"], cwd: r.origin, remotes: .none) == commit)
    #expect(try await r.looked().state == .working && r.closed.withLock { $0 } == [])
    try r.turn(.done)
    let task = try await r.looked()
    #expect(task.state == .merged && task.landed == commit && task.number == nil)
    #expect(r.closed.withLock { $0 } == ["\(try #require(task.worktreeId)) 0"])
    #expect(try r.d.store.tree(r.goal)?.state == .done)
}

/// The user wants to see any other task first, another chat has no task to put in, and a goal they stopped is over.
@Test(arguments: [TreeTask.Landing.pull, .draft, .main]) func onlyWhatTheUserLetGoGoesIn(_ lands: TreeTask.Landing)
    throws
{
    let r = try Small(lands), before = try Git.line(["rev-parse", "main"], cwd: r.origin, remotes: .none)
    if lands == .main {
        let other = try r.d.store.save(Session(cwd: "/", command: "fake", agent: "fake", status: .working))
        #expect(throws: RPCError.self) { try r.land(from: other.id) }
        _ = try r.trees.change(r.goal) { $0.state = .stopped }
    }
    #expect(throws: RPCError.self) { try r.land() }
    #expect(try Git.line(["rev-parse", "main"], cwd: r.origin, remotes: .none) == before)
}

/// Its agent is told how to put it in.
@Test func aSmallTaskIsToldHowToLand() async throws {
    let r = try Small(.main), tree = try #require(try r.d.store.tree(r.goal))
    let prompt = tree.prompt(for: try await r.looked())
    #expect(prompt.contains("kelp tree main \"") && !prompt.contains("tree draft"))
}

/// A task whose agent ended with nothing to show for it is stuck, also where there is no GitHub that could say so. Only
/// a lost connection is waited for.
@Test(
    arguments: [
        (.main, "no git remotes found", "Its agent ended, and its work isn't in main."),
        (
            .pull, "none of the git remotes configured for this repository point to a known GitHub host.",
            GitHub.noRemote
        ),
        (
            .pull, "gh CLI not found (brew install gh)",
            "Install GitHub CLI to see pull requests and issues: brew install gh"
        ),
        (.main, "error connecting to api.github.com", nil)
    ] as [(TreeTask.Landing, String, String?)])
func aTaskWithoutGitHubIsStuck(_ lands: TreeTask.Landing, _ gh: String, _ note: String?) async throws {
    let r = try Small(lands), says = r.folder + "/.gh-says"
    try FileManager.default.createDirectory(atPath: says, withIntermediateDirectories: true)
    try gh.write(toFile: says + "/pr-list-fails", atomically: true, encoding: .utf8)
    try r.turn(.done)
    let task = try await r.looked()
    #expect(task.state == (note == nil ? .working : .stuck) && task.note == note)
    #expect(r.closed.withLock { $0 } == [])
}
