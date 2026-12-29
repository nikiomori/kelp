import CoreServices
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

/// A linked worktree's git is read again for its own files in the project's .git and for its own branch, the project's
/// own checkout for its files and every branch: neither for the other's index.
@Test func aCheckoutsGitIsReadForItsOwnFilesAndBranch() throws {
    let repo = try tempRepo(), tree = repo + "-tree", own = "worktrees/" + (tree as NSString).lastPathComponent
    try Git.run(["worktree", "add", "-q", "-b", "feat/x", tree], cwd: repo, remotes: .none)
    let git = try #require(Git.gitElsewhere(tree))
    #expect(git.folder == Paths.real(repo + "/.git"))
    let events: [(file: String, tree: Bool, project: Bool)] = [
        (own + "/index", true, false), (own + "/HEAD", true, false), (own + "/MERGE_HEAD", true, false),
        (own + "/index.lock", false, false), (own + "/logs/HEAD", false, false), ("worktrees/b/index", false, false),
        ("index", false, true), ("HEAD", false, true), ("packed-refs", true, true),
        ("refs/heads/feat/x", true, true), ("refs/remotes/origin/feat/x", true, true),
        ("refs/heads/main", false, true), ("refs/remotes/origin/main", false, true),
        ("logs/refs/heads/feat/x", false, false), ("objects/ab/cd", false, false)
    ]
    for (file, inTree, inProject) in events {
        let change = changed(git.folder + "/" + file)
        #expect(Git.touchesStatus(git.about([change]).map(\.path)) == inTree, "\(file)")
        #expect(Git.touchesStatus([change.path]) == inProject, "\(file)")
    }
    // The list of files goes by the index, HEAD and what git ignores, here as in the project's own checkout.
    for (file, lists) in [(own + "/index", true), ("info/exclude", true), ("index", false), ("packed-refs", false)] {
        #expect(Git.touchesFileList(git.about([changed(git.folder + "/" + file)])) == lists, "\(file)")
    }
    // Events were lost, and FSEvents names only a folder above them.
    #expect(Git.touchesStatus(git.about([changed(git.folder, kFSEventStreamEventFlagMustScanSubDirs)]).map(\.path)))
}

/// A submodule's .git is a file too, but its git folder is its own: every branch in it counts. A project's checkout has
/// its git folder in it, and a worktree whose project is gone has none.
@Test func onlyAGitFolderThatIsElsewhereIsFollowedThere() throws {
    let repo = try tempRepo(), tree = repo + "-tree", sub = repo + "/sub"
    try Git.run(["worktree", "add", "-q", "-b", "t", tree], cwd: repo, remotes: .none)
    for folder in [sub, repo + "/.git/modules/sub"] {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    }
    try "gitdir: ../.git/modules/sub\n".write(toFile: sub + "/.git", atomically: true, encoding: .utf8)
    let git = try #require(Git.gitElsewhere(sub))
    #expect(git.about([changed(git.folder + "/refs/heads/any")]).map(\.path) == [sub + "/.git/refs/heads/any"])
    #expect(Git.gitElsewhere(repo) == nil && Git.gitElsewhere(tree) != nil)
    try FileManager.default.removeItem(atPath: repo)
    #expect(Git.gitElsewhere(tree) == nil)
}

private func changed(_ path: String, _ flag: Int = kFSEventStreamEventFlagItemRenamed) -> FileWatcher.Change {
    .init(path: path, flags: FSEventStreamEventFlags(flag))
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
