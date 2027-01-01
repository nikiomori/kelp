import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

@Test func unsyncedListsWhatAPushSendsAndAPullBrings() throws {
    let repo = try tempRepo()
    func commit(_ dir: String, _ file: String, _ subject: String) throws {
        try "\(subject)\n".write(toFile: dir + "/" + file, atomically: true, encoding: .utf8)
        try Git.run(["add", file], cwd: dir, remotes: .none)
        try Git.run(["commit", "-q", "--author=Ada <ada@example.com>", "-m", subject], cwd: dir, remotes: .none)
    }
    #expect(try Git.unsynced(repo, remotes: .none) == Unsynced(outgoing: [], incoming: []))   // no remote branch: a push has nowhere to land
    let bare = tmp().path
    try Git.run(["init", "-q", "--bare", "-b", "main"], cwd: bare, remotes: .none)
    try Git.run(["remote", "add", "origin", bare], cwd: repo, remotes: .none)
    try Git.run(["push", "-q", "-u", "origin", "main"], cwd: repo, remotes: .none)
    #expect(try Git.unsynced(repo, remotes: .none) == Unsynced(outgoing: [], incoming: []))
    try Git.run(["switch", "-q", "-c", "feature"], cwd: repo, remotes: .none)
    try commit(repo, "a.txt", "never pushed")
    #expect(try Git.unsynced(repo, remotes: .none).outgoing.map(\.subject) == ["never pushed"])   // no upstream: what no remote branch has
    #expect(try Git.branches(repo, remotes: .none).ahead == 1)
    try Git.run(["switch", "-q", "main"], cwd: repo, remotes: .none)
    // Two more here, two there (pushed from a second clone, fetched here).
    try commit(repo, "b.txt", "mine 1")
    try commit(repo, "c.txt", "mine 2")
    let other = tmp().path
    try Git.run(["clone", "-q", bare, other], cwd: tmp().path, remotes: .none)
    try commit(other, "d.txt", "theirs 1")
    try commit(other, "e.txt", "theirs 2")
    try Git.run(["push", "-q"], cwd: other, remotes: .none)
    try Git.remote(repo, .fetch, remotes: .none)
    let u = try Git.unsynced(repo, limit: 1, remotes: .none)
    #expect(u.outgoing.map(\.subject) == ["mine 2"] && u.incoming.map(\.subject) == ["theirs 2"])   // newest first, cut at the limit
    #expect(abs((u.fetched ?? 0) - Date().timeIntervalSince1970) < 60)   // the fetch just now, from FETCH_HEAD
    #expect(u.outgoing.first?.author == "Ada" && (u.outgoing.first?.date ?? 0) > 1_000_000_000)
    let b = try Git.branches(repo, remotes: .none)
    #expect(b.ahead == 2 && b.behind == 2)   // the counts the chip shows are the lists' lengths
    #expect(try Git.unsynced(repo, limit: 9, remotes: .none).incoming.count == 2)
    // Diverged and nothing configured: the pull merges instead of refusing; the commits it brought are no longer incoming.
    try Git.remote(repo, .pull, remotes: .none)
    let after = try Git.branches(repo, remotes: .none)
    #expect(after.behind == 0 && after.ahead == 3)   // mine 1, mine 2 and the merge
    #expect(try Git.unsynced(repo, remotes: .none).incoming.isEmpty)
}

/// A merged pull request's branch is often deleted on GitHub while the checkout still follows it.
@Test(arguments: [false, true]) func aPullOfABranchDeletedOnTheRemoteSaysSo(fetched: Bool) throws {
    let repo = try tempRepo(), bare = tmp().path
    try Git.run(["init", "-q", "--bare", "-b", "main"], cwd: bare, remotes: .none)
    try Git.run(["remote", "add", "origin", bare], cwd: repo, remotes: .none)
    try Git.run(["push", "-q", "-u", "origin", "main"], cwd: repo, remotes: .none)
    try Git.run(["switch", "-q", "-c", "fix/tide"], cwd: repo, remotes: .none)
    try Git.run(["push", "-q", "-u", "origin", "fix/tide"], cwd: repo, remotes: .none)
    try Git.run(["branch", "-D", "fix/tide"], cwd: bare, remotes: .none)
    if fetched { try Git.remote(repo, .fetch, remotes: .none) }   // Kelp's fetch in the background drops origin/fix/tide
    let error = #expect(throws: GitError.self) { try Git.remote(repo, .pull, remotes: .none) }
    #expect(error?.message == "“fix/tide” was deleted on the remote, so there is nothing to pull.")
}
