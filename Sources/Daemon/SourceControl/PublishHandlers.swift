import Core
import Foundation
import GitKit
import Integrations

// Publish to GitHub: a repository with no remote yet becomes a new GitHub repository, its origin.

extension GitHubOwners: Handled {
    static var onRemote: RemoteForge? { .refused }
    func handle(_ scm: SourceControl) throws -> Result { try GitHub.owners(cwd: scm.folder(worktreeId)) }
}

extension GitHubRepoCreate: Handled {
    static var onRemote: RemoteForge? { .refused }
    func handle(_ scm: SourceControl) throws -> Result {
        let path = try scm.folder(worktreeId)
        guard try Git.branches(path, remotes: scm.remotes).unpublished != nil else {
            throw RPCError.invalidParams("This repository already has a remote: push to it instead.")
        }
        return try GitHub.createRepo(cwd: path, owner: owner, name: name, isPrivate: visibility == .private)
    }
}
