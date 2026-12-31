import Core
import Foundation

/// A pull request as gh gives it, with its checks by name.
extension GitHub {
    /// A pull request and the names of its checks that passed, for putting several together (`JointMerge.checks`).
    public struct Candidate: Sendable {
        public var pr: PullRequest, passed: Set<String>
        public init(pr: PullRequest, passed: Set<String>) { (self.pr, self.passed) = (pr, passed) }
    }
    public static func candidates(cwd: String) throws -> [Candidate] {
        try JSONDecoder().decode([RawPR].self, from: gh(["pr", "list", "-L", "100", "--json", prFields], cwd: cwd))
            .map(\.candidate)
    }
    public static func candidate(cwd: String, number: Int) throws -> Candidate {
        try JSONDecoder().decode(RawPR.self, from: gh(["pr", "view", String(number), "--json", prFields], cwd: cwd))
            .candidate
    }

    /// Whether the repository takes merge commits, or only squashed or rebased changes.
    public static func takesMergeCommits(cwd: String) throws -> Bool {
        struct Allowed: Decodable { var mergeCommitAllowed: Bool }
        let said = try gh(["repo", "view", "--json", "mergeCommitAllowed"], cwd: cwd)
        return try JSONDecoder().decode(Allowed.self, from: said).mergeCommitAllowed
    }

    struct RawRollup: Decodable {
        var name: String?, context: String?, workflowName: String?, startedAt: String?, completedAt: String?
        var status: String?, conclusion: String?, state: String?
    }
    /// A person (login) or a team (name) asked for a review.
    struct Reviewer: Decodable { var login: String?, name: String? }
    struct RawPR: Decodable {
        var number: Int, title: String, url: String, author: Login, headRefName: String, headRefOid: String?
        var isDraft: Bool, state: String, reviewDecision: String?, statusCheckRollup: [RawRollup]?,
            mergeStateStatus: String?, updatedAt: String?, reviewRequests: [Reviewer]?, mergedAt: String?,
            createdAt: String?, body: String?, baseRefName: String?

        var candidate: Candidate {
            let passed = verdicts(statusCheckRollup ?? []).filter { $0.value == .passed }.keys
            return Candidate(pr: pullRequest, passed: Set(passed))
        }
        var pullRequest: PullRequest {
            var pr = PullRequest(
                number: number, title: title, url: url, author: author.login, headRefName: headRefName,
                isDraft: isDraft, state: state,
                reviewDecision: reviewDecision?.isEmpty == false ? reviewDecision : nil,
                checks: summarize(statusCheckRollup ?? []), headRefOid: headRefOid)
            pr.mergeState = mergeStateStatus
            pr.updatedAt = updatedAt
            pr.mergedAt = mergedAt
            pr.createdAt = createdAt
            pr.baseRefName = baseRefName
            pr.agent = PRAgent.named(body: body, branch: headRefName)
            pr.reviewRequests = reviewRequests?.compactMap { $0.login ?? $0.name }
            return pr
        }
    }

    private enum Verdict { case passed, failed, pending, none }
    private static func summarize(_ rollup: [RawRollup]) -> PullRequest.Checks {
        let latest = latest(rollup), all = latest.values.map(verdict)
        var checks = PullRequest.Checks(
            passed: all.count { $0 == .passed }, failed: all.count { $0 == .failed },
            pending: all.count { $0 == .pending })
        let starts = latest.values.compactMap { $0.startedAt.flatMap(CIRuns.date) }
        let ends = latest.values.compactMap { $0.completedAt.flatMap(CIRuns.date) }
        // GitHub dates a check that hasn't ended in the year 1.
        if checks.pending == 0, let start = starts.min(), let end = ends.max(), end > start {
            checks.took = end.timeIntervalSince(start)
        }
        return checks
    }
    /// How each check stands, by workflow/name.
    private static func verdicts(_ rollup: [RawRollup]) -> [String: Verdict] { latest(rollup).mapValues(verdict) }
    /// The rollup keeps check runs from superseded workflow runs; only the latest counts.
    private static func latest(_ rollup: [RawRollup]) -> [String: RawRollup] {
        var latest: [String: RawRollup] = [:]
        for check in rollup {
            let key = "\(check.workflowName ?? "")/\(check.name ?? check.context ?? "")"
            if let old = latest[key], (old.startedAt ?? "") > (check.startedAt ?? "") { continue }
            latest[key] = check
        }
        return latest
    }
    private static func verdict(_ check: RawRollup) -> Verdict {
        // CheckRun has status+conclusion; StatusContext has only state.
        switch check.status.map({ $0 == "COMPLETED" ? check.conclusion ?? "" : "PENDING" }) ?? check.state ?? "" {
        case "SUCCESS": .passed
        case "PENDING", "EXPECTED": .pending
        case "FAILURE", "ERROR", "TIMED_OUT", "CANCELLED", "ACTION_REQUIRED", "STARTUP_FAILURE": .failed
        default: .none   // NEUTRAL, SKIPPED, STALE
        }
    }
}
