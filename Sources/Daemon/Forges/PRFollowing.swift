import Core
import Foundation

extension PRFollow {
    /// What kelpd does after a look at the pull request.
    enum Step: Equatable { case nothing, end, giveCheck, giveConflict }

    /// How long after the chat's turn ended a push has to show on GitHub.
    static let pushShows: TimeInterval = 120

    /// Takes in what GitHub says and returns what to do. `chat` is the chat's status, and `stopped` when it got it.
    mutating func take(
        _ view: GitHub.PRView, chat: AgentStatus, stopped: Date?, now: Date = Date()
    ) -> Step {
        let pr = view.pr, was = state
        guard pr.state == "OPEN" else { return .end }
        (title, base, head) = (pr.title, view.baseRefName, pr.headRefOid)
        (passed, checks) = (pr.checks.passed, pr.checks.passed + pr.checks.failed + pr.checks.pending)
        defer { if state != was { since = now } }

        if pr.reviewDecision == "CHANGES_REQUESTED" {
            state = .review
            return .nothing
        }
        // A branch behind its base, where GitHub wants it up to date, takes the same merge as one in conflict.
        let conflict = pr.mergeState == "DIRTY" || pr.mergeState == "BEHIND"
        // A run's log can be read once the run is over, and by then every failed check is known.
        if conflict || pr.checks.failed > 0 && pr.checks.pending == 0 {
            return give(conflict: conflict, busy: [.working, .waiting].contains(chat), stopped: stopped, now: now)
        }
        state =
            pr.checks.pending > 0 || pr.isDraft || pr.reviewDecision == "REVIEW_REQUIRED"
            ? .watching
            : ["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(pr.mergeState)
                ? .ready
                : pr.mergeState == "BLOCKED" ? .blocked : .watching   // UNKNOWN: GitHub is still working it out
        return .nothing
    }

    private mutating func give(conflict: Bool, busy: Bool, stopped: Date?, now: Date) -> Step {
        if let given, given == head {   // the chat has it already
            guard state == .fixing || state == .watching, !busy else { return .nothing }
            state = .fixing
            let ended = stopped.map { $0 > givenAt ?? .distantPast && now.timeIntervalSince($0) > Self.pushShows }
            if ended == true { state = .unpushed }
            return .nothing
        }
        guard !busy else {   // it may be at this very thing
            state = .watching
            return .nothing
        }
        guard tries < Self.most else {
            state = .tried
            return .nothing
        }
        tries += 1
        (state, what, given, givenAt) = (.fixing, nil, head, now)
        return conflict ? .giveConflict : .giveCheck
    }
}
