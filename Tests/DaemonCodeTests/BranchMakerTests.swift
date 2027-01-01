import Core
import Foundation
import GitKit
import Testing

@testable import Daemon
@testable import DaemonTestKit

// Which agent made a pull request, from the chats on its branch (`Store.credited`).

private func pull(_ branch: String, opened: Date, says agent: String? = nil) -> GitHub.PullRequest {
    var pr = GitHub.PullRequest(
        number: 7, title: "T", url: "", author: "ada", headRefName: branch, isDraft: false, state: "OPEN",
        checks: .init())
    pr.createdAt = opened.formatted(.iso8601)
    pr.agent = agent
    return pr
}
private let later = Date().addingTimeInterval(3600), earlier = Date().addingTimeInterval(-3600)

/// A chat of `agent`'s in a worktree of its own on a new branch, as Claude Code makes them.
private func chat(_ w: World, on branch: String, agent: String = "claude", role: SessionRole? = nil) async throws
    -> Session
{
    let folder = w.repo.path + "/.claude/worktrees/" + branch
    if !FileManager.default.fileExists(atPath: folder) {
        try Git.run(["worktree", "add", "-q", "-b", branch, folder], cwd: w.repo.path, remotes: .none)
    }
    let home = try await firstWorkspace(w)
    var chat = Session(worktreeId: home.id, cwd: home.path, command: agent, agent: agent)
    chat.branchFolder = folder
    chat.role = role
    return try w.d.store.save(chat)
}

/// The agent whose chat made the branch made its pull request, whatever the pull request says itself, and it is still
/// known when the chat and its folder are gone. Other pull requests keep what they say.
@Test func aPullRequestsAgentOutlivesItsChat() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let mine = try await chat(w, on: "fix")
    let prs = [pull("fix", opened: later, says: "codex"), pull("theirs", opened: later, says: "cursor")]
    #expect(try w.d.store.credited(prs, in: w.repo).map(\.agent) == ["claude", "cursor"])
    _ = try w.d.store.delete(mine)
    try Git.run(
        ["worktree", "remove", "--force", w.repo.path + "/.claude/worktrees/fix"], cwd: w.repo.path, remotes: .none)
    try Git.run(["branch", "-D", "fix"], cwd: w.repo.path, remotes: .none)
    #expect(try w.d.store.credited(prs, in: w.repo).map(\.agent) == ["claude", "cursor"])
}

/// An agent that came to the branch once its pull request was open (Fix with Agent, a review) didn't make it.
@Test func anAgentThatCameLaterDidntMakeIt() async throws {
    let w = try await world()
    defer { w.d.stop() }
    _ = try await chat(w, on: "fix")
    _ = try await chat(w, on: "look", role: .reviewer)
    #expect(try w.d.store.credited([pull("fix", opened: earlier)], in: w.repo).map(\.agent) == [nil])
    #expect(try w.d.store.credited([pull("look", opened: later)], in: w.repo).map(\.agent) == [nil])
}

/// A chat whose worktree is gone isn't taken for one at work in the project's own folder, which the worktree was in.
@Test func aChatWhoseWorktreeIsGoneMakesNothingElse() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let gone = try await chat(w, on: "fix")
    try Git.run(
        ["worktree", "remove", "--force", w.repo.path + "/.claude/worktrees/fix"], cwd: w.repo.path, remotes: .none)
    try Git.run(["checkout", "-q", "-b", "mine"], cwd: w.repo.path, remotes: .none)
    try w.d.store.noteBranch(of: gone, since: Date())
    #expect(try w.d.store.credited([pull("mine", opened: later)], in: w.repo).map(\.agent) == [nil])
}

/// The first agent on a branch made it, until the branch is made anew under the same name.
@Test func theFirstAgentOnABranchMadeIt() async throws {
    let w = try await world()
    defer { w.d.stop() }
    let first = try await chat(w, on: "fix"), second = try await chat(w, on: "fix", agent: "codex")
    try w.d.store.noteBranch(of: first, since: Date())
    try w.d.store.noteBranch(of: second, since: Date())
    func maker() throws -> String? {
        try w.d.store.credited([pull("fix", opened: later)], in: w.repo).first?.agent
    }
    #expect(try maker() == "claude")
    // As a branch made an hour on would say in its log.
    let log = w.repo.path + "/.git/logs/refs/heads/fix"
    let none = String(repeating: "0", count: 40)
    try "\(none) \(none) A <a@b> \(Int(Date().timeIntervalSince1970) + 1800) +0000\tbranch: Created\n"
        .write(toFile: log, atomically: true, encoding: .utf8)
    try w.d.store.noteBranch(of: second, since: Date())
    #expect(try maker() == "codex")
}

/// In the project's own folder only a turn tells: one that made the branch it ends on made its pull request. The base
/// branch, which every chat there starts on, has no maker, and a chat that merely sits there makes nothing.
@Test func aTurnInTheProjectsFolderMakesItsBranch() async throws {
    let w = try await world(agents: [.init(id: "fake", name: "Fake", command: "/bin/cat")])
    defer { w.d.stop() }
    let home = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: home.id, agent: "fake"))
    let live = try #require(w.d.sessions.existing(chat.id))
    func agents() throws -> [String?] {
        try w.d.store.credited([pull("main", opened: later), pull("fix", opened: later)], in: w.repo).map(\.agent)
    }
    try await beginTurn(w, live)
    live.noteTurn(.done)
    await live.turnWorkDone()
    #expect(try agents() == [nil, nil])
    try await beginTurn(w, live)
    try Git.run(["checkout", "-q", "-b", "fix"], cwd: w.repo.path, remotes: .none)
    #expect(try agents() == [nil, nil])
    live.noteTurn(.done)
    await live.turnWorkDone()
    #expect(try agents() == [nil, "fake"])
}

/// A worktree the agent goes into is noted then, before its turn ends: it may be on its next branch by then.
@Test func aBranchIsNotedWhenTheAgentGoesIntoIt() async throws {
    let w = try await world(agents: [.init(id: "fake", name: "Fake", command: "/bin/cat")])
    defer { w.d.stop() }
    let home = try await firstWorkspace(w)
    let chat = try await w.c.call(SessionCreate(worktreeId: home.id, agent: "fake"))
    let live = try #require(w.d.sessions.existing(chat.id))
    for branch in ["one", "two"] {
        let folder = w.repo.path + "/.claude/worktrees/" + branch
        try Git.run(["worktree", "add", "-q", "-b", branch, folder], cwd: w.repo.path, remotes: .none)
        _ = try await w.c.call(
            "session.hook", .obj(["id": .string(chat.id), "event": "working", "cwd": .string(folder)]))
        await live.turnWorkDone()
    }
    let prs = ["one", "two"].map { pull($0, opened: later) }
    #expect(try w.d.store.credited(prs, in: w.repo).map(\.agent) == ["fake", "fake"])
}
