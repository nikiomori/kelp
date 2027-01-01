import Foundation

// Agents Overview's agent speaks first: what Kelp finds in the projects, and what that agent suggests to do next. The
// user starts each of these or leaves it.

/// Something worth doing that Agents Overview's agent suggests.
public struct OverviewIdea: Codable, Sendable, Equatable, Identifiable {
    public var id: String, repoId: String, title: String, why: String
    /// What becomes the user's words for the new goal once they press Start. nil for pull requests to merge.
    public var words: String?
    /// The pull requests to merge, with the commits that were ready.
    public var pulls: [OverviewFact.Pull]?
    public init(
        id: String = UUID().uuidString, repoId: String, title: String, why: String, words: String? = nil,
        pulls: [OverviewFact.Pull]? = nil
    ) {
        (self.id, self.repoId, self.title, self.why) = (id, repoId, title, why)
        (self.words, self.pulls) = (words, pulls)
    }
}

/// Suggests something to do next: a goal (`words`) or pull requests that are ready to merge (`pulls`). Nothing
/// starts before the user says so. At most three wait at once, and what they left for later is refused for a month.
public struct OverviewSuggest: RPCMethod {
    public static let name = "overview.suggest"
    public typealias Result = [OverviewIdea]
    public var repoId: String, title: String, why: String, words: String?, pulls: [Int]?
    public init(repoId: String, title: String, why: String, words: String? = nil, pulls: [Int]? = nil) {
        (self.repoId, self.title, self.why, self.words, self.pulls) = (repoId, title, why, words, pulls)
    }
}

/// The suggestions that wait for the user.
public struct OverviewIdeas: InternalMethod {
    public static let name = "overview.ideas"
    public typealias Result = [OverviewIdea]
    public init() {}
}

/// The user's answer to a suggestion. With `yes` its goal begins; pull requests are merged by who asks this.
public struct OverviewSettle: InternalMethod {
    public static let name = "overview.settle"
    public typealias Result = Done
    public var id: String, yes: Bool
    public init(id: String, yes: Bool) { (self.id, self.yes) = (id, yes) }
}

/// Every suggestion that waits, sent whenever one comes or goes.
public struct OverviewIdeasEvent: RPCEvent, Equatable {
    public static let name = "event.overviewIdeas"
    public var ideas: [OverviewIdea]
    public init(ideas: [OverviewIdea]) { self.ideas = ideas }
}

/// Something about a project that Kelp sees by itself, without a model.
public struct OverviewFact: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The newest runs of these workflows failed on the base branch.
        case fails
        /// These pull requests can go in.
        case ready
    }
    public struct Pull: Codable, Sendable, Equatable {
        public var number: Int, title: String, head: String
        public init(number: Int, title: String, head: String) {
            (self.number, self.title, self.head) = (number, title, head)
        }
    }
    public var repoId: String, kind: Kind, workflows: [String], pulls: [Pull]
    public var id: String { "\(kind.rawValue) \(repoId)" }
    public init(repoId: String, kind: Kind, workflows: [String] = [], pulls: [Pull] = []) {
        (self.repoId, self.kind, self.workflows, self.pulls) = (repoId, kind, workflows, pulls)
    }
}

/// What Kelp sees in the projects the user worked on this week, as it was at most a few minutes ago.
public struct OverviewFacts: InternalMethod {
    public static let name = "overview.facts"
    public typealias Result = [OverviewFact]
    public static var timeout: TimeInterval? { 120 }
    public init() {}
}
