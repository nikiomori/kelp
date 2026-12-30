import Core
import Foundation
import GitKit
import Integrations
import os

/// Puts a project's ready pull requests together as one, and merges that one once its checks pass (`GitHubMergeAll`):
/// one test run for all of them. It waits here in the daemon, because Kelp's window can be closed, and asks GitHub
/// itself, so waiting costs no tokens.
final class JointMerges: Sendable {
    static let every: TimeInterval = 30

    private struct State {
        var next = Date.distantPast, looking = false
        /// The projects whose joint pull request is being made.
        var making: Set<String> = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let forges: Forges, watches: Watches

    init(_ forges: Forges, _ watches: Watches) { (self.forges, self.watches) = (forges, watches) }

    /// Runs on the ticker. `follows` gets each one left out for its agent, once the others are in.
    func tick(now: Date, handing follows: PRFollows) {
        let due = state.withLock { state -> Bool in
            guard !state.looking, now >= state.next else { return false }
            (state.looking, state.next) = (true, now + Self.every)
            return true
        }
        guard due else { return }
        Task { [self] in
            for joint in forges.store.look("the joint merges", { try $0.joints() }) ?? [] {
                await look(joint, handing: follows)
            }
            state.withLock { $0.looking = false }
        }
    }

    /// Reads the joint pull request, and merges it or lets go of it once it's time.
    /// Limit: gh won't merge into a branch with a merge queue and delete the joint one in one go, so there the user
    /// merges it.
    func look(_ joint: JointMerge, handing follows: PRFollows) async {
        guard let repo = forges.store.look("the project of #\(joint.number)", { try $0.repo(joint.repoId) }) else {
            return forget(joint)   // the project is gone
        }
        do {
            let now = try await forges.offloads.run { try GitHub.candidate(cwd: repo.path, number: joint.number) }
            switch joint.step(now) {
            case .wait:
                guard now.pr.headRefOid == joint.head, now.pr.checks.failed > 0, now.pr.checks.pending == 0,
                    try await fellApart(joint, repo, telling: follows.trees)
                else { return show(joint, "\(now.pr.checks) \(now.pr.mergeState ?? "")") }
            case .merge:
                try await forges.offloads.run {
                    try GitHub.mergePR(
                        cwd: repo.path, number: joint.number, method: .merge, head: joint.head, deletingBranch: true)
                }
                await wentIn(joint, repo, handing: follows)
            case .closed:
                forget(joint)
                follows.trees.closed(joint)
            case .merged: await wentIn(joint, repo, handing: follows)
            }
        } catch {   // offline, signed out, a rule of GitHub's: the next look tries again
            Log.rpc.notice("seeing joint #\(joint.number) through: \(error)")
        }
    }

    /// Closes a joint pull request of the manager's whose checks failed. False for one of the user's own, and while
    /// checks were only cancelled: GitHub cancels a job that got no machine, and it is started again.
    /// Limit: when nobody starts them again, it stays open until the user does or closes it.
    private func fellApart(_ joint: JointMerge, _ repo: Repo, telling trees: Trees) async throws -> Bool {
        guard !trees.going(joint).isEmpty else { return false }
        let failed = try await forges.offloads.run {
            let failed = try GitHub.checks(cwd: repo.path, pr: joint.number).filter { $0.bucket == "fail" }
            if !failed.isEmpty { try GitHub.closePR(cwd: repo.path, number: joint.number) }
            return failed.map { "“\($0.name)”" }
        }
        guard !failed.isEmpty else { return false }
        forget(joint)
        trees.failed(joint, failed)
        return true
    }

    /// Makes the joint pull request of `picks` and saves it, for the ticker to see through.
    func start(_ repoId: String, _ picks: [GitHubMergeAll.Pick]) async throws -> JointMerge {
        guard let repo = try forges.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        guard state.withLock({ $0.making.insert(repoId).inserted }) else {
            throw RPCError.refused("Kelp is putting this project's pull requests together already.")
        }
        defer { state.withLock { _ = $0.making.remove(repoId) } }
        if let now = try forges.store.joint(repoId) {
            throw RPCError.refused("#\(now.number) is still going in: wait for it, or close it first.")
        }
        let joint = try await forges.offloads.run { [self] in try make(repo, picks) }
        try forges.store.save(joint)
        show(joint, "made")
        return joint
    }

    private func make(_ repo: Repo, _ picks: [GitHubMergeAll.Pick]) throws -> JointMerge {
        let path = repo.path, remotes = forges.remotes
        guard forges.forge(path) == .github else {
            throw RPCError.refused("Kelp puts pull requests together on GitHub only: merge these one by one.")
        }
        guard try GitHub.takesMergeCommits(cwd: path) else {
            throw RPCError.refused(
                "This project takes no merge commits, so its pull requests can't go in together: merge them one by one."
            )
        }
        let (parts, base) = try Self.picked(picks, from: try GitHub.candidates(cwd: path))
        try Git.run(
            ["fetch", "-q", "--no-write-fetch-head", "origin", "+refs/heads/\(base):refs/remotes/origin/\(base)"]
                + parts.map { "refs/pull/\($0.pr.number)/head" }, cwd: path, remotes: remotes)
        let start = try Git.line(["rev-parse", "refs/remotes/origin/\(base)"], cwd: path, remotes: remotes)
        let joined = try Git.join(
            parts.map { part in
                // As GitHub words its own, but for the branch's owner, so the history reads as ever.
                let message = "Merge pull request #\(part.pr.number) from \(part.pr.headRefName)\n\n\(part.pr.title)"
                return .init(number: part.pr.number, commit: part.pr.headRefOid ?? "", message: message)
            }, onto: start, in: path, remotes: remotes)
        guard joined.taken.count > 1 else {
            throw RPCError.refused(
                "These pull requests change the same lines, so they can't go in together: merge one.")
        }
        let number = try open(joined, parts, base: base, in: path)
        func part(_ number: Int, clash: Int? = nil) -> JointMerge.Part? {
            parts.first { $0.pr.number == number }
                .map { .init(number: number, title: $0.pr.title, branch: $0.pr.headRefName, clash: clash) }
        }
        let checks = parts.filter { joined.taken.contains($0.pr.number) }.reduce(into: Set()) {
            $0.formUnion($1.passed)
        }
        return JointMerge(
            repoId: repo.id, number: number, head: joined.head, taken: joined.taken.compactMap { part($0) },
            leftOut: joined.left.compactMap { part($0.number, clash: $0.clash) }, checks: checks.sorted())
    }

    /// The pull requests picked, as GitHub has them now, oldest first, and the branch they all go to.
    static func picked(
        _ picks: [GitHubMergeAll.Pick], from open: [GitHub.Candidate]
    ) throws -> (parts: [GitHub.Candidate], base: String) {
        let heads = Dictionary(picks.map { ($0.number, $0.head) }) { first, _ in first }
        let parts = try heads.sorted { $0.key < $1.key }.map { number, head in
            guard let now = open.first(where: { $0.pr.number == number }), !now.pr.isDraft else {
                throw RPCError.refused("#\(number) can't be merged any more. Look at the list again.")
            }
            guard now.pr.headRefOid == head else {
                throw RPCError.refused("#\(number) has new commits since you looked. Read them before merging.")
            }
            return now
        }
        let bases = Set(parts.compactMap(\.pr.baseRefName))
        guard parts.count > 1, bases.count == 1, let base = bases.first else {
            throw RPCError.invalidParams("Two or more pull requests to the same branch can go in together.")
        }
        return (parts, base)
    }

    /// Pushes the joint branch and opens its pull request, and returns its number.
    private func open(_ joined: Git.Joined, _ parts: [GitHub.Candidate], base: String, in path: String) throws -> Int {
        let branch = "kelp/together-\(joined.head.prefix(8))"
        // Without the hook: it would judge the folder checked out here, which has none of this, and each commit was
        // pushed before.
        try Git.run(
            ["push", "-q", "--no-verify", "origin", "\(joined.head):refs/heads/\(branch)"], cwd: path,
            remotes: forges.remotes)
        do {
            let url = try GitHub.createPR(
                cwd: path, title: Self.title(joined.taken.count), body: Self.body(joined), base: base, branch: branch)
            guard let number = url.split(separator: "/").last.flatMap({ Int($0) }) else {
                throw RPCError.internalError("gh didn't say which pull request it opened: \(url)")
            }
            return number
        } catch {   // nobody else would tidy it up
            Log.rpc.attempt("deleting \(branch)") {
                try Git.run(
                    ["push", "-q", "--no-verify", "origin", "--delete", branch], cwd: path, remotes: forges.remotes)
            }
            throw error
        }
    }

    static func title(_ count: Int) -> String {
        let spelled = NumberFormatter()
        spelled.numberStyle = .spellOut
        spelled.locale = Locale(identifier: "en_US")
        let word = spelled.string(from: count as NSNumber) ?? "\(count)"
        return word.prefix(1).uppercased() + word.dropFirst() + " pull requests together"
    }
    static func body(_ joined: Git.Joined) -> String {
        let left = joined.left.map {
            "- #\($0.number)" + ($0.clash.map { ": it changes the same lines as #\($0)" } ?? "")
        }
        return "These go in together, after one run of the checks:\n\n"
            + joined.taken.map { "- #\($0)" }.joined(separator: "\n")
            + (left.isEmpty ? "" : "\n\nLeft out, because they conflict:\n\n" + left.joined(separator: "\n"))
    }

    /// The joint pull request is in: the tracker's issues of those it took move on, and each one left out goes to its
    /// agent, which GitHub now says it conflicts.
    private func wentIn(_ joint: JointMerge, _ repo: Repo, handing follows: PRFollows) async {
        forget(joint)
        for part in joint.taken {
            guard let workspace = workspace(of: part, in: repo) else { continue }
            await forges.wentIn(workspace)
        }
        for part in joint.leftOut {
            guard let chat = workspace(of: part, in: repo).flatMap(agent) else { continue }
            do { try await follows.start(chat.id) } catch {
                Log.rpc.notice("giving #\(part.number) to its agent: \(error)")
            }
        }
    }

    /// The pull request's own folder, as its row in the list finds it (`PRWork.worktree`).
    private func workspace(of part: JointMerge.Part, in repo: Repo) -> Worktree? {
        let all = forges.store.look("the workspaces of \(repo.name)") { try $0.worktrees(repo: repo.id) } ?? []
        return all.first {
            !$0.archived
                && ($0.branch == "pr-\(part.number)" || $0.branch == part.branch && part.branch != repo.baseBranch)
        }
    }
    /// The agent that worked in `workspace` last, unless one there sees the pull request through already.
    private func agent(in workspace: Worktree) -> Session? {
        let chats = (forges.store.look("the chats of \(workspace.branch)") { try $0.sessions() } ?? [])
            .filter { $0.worktreeId == workspace.id && $0.isAgent && $0.status != .exited }
        guard !chats.contains(where: { $0.follow != nil }) else { return nil }
        return chats.max { ($0.statusAt ?? .distantPast) < ($1.statusAt ?? .distantPast) }
    }

    private func forget(_ joint: JointMerge) {
        Log.store.attempt("forgetting joint #\(joint.number)") { try forges.store.delete(joint) }
        show(joint, "gone")
    }
    /// The project's list is read again once what it says of the joint pull request differs.
    private func show(_ joint: JointMerge, _ now: String) {
        watches.touched(.init(topic: .prs, key: joint.repoId), tag: "#\(joint.number) \(now)")
    }
}

extension JointMerge {
    enum Step: Equatable { case wait, merge, merged, closed }

    /// What to do with the joint pull request as GitHub has it now. A commit pushed onto it since the user's OK isn't
    /// covered by it, so then it waits for them.
    func step(_ now: GitHub.Candidate) -> Step {
        let pr = now.pr
        guard pr.state == "OPEN" else { return pr.state == "MERGED" ? .merged : .closed }
        let passed = pr.checks.failed == 0 && pr.checks.pending == 0 && now.passed.isSuperset(of: checks)
        return pr.headRefOid == head && pr.isReady && passed ? .merge : .wait
    }
}

extension Store {
    /// The pull requests of a project that go in together now.
    func joint(_ repo: String) throws -> JointMerge? { try db.read { try JointMerge.fetchOne($0, key: repo) } }
    func joints() throws -> [JointMerge] { try db.read { try JointMerge.fetchAll($0) } }
}

extension GitHubMergeAll: AsyncHandled {
    static var onRemote: RemoteForge? { .refused }
    func handle(_ follows: PRFollows) async throws -> JointMerge { try await follows.joints.start(repoId, prs) }
}
