import Core
import Foundation
import GRDB
import GitKit

/// The agent that worked on a branch first, and since when. It is kept with the project, because the chat and its
/// folder are often gone by the time the branch's pull request is looked at.
struct BranchMaker: Codable, Equatable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "branchMaker"
    var repoId: String, branch: String, agent: String, at: Date
}

extension Store {
    /// Keeps `chat`'s agent as the maker of the branch it works on, at work there since `since` or since the branch was
    /// made, whichever is later. The first agent stays, unless the branch was made anew under the same name. The
    /// project's base branch has no maker, and a chat Kelp started for a job of its own (a review) makes nothing.
    /// Limit: one branch a chat at a time, its own worktree's or else its group's, and none on a remote project's host
    /// or in a project of several repositories, whose folders here have no HEAD to read.
    func noteBranch(of chat: Session, since: Date) throws {
        guard let agent = chat.agent, chat.isAgent, chat.role == nil,
            let home = try chat.worktreeId.flatMap(worktree), let repo = try repo(home.repoId)
        else { return }
        let folder = chat.branchFolder ?? home.path
        // A folder that is gone would be read as the checkout it was in, the project's own, on another branch.
        guard FileManager.default.fileExists(atPath: folder), let branch = Git.headBranch(folder),
            branch != repo.baseBranch
        else { return }
        let made = Git.branchMade(branch, in: folder) ?? .distantPast
        let key = ["repoId": repo.id, "branch": branch]
        if let known = try db.read({ try BranchMaker.fetchOne($0, key: key) }), known.at >= made { return }
        let maker = BranchMaker(repoId: repo.id, branch: branch, agent: agent, at: max(made, since))
        try db.write { try maker.save($0) }
    }

    /// `prs` with the agent whose chat made each one's branch, which counts before what the pull request itself says.
    /// An agent that came to the branch only after the pull request was opened (Fix with Agent) didn't make it.
    func credited(_ prs: [GitHub.PullRequest], in repo: Repo) throws -> [GitHub.PullRequest] {
        // The chats on a branch of their own are asked now too: one still in its turn, or from before Kelp kept this.
        // One in the project's own folder says nothing here, since any branch may have been checked out under it.
        let folders = Dictionary(uniqueKeysWithValues: try worktrees(repo: repo.id).map { ($0.id, $0.path) })
        for chat in try sessions() where chat.isAgent {
            guard let home = folders[chat.worktreeId ?? ""], (chat.branchFolder ?? home) != repo.path else { continue }
            try noteBranch(of: chat, since: chat.createdAt)
        }
        let kept = try db.read { try BranchMaker.filter(Column("repoId") == repo.id).fetchAll($0) }
        let makers = Dictionary(uniqueKeysWithValues: kept.map { ($0.branch, $0) })
        return prs.map { pr in
            guard let maker = makers[pr.headRefName], let opened = pr.createdAt.flatMap(CIRuns.date),
                maker.at <= opened
            else { return pr }
            var pr = pr
            pr.agent = maker.agent
            return pr
        }
    }
}
