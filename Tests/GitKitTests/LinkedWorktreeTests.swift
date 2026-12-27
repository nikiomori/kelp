import Foundation
import Testing

@testable import Core
@testable import GitKit

/// An agent's worktree (Claude Code's `.claude/worktrees/…`) is found from any folder in it, off its files alone; the
/// project's own folder and another repository's worktree are not.
@Test func aLinkedWorktreeIsFoundOffItsFiles() throws {
    let repo = try tempRepo(), other = try tempRepo()
    let fix = repo + "/.claude/worktrees/fix", elsewhere = other + "-wt"
    try Git.run(["worktree", "add", "-q", "-b", "fix", fix], cwd: repo, remotes: .none)
    try Git.run(["worktree", "add", "-q", "-b", "x", elsewhere], cwd: other, remotes: .none)
    let real = { (path: String) in URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
    #expect(Git.linkedWorktree(containing: fix + "/src/deep", besides: repo) == real(fix))
    #expect(Git.linkedWorktree(containing: repo + "/src", besides: repo) == nil)
    #expect(Git.linkedWorktree(containing: elsewhere, besides: repo) == nil)
    #expect(Git.linkedWorktree(containing: fix, besides: fix) == nil)
    #expect(Git.headBranch(fix) == "fix" && Git.headBranch(repo) == "main")
}

/// When a branch was made is read off its log, from its worktree and from the main checkout, and commits don't move it.
@Test func aBranchSaysWhenItWasMade() throws {
    let repo = try tempRepo(), fix = repo + "/.claude/worktrees/fix"
    let before = Date().addingTimeInterval(-1)   // the log keeps whole seconds
    try Git.run(["worktree", "add", "-q", "-b", "me/fix", fix], cwd: repo, remotes: .none)
    let made = try #require(Git.branchMade("me/fix", in: fix))
    #expect(made >= before && made <= Date())
    try Git.run(
        ["-c", "user.name=Ada L", "commit", "-q", "--allow-empty", "-m", "Later", "--date=2030-01-01T00:00:00Z"],
        cwd: fix, remotes: .none)
    #expect(Git.branchMade("me/fix", in: repo) == made)
    #expect(Git.branchMade("nope", in: repo) == nil && Git.branchMade("main", in: "/") == nil)
}

/// `git push` goes to the project's origin: its host read from the repository's config, a worktree's followed to it.
@Test func aProjectsRemoteIsItsOriginsHost() throws {
    let repo = try tempRepo(), tree = repo + "-tree"
    try Git.run(["worktree", "add", "-q", "-b", "t", tree], cwd: repo, remotes: .none)
    #expect(Git.originHost(tree) == nil)
    try Git.run(["remote", "add", "origin", "git@github.com:o/r.git"], cwd: repo, remotes: .none)
    #expect(Git.originHost(repo) == "github.com")
    #expect(Git.originHost(tree) == "github.com")
    #expect(Git.commonDir(tree)?.resolvingSymlinksInPath() == Git.commonDir(repo)?.resolvingSymlinksInPath())
}

@Test(arguments: [
    ("git@github.com:o/r.git", "github.com"), ("https://gitlab.example.org/o/r", "gitlab.example.org"),
    ("ssh://git@host.lan:22/r", "host.lan"), ("git@host.lan:r.git", "host.lan"), ("/srv/git/r.git", nil)
])
func aRemotesHostIsReadOffItsURL(url: String, host: String?) {
    #expect(Git.host(ofRemote: url) == host)
}
