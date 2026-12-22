import Foundation

/// Merges a PR. `method` is squash (the default), merge or rebase. `pr` defaults to the workspace's linked PR. `head`
/// is the commit that was on screen, and GitHub merges only while it is still the PR's head. Agents Overview's agent
/// may ask for a merge too: its row asks the user, for up to `answerWithin`, and only the commit they were asked about
/// lands.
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

/// What Agents Overview's row asks before it merges a pull request for the user (`GitHubPRMerge`). It starts with
/// "Allow", so Kelp offers its two answers wherever it shows (`Session.asksPermission`); the cards and the phone word
/// it as a merge.
public struct MergeAsk: Equatable, Sendable {
    public let project: String
    /// The pull request and the branch it goes to: "#128 Order emails → main".
    public let what: String
    /// How many of its checks passed, or nil when it has none.
    public let passed: Int?, checks: Int?

    private static let start = "Allow merging "

    public static func question(_ view: GitHub.PRView, project: String) -> String {
        let pr = view.pr, all = pr.checks.passed + pr.checks.failed + pr.checks.pending
        let title = pr.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let checks = all == 0 ? "no checks" : "\(pr.checks.passed) of \(all) checks passed"
        return "\(start)\(project) #\(pr.number) \(title) → \(view.baseRefName) (\(checks))?"
    }

    /// Reads a question back. The checks are its last words, so a title that ends the same way can't stand for them.
    public init?(_ question: String) {
        let form = /Allow merging (.+?) (#\d+ .+) \((?:no checks|(\d+) of (\d+) checks passed)\)\?/
        guard let match = question.wholeMatch(of: form) else { return nil }
        (project, what) = (String(match.1), String(match.2))
        passed = match.3.flatMap { Int($0) }
        checks = match.4.flatMap { Int($0) }
    }
}
