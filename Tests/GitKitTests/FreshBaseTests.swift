import Foundation
import TestSupport
import Testing

@testable import Core
@testable import GitKit

private func git(_ args: [String], _ dir: String) throws { try Git.run(args, cwd: dir, remotes: .none) }
private func commit(_ file: String, in dir: String) throws {
    try "x\n".write(toFile: dir + "/" + file, atomically: true, encoding: .utf8)
    try git(["add", file], dir)
    try git(["commit", "-qm", file], dir)
}
private func at(_ rev: String, _ dir: String) throws -> String {
    try Git.line(["rev-parse", rev], cwd: dir, remotes: .none)
}

/// How a project's `main` stands to origin's. `steps` make it so, from the two being even.
struct Standing: CustomTestStringConvertible, Sendable {
    let testDescription: String, starts: String, steps: [Step]
    enum Step: Sendable { case theirs, mine, gone, unset, followsLocal }
}
private let standings = [
    Standing(testDescription: "even", starts: "main", steps: []),
    Standing(testDescription: "behind", starts: "origin/main", steps: [.theirs]),
    Standing(testDescription: "ahead", starts: "main", steps: [.mine]),
    Standing(testDescription: "diverged", starts: "main", steps: [.theirs, .mine]),
    Standing(testDescription: "follows nothing", starts: "main", steps: [.theirs, .unset]),
    Standing(testDescription: "its remote branch deleted", starts: "main", steps: [.theirs, .gone]),
    Standing(testDescription: "follows a local branch", starts: "main", steps: [.theirs, .followsLocal])
]

/// A clone whose `main` stands as `steps` say. origin's new commits are fetched, not pulled.
private func project(_ steps: [Standing.Step]) throws -> String {
    let origin = try tempRepo(), repo = tmp().path + "/clone"
    try git(["clone", "-q", origin, repo], origin)
    for step in steps {
        switch step {
        case .theirs:
            try commit("theirs.txt", in: origin)
            try git(["fetch", "-q"], repo)
        case .mine: try commit("main.txt", in: repo)
        case .unset: try git(["branch", "--unset-upstream"], repo)
        case .gone: try git(["update-ref", "-d", "refs/remotes/origin/main"], repo)
        case .followsLocal:
            try git(["branch", "next", "origin/main"], repo)
            try git(["branch", "-q", "--set-upstream-to=next"], repo)
        }
    }
    return repo
}

/// A new branch starts from origin's `main` when the project's own only lacks its commits, and from the project's own
/// otherwise. `main` and the user's folder stay where they are, the branch doesn't follow origin's `main` (a push would
/// go there), and only what it commits counts as its own.
@Test(arguments: standings) func aNewBranchStartsFromTheNewerBase(_ standing: Standing) throws {
    let repo = try project(standing.steps), before = try at("main", repo)
    let starts = try at(standing.starts, repo)
    let path = try Git.addWorktree(
        repo: repo, branch: "feat", base: "main", into: tmp(), copyFiles: [], remotes: .none)
    #expect(try at("HEAD", path) == starts)
    #expect(try at("main", repo) == before && at("HEAD", repo) == before)
    #expect(!Git.hasUpstream(path, remotes: .none))
    #expect(try !Git.hasWorkToPush(path, base: "main", remotes: .none))
    try commit("feat.txt", in: path)
    try expectOnlyItsOwn(path)
}

/// It stays so when `main` gets commits of its own later, or is pulled.
@Test(arguments: [["commit"], ["pull"], ["commit", "pull"]])
func aBranchsOwnWorkStaysItsOwnAsMainMoves(_ moves: [String]) throws {
    let repo = try project([.theirs])
    let path = try Git.addWorktree(
        repo: repo, branch: "feat", base: "main", into: tmp(), copyFiles: [], remotes: .none)
    try commit("feat.txt", in: path)
    for move in moves {
        if move == "commit" { try commit("main.txt", in: repo) } else { try git(["pull", "-q", "--no-rebase"], repo) }
    }
    try expectOnlyItsOwn(path)
}

private func expectOnlyItsOwn(_ path: String) throws {
    #expect(try Git.branchFiles(path, base: "main", remotes: .none) == ["feat.txt"])
    #expect(try Git.diff(path, source: .branch(base: "main"), remotes: .none).map(\.path) == ["feat.txt"])
    #expect(try Git.log(path, base: "main", remotes: .none).map(\.subject) == ["feat.txt"])
    #expect(try Git.hasWorkToPush(path, base: "main", remotes: .none))
}

/// In a folder of repositories each branch starts from its own repository's newer base.
@Test func aBranchAcrossRepositoriesStartsFromEachNewerBase() throws {
    let folder = tmp().path
    try FileManager.default.moveItem(atPath: try project([.theirs]), toPath: folder + "/behind")
    try FileManager.default.moveItem(atPath: try project([.theirs, .mine]), toPath: folder + "/diverged")
    let group = try Git.addWorktrees(project: folder, branch: "feat", into: tmp(), copyFiles: [], remotes: .none)
    #expect(try at("HEAD", group + "/behind") == at("origin/main", folder + "/behind"))
    #expect(try at("HEAD", group + "/diverged") == at("main", folder + "/diverged"))
}
