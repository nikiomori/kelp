import Core
import Foundation

/// What a chat says about its pull request while kelpd sees it through to the merge (`PRFollow`).
extension Session {
    /// Since when it stands as it does: its status, or what its followed pull request waits for.
    package var since: Date { max(follow?.since ?? .distantPast, statusAt ?? createdAt) }

    /// The question or the news that waits for the user, on its row, its card and its banner. nil while nothing does.
    package var followWords: String? {
        guard followAsks, let follow else { return nil }
        let what = follow.what.map { "“\($0)”" } ?? String(localized: "the conflict with \(follow.base)")
        switch follow.state {
        case .watching, .fixing: return nil
        case .ready:
            let ask = String(localized: "Merge this pull request?")
            return follow.checks == 0
                ? ask : ask + " " + String(localized: "\(follow.passed) of \(follow.checks) checks passed") + "."
        case .review: return String(localized: "A reviewer asked for changes.")
        case .tried: return String(localized: "\(PRFollow.most) tries didn’t fix \(what).")
        case .unpushed: return String(localized: "The agent stopped and pushed no fix for \(what).")
        case .blocked: return String(localized: "The repository’s rules block the merge.")
        }
    }

    /// How the following goes while nobody has to do anything: "#128 · Fixing “unit tests” · try 1 of 3".
    package var followLine: String? {
        guard followed, let follow else { return nil }
        if follow.state == .fixing {
            let fixing =
                follow.what.map { String(localized: "Fixing “\($0)”") }
                ?? String(localized: "Merging \(follow.base) in")
            return "#\(follow.number) · \(fixing) · " + String(localized: "try \(follow.tries) of \(PRFollow.most)")
        }
        guard status != .working else { return nil }   // what it does now says more
        let following = String(localized: "Following #\(String(follow.number))")
        return follow.checks == 0
            ? following
            : following + " · " + String(localized: "\(follow.passed) of \(follow.checks) checks passed")
    }
}
