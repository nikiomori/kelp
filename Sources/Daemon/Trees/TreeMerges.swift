import Core
import Foundation
import GitKit
import Integrations

/// The manager's part in a merge. It is asked to look at each pull request that can go in, and kelpd merges what it
/// found right, those of a project together (`JointMerges`). The user is asked when it doesn't come to that.
extension Trees {
    /// What a followed pull request makes of its task.
    func followed(
        _ task: TreeTask, in tree: TaskTree, _ chat: Session, _ follow: PRFollow, _ follows: PRFollows
    ) async -> (@Sendable (inout TreeTask) -> Void)? {
        let isOn = hands.merges(), next = isOn ? task.merging(follow, chat) : .users, number = follow.number
        follows.give(chat.id, toManager: next != .users)
        guard follow.state == .ready else { return { $0.follow(number, asks: follow.state.asks) } }
        switch next {
        case .users:
            return {
                $0.follow(number, asks: true)
                if isOn, $0.check?.head == follow.head { $0.check?.isUsers = true }
            }
        case .fixes: return { $0.follow(number, asks: false) }
        case .waits: return { ($0.state, $0.number, $0.note) = (.merging, number, nil) }
        case .looks(let head):
            guard let repo = project(tree.project(of: task)) else { return nil }
            do {
                let view = try await forges.offloads.run {
                    try GitHub.pullRequestView(cwd: repo.path, number: number)
                }
                guard view.pr.headRefOid == head else { return nil }
                return { $0.look(at: view, head) }
            } catch {   // offline, signed out: the next look tries again
                Log.rpc.notice("reading #\(number) for the manager: \(error)")
                return nil
            }
        }
    }

    /// Merges what the manager found right. What can't go in together goes in one after the other, the oldest first.
    func merge(following follows: PRFollows) async {
        guard hands.merges() else { return }
        let trees = (store.look("the task trees") { try $0.trees() } ?? []).filter { $0.state == .running }
        let line = trees.flatMap { tree in
            tree.tasks.filter { $0.isInLine && $0.check?.joint == nil }.map { Waiting(tree: tree, task: $0) }
        }
        for (project, line) in Dictionary(grouping: line, by: { $0.tree.project(of: $0.task) }) {
            guard let repo = self.project(project) else { continue }
            await merge(line.sorted { $0.since < $1.since }, in: repo, follows)
        }
    }
    struct Waiting {
        var tree: TaskTree, task: TreeTask
        var since: Date { task.check?.at ?? .distantFuture }
    }

    private func merge(_ line: [Waiting], in repo: Repo, _ follows: PRFollows) async {
        func isBusy() -> Bool { (store.look("the joint merge") { try $0.joint(repo.id) } ?? nil) != nil }
        guard !isBusy() else { return }   // those that go in now first
        if line.count > 1 {
            do {
                let picks = line.compactMap { one in
                    one.task.number.map { GitHubMergeAll.Pick(number: $0, head: one.task.check?.head ?? "") }
                }
                return note(try await follows.joints.start(repo.id, picks), of: line)
            } catch let refused as RPCError {   // the same lines, or a project that takes no merge commits
                Log.rpc.notice("merging one by one in \(repo.name): \(refused.message)")
                guard !isBusy() else { return }
            } catch {
                return Log.rpc.notice("merging together in \(repo.name): \(error)")
            }
        }
        if let first = line.first { await merge(first, in: repo, follows) }
    }

    /// Merges one alone, as the manager saw it.
    private func merge(_ one: Waiting, in repo: Repo, _ follows: PRFollows) async {
        guard let number = one.task.number, let head = one.task.check?.head else { return }
        do {
            let now = try await forges.offloads.run { try GitHub.candidate(cwd: repo.path, number: number).pr }
            // Another one that just went in may be in its way. Its following says so, and gives it to its agent.
            guard now.headRefOid == head, now.state == "OPEN", !now.isDraft,
                now.checks.failed + now.checks.pending == 0,
                ["CLEAN", "HAS_HOOKS", "UNSTABLE"].contains(now.mergeState)
            else { return }
        } catch { return Log.rpc.notice("reading #\(number) before its merge: \(error)") }
        do {
            try await forges.offloads.run {
                try GitHub.mergePR(cwd: repo.path, number: number, method: .squash, head: head)
            }
        } catch {
            Log.rpc.notice("merging #\(number): \(error)")
            // Offline or signed out: the next look tries again. A rule of the repository's: the user merges it.
            if (error as? ForgeError)?.hadNoAnswer == true { return }
            return edit(one) { $0.check?.isUsers = true }
        }
        if let place = one.task.worktreeId, let place = store.look("a workspace", { try $0.worktree(place) }) ?? nil {
            await forges.wentIn(place)
        }
        if let chat = one.task.chat.flatMap(chat) { await follows.look(chat.id) }   // it is merged, so that ends
    }

    /// Notes which of `line` go in with the joint pull request, and which one each of the others waits for.
    private func note(_ joint: JointMerge, of line: [Waiting]) {
        let taken = Set(joint.taken.map(\.number))
        let took = line.filter { taken.contains($0.task.number ?? 0) }.compactMap(\.task.check?.took).max()
        for one in line {
            let after = joint.leftOut.first { $0.number == one.task.number }?.clash
            let isTaken = taken.contains(one.task.number ?? 0)
            edit(one) {
                $0.check?.after = after
                guard isTaken else { return }
                $0.check?.joint = joint.number
                $0.check?.ends = took.map { Date() + $0 }
            }
        }
    }
    private func edit(_ one: Waiting, _ edit: @Sendable (inout TreeTask) -> Void) {
        Log.store.attempt("noting how the merge of \(one.task.id) goes") {
            _ = try change(one.tree.id) { $0.move(one.task.id, seen: one.task, edit) }
        }
    }

    /// The tasks that were to go in with `joint`, or nothing when it is the user's own.
    func going(_ joint: JointMerge) -> [Waiting] {
        (store.look("the task trees") { try $0.trees() } ?? []).flatMap { tree in
            tree.tasks.filter { $0.isInLine && $0.check?.joint == joint.number && tree.project(of: $0) == joint.repoId }
                .map { Waiting(tree: tree, task: $0) }
        }
    }
    /// The joint pull request was closed, so somebody doesn't want them in like this: each is the user's.
    func closed(_ joint: JointMerge) {
        for one in going(joint) {
            edit(one) {
                $0.check?.joint = nil
                $0.check?.isUsers = true
            }
        }
    }
    /// Each of them passed alone and `checks` failed on all of them together, so the manager looks which one has to
    /// change.
    func failed(_ joint: JointMerge, _ checks: [String]) {
        let line = going(joint)
        guard let first = line.first else { return }
        for one in line {
            edit(one) {
                guard var check = $0.check else { return }
                (check.joint, check.ends, check.words, check.at) = (nil, nil, nil, nil)
                (check.asked, check.tries) = (Date(), check.tries + 1)
                check.isUsers = check.tries >= TreeCheck.most
                $0.check = check
            }
        }
        tell(TaskTree.failedTogether(line.map { ($0.tree, $0.task) }, checks), of: first.tree)
    }
}

extension TreeTask {
    /// What comes next for a pull request the manager merges.
    enum Merging: Equatable {
        /// It looks at this commit.
        case looks(String)
        /// It is at that, or found it right.
        case waits
        /// It sent the work back, and the agent is at it.
        case fixes
        /// The user merges it after all.
        case users
    }
    /// How long the manager has for its look.
    static let patience: TimeInterval = 1800

    func merging(_ follow: PRFollow, _ chat: Session, now: Date = Date()) -> Merging {
        guard let head = follow.head else { return .users }
        guard let check, check.head == head else {
            return (check?.tries ?? 0) < TreeCheck.most ? .looks(head) : .users
        }
        guard !check.isUsers else { return .users }
        if let back = check.back {
            // It ended and changed nothing. A push takes a moment to show on GitHub.
            let ended = chat.status.isAtWork ? .distantPast : chat.statusAt ?? .distantPast
            return ended > back && now.timeIntervalSince(ended) > PRFollow.pushShows ? .users : .fixes
        }
        return check.words == nil && now.timeIntervalSince(check.asked) > Self.patience ? .users : .waits
    }

    /// Gives the manager the pull request to look at, as of `head`.
    fileprivate mutating func look(at view: GitHub.PRView, _ head: String) {
        var new = TreeCheck(head: head)
        (new.tries, new.passed, new.took) = (check?.tries ?? 0, view.pr.checks.passed, view.pr.checks.took)
        (state, number, note, check) = (.merging, view.pr.number, nil, new)
        built = TreeBuilt(
            files: view.files.count, added: view.files.reduce(0) { $0 + $1.additions },
            removed: view.files.reduce(0) { $0 + $1.deletions }, at: view.pr.createdAt.flatMap(CIRuns.date))
    }
}

extension TreeReview: Handled {
    /// How many characters of a change are printed at once, and in how many parts at most. A larger one is the user's
    /// to merge: the manager couldn't keep in mind what it read first.
    static let most = 100_000, parts = 5
    func handle(_ follows: PRFollows) throws -> String { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> String {
        guard let tree = try trees.store.tree(id), let task = tree[task], let number = task.number,
            let head = task.check?.head
        else { throw RPCError.refused("That task has no pull request to look at yet.") }
        guard let repo = trees.project(tree.project(of: task)),
            let place = try task.worktreeId.flatMap({ try trees.store.worktree($0) })
        else { throw RPCError.refused("Its project isn't in Kelp.") }
        let view = try GitHub.pullRequestView(cwd: repo.path, number: number)
        func diff(_ more: String...) throws -> String {
            try Git.run(
                ["diff"] + more + ["origin/\(view.baseRefName)...\(head)"], cwd: place.path,
                remotes: trees.forges.remotes)
        }
        let whole = try diff(), count = max(1, (whole.count + Self.most - 1) / Self.most), part = part ?? 1
        guard (1...count).contains(part) else { throw RPCError.invalidParams("This change has no part \(part).") }
        let seen = try trees.change(id) { tree in
            guard tree[task.id]?.check?.head == head else {
                throw RPCError.refused("It has a new commit. You are told when you can look at that one.")
            }
            tree.move(task.id) {
                if count > Self.parts { $0.check?.isUsers = true } else { $0.check?.saw(part, of: count) }
            }
        }
        guard count <= Self.parts else {
            return "#\(number) changes too much for one look, so the user merges it. There is nothing for you to do."
        }
        let rest = seen[task.id]?.check?.unread?.first.map {
            "\n… That was part \(part) of \(count). Look at the rest before you say that it is right: "
                + "`kelp tree review \(id.prefix(8)) \(task.id) --part \($0)`"
        }
        let start = task.asked(view, told: trees.hands.told(repo)) + "\n\n" + (try diff("--stat")) + "\n"
        return (part == 1 ? start : "") + whole.dropFirst((part - 1) * Self.most).prefix(Self.most) + (rest ?? "")
    }
}

/// Agents Overview's agent alone, in any turn: kelpd asked it for the look, at a task the user said OK to.
extension TreeJudge: Handled {
    func handle(_ follows: PRFollows) throws -> TaskTree { try handle(follows.trees) }
    func handle(_ trees: Trees) throws -> TaskTree {
        let tree = try trees.change(id) { try $0.judge(task, commit: commit, right: right, words: words) }
        if !right, let chat = tree[task]?.chat.flatMap(trees.chat), chat.status != .exited {
            trees.hands.hand(TreeTask.back(words), chat.id)
        }
        return tree
    }
}
