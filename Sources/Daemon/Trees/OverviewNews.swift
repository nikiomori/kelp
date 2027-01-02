import Core
import Foundation
import Integrations
import os

/// Has Agents Overview's agent speak first: once the user is back after an hour or more and something changed, and when
/// the base branch of a project they work on begins to fail. (A goal that ends or is stuck wakes it too: `Trees`.) It
/// is told as it is told a report, so it may only read, tell and suggest (`OverviewRules`). Before the user ever wrote
/// to it, while it can't be talked to and while the goals are paused it isn't woken.
final class OverviewNews: Sendable {
    /// How long the user is away before they are told what changed, and how often the projects are looked at.
    static let away: TimeInterval = 3600, every: TimeInterval = 600
    /// The most suggestions that wait at once, and how long one that was left isn't made again.
    static let most = 3, leftFor: TimeInterval = 30 * 86400
    /// The most projects looked at: each takes two questions to GitHub.
    static let projects = 5

    /// What is kept over a restart.
    struct Kept: Codable, Equatable {
        struct Left: Codable, Equatable { var key: String, title: String, at: Date }
        /// When the user was last at the Mac.
        var seen: Date?
        var ideas: [OverviewIdea] = []
        var left: [Left] = []
        /// The facts the agent was told, by `key`, so nothing is news twice.
        var told: [String] = []
    }
    private struct State {
        var kept: Kept?, next = Date.distantPast, saved = Date.distantPast
        var facts: [OverviewFact] = [], read = Date.distantPast
        var looking = false
        /// Since when the user was away, until the agent was told that they are back.
        var back: Date?
    }
    private static let key = "overview.news"
    private let state = OSAllocatedUnfairLock(initialState: State())
    let trees: Trees
    /// How long nobody touched the Mac, and what Kelp sees in a project.
    private let idle: @Sendable () -> TimeInterval, look: @Sendable (Repo) throws -> [OverviewFact]
    private let talks: @Sendable () -> Bool

    init(
        _ trees: Trees, talks: @escaping @Sendable () -> Bool,
        idle: @escaping @Sendable () -> TimeInterval = { PhonePush.inputIdle },
        look: @escaping @Sendable (Repo) throws -> [OverviewFact]
    ) { (self.trees, self.talks, self.idle, self.look) = (trees, talks, idle, look) }

    // MARK: What is kept

    var kept: Kept {
        if let kept = state.withLock({ $0.kept }) { return kept }
        let read = trees.store.look("the manager's suggestions") { try $0.daemonState(Self.key, as: Kept.self) }
        return state.withLock { state in
            let kept = state.kept ?? read.flatMap(\.self) ?? Kept()
            state.kept = kept
            return kept
        }
    }
    /// Changes it, writes it down and tells the window of the suggestions that come or go.
    @discardableResult
    func change<T>(_ edit: (inout Kept) throws -> T) throws -> T {
        _ = kept
        let (result, before, after) = try state.withLockUnchecked { state in
            let before = state.kept ?? Kept()
            var after = before
            let result = try edit(&after)
            state.kept = after
            return (result, before, after)
        }
        if after != before { try trees.store.setDaemonState(Self.key, after) }
        if after.ideas != before.ideas { trees.forges.notify(OverviewIdeasEvent(ideas: after.ideas)) }
        return result
    }

    // MARK: When it speaks

    /// Runs on the ticker, and does something once a minute.
    func tick(now: Date = Date()) {
        let due = state.withLock { state -> Bool in
            guard !state.looking, now >= state.next else { return false }
            (state.looking, state.next) = (true, now + 60)
            return true
        }
        guard due else { return }
        Task { [self] in
            await wake(now: now)
            state.withLock { $0.looking = false }
        }
    }

    /// Notes that the user is here, and wakes the agent when it has something to tell them.
    func wake(now: Date) async {
        guard idle() < 120 else { return }
        let seen = kept.seen
        if let seen, now.timeIntervalSince(seen) >= Self.away {
            state.withLock { $0.back = $0.back ?? seen }
        }
        // Written every few minutes only: a restart between makes the absence that much longer.
        if seen == nil || now.timeIntervalSince(seen ?? now) >= 300 {
            Log.store.attempt("noting that the user is here") { try change { $0.seen = now } }
        }
        guard talks(), let chat = manager(), !isPaused else {
            return state.withLock { $0.back = nil }
        }
        guard ![.working, .waiting].contains(chat.status), !trees.store.isOpenRun(chat.id) else { return }
        let back = state.withLock { $0.back }, facts = await facts(now: now)
        guard let words = back.map({ comeBack(since: $0, facts, now: now) }) ?? broke(facts) else {
            return state.withLock { $0.back = nil }
        }
        let block = ChildReports.block(from: "Kelp", status: back == nil ? "news" : "back", words)
        Log.session.attempt("telling Agents Overview what changed") {
            try trees.hands.wake(block)
            try change { kept in
                kept.told = facts.flatMap(Self.keys)
                if back != nil { kept.ideas = [] }   // those of yesterday go, and it makes what still holds again
            }
        }
        state.withLock { $0.back = nil }
    }

    private func manager() -> Session? {
        let kept = trees.store.look("Agents Overview's chat") { try $0.overviewSession() } ?? nil
        return kept.map { trees.hands.live[$0.id]?.snapshot ?? $0 }
    }
    /// The user held all that runs.
    private var isPaused: Bool {
        let all = trees.store.look("the task trees") { try $0.trees() } ?? []
        return all.contains { $0.state == .paused } && !all.contains { $0.state == .running }
    }

    // MARK: What it is told

    /// One fact as what it is about, which is news once: a failing workflow, or a commit that can go in.
    private static func keys(_ fact: OverviewFact) -> [String] {
        switch fact.kind {
        case .fails: fact.workflows.map { "\(fact.repoId) fails \($0)" }
        case .ready: fact.pulls.map { "\(fact.repoId) ready \($0.number) \($0.head)" }
        }
    }

    /// What began to fail on a base branch, while the user is here.
    private func broke(_ facts: [OverviewFact]) -> String? {
        let told = Set(kept.told)
        let new = facts.filter { $0.kind == .fails && !told.isSuperset(of: Self.keys($0)) }
        guard !new.isEmpty else { return nil }
        return lines(new).joined(separator: "\n")
            + "\nSay it in a line, and suggest its repair with `kelp tree suggest` unless that waits already."
    }

    /// What changed since the user left, or nil when nothing did.
    func comeBack(since: Date, _ facts: [OverviewFact], now: Date) -> String? {
        let told = Set(kept.told), isNews = facts.contains { !told.isSuperset(of: Self.keys($0)) }
        let store = trees.store
        let chats = (store.look("the chats") { try $0.sessions() } ?? []).map {
            trees.hands.live[$0.id]?.snapshot ?? $0
        }
        let ended = chats.filter {
            $0.isAgent && $0.role != .overview && $0.parent == nil && ($0.statusAt ?? .distantPast) > since
                && [.done, .waiting, .error].contains($0.status)
        }.suffix(12)
        let goals = (store.look("the task trees") { try $0.trees() } ?? []).filter { ($0.changed ?? $0.made) > since }
        guard isNews || !ended.isEmpty || !goals.isEmpty else { return nil }
        let names = Dictionary(
            uniqueKeysWithValues: (store.look("the projects") { try $0.repos() } ?? []).map { ($0.id, $0.name) })
        let went =
            goals.map { goal in
                let tasks = goal.tasks.filter { $0.state != .dropped }
                return "Goal “\(goal.name)”, \(names[goal.repoId] ?? ""): \(goal.state.rawValue), "
                    + "\(tasks.count { $0.state == .merged }) of \(tasks.count) tasks merged"
            }
            + ended.map { chat in
                let what = chat.status == .waiting ? "asks the user" : chat.status == .error ? "failed" : "finished"
                return "“\(chat.displayTitle)” \(what): \(chat.summary.prefix(200))"
            }
        let hours = Int((now.timeIntervalSince(since) / 3600).rounded())
        let left = kept.left.filter { now.timeIntervalSince($0.at) < Self.leftFor }.map { "“\($0.title)”" }
        return
            ([
                "The user is back after \(max(hours, 1)) h. Greet them in one short turn: what they have now, in a line "
                    + "or two, what matters most first. Then, if something is worth doing next, suggest at most three "
                    + "things with `kelp tree suggest`, each with why, and end with a line that leads to them. "
                    + "Start nothing.",
                went.isEmpty ? "" : "Since they left:\n" + went.map { "- " + $0 }.joined(separator: "\n"),
                facts.isEmpty ? "" : "What Kelp sees now:\n" + lines(facts).map { "- " + $0 }.joined(separator: "\n"),
                left.isEmpty ? "" : "They said not now to \(left.joined(separator: ", ")): don't suggest those."
            ]).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private func lines(_ facts: [OverviewFact]) -> [String] {
        facts.map { fact in
            let repo = trees.project(fact.repoId), name = "\(repo?.name ?? "a project") (\(fact.repoId))"
            switch fact.kind {
            case .fails:
                return "\(fact.workflows.joined(separator: ", ")) fails on \(repo?.baseBranch ?? "main") of \(name)"
            case .ready:
                return "Ready to merge in \(name): "
                    + fact.pulls.map { "#\($0.number) \($0.title)" }.joined(separator: ", ")
            }
        }
    }

    // MARK: What Kelp sees

    /// What stands in the projects of the last week's chats, read again after `every`. The pull requests of its goals
    /// are left out, and a joint one with those it took: all of them go in by themselves. One that can't be read
    /// (offline, signed out) says nothing.
    func facts(now: Date = Date()) async -> [OverviewFact] {
        let (read, last) = state.withLock { ($0.read, $0.facts) }
        guard now.timeIntervalSince(read) >= Self.every else { return last }
        state.withLock { $0.read = now }
        let store = trees.store, look = look
        let chats = store.look("the chats") { try $0.sessions() } ?? []
        var used: [String: Date] = [:]
        for chat in chats {
            let at = chat.statusAt ?? chat.createdAt
            guard at > now - 7 * 86400, let id = chat.worktreeId,
                let repo = (store.look("a workspace") { try $0.worktree(id) } ?? nil)?.repoId
            else { continue }
            used[repo] = max(used[repo] ?? .distantPast, at)
        }
        var managed: Set<String> = []
        for tree in store.look("the task trees", { try $0.trees() }) ?? [] {
            for task in tree.tasks {
                if let number = task.number { managed.insert("\(tree.project(of: task)) \(number)") }
            }
        }
        for joint in store.look("the joint merges", { try $0.joints() }) ?? [] {
            for number in [joint.number] + joint.taken.map(\.number) { managed.insert("\(joint.repoId) \(number)") }
        }
        var found: [OverviewFact] = []
        for (id, _) in used.sorted(by: { $0.value > $1.value }).prefix(Self.projects) {
            guard let repo = trees.project(id), repo.host(trees.forges.remotes) == nil else { continue }
            do {
                for var fact in try await trees.forges.offloads.run({ try look(repo) }) {
                    fact.pulls.removeAll { managed.contains("\(id) \($0.number)") }
                    if !fact.pulls.isEmpty || !fact.workflows.isEmpty { found.append(fact) }
                }
            } catch { Log.rpc.notice("looking at \(repo.name): \(error)") }
        }
        let all = found
        state.withLock { $0.facts = all }
        return all
    }

    /// A project on GitHub: the workflows that failed on its base branch when it was last pushed to, and its open pull
    /// requests that can go in.
    static func look(_ repo: Repo, _ forges: Forges) throws -> [OverviewFact] {
        guard forges.forge(repo.path) == .github else { return [] }
        let runs = try CIRuns.runs(cwd: repo.path, branch: repo.baseBranch).filter { $0.event == "push" && $0.finished }
        let fails = CIRuns.latest(runs).filter(\.failed).map(\.workflow)
        let ready = try GitHub.pullRequests(cwd: repo.path, filter: .open).filter(\.isReady).compactMap { pr in
            pr.headRefOid.map { OverviewFact.Pull(number: pr.number, title: pr.title, head: $0) }
        }
        return [
            OverviewFact(repoId: repo.id, kind: .fails, workflows: fails),
            OverviewFact(repoId: repo.id, kind: .ready, pulls: ready)
        ].filter { !$0.workflows.isEmpty || !$0.pulls.isEmpty }
    }
}

extension OverviewSuggest: AsyncHandled {
    func handle(_ follows: PRFollows) async throws -> [OverviewIdea] {
        let news = follows.news, now = Date()
        func line(_ text: String, _ most: Int) throws -> String {
            let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(most)
            guard !line.isEmpty else { throw RPCError.invalidParams("A suggestion needs a title and why.") }
            return String(line)
        }
        guard let repo = try news.trees.store.repo(repoId) else { throw RPCError.noProject(repoId) }
        var idea = OverviewIdea(repoId: repo.id, title: try line(title, 80), why: try line(why, 160))
        if let pulls, !pulls.isEmpty {
            let ready = await news.facts().first { $0.repoId == repo.id && $0.kind == .ready }?.pulls ?? []
            idea.pulls = try Set(pulls).sorted().map { number in
                guard let found = ready.first(where: { $0.number == number }) else {
                    throw RPCError.refused("#\(number) isn't among those that are ready to merge there.")
                }
                return found
            }
        } else {
            guard let words, !words.allSatisfy(\.isWhitespace) else {
                throw RPCError.invalidParams("Say what is wanted (`--words`), or which pull requests go in (`--pull`).")
            }
            idea.words = words
        }
        return try news.change { kept in
            guard
                !kept.left.contains(where: { $0.key == idea.key && now.timeIntervalSince($0.at) < OverviewNews.leftFor }
                )
            else { throw RPCError.refused("The user said not now to that.") }
            kept.ideas.removeAll { $0.key == idea.key }
            guard kept.ideas.count < OverviewNews.most else {
                throw RPCError.refused("\(OverviewNews.most) suggestions wait already: leave it at those.")
            }
            kept.ideas.append(idea)
            return kept.ideas
        }
    }
}

extension OverviewIdea {
    /// What makes two suggestions the same one.
    var key: String {
        "\(repoId) " + (pulls.map { $0.map { "#\($0.number)" }.joined(separator: " ") } ?? title.lowercased())
    }
}

extension OverviewIdeas: Handled {
    func handle(_ follows: PRFollows) throws -> [OverviewIdea] { follows.news.kept.ideas }
}

extension OverviewSettle: Handled {
    var fence: Fence { Fence(notForAgents: TreeNew.theUsers) }
    func handle(_ follows: PRFollows) throws -> Done {
        let news = follows.news
        guard let idea = news.kept.ideas.first(where: { $0.id == id }) else {
            throw RPCError.refused("That suggestion is gone.")
        }
        if yes, let words = idea.words {
            _ = try TreeNew(repoId: idea.repoId, words: "\(idea.title)\n\(words)").handle(follows)
        }
        try news.change { kept in
            kept.ideas.removeAll { $0.id == id }
            if !yes {
                kept.left.removeAll { Date().timeIntervalSince($0.at) >= OverviewNews.leftFor }
                kept.left.append(.init(key: idea.key, title: idea.title, at: Date()))
            }
        }
        return Done()
    }
}

extension OverviewFacts: AsyncHandled {
    func handle(_ follows: PRFollows) async throws -> [OverviewFact] { await follows.news.facts() }
}
