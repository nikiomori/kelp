import Foundation

// The Git page's Branches: every local branch with what it holds against the base branch, and one branch's commits.
// Both are read when the page shows Branches, never before.

/// A local branch as the Git page lists it.
public struct BranchRow: Codable, Sendable, Equatable {
    public var name: String
    /// Its commits the base branch doesn't have, and the base's commits it doesn't have.
    public var ahead: Int, behind: Int
    /// The remote branch it follows ("origin/x"), and whether that remote deleted it.
    public var upstream: String?, gone: Bool?
    /// The folder it is checked out in.
    public var worktree: String?
    /// When its newest commit was made (seconds since 1970), and that commit's subject.
    public var date: Double, subject: String
    public init(
        name: String, ahead: Int, behind: Int, upstream: String? = nil, gone: Bool? = nil, worktree: String? = nil,
        date: Double, subject: String
    ) {
        self.name = name
        self.ahead = ahead
        self.behind = behind
        self.upstream = upstream
        self.gone = gone
        self.worktree = worktree
        self.date = date
        self.subject = subject
    }
}

/// Returns the project's local branches, newest first, counted against its base branch: on the remote when it has
/// one there ("origin/main"), since a local main is often behind.
public struct GitBranchList: RPCMethod {
    public static let name = "git.branchList"
    public struct Result: Codable, Sendable, Equatable {
        /// The base branch's name, as the page says it ("main").
        public var base: String
        public var branches: [BranchRow]
        public init(base: String, branches: [BranchRow]) {
            self.base = base
            self.branches = branches
        }
    }
    public var id: String
    public init(id: String) { self.id = id }
}

/// Returns the commits of `branch` that the base branch doesn't have, newest first, at most `limit` (50 by default).
public struct GitBranchCommits: RPCMethod {
    public static let name = "git.branchCommits"
    public typealias Result = [GraphCommit]
    public var id: String, branch: String, limit: Int?
    public init(id: String, branch: String, limit: Int? = nil) {
        self.id = id
        self.branch = branch
        self.limit = limit
    }
}
