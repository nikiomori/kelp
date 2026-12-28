import Foundation

/// Pull requests of a project that go in together as one (`GitHubMergeAll`). kelpd made the joint pull request, and
/// merges it once its checks pass.
public struct JointMerge: Codable, Sendable, Equatable {
    public struct Part: Codable, Sendable, Equatable {
        public var number: Int, title: String, branch: String
        /// For one left out: the one taken whose lines it changes too, or nil when no single one is to blame.
        public var clash: Int?
        public init(number: Int, title: String, branch: String, clash: Int? = nil) {
            (self.number, self.title, self.branch, self.clash) = (number, title, branch, clash)
        }
    }
    public var repoId: String, number: Int
    /// The commit the user's OK is for. A commit pushed onto it later is theirs to merge.
    public var head: String
    public var taken: [Part], leftOut: [Part]
    /// The checks that passed on the pull requests taken. The joint one goes in once it passed them all too, because
    /// GitHub names a run's checks one by one and calls a pull request clean before the first of them.
    /// Limit: a check that runs on one of them only (its name has the number in it, say) never comes, and the user
    /// merges the joint one.
    public var checks: [String]
    public init(repoId: String, number: Int, head: String, taken: [Part], leftOut: [Part], checks: [String]) {
        (self.repoId, self.number, self.head) = (repoId, number, head)
        (self.taken, self.leftOut, self.checks) = (taken, leftOut, checks)
    }
}
