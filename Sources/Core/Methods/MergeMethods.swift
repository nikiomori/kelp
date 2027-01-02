import Foundation

/// Merges a PR. `method` is squash (the default), merge or rebase, and a joint pull request (`GitHubMergeAll`) is
/// always merged with a merge commit. `pr` defaults to the workspace's linked PR. `head` is the commit that was on
/// screen, and GitHub merges only while it is still the PR's head. Agents Overview's agent may ask for a merge too:
/// its row asks the user, for up to `answerWithin`, and only the commit they were asked about lands.
public struct GitHubPRMerge: RPCMethod {
    public static let name = "github.pr-merge"
    public typealias Result = Done
    public static let answerWithin: TimeInterval = 600
    public static var timeout: TimeInterval? { answerWithin + 330 }
    public var worktreeId: String, pr: Int?, method: String?, head: String?
    public init(worktreeId: String, pr: Int? = nil, method: String? = nil, head: String? = nil) {
        self.worktreeId = worktreeId
        self.pr = pr
        self.method = method
        self.head = head
    }
}

/// Runs a pull request's failed checks again (GitHub Actions), those that failed only. `pr` defaults to the workspace's
/// linked PR. Agents Overview's agent may ask for this too, on its row (`OverviewAsk.rerun`).
public struct GitHubPRRerun: RPCMethod {
    public static let name = "github.pr-rerun"
    public typealias Result = Done
    public static var timeout: TimeInterval? { GitHubPRMerge.timeout }
    public var worktreeId: String, pr: Int?
    public init(worktreeId: String, pr: Int? = nil) {
        self.worktreeId = worktreeId
        self.pr = pr
    }
}

/// Puts pull requests of a project together as one, and merges that one with a merge commit once its checks pass, so
/// GitHub marks each of them as merged. Those that conflict stay out (`JointMerge.leftOut`). It is the user's OK for
/// the commits in `prs`, those on their screen: one with a newer commit is refused.
public struct GitHubMergeAll: InternalMethod {
    public static let name = "github.mergeAll"
    public typealias Result = JointMerge
    public static var timeout: TimeInterval? { 330 }
    public struct Pick: Codable, Sendable, Equatable {
        public var number: Int, head: String
        public init(number: Int, head: String) { (self.number, self.head) = (number, head) }
    }
    public var repoId: String, prs: [Pick]
    public init(repoId: String, prs: [Pick]) { (self.repoId, self.prs) = (repoId, prs) }
}

/// What Agents Overview's row asks before it merges a pull request for the user (`GitHubPRMerge`). It starts with
/// "Allow", so Kelp offers its two answers wherever it shows (`Session.asksPermission`); the cards and the phone word
/// it as a merge.
public struct MergeAsk: Equatable, Sendable {
    public let project: String
    /// The pull request and the branch it goes to: "#128 Order emails → main".
    public let what: String
    /// How it lands: squash, merge or rebase.
    public let method: String
    /// How many of its checks passed, or nil when it has none.
    public let passed: Int?, checks: Int?

    private static let start = "Allow merging "

    public static func question(_ view: GitHub.PRView, project: String, method: String) -> String {
        let pr = view.pr, all = pr.checks.passed + pr.checks.failed + pr.checks.pending
        return question(
            project: project, what: "#\(pr.number) \(OverviewAsk.line(pr.title)) → \(view.baseRefName)",
            method: method, passed: pr.checks.passed, checks: all)
    }

    static func question(project: String, what: String, method: String, passed: Int, checks: Int) -> String {
        let said = checks == 0 ? "no checks" : "\(passed) of \(checks) checks passed"
        return "\(start)\(project) \(what) (\(method), \(said))?"
    }

    /// What the answer names (`SessionChoose.run`), so it answers this question alone.
    public static func run(_ question: String) -> String { "merge/" + question }

    /// Reads a question back. The checks are its last words, so a title that ends the same way can't stand for them.
    public init?(_ question: String) {
        let form = /Allow merging (.+?) (#\d+ .+) \((\w+), (?:no checks|(\d+) of (\d+) checks passed)\)\?/
        guard let match = question.wholeMatch(of: form) else { return nil }
        (project, what, method) = (String(match.1), String(match.2), String(match.3))
        passed = match.4.flatMap { Int($0) }
        checks = match.5.flatMap { Int($0) }
    }
}
