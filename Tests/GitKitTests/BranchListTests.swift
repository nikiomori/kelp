import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

/// A repository with main on a remote and four branches, each in a state the Git page's Branches table tells apart.
private let fourBranches: String = {
    let repo = (try? tempRepo()) ?? ""
    func git(_ args: String..., in dir: String = repo) { _ = try? Git.run(args, cwd: dir, remotes: .none) }
    func commit(_ subject: String) {
        try? "\(subject)\n".write(toFile: repo + "/\(subject).txt", atomically: true, encoding: .utf8)
        git("add", ".")
        git("commit", "-q", "-m", subject)
    }
    let bare = tmp().path
    git("init", "-q", "--bare", "-b", "main", in: bare)
    git("remote", "add", "origin", bare)
    git("push", "-q", "-u", "origin", "main")
    git("branch", "merged")   // all its commits are in main
    git("switch", "-q", "-c", "ahead")
    commit("ahead one")
    commit("ahead two")
    git("switch", "-q", "-c", "gone", "main")
    commit("gone one")
    git("push", "-q", "-u", "origin", "gone")
    git("push", "-q", "origin", "--delete", "gone")   // the remote deleted it; the local branch still follows it
    git("fetch", "-q", "--prune")
    git("worktree", "add", "-q", "-b", "elsewhere", tmp().path + "/elsewhere", "main")
    git("switch", "-q", "main")
    commit("main moved")
    git("push", "-q")
    return repo
}()

struct BranchCase: Sendable, CustomStringConvertible {
    var name: String, ahead: Int, behind: Int, gone: Bool, inWorktree: Bool
    var description: String { name }
}

@Test(arguments: [
    BranchCase(name: "ahead", ahead: 2, behind: 1, gone: false, inWorktree: false),
    BranchCase(name: "merged", ahead: 0, behind: 1, gone: false, inWorktree: false),
    BranchCase(name: "gone", ahead: 1, behind: 1, gone: true, inWorktree: false),
    BranchCase(name: "elsewhere", ahead: 0, behind: 1, gone: false, inWorktree: true),
    BranchCase(name: "main", ahead: 0, behind: 0, gone: false, inWorktree: true)
])
func aBranchIsCountedAgainstMainOnItsRemote(_ want: BranchCase) throws {
    let rows = try Git.branchList(fourBranches, base: "main", remotes: .none)
    let row = try #require(rows.first { $0.name == want.name })
    #expect((row.ahead, row.behind) == (want.ahead, want.behind))
    #expect((row.gone ?? false) == want.gone)
    #expect((row.worktree != nil) == want.inWorktree)
    #expect(row.date > 1_000_000_000)
}

@Test func branchesAreNewestFirstAndAMainWithARemoteIsComparedThere() throws {
    let rows = try Git.branchList(fourBranches, base: "main", remotes: .none)
    #expect(rows.first { $0.name == "main" }?.subject == "main moved")
    #expect(zip(rows, rows.dropFirst()).allSatisfy { $0.date >= $1.date })
    #expect(try Git.comparedBase(fourBranches, base: "main", remotes: .none) == "origin/main")
    #expect(try Git.comparedBase(fourBranches, base: "ahead", remotes: .none) == "ahead")   // no upstream: itself
}

@Test func aBranchsCommitsAreThoseMainDoesNotHaveNewestFirst() throws {
    let commits = try Git.branchCommits(fourBranches, branch: "ahead", base: "main", limit: 50, remotes: .none)
    #expect(commits.map(\.subject) == ["ahead two", "ahead one"])
    #expect(try Git.branchCommits(fourBranches, branch: "merged", base: "main", limit: 50, remotes: .none).isEmpty)
    #expect(throws: GitError.self) {
        try Git.branchCommits(fourBranches, branch: "--all", base: "main", limit: 50, remotes: .none)
    }
}
