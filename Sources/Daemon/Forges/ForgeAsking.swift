import Core
import Foundation
import Integrations

/// What `github.pr-merge` and `github.pr-rerun` are answered with: the forges, and the sessions whose rows ask the user
/// on an agent's behalf.
struct ForgeAsking: Sendable {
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
    func handle(_ asking: ForgeAsking, conn: Int) async throws -> Done {
        let forges = asking.forges
        guard let workspace = try forges.store.worktree(worktreeId) else { throw RPCError.noWorkspace(worktreeId) }
        guard let number = pr ?? workspace.prNumber else {
            throw RPCError.invalidParams(
                "This workspace has no pull request: create one first (`kelp github pr-create`).")
        }
        // A joint pull request goes in with a merge commit whoever asks, and however: squashed, it would leave those it
        // took in open.
        let isJoint = try forges.store.joint(workspace.repoId)?.number == number
        let how = isJoint ? "merge" : method ?? "squash"
        let mergeMethod = GitHub.MergeMethod(rawValue: how) ?? .squash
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
        await forges.wentIn(workspace)
        return Done()
    }
}

extension GitHubPRRerun: AsyncHandled {
    static var onRemote: RemoteForge? { .refused }
    func handle(_ asking: ForgeAsking, conn: Int) async throws -> Done {
        let forges = asking.forges, workspace = try forges.store.worktree(named: worktreeId)
        guard let number = pr ?? workspace.prNumber else {
            throw RPCError.invalidParams(
                "This workspace has no pull request: name one, `kelp github pr-rerun <number>`.")
        }
        let (title, failed) = try await forges.offloads.run {
            guard forges.forge(workspace.path) == .github else {
                throw RPCError.refused("Kelp runs only GitHub's checks again: run the others where they're hosted.")
            }
            let pr = try GitHub.pullRequestView(cwd: workspace.path, number: number).pr
            return (pr.title, try Self.failed(GitHub.checks(cwd: workspace.path, pr: number), of: number))
        }
        if let overview = try asking.asks.overview() {
            let project = try forges.store.repo(workspace.repoId)?.name ?? ""
            let names = failed.map(\.name).joined(separator: ", ")
            try await asking.asks.allow(
                .rerun(project: project, what: "#\(number) \(title) · \(names)"), from: overview,
                to: "run the failed checks of #\(number) again", conn: conn)
        }
        try await forges.offloads.run {
            for run in Set(failed.compactMap(\.runId)).sorted() {
                try CIRuns.rerunFailed(cwd: workspace.path, run: run)
            }
        }
        return Done()
    }

    /// The failed checks GitHub can run again, or why there are none: a run starts again only once all of it is over,
    /// and a check another service reported isn't GitHub's to run.
    static func failed(_ checks: [GitHub.Check], of number: Int) throws -> [GitHub.Check] {
        let failed = checks.filter { ["fail", "cancel"].contains($0.bucket) }
        guard !failed.isEmpty else { throw RPCError.refused("#\(number) has no failed checks: tell the user.") }
        let own = failed.filter { $0.runId != nil }, runs = Set(own.map(\.runId))
        guard !own.isEmpty else {
            throw RPCError.refused("The failed checks of #\(number) don't run on GitHub Actions: tell the user.")
        }
        guard !checks.contains(where: { $0.bucket == "pending" && runs.contains($0.runId) }) else {
            throw RPCError.refused("The checks of #\(number) are still running: they can run again once they're done.")
        }
        return own
    }
}
