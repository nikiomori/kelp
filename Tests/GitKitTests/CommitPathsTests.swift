import Foundation
import Testing

@testable import Core
@testable import GitKit

/// A planned commit takes its files as they are on disk, new and deleted ones too, and leaves the rest staged alone.
@Test func commitOnlyTheseFiles() throws {
    let repo = try tempRepo()
    try "n\n".write(toFile: repo + "/new.txt", atomically: true, encoding: .utf8)
    try "staged\n".write(toFile: repo + "/s.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "s.txt"], cwd: repo, remotes: .none)
    try Git.run(["rm", "-q", "--cached", "f.txt"], cwd: repo, remotes: .none)
    try FileManager.default.removeItem(atPath: repo + "/f.txt")
    try Git.commit(repo, files: ["new.txt", "f.txt"], message: "one", remotes: .none)
    let took = try Git.run(["show", "--name-status", "--format=", "HEAD"], cwd: repo, remotes: .none)
    #expect(took.contains("A\tnew.txt") && took.contains("D\tf.txt") && !took.contains("s.txt"))
    #expect(try Git.run(["diff", "--cached", "--name-only"], cwd: repo, remotes: .none).contains("s.txt"))

    // Undone, the commit's changes are staged again; with another commit since, nothing is undone.
    let head = try Git.line(["rev-parse", "HEAD"], cwd: repo, remotes: .none)
    try Git.commit(repo, files: ["s.txt"], message: "two", remotes: .none)
    #expect(throws: GitError.self) { try Git.undoCommits(repo, head: head, count: 1, remotes: .none) }
    let two = try Git.line(["rev-parse", "HEAD"], cwd: repo, remotes: .none)
    try Git.undoCommits(repo, head: two, count: 2, remotes: .none)
    #expect(try Git.line(["log", "--format=%s"], cwd: repo, remotes: .none) == "init")
    let staged = try Git.run(["diff", "--cached", "--name-only"], cwd: repo, remotes: .none)
    #expect(staged.contains("new.txt") && staged.contains("s.txt") && staged.contains("f.txt"))
}

/// Commits any of which a remote has aren't undone, and neither is one HEAD has moved past: everything stays.
@Test func undoLeavesWhatWasPushedOrCommittedSince() throws {
    let repo = try tempRepo(), git = { (args: [String]) in try Git.line(args, cwd: repo, remotes: .none) }
    for name in ["one", "two"] {
        try "x\n".write(toFile: repo + "/" + name, atomically: true, encoding: .utf8)
        try Git.commit(repo, files: [name], message: name, remotes: .none)
    }
    let one = try git(["rev-parse", "HEAD~1"]), two = try git(["rev-parse", "HEAD"])
    func refused(_ says: String, _ undo: () throws -> Void) throws {
        let error = #expect(throws: GitError.self) { try undo() }
        #expect(error?.message.contains(says) == true, "\(error?.message ?? "")")
        #expect(try git(["rev-parse", "HEAD"]) == two && git(["status", "--porcelain", "-uno"]).isEmpty)
    }
    for pushed in [one, two] {
        _ = try git(["update-ref", "refs/remotes/origin/main", pushed])
        try refused("It was pushed since") { try Git.undoCommits(repo, head: two, count: 2, remotes: .none) }
    }
    for staged in [true, false] {
        try refused("Other commits came since") {
            try Git.takeBack(repo, from: one, to: one + "~1", staged: staged, remotes: .none)
        }
    }
    // Only the commit past the pushed one goes.
    _ = try git(["update-ref", "refs/remotes/origin/main", one])
    try Git.undoCommits(repo, head: two, count: 1, remotes: .none)
    #expect(try git(["rev-parse", "HEAD"]) == one && git(["diff", "--cached", "--name-only"]) == "two")
}

/// A soft reset is refused in the middle of a merge, as git refuses it: the merge would end on another commit.
@Test func undoLeavesAMergeUnderWay() throws {
    let repo = try tempRepo(), git = { (args: [String]) in try Git.line(args, cwd: repo, remotes: .none) }
    _ = try git(["switch", "-qc", "side"])
    _ = try git(["commit", "-q", "--allow-empty", "-m", "side"])
    _ = try git(["switch", "-q", "main"])
    _ = try git(["commit", "-q", "--allow-empty", "-m", "mine"])
    let head = try git(["rev-parse", "HEAD"])
    _ = try git(["merge", "-q", "--no-commit", "--no-ff", "side"])
    #expect(throws: GitError.self) { try Git.undoCommits(repo, head: head, count: 1, remotes: .none) }
    #expect(try git(["rev-parse", "HEAD"]) == head && Git.isMerging(repo, remotes: .none))
}

/// A branch is deleted with its settings, as `git branch -D` does, while its tip is where it's expected; not when
/// another commit is on it, nor when another worktree has it checked out.
@Test func aBranchIsDeletedOnlyWhereItIsExpected() throws {
    let repo = try tempRepo(), git = { (args: [String]) in try Git.line(args, cwd: repo, remotes: .none) }
    let tip = try git(["rev-parse", "HEAD"])
    for name in ["plain", "tracked", "moved", "elsewhere"] { _ = try git(["branch", name]) }
    _ = try git(["config", "branch.tracked.remote", "origin"])
    let ahead = try git(["commit-tree", "-p", tip, "-m", "x", tip + "^{tree}"])
    _ = try git(["update-ref", "refs/heads/moved", ahead])
    _ = try git(["worktree", "add", "-q", repo + "-elsewhere", "elsewhere"])
    for name in ["plain", "tracked"] { try Git.deleteBranch(name, at: tip, in: repo, remotes: .none) }
    for name in ["moved", "elsewhere"] {
        #expect(throws: GitError.self) { try Git.deleteBranch(name, at: tip, in: repo, remotes: .none) }
    }
    #expect(try git(["branch", "--format=%(refname:short)"]) == "elsewhere\nmain\nmoved")
    #expect(try Git.line(["config", "--get", "branch.tracked.remote"], cwd: repo, ok: [1], remotes: .none).isEmpty)
}
