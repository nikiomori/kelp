import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

// A branch that goes into the base on origin by itself: only what was tested with the base as it is now is pushed.

/// A bare origin, the user's clone of it with `main` checked out, a task's branch in a folder of its own with one
/// commit, and somebody else's clone.
private struct Ground {
    let origin = tmp().path + "/origin.git", mine = tmp().path + "/mine", other = tmp().path + "/other"
    let task: String

    init() throws {
        let first = try tempRepo()
        try Self.git(["clone", "-q", "--bare", first, origin], first)
        for clone in [mine, other] { try Self.git(["clone", "-q", origin, clone], first) }
        task = try Git.addWorktree(
            repo: mine, branch: "typo", base: "main", into: tmp(), copyFiles: [], remotes: .none)
        try commit("task.txt", "typo", in: task)
    }
    static func git(_ args: [String], _ dir: String) throws { try Git.run(args, cwd: dir, remotes: .none) }
    func commit(_ file: String, _ text: String, in dir: String) throws {
        try "\(text)\n".write(toFile: dir + "/" + file, atomically: true, encoding: .utf8)
        try Self.git(["add", file], dir)
        try Self.git(["commit", "-qm", file], dir)
    }
    /// Somebody else's work goes into `main` on origin.
    func theirs(_ file: String, _ text: String = "theirs") throws {
        try Self.git(["pull", "-q"], other)
        try commit(file, text, in: other)
        try Self.git(["push", "-q"], other)
    }
    func at(_ rev: String, _ dir: String) throws -> String {
        try Git.line(["rev-parse", rev], cwd: dir, remotes: .none)
    }
    func land(tested: String? = nil) throws -> Landing {
        try Git.land(task, into: "main", tested: tested, remotes: .none)
    }
    /// The commit that is to be tested now, or nil when it says something else.
    func untested(_ tested: String? = nil) throws -> String? {
        if case .untested(let commit) = try land(tested: tested) { commit } else { nil }
    }
}

/// Nothing is pushed before it was tested, and the user's own `main` stays where it is.
@Test func aBranchGoesInOnceItIsTested() throws {
    let r = try Ground(), before = try r.at("main", r.origin), mine = try r.at("HEAD", r.mine)
    let commit = try #require(try r.untested())
    #expect(try commit == r.at("HEAD", r.task) && r.at("main", r.origin) == before)
    #expect(try r.untested(before) == commit)   // another commit was tested, not this one
    #expect(try r.at("main", r.origin) == before)
    #expect(try r.land(tested: commit) == .landed(commit))
    #expect(try r.at("main", r.origin) == commit)
    #expect(try r.at("HEAD", r.mine) == mine && !Git.isDirty(r.mine, remotes: .none))
}

/// What others put into the base meanwhile is taken in and tested too, also when it came while the tests ran.
@Test func whatTheBaseGotIsTestedToo() throws {
    let r = try Ground()
    try r.theirs("one.txt")
    let first = try #require(try r.untested())
    #expect(FileManager.default.fileExists(atPath: r.task + "/one.txt"))
    try r.theirs("two.txt")
    let second = try #require(try r.untested(first))
    #expect(second != first && FileManager.default.fileExists(atPath: r.task + "/two.txt"))
    #expect(try r.at("main", r.origin) == r.at("HEAD", r.other))
    #expect(try r.land(tested: second) == .landed(second))
}

/// The same lines changed: the merge is left open in the branch's folder, and goes on once it is resolved.
@Test func theSameLinesAreLeftToResolve() throws {
    let r = try Ground()
    try r.theirs("task.txt")
    #expect(try r.land() == .conflicts(["task.txt"]))
    #expect(Git.isMerging(r.task, remotes: .none))
    #expect(throws: GitError.self) { try r.land() }   // not resolved yet
    try r.commit("task.txt", "both", in: r.task)
    let commit = try #require(try r.untested())
    #expect(try r.land(tested: commit) == .landed(commit))
}

/// Changes in no commit wouldn't go in, and with nothing new there is nothing to put in.
@Test func onlyCommittedWorkGoesIn() throws {
    let r = try Ground()
    try "more\n".write(toFile: r.task + "/more.txt", atomically: true, encoding: .utf8)
    #expect(throws: GitError.self) { try r.land() }
    try FileManager.default.removeItem(atPath: r.task + "/more.txt")
    try Ground.git(["reset", "-q", "--hard", "main"], r.task)
    #expect(throws: GitError.self) { try r.land() }
}

/// A base that takes no push says why, and nothing went in.
@Test func aBaseThatTakesNoPushSaysWhy() throws {
    let r = try Ground(), before = try r.at("main", r.origin), hook = r.origin + "/hooks/pre-receive"
    let commit = try #require(try r.untested())
    try FileManager.default.createDirectory(atPath: r.origin + "/hooks", withIntermediateDirectories: true)
    try "#!/bin/sh\necho 'main is protected' >&2\nexit 1\n".write(toFile: hook, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook)
    let said = #expect(throws: GitError.self) { try r.land(tested: commit) }
    #expect(said?.stderr?.contains("main is protected") == true)
    #expect(try r.at("main", r.origin) == before)
}
