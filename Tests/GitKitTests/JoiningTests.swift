import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

/// Branches put together in git's object store: each that fits gets a merge commit with its own words, one that
/// changes the same lines as another stays out and names it, one that only the base conflicts with names none, and the
/// folder that is checked out is as it was.
@Test func branchesAreJoinedWithoutACheckout() throws {
    let repo = try tempRepo()
    func git(_ args: String...) throws -> String { try Git.line(args, cwd: repo, remotes: .none) }
    func write(_ file: String, _ text: String) throws {
        try text.write(toFile: repo + "/" + file, atomically: true, encoding: .utf8)
    }
    func branch(_ name: String, _ file: String, _ text: String) throws -> String {
        _ = try git("switch", "-q", "-c", name, "start")
        try write(file, text)
        _ = try git("add", file)
        _ = try git("commit", "-qm", name)
        return try git("rev-parse", "HEAD")
    }
    let main = try git("branch", "--show-current")
    for file in ["tide.txt", "base.txt"] { try write(file, "one\n") }
    _ = try git("add", ".")
    _ = try git("commit", "-qm", "Start")
    _ = try git("branch", "start")
    let curve = try branch("curve", "tide.txt", "curve\n"), turn = try branch("turn", "turn.txt", "turn\n")
    let round = try branch("round", "tide.txt", "round\n"), stale = try branch("stale", "base.txt", "stale\n")
    _ = try git("switch", "-q", main)
    try write("base.txt", "moved on\n")
    _ = try git("commit", "-qam", "The base moves on")
    try write("tide.txt", "being edited\n")   // the user's own work, in the folder checked out
    let before = try [git("rev-parse", "HEAD"), git("status", "--porcelain"), git("for-each-ref")]

    let parts = [(131, curve), (132, turn), (134, round), (135, stale)].map {
        Git.Joining(number: $0, commit: $1, message: "Merge pull request #\($0)")
    }
    let joined = try Git.join(parts, onto: main, in: repo, remotes: .none)
    #expect(joined.taken == [131, 132])
    #expect(joined.left == [.init(number: 134, clash: 131), .init(number: 135, clash: nil)])
    #expect(
        try git("log", "--first-parent", "--format=%s", "\(main)..\(joined.head)")
            == "Merge pull request #132\nMerge pull request #131")
    for commit in [curve, turn] { #expect(try git("merge-base", commit, joined.head) == commit) }
    #expect(try git("show", "\(joined.head):tide.txt") == "curve")
    #expect(try git("show", "\(joined.head):base.txt") == "moved on")
    #expect(try [git("rev-parse", "HEAD"), git("status", "--porcelain"), git("for-each-ref")] == before)
    // What isn't a conflict is an error, never "left out".
    let gone = Git.Joining(number: 1, commit: String(repeating: "0", count: 40), message: "")
    #expect(throws: GitError.self) { try Git.join([gone], onto: main, in: repo, remotes: .none) }
}
