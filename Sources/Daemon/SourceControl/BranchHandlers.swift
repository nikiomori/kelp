import Core
import Foundation
import GitKit

// The Git page's Branches (GitBranchMethods.swift).

extension SourceControl {
    /// The folder of workspace `id`, and its project's base branch (main, or what the project was made with).
    func baseOf(_ id: String) throws -> (folder: String, base: String) {
        let place = try store.gitPlace(named: id)
        let base = try store.repo(place.repoId)?.baseBranch ?? Git.defaultBranch(repo: place.path, remotes: remotes)
        return (place.path, base)
    }
}

extension GitBranchList: Handled {
    static let agents = AgentAccess.reads
    func handle(_ scm: SourceControl) throws -> Result {
        let (folder, base) = try scm.baseOf(id)
        return Result(base: base, branches: try Git.branchList(folder, base: base, remotes: scm.remotes))
    }
}

extension GitBranchCommits: Handled {
    static let agents = AgentAccess.reads
    func handle(_ scm: SourceControl) throws -> Result {
        let (folder, base) = try scm.baseOf(id)
        return try Git.branchCommits(
            folder, branch: clientRef(branch) ?? "", base: base, limit: max(1, limit ?? 50), remotes: scm.remotes)
    }
}
