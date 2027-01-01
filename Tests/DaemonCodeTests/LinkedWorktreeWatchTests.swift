import Core
import Foundation
import GitKit
import Testing
import os

@testable import Daemon
@testable import DaemonTestKit

// What git commands change in a linked worktree lies in its project's .git, and nothing of it in the worktree's folder.
// The worktree's watches hear of it all the same: before, its row stood as it was until the next background fetch.

@Test func gitCommandsInALinkedWorktreeReadItsGitAgain() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/x"), origin = tmp().path
    try Git.run(["init", "-q", "--bare"], cwd: origin, remotes: .none)
    try Git.run(["remote", "add", "origin", origin], cwd: wt.path, remotes: .none)
    try "new\n".write(toFile: wt.path + "/added.txt", atomically: true, encoding: .utf8)
    let steps: [([String]?, (GitEvent) -> Bool)] = [
        (nil, { $0.changes?.map(\.path) == ["added.txt"] }),
        (["add", "added.txt"], { $0.changes?.first?.staged == true }),
        (["commit", "-qm", "one"], { $0.changes == [] }),
        (["push", "-qu", "origin", "feat/x"], { $0.branches?.upstream == "origin/feat/x" }),   // moves only origin's
        (["reset", "-q", "--soft", "HEAD~1"], { $0.branches?.behind == 1 }),   // moves only its branch
        (["switch", "-qc", "other"], { $0.branches?.current == "other" })   // moves only its HEAD
    ]
    try await watch(.git, wt.id, w.c, in: wt.path, steps)
}

/// A branch of a project made of several repositories is a folder with a linked worktree of each.
@Test func gitCommandsInOneOfABranchsRepositoriesReadItsFoldersGitAgain() async throws {
    let w = try daemon(), project = tmp().path
    defer { w.d.stop() }
    for name in ["be", "fe"] {
        try FileManager.default.moveItem(atPath: try makeRepo(), toPath: project + "/" + name)
    }
    let repo = try await w.c.call(RepoAdd(path: project))
    let wt = try await w.c.call(WorktreeCreate(repoId: repo.id, branch: "pay", setup: false)).worktree
    try "new\n".write(toFile: wt.path + "/fe/added.txt", atomically: true, encoding: .utf8)
    let steps: [([String]?, (GitEvent) -> Bool)] = [
        (nil, { $0.changes?.map(\.path) == ["fe/added.txt"] }),
        (["add", "added.txt"], { $0.changes?.first?.staged == true }),
        (["commit", "-qm", "one"], { $0.changes == [] })
    ]
    try await watch(.git, wt.id, w.c, in: wt.path + "/fe", steps)
}

/// A chat's row shows the worktree its agent works in. It hears of the next one's git once the agent went on to that.
@Test func aChatsNextWorktreeIsFollowed() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let chat = try await w.c.call(SessionCreate(worktreeId: try await firstWorkspace(w).id, command: "cat"))
    for name in ["one", "two"] {
        let folder = w.repo.path + "/.claude/worktrees/" + name
        try Git.run(["worktree", "add", "-q", folder], cwd: w.repo.path, remotes: .none)
        _ = try await w.c.call(
            "session.hook", .obj(["id": .string(chat.id), "event": "working", "cwd": .string(folder)]))
        let ls = try #require(w.d.sessions.existing(chat.id))
        await withCheckedContinuation { c in ls.inOrder { c.resume() } }   // the watch goes by the saved record
        let steps: [([String]?, (GitEvent) -> Bool)] = [
            (nil, { $0.branches?.current == name }),
            (["switch", "-qc", name + "-next"], { $0.branches?.current == name + "-next" })
        ]
        try await watch(.git, chat.branchKey, w.c, in: folder, steps)
    }
}

/// The list of files goes by git's index too: an ignored file is on it once added by force.
@Test func gitCommandsInALinkedWorktreeListItsFilesAgain() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/x")
    try "".write(toFile: wt.path + "/SETUP_RAN", atomically: true, encoding: .utf8)   // the project's .gitignore has it
    let steps: [([String]?, (FilesEvent) -> Bool)] = [
        (nil, { $0.paths?.contains("SETUP_RAN") == false }),
        (["add", "-f", "SETUP_RAN"], { $0.paths?.contains("SETUP_RAN") == true }),
        (["rm", "-q", "--cached", "SETUP_RAN"], { $0.paths?.contains("SETUP_RAN") == false })
    ]
    try await watch(.files, wt.id, w.c, in: wt.path, steps)
}

/// Watches `topic` of the workspace `id` and runs each git command in `folder`, waiting for the event that shows it.
private func watch<E: RPCEvent>(
    _ topic: WatchTopic, _ id: String, _ c: RPCClient, in folder: String, _ steps: [([String]?, (E) -> Bool)]
) async throws {
    let last = OSAllocatedUnfairLock<E?>(initialState: nil)
    c.onNotification = { name, params in
        guard name == E.name, let event = try? params.decode(E.self) else { return }
        last.withLock { $0 = event }
    }
    c.notify(WatchStart(topic, id))
    for (command, shows) in steps {
        if let command { try Git.run(command, cwd: folder, remotes: .none) }
        try #require(try await waitFor(10) { last.withLock { $0 }.map(shows) == true }, "git \(command ?? [])")
    }
}

/// A project's worktrees follow its .git through one stream: its own folder's, when that is watched already.
@Test(arguments: [false, true])
func aProjectsWorktreesFollowItsGitThroughOneStream(ownFolderToo: Bool) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let own = ownFolderToo ? [try await firstWorkspace(w)] : []
    let watched = own + [try await workspace(w, "one"), try await workspace(w, "two")]
    for folder in watched { w.c.notify(WatchStart(.git, folder.id)) }
    // Each holds its streams by the time it was read.
    #expect(try await waitFor(10) { w.d.watches.reads.withLock { $0?.count } == watched.count })
    #expect(w.d.watches.streams.count == 3)
    for folder in watched { w.c.notify(WatchStop(.git, folder.id)) }
    #expect(try await waitFor(10) { w.d.watches.streams.count == 0 })
}
