import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

/// What git says when a fetch fails, read as the reason the popover's line gives, and the host it names.
@Test(
    arguments: [
        (
            "fatal: unable to access 'https://github.com/o/r.git/': Could not resolve host: github.com", .offline,
            "github.com"
        ),
        ("ssh: Could not resolve hostname gitlab.com: nodename nor servname provided", .offline, "gitlab.com"),
        ("ssh: connect to host github.com port 22: Operation timed out", .offline, "github.com"),
        ("Can't reach devbox: Connection closed by 10.0.0.2 port 22", .offline, "devbox"),
        (
            "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.", .signIn,
            "github.com"
        ),
        ("fatal: Authentication failed for 'https://github.com/o/r.git/'", .signIn, "github.com"),
        (
            "fatal: could not read Username for 'https://gitlab.example.com': terminal prompts disabled", .signIn,
            "gitlab.example.com"
        ),
        ("Host key verification failed.\nfatal: Could not read from remote repository.", .signIn, nil),
        ("fatal: 'origin' does not appear to be a git repository", .other, nil)
    ] as [(String, QuietFetch.Trouble, String?)])
func aFailedFetchSaysWhy(said: String, trouble: QuietFetch.Trouble, host: String?) {
    #expect(Git.trouble(said) == trouble)
    #expect(Git.host(said) == host)
}

/// A background fetch never asks: ssh runs in batch mode, after the repository's own ssh command, and a credential
/// manager is told not to open a window.
@Test func aQuietFetchCantAsk() throws {
    let repo = try tempRepo()
    var env = try Git.quietEnv(repo, remotes: .none)
    #expect(env["GIT_SSH_COMMAND"]?.hasSuffix(" -o BatchMode=yes") == true)
    let key = env.first { $0.value == "credential.interactive" }?.key
    #expect(key.map { env[$0.replacingOccurrences(of: "KEY", with: "VALUE")] } == "never")
    try Git.run(["config", "core.sshCommand", "ssh -i ~/.ssh/work"], cwd: repo, remotes: .none)
    env = try Git.quietEnv(repo, remotes: .none)
    #expect(env["GIT_SSH_COMMAND"] == "ssh -i ~/.ssh/work -o BatchMode=yes")
}

/// A fetch that works brings the commits and says when; one that can't reach its remote says why and leaves the time
/// of the last fetch that worked, though git rewrote FETCH_HEAD.
@Test func aQuietFetchKeepsTheLastGoodFetchsTime() throws {
    let repo = try tempRepo(), bare = tmp().path
    try Git.run(["init", "-q", "--bare", "-b", "main"], cwd: bare, remotes: .none)
    try Git.run(["remote", "add", "origin", bare], cwd: repo, remotes: .none)
    try Git.run(["push", "-q", "-u", "origin", "main"], cwd: repo, remotes: .none)
    let worked = try Git.fetchQuietly(repo, remotes: .none)
    #expect(worked.ran && worked.trouble == nil)
    #expect(abs((worked.fetched ?? 0) - Date().timeIntervalSince1970) < 60)

    let head = try Git.fetchHead(repo, remotes: .none), old = Date(timeIntervalSince1970: 1_700_000_000)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: head)
    try Git.run(["remote", "set-url", "origin", "https://nonexistent.invalid/r.git"], cwd: repo, remotes: .none)
    let failed = try Git.fetchQuietly(repo, remotes: .none)
    #expect(failed.ran && failed.trouble == .offline && failed.host == "nonexistent.invalid", "\(failed)")
    #expect(failed.fetched == old.timeIntervalSince1970)
    #expect(try Git.lastFetch(repo, remotes: .none) == old.timeIntervalSince1970)
}

/// What a fetch says of the branches is what the last one said while none moved, and something else once one did: on
/// the remote, or here, as in a linked worktree, whose own folder shows neither its commit nor its push.
@Test func aQuietFetchTellsWhetherABranchMoved() throws {
    let repo = try tempRepo(), bare = tmp().path, other = tmp().path, side = tmp().path + "/side"
    func git(_ args: [String], in folder: String) throws { try Git.run(args, cwd: folder, remotes: .none) }
    try git(["init", "-q", "--bare", "-b", "main"], in: bare)
    try git(["remote", "add", "origin", bare], in: repo)
    try git(["push", "-q", "-u", "origin", "main"], in: repo)
    try git(["clone", "-q", bare, other], in: repo)
    try git(["branch", "twin"], in: repo)
    try git(["worktree", "add", "-q", "-b", "side", side], in: repo)
    let me = ["-c", "user.email=t@t", "-c", "user.name=t"]
    let steps: [(args: [String], folder: String, moves: Bool)] = [
        (["status"], repo, false),
        (["pack-refs", "--all"], repo, false),
        (["update-ref", "refs/kelp/turns/s1", "HEAD"], repo, false),   // Kelp's own, which no list shows
        (me + ["commit", "-q", "--allow-empty", "-m", "theirs"], other, false),   // not pushed yet
        (["push", "-q", "origin", "main", "main:topic"], other, true),
        (["push", "-q", "origin", ":topic"], other, true),
        (["push", "-q", "origin", "main:refs/tags/v1"], other, true),
        (me + ["commit", "-q", "--allow-empty", "-m", "an agent's"], side, true),
        (["push", "-q", "origin", "side"], side, true),
        (["branch", "-q", "-u", "origin/main"], side, true),
        (["switch", "-q", "twin"], side, true)
    ]
    var last = try #require(try Git.fetchQuietly(repo, remotes: .none).refs)
    for step in steps {
        try git(step.args, in: step.folder)
        let refs = try #require(try Git.fetchQuietly(repo, remotes: .none).refs)
        #expect((refs != last) == step.moves, "\(step.args)")
        last = refs
    }
}
