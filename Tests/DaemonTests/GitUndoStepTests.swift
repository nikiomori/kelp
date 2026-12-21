import Core
import Foundation
import GitKit
import Testing

@testable import Daemon

/// A workspace on `feat/undo` with commits `b` (b.txt) on it and `c` (c.txt) on `other`, and an edit to a.txt not
/// committed: a git step's Undo has to leave that edit alone.
private struct Place: Sendable {
    let c: RPCClient, id: String, path: String
    func git(_ args: String...) throws -> String { try Git.line(args, cwd: path, remotes: .none) }
    func write(_ name: String, _ text: String) throws {
        try text.write(toFile: path + "/" + name, atomically: true, encoding: .utf8)
    }
    /// What Undo puts back: where HEAD is, the branches, the stashes and the edit.
    func state() throws -> [String] {
        [
            try git("rev-parse", "HEAD"), try git("branch", "--show-current"),
            try git("branch", "--format=%(refname:short)"), try git("stash", "list"),
            try String(contentsOfFile: path + "/a.txt", encoding: .utf8)
        ]
    }
    func call<M: RPCMethod>(_ method: M) async throws { _ = try await c.call(method) }
    func undo() async throws { try await call(GitUndoStep(worktreeId: id, undo: "u")) }
}

private func place(_ w: World) async throws -> Place {
    let wt = try await workspace(w, "feat/undo")
    let p = Place(c: w.c, id: wt.id, path: wt.path)
    try p.write("c.txt", "c\n")
    _ = try p.git("switch", "-qc", "other")
    _ = try p.git("add", "c.txt")
    _ = try p.git("commit", "-qm", "c")
    _ = try p.git("switch", "-q", "feat/undo")
    try p.write("b.txt", "b\n")
    _ = try p.git("add", "b.txt")
    _ = try p.git("commit", "-qm", "b")
    try p.write("a.txt", "hello\nmine\n")
    return p
}

private struct Step: Sendable, CustomTestStringConvertible {
    let testDescription: String
    /// Takes the step through Kelp's call, under the Undo name "u".
    let take: @Sendable (Place) async throws -> Void
    /// What is staged once the step is undone: a commit's changes come back staged.
    var staged = ""
    /// What happens before the step, outside its Undo.
    var first: @Sendable (Place) throws -> Void = { _ in }
}

private let steps: [Step] = [
    Step(
        testDescription: "commit",
        take: { try await $0.call(GitCommit(id: $0.id, message: "m", all: true, undo: "u")) }, staged: "a.txt"),
    Step(
        testDescription: "amend",
        take: { try await $0.call(GitCommit(id: $0.id, message: "m", all: true, amend: true, undo: "u")) },
        staged: "a.txt"),
    Step(
        testDescription: "cherry-pick",
        take: { try await $0.call(GitCommitAct(worktreeId: $0.id, commit: "other", op: .cherryPick, undo: "u")) }),
    Step(
        testDescription: "revert",
        take: { try await $0.call(GitCommitAct(worktreeId: $0.id, commit: "HEAD", op: .revert, undo: "u")) }),
    Step(
        testDescription: "new branch at a commit",
        take: {
            try await $0.call(
                GitCommitAct(worktreeId: $0.id, commit: "other", op: .branch, branch: "fix", undo: "u"))
        }),
    Step(
        testDescription: "new branch",
        take: { try await $0.call(GitSwitch(id: $0.id, branch: "fix", create: true, undo: "u")) }),
    Step(
        testDescription: "check out a commit",
        take: { try await $0.call(GitCommitAct(worktreeId: $0.id, commit: "HEAD~1", op: .checkout, undo: "u")) }),
    Step(testDescription: "stash", take: { try await $0.call(GitStash(id: $0.id, undo: "u")) }),
    Step(
        testDescription: "amend of a merge",
        take: { try await $0.call(GitCommit(id: $0.id, message: "m", all: true, amend: true, undo: "u")) },
        staged: "a.txt", first: { _ = try $0.git("merge", "-q", "--no-edit", "other") })
]

/// Each step Kelp's buttons take comes back with its Undo, as it was before, the edit not committed included; once.
@Test(arguments: steps)
private func undoTakesTheStepBack(_ step: Step) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let p = try await place(w)
    try step.first(p)
    let before = try p.state()
    try await step.take(p)
    #expect(try p.state() != before)
    try await p.undo()
    #expect(try p.state() == before)
    #expect(try p.git("diff", "--cached", "--name-only") == step.staged)
    await #expect(throws: RPCError.self) { try await p.undo() }
}

private struct Moved: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let take: @Sendable (Place) async throws -> Void
    /// What happens after the step, outside its Undo.
    let then: @Sendable (Place) throws -> Void
    let says: String
}

private let moves: [Moved] = [
    Moved(
        testDescription: "another commit", take: steps[0].take,
        then: { _ = try $0.git("commit", "-q", "--allow-empty", "-m", "x") }, says: "Other commits came since"),
    Moved(
        testDescription: "another branch at the commit", take: steps[0].take,
        then: { _ = try $0.git("switch", "-qc", "copy") }, says: "moved on since"),
    Moved(
        testDescription: "back on the old branch by hand", take: steps[5].take,
        then: { _ = try $0.git("switch", "-q", "feat/undo") }, says: "moved on since"),
    Moved(
        testDescription: "pushed", take: steps[2].take,
        then: { _ = try $0.git("update-ref", "refs/remotes/origin/feat/undo", "HEAD") }, says: "pushed since"),
    Moved(
        testDescription: "a commit on the new branch", take: steps[5].take,
        then: { _ = try $0.git("commit", "-q", "--allow-empty", "-m", "x") }, says: "moved on since"),
    Moved(
        testDescription: "switched away", take: steps[6].take, then: { _ = try $0.git("switch", "-q", "other") },
        says: "moved on since"),
    Moved(
        testDescription: "another stash", take: steps[7].take,
        then: {
            try $0.write("b.txt", "more\n")
            _ = try $0.git("stash", "-q")
        }, says: "Another stash"),
    Moved(
        testDescription: "no Undo kept",
        take: { try await $0.call(GitCommit(id: $0.id, message: "m", all: true)) }, then: { _ in },
        says: "nothing to undo"),
    // Undone, it would leave the merge's changes staged and the merge forgotten.
    Moved(
        testDescription: "the commit that ends a merge",
        take: {
            _ = try $0.git("merge", "-q", "--no-commit", "--no-ff", "other")
            try await $0.call(GitCommit(id: $0.id, message: "m", undo: "u"))
        }, then: { _ in }, says: "nothing to undo")
]

/// Undo works only while nothing has moved since, and never on what was pushed: it says why and changes nothing.
@Test(arguments: moves)
private func undoRefusesOnceSomethingMoved(_ move: Moved) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let p = try await place(w)
    try await move.take(p)
    try move.then(p)
    let after = try p.state()
    do {
        try await p.undo()
        Issue.record("undone")
    } catch let error as RPCError {
        #expect(error.message.contains(move.says), "\(error.message)")
    }
    #expect(try p.state() == after)
}

/// A commit that lands on the branch while Undo runs, between its check and git's own move, stays: git's hook makes it
/// at that moment. `hook` is the one git runs then.
@Test(arguments: [
    (step: steps[2], hook: "post-index-change", branch: "feat/undo", says: "Other commits came since"),
    (step: steps[5], hook: "post-checkout", branch: "fix", says: "moved on since")
])
private func aCommitThatLandsWhileUndoRunsStays(_ step: Step, hook: String, branch: String, says: String) async throws {
    let w = try await world()
    defer { w.d.stop() }
    let p = try await place(w)
    try await step.take(p)
    let hooks = try p.git("rev-parse", "--path-format=absolute", "--git-path", "hooks"), file = hooks + "/" + hook
    try FileManager.default.createDirectory(atPath: hooks, withIntermediateDirectories: true)
    let script = """
        #!/bin/sh
        [ -e "$0.ran" ] && exit 0
        touch "$0.ran"
        git update-ref refs/heads/\(branch) $(git commit-tree -p \(branch) -m landed '\(branch)^{tree}')
        """
    try script.write(toFile: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file)
    let files = try p.git("ls-files")
    do {
        try await p.undo()
        Issue.record("undone")
    } catch let error as RPCError {
        #expect(error.message.contains(says), "\(error.message)")
    }
    #expect(FileManager.default.fileExists(atPath: file + ".ran"))
    #expect(try p.git("log", "-1", "--format=%s", branch) == "landed")
    #expect(try p.git("branch", "--show-current") == branch && p.git("ls-files") == files)
    #expect(try p.git("status", "--porcelain") == "M a.txt")   // the edit not committed, and nothing else
}
