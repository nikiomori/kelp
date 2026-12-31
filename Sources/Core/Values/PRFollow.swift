import Foundation

/// A chat's pull request that kelpd sees through to its merge (`session.follow`). It hands a failed check's log, or a
/// conflict with the base branch, to the chat, and asks the user once the pull request can go in.
public struct PRFollow: Codable, Sendable, Equatable, Hashable {
    /// How many times the chat is given something to fix before the user is asked.
    public static let most = 3

    public enum State: String, Codable, Sendable, CaseIterable {
        /// Waits for GitHub (checks, a review) or for the chat's turn to end. No agent runs for it.
        case watching
        /// The chat was given what stands in the way (`what`) and hasn't pushed since.
        case fixing
        /// The pull request can be merged, and the user is asked.
        case ready
        /// A reviewer asked for changes. What they wrote stays out of the chat, because anyone may write there.
        case review
        /// The chat was given it `most` times.
        case tried
        /// The chat ended its turn and pushed nothing.
        case unpushed
        /// GitHub's rules keep it from merging, for a reason Kelp can't name.
        case blocked
        /// Whether it takes a word from somebody: the user, but for `byManager`.
        public var asks: Bool { ![.watching, .fixing].contains(self) }
    }

    /// Tells this following from one the user ended and began again.
    public var id = UUID()
    public var number: Int, title: String, url: String, base: String, project: String
    public var state = State.watching, since = Date()
    /// The failed check the chat was given, or nil for a conflict with the base branch.
    public var what: String?
    public var tries = 0
    public var passed = 0, checks = 0
    /// The pull request's commit when it was last read, which is the one a merge lands.
    public var head: String?
    /// The commit whose failure or conflict the chat was given last, and when.
    public var given: String?, givenAt: Date?
    /// Whether the manager of the tasks merges it, so the user isn't asked to (`TreeCheck`).
    public var byManager: Bool?

    /// Whether the user has to say what's next.
    public var asks: Bool { state.asks && !(state == .ready && byManager == true) }

    public init(number: Int, title: String, url: String, base: String, project: String) {
        (self.number, self.title, self.url, self.base, self.project) = (number, title, url, base, project)
    }

    /// Names the question on a phone, for one commit: an answer to an older one does nothing.
    public var ask: String { "\(id.uuidString)/\(head ?? "")" }

    /// The question the phone and its notification ask, in the form of any merge (`MergeAsk`).
    public var question: String {
        let title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return MergeAsk.question(
            project: project, what: "#\(number) \(title) → \(base)", method: "squash", passed: passed, checks: checks)
    }
}

extension Session {
    /// Whether its pull request, followed to the merge, waits for the user. While the agent works, or asks something
    /// itself, that goes first.
    public var followAsks: Bool { follow?.asks == true && [.done, .error, .paused, .idle].contains(status) }
    /// Whether kelpd follows its pull request and nobody has to do anything yet.
    public var followed: Bool { follow != nil && !followAsks && status != .exited }
}

/// Follows the pull request of the session's branch to its merge, or stops. The user's own, and Agents Overview's agent
/// may ask for it in a turn the user began.
public struct SessionFollow: RPCMethod {
    public static let name = "session.follow"
    public typealias Result = Done
    public var id: String, on: Bool
    public init(id: String, on: Bool = true) {
        self.id = id
        self.on = on
    }
}
