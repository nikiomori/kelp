import Core
import Foundation
import GitKit
import Testing

@testable import Daemon

/// The Git page's Branches: a workspace's branch with a commit main lacks is counted against the project's base, says
/// which folder it is in, and lists that commit.
@Test func theBranchListCountsAWorkspacesBranchAgainstMain() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let wt = try await workspace(w, "feat/x")
    try "n\n".write(toFile: wt.path + "/n.txt", atomically: true, encoding: .utf8)
    try Git.run(["add", "n.txt"], cwd: wt.path, remotes: .none)
    try Git.run(["commit", "-qm", "on the branch"], cwd: wt.path, remotes: .none)
    let list = try await w.c.call(GitBranchList(id: wt.id))
    let branch = try #require(list.branches.first { $0.name == "feat/x" })
    #expect(list.base == w.repo.baseBranch && branch.ahead == 1 && branch.behind == 0)
    #expect(
        branch.worktree.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
            == URL(fileURLWithPath: wt.path).resolvingSymlinksInPath().path)
    let commits = try await w.c.call(GitBranchCommits(id: wt.id, branch: "feat/x"))
    #expect(commits.map(\.subject) == ["on the branch"])
    await #expect(throws: (any Error).self) { try await w.c.call(GitBranchCommits(id: wt.id, branch: "--all")) }
}
