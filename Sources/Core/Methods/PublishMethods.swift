import Foundation

// Publish to GitHub: a repository with no remote yet becomes a new GitHub repository, its origin.

/// Returns who can own a new GitHub repository made from workspace `worktreeId`'s project: the account gh is signed in
/// to, then its organisations. Fails as gh does when it isn't installed or signed in.
public struct GitHubOwners: InternalMethod {
    public static let name = "github.owners"
    public typealias Result = [String]
    public var worktreeId: String
    public init(worktreeId: String) { self.worktreeId = worktreeId }
}
/// Creates the GitHub repository `owner`/`name` from workspace `worktreeId`'s repository, which has no remote yet, adds
/// it as origin and pushes the branch. Returns the repository's page.
public struct GitHubRepoCreate: InternalMethod {
    public static let name = "github.repo-create"
    public enum Visibility: String, Codable, Sendable, CaseIterable { case `private`, `public` }
    public typealias Result = String
    public var worktreeId: String, owner: String, name: String, visibility: Visibility
    public init(worktreeId: String, owner: String, name: String, visibility: Visibility) {
        self.worktreeId = worktreeId
        self.owner = owner
        self.name = name
        self.visibility = visibility
    }
}
