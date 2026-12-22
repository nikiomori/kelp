import Core
import Foundation
import Integrations

/// What `github.pr-merge` is answered with: the forges, and the sessions whose rows ask the user on an agent's behalf.
struct MergeAsking: Sendable {
    let forges: Forges, asks: AgentAsks
    init(_ forges: Forges, _ asks: AgentAsks) { (self.forges, self.asks) = (forges, asks) }

    /// Asks on the agent's row whether to merge pull request `number`, unless GitHub wouldn't. Returns the commit the
    /// user was asked about, so nothing pushed while they thought is merged with it.
    fileprivate func allowed(
        _ number: Int, how: GitHub.MergeMethod, in workspace: Worktree, session: String, conn: Int
    ) async throws -> String {
        guard let ls = asks.existing(session) else {
            throw RPCError.refused("Merging is the user's: only a chat of Kelp's can ask them on its row.")
        }
        let view = try await forges.offloads.run {
            try GitHub.pullRequestView(cwd: workspace.path, number: number)
        }
        let pr = view.pr
        let hindrance =
            pr.state != "OPEN"
            ? "is \(pr.state.lowercased())"
            : pr.isDraft ? "is a draft" : pr.mergeState == "DIRTY" ? "has conflicts" : nil
        if let hindrance { throw RPCError.refused("#\(number) \(hindrance), so it can't be merged: tell the user.") }
        guard let head = pr.headRefOid, let project = try forges.store.repo(workspace.repoId)?.name else {
            throw RPCError.refused("Kelp couldn't read which commit #\(number) is at: try again.")
        }
        let question = MergeAsk.question(view, project: project, method: how.rawValue)
        try await asks.allow(
            ls, question, run: MergeAsk.run(question), to: "merge #\(number)",
            within: GitHubPRMerge.answerWithin, asker: asks.clients.connection(conn)?.peerPID)
        return head
    }
}

extension GitHubPRMerge: AsyncHandled {
    static var onRemote: RemoteForge? { .refused }
    func handle(_ asking: MergeAsking, conn: Int) async throws -> Done {
        let forges = asking.forges
        guard let workspace = try forges.store.worktree(worktreeId) else { throw RPCError.noWorkspace(worktreeId) }
        guard let number = pr ?? workspace.prNumber else {
            throw RPCError.invalidParams(
                "This workspace has no pull request: create one first (`kelp github pr-create`).")
        }
        let how = method ?? "squash", mergeMethod = GitHub.MergeMethod(rawValue: how) ?? .squash
        let forge = try await forges.offloads.run { forges.forge(workspace.path) }
        var head = head
        if case .some(let session) = forges.store.agent(origin: Sessions.asker) {
            guard forge == .github, let session else {
                throw RPCError.refused("Merging #\(number) is the user's: in Kelp's window, or where it's hosted.")
            }
            head = try await asking.allowed(number, how: mergeMethod, in: workspace, session: session, conn: conn)
        }
        switch forge {
        case .bitbucket:
            // Only Bitbucket's API is used here, because gh would look for the number on whatever GitHub repository
            // it found.
            let (bb, slug) = try await forges.bitbucket(workspace.path)
            try await bb.merge(workspace: slug.workspace, repo: slug.repo, id: number)
        case .gitlab:
            try await forges.offloads.run {
                try GitLab.mergeMR(cwd: workspace.path, number: number, squash: how == "squash")
            }
        case .github:
            try await forges.offloads.run { [head] in
                try GitHub.mergePR(cwd: workspace.path, number: number, method: mergeMethod, head: head)
            }
        }
        await forges.moveLinear(workspace, to: .done)
        await forges.moveJira(workspace, toName: "done", category: "done")
        forges.notify(ChangedEvent.worktree)
        return Done()
    }
}
