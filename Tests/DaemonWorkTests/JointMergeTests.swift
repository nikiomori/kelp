import Agents
import Foundation
import Integrations
import TestSupport
import Testing

@testable import Core
@testable import Daemon
@testable import DaemonTestKit
@testable import GitKit

private func candidate(
    _ checks: (Int, Int, Int), _ merge: String = "CLEAN", passed: Set<String> = ["CI/unit", "CI/lint"],
    head: String = "a", state: String = "OPEN", number: Int = 136, base: String = "main", draft: Bool = false
) -> GitHub.Candidate {
    var pr = GitHub.PullRequest(
        number: number, title: "T", url: "u", author: "ada", headRefName: "b", isDraft: draft, state: state,
        checks: .init(passed: checks.0, failed: checks.1, pending: checks.2), headRefOid: head)
    (pr.mergeState, pr.baseRefName) = (merge, base)
    return .init(pr: pr, passed: passed)
}

/// The joint pull request goes in only with the commit the user said OK to, once every check its parts had passed has
/// passed on it too.
@Test(arguments: [
    (candidate((2, 0, 0)), JointMerge.Step.merge),
    (candidate((2, 0, 0), "HAS_HOOKS"), .merge),
    (candidate((3, 0, 0), passed: ["CI/unit", "CI/lint", "CI/more"]), .merge),
    (candidate((0, 0, 0), passed: []), .wait),   // GitHub calls it clean before it names the first check
    (candidate((1, 0, 0), passed: ["CI/lint"]), .wait),   // and between one check and the next
    (candidate((1, 0, 1), "UNSTABLE", passed: ["CI/lint"]), .wait),
    (candidate((1, 1, 0), "UNSTABLE", passed: ["CI/lint"]), .wait),
    (candidate((2, 0, 0), "BLOCKED"), .wait), (candidate((2, 0, 0), "DIRTY"), .wait),
    (candidate((2, 0, 0), "UNKNOWN"), .wait),
    (candidate((2, 0, 0), head: "b"), .wait),   // someone pushed onto it: that isn't what the user said OK to
    (candidate((2, 0, 0), state: "MERGED"), .merged), (candidate((2, 0, 0), state: "CLOSED"), .closed)
])
func aJointPullRequestGoesInOnceItsChecksPassed(_ now: GitHub.Candidate, _ step: JointMerge.Step) {
    let joint = JointMerge(
        repoId: "r", number: 136, head: "a", taken: [], leftOut: [], checks: ["CI/lint", "CI/unit"])
    #expect(joint.step(now) == step)
}

/// Only what was on the user's screen goes in: a newer commit, a draft, one closed since and one to another branch are
/// refused, before anything is pushed.
@Test func onlyThePullRequestsOnScreenGoIn() throws {
    let open = [
        candidate((1, 0, 0), head: "c", number: 132), candidate((1, 0, 0), head: "a", number: 131),
        candidate((1, 0, 0), number: 133, draft: true), candidate((1, 0, 0), number: 134, base: "next")
    ]
    func pick(_ picks: (Int, String)...) throws -> [Int] {
        try JointMerges.picked(picks.map { .init(number: $0, head: $1) }, from: open).parts.map(\.pr.number)
    }
    #expect(try pick((132, "c"), (131, "a"), (131, "a")) == [131, 132])
    for (picks, why) in [
        ([(131, "a"), (132, "old")], "#132 has new commits"), ([(131, "a"), (133, "a")], "#133 can"),
        ([(131, "a"), (99, "a")], "#99 can"), ([(131, "a"), (134, "a")], "same branch"),
        ([(131, "a")], "Two or more"), ([], "Two or more")
    ] {
        #expect {
            _ = try JointMerges.picked(picks.map { .init(number: $0.0, head: $0.1) }, from: open)
        } throws: { "\($0)".contains(why) }
    }
    #expect(!AgentRules.methods.contains(GitHubMergeAll.name))   // the user's OK, so never an agent's
}

/// Three ready pull requests, two of which change the same line: two go in as one pull request, the third is named, and
/// the user's folder isn't touched. It is merged with a merge commit once its checks passed, and only then does the
/// third go to its agent.
@Test func readyPullRequestsGoInTogether() async throws {
    _ = fakeGh
    let fake = AgentManifest(id: "fake", name: "Fake", command: "/bin/zsh", args: ["-c", "cat"])
    let r = try await world(agents: [fake])
    defer { r.d.stop() }
    let path = r.repo.path, origin = tmp().path
    @Sendable func git(_ args: String..., at dir: String? = nil) throws -> String {
        try Git.line(args, cwd: dir ?? path, remotes: .none)
    }
    func says(_ what: String, _ answer: String, at dir: String? = nil) throws {
        let folder = URL(fileURLWithPath: dir ?? path).appendingPathComponent(".gh-says")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try answer.write(to: folder.appendingPathComponent(what), atomically: true, encoding: .utf8)
    }
    func pull(
        _ number: Int, _ branch: String, _ head: String, checks: [(String, String)] = [("unit", "SUCCESS")],
        merge: String = "CLEAN"
    ) -> String {
        let rollup = checks.map { #"{"name":"\#($0)","workflowName":"CI","status":"COMPLETED","conclusion":"\#($1)"}"# }
        return """
            {"author":{"login":"ada"},"headRefName":"\(branch)","headRefOid":"\(head)","isDraft":false,
            "number":\(number),"state":"OPEN","title":"\(branch)","url":"https://github.com/o/r/pull/\(number)",
            "body":"","baseRefName":"main","mergeStateStatus":"\(merge)",
            "statusCheckRollup":[\(rollup.joined(separator: ","))]}
            """
    }
    try "/.gh-says\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
    _ = try git("init", "-q", "--bare", origin)
    _ = try git("remote", "add", "origin", origin)
    _ = try git("push", "-q", "origin", "main")
    var heads: [Int: String] = [:], folders: [Int: Worktree] = [:]
    for (number, branch, file, text) in [
        (131, "curve", "tide.txt", "curve"), (132, "turn", "turn.txt", "turn"), (134, "round", "tide.txt", "round")
    ] {
        let folder = try await workspace(r, branch)
        try text.write(toFile: folder.path + "/" + file, atomically: true, encoding: .utf8)
        _ = try git("add", file, at: folder.path)
        _ = try git("commit", "-qm", branch, at: folder.path)
        (heads[number], folders[number]) = (try git("rev-parse", "HEAD", at: folder.path), folder)
        _ = try git("push", "-q", "origin", "\(branch):refs/pull/\(number)/head")
    }
    let round = try #require(folders[134])
    let chat = try await r.c.call(SessionCreate(worktreeId: round.id, agent: "fake", title: "Round"))
    let picks = heads.map { GitHubMergeAll.Pick(number: $0, head: $1) }
    try says(
        "pr-list",
        "["
            + [
                pull(134, "round", heads[134] ?? ""), pull(132, "turn", heads[132] ?? ""),
                pull(
                    131, "curve", heads[131] ?? "",
                    checks: [("unit", "SUCCESS"), ("lint", "SUCCESS"), ("old", "SKIPPED")])
            ].joined(separator: ",") + "]")
    let before = try [git("rev-parse", "HEAD"), git("status", "--porcelain"), git("branch", "--list")]

    // Where only squashed changes are taken nothing is pushed, and a branch whose pull request couldn't be opened goes.
    for (merges, answer, why) in [
        (false, "https://github.com/o/r/pull/136", "one by one"), (true, "", "which pull request it opened")
    ] {
        try says("repo-view", #"{"mergeCommitAllowed":\#(merges)}"#)
        try says("pr-create", answer)
        await #expect { _ = try await r.c.call(GitHubMergeAll(repoId: r.repo.id, prs: picks)) } throws: {
            "\($0)".contains(why)
        }
        #expect(try git("ls-remote", "--heads", "origin") == git("ls-remote", "origin", "refs/heads/main"))
        #expect(try r.d.store.joint(r.repo.id) == nil)
    }

    try says("pr-create", "https://github.com/o/r/pull/136")
    let joint = try await r.c.call(GitHubMergeAll(repoId: r.repo.id, prs: picks))
    #expect(joint.number == 136 && joint.taken.map(\.number) == [131, 132] && joint.checks == ["CI/lint", "CI/unit"])
    #expect(joint.leftOut == [.init(number: 134, title: "round", branch: "round", clash: 131)])
    let branch = "kelp/together-\(joint.head.prefix(8))"
    #expect(try git("ls-remote", "origin", "refs/heads/\(branch)").hasPrefix(joint.head))
    #expect(try [git("rev-parse", "HEAD"), git("status", "--porcelain"), git("branch", "--list")] == before)
    let body = "- #131\n- #132\n\nLeft out, because they conflict:\n\n- #134: it changes the same lines as #131"
    #expect(try String(contentsOfFile: fakeGh.log, encoding: .utf8).contains("\(body) --base main --head \(branch)"))
    await #expect { _ = try await r.c.call(GitHubMergeAll(repoId: r.repo.id, prs: picks)) } throws: {
        "\($0)".contains("#136 is still going in")
    }

    func merges() -> [String] { calls(r).filter { $0.hasPrefix("pr merge") } }
    for (checks, merge) in [([], "CLEAN"), ([("lint", "SUCCESS")], "CLEAN"), ([("lint", "FAILURE")], "UNSTABLE")] {
        try says("pr-view", pull(136, branch, joint.head, checks: checks, merge: merge))
        await r.d.follows.joints.look(joint, handing: r.d.follows)
        #expect(merges().isEmpty)
    }
    #expect(try r.d.store.joint(r.repo.id) == joint)
    try says("pr-view", pull(136, branch, joint.head, checks: [("lint", "SUCCESS"), ("unit", "SUCCESS")]))
    let left = pull(134, "round", heads[134] ?? "", merge: "DIRTY")   // what GitHub says of it once the others are in
    try says("pr-list", "[\(left)]", at: round.path)
    try says("pr-view", left, at: round.path)
    await r.d.follows.joints.look(joint, handing: r.d.follows)
    #expect(merges() == ["pr merge 136 --merge --match-head-commit \(joint.head) --delete-branch"])
    #expect(try r.d.store.joint(r.repo.id) == nil)
    #expect(r.d.sessions.existing(chat.id)?.snapshot.follow?.number == 134)
}

/// The joint pull request says in words how many it takes in, and names those left out only when there are some.
@Test func aJointPullRequestNamesItsParts() {
    #expect(JointMerges.title(2) == "Two pull requests together")
    #expect(JointMerges.title(14) == "Fourteen pull requests together")
    let joined = Git.Joined(head: "x", taken: [1, 2], left: [.init(number: 3, clash: nil)])
    #expect(JointMerges.body(joined).hasSuffix("Left out, because they conflict:\n\n- #3"))
    #expect(!JointMerges.body(Git.Joined(head: "x", taken: [1, 2])).contains("Left out"))
}
