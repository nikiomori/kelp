import Core
import Foundation
import GitKit

/// What `worktree.archive` is answered with: the workspaces with the forges that know what was merged, and the sessions
/// whose rows ask the user on Agents Overview's behalf.
struct ArchiveAsking: Sendable {
    let work: ForgeWork, asks: AgentAsks
    init(_ work: ForgeWork, _ asks: AgentAsks) { (self.work, self.asks) = (work, asks) }
}

extension WorktreeArchive: AsyncHandled {
    static let agents = AgentAccess.acts
    var fence: Fence { Fence(ends: .workspace(id)) }
    /// Agents Overview may archive a workspace it didn't make only once the user allows it on its row, and only while
    /// nothing would be lost, which is looked at again after they answer.
    func handle(_ asking: ArchiveAsking, conn: Int) async throws -> Done {
        let work = asking.work, workspaces = work.workspaces
        let overview = try asking.asks.overview(),
            asks = try overview.map { try !isOwn(to: $0.snapshot.id, work) } ?? false
        if let overview, asks {
            let ask = try await work.offloads.run { try question(work) }
            try await asking.asks.allow(ask, from: overview, to: "archive that workspace", conn: conn)
        }
        return try await work.offloads.run {
            if asks { _ = try question(work) }
            let workspace = try workspaces.store.worktree(named: id)
            guard let repo = try workspaces.store.repo(workspace.repoId) else { throw RPCError.noWorkspace(id) }
            try workspaces.archive(workspace, repo)
            return Done()
        }
    }

    /// Whether `overview` made the workspace, and everyone in it.
    private func isOwn(to overview: String, _ work: ForgeWork) throws -> Bool {
        let store = work.workspaces.store
        return try store.made(id, by: overview)
            && store.ending(.workspace(id)).allSatisfy { try store.started($0, by: overview, mark: nil) }
    }

    /// What the user is asked, or why the workspace isn't one to offer: its branch has to be merged, with nothing left
    /// uncommitted and nobody at work there.
    private func question(_ work: ForgeWork) throws -> OverviewAsk {
        let workspaces = work.workspaces, remotes = workspaces.remotes, store = workspaces.store
        let workspace = try store.worktree(named: id), name = workspace.displayName
        guard let repo = try store.repo(workspace.repoId) else { throw RPCError.noWorkspace(id) }
        func stays(_ why: String) -> RPCError { .refused("“\(name)” stays: \(why). Tell the user.") }
        guard !workspace.archived else { throw stays("it's archived already") }
        guard !workspaces.isMain(workspace, repo) else { throw stays("it's the project's own folder, not a branch") }
        let chats = try store.sessions().filter { $0.worktreeId == id }.map {
            workspaces.sessions.existing($0.id)?.snapshot ?? $0
        }
        .filter { $0.isAgent && $0.status != .exited }
        if let busy = chats.first(where: { [.working, .waiting].contains($0.status) }) {
            throw stays("“\(busy.displayTitle)” is in the middle of a turn there")
        }
        let checkouts = Git.checkouts(project: repo.path, folder: workspace.path)
        guard try !checkouts.contains(where: { try Git.isDirty($0.folder, remotes: remotes) }) else {
            throw stays("it has uncommitted changes")
        }
        guard
            try workspaces.isInBase(workspaces.branchNow(of: workspace, in: repo), checkouts, of: repo)
                || isMergedOnItsForge(workspace, repo, work)
        else {
            throw stays("its branch isn't merged into \(repo.baseBranch), as far as Kelp can tell")
        }
        return .archive(project: repo.name, branch: name, chats: chats.count { $0.parent == nil })
    }

    /// Whether the branch's pull request was merged with the branch where it is now: a squash leaves its commits out of
    /// the base. Read afresh, as it may have been merged a moment ago.
    /// Limit: a project made of several repositories isn't looked at.
    private func isMergedOnItsForge(_ workspace: Worktree, _ repo: Repo, _ work: ForgeWork) throws -> Bool {
        let forges = work.forges, branch = forges.checkedOut(workspace)
        guard Git.nestedRepos(repo.path).isEmpty else { return false }
        forges.prCache.withLock { $0[workspace.path + "@" + branch] = nil }
        let pr = Log.store.attempt("reading \(branch)'s pull request") {
            try GitHubBranchPR(worktreeId: id).handle(forges)
        }
        guard let pr = pr ?? nil, pr.state == "MERGED", let head = pr.headRefOid else { return false }
        return try Git.line(["rev-parse", "HEAD"], cwd: workspace.path, remotes: work.workspaces.remotes) == head
    }
}
