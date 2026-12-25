import AgentData
import Agents
import Core
import Foundation
import GitKit

/// What the last days' work cost, by conversation and branch.
extension UsageTasks: Handled {
    static let agents = AgentAccess.reads
    func handle(_ work: WorkReader) throws -> Result {
        let usage = work.usage, sessions = try usage.store.sessions()
        let known = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rows = usage.agentRows(since: AgentUsage.since(days: Self.counted))
        let places = try WorkPlaces(usage.store, rows)
        let chats = Self.chats(sessions, rows, work), paid = PaidBy(usage)
        let parts = Dictionary(grouping: rows) { row in
            Key(chat: Self.chat(row), agent: row.agent, place: places.place(row.row.cwd, branch: row.row.branch))
        }
        // A task's cost counts from before the listed days, but one with no work in them isn't listed.
        let first = UsageIndex.day(AgentUsage.since(days: Self.days))
        let recent = Set(parts.filter { $0.value.contains { $0.row.day >= first } }.keys.map(\.task))
        return Result(
            parts: parts.filter { recent.contains($0.key.task) }.map { key, rows in
                let session = chats[key.chat].flatMap { known[$0] }
                return Part(
                    chat: key.chat, agent: key.agent, session: session?.id, title: Self.title(rows, agent: key.agent),
                    project: key.place.project, repo: key.place.repo, branch: key.place.branch,
                    model: AgentUsage.groups(rows) { $0.row.model }.first?.name ?? "",
                    // A subagent's turns are inside its chat's.
                    turns: rows.reduce(0) { $0 + ($1.row.file.contains("/subagents/") ? 0 : $1.row.tally.turns ?? 0) },
                    api: paid.api(key.agent, session: session),
                    days: Dictionary(grouping: rows, by: \.row.day).sorted { $0.key < $1.key }.map { day, rows in
                        Day(day: day, cost: rows.reduce(0) { $0 + $1.row.tally.cost })
                    })
            }
            .sorted { ($0.chat, $0.branch ?? "") < ($1.chat, $1.branch ?? "") },
            committed: usage.committed(since: AgentUsage.since(days: Self.days)))
    }

    private struct Key: Hashable {
        var chat: String, agent: String, place: WorkPlaces.Place
        /// What the work belongs to: its branch, or itself.
        var task: [String] { place.branch.map { [place.project, $0] } ?? [chat] }
    }

    /// A row's conversation. A Claude Code subagent's log, kept under its chat's (`<chat>/subagents/…`), is that
    /// chat's. Calls that name no conversation go together by folder.
    private static func chat(_ row: AgentUsage.AgentRow) -> String {
        if let chat = row.row.chat { return chat.id }
        guard !row.row.file.isEmpty else { return row.agent + ":" + row.row.cwd }
        return conversation(row.row.file.components(separatedBy: "/subagents/")[0], agent: row.agent)
    }

    /// The conversation a log keeps, named after it.
    private static func conversation(_ log: String, agent: String) -> String {
        let name = ((log as NSString).lastPathComponent as NSString).deletingPathExtension
        return agent == Session.codexAgent ? String(name.suffix(36)) : name   // rollout-<time>-<thread>
    }

    /// Kelp's chats by the conversation each one is: Claude Code's by its id, the others' by the file it keeps, the
    /// running chats first and then the newest. A file is one chat's only.
    private static func chats(
        _ sessions: [Session], _ rows: [AgentUsage.AgentRow], _ work: WorkReader
    ) -> [String: String] {
        var out = work.usage.kelpChats()
        let since = AgentUsage.since(days: counted), rollouts = Rollouts(rows)
        let rest = sessions.filter {
            $0.agent != Session.claudeAgent && $0.agent != nil && $0.isAgent && ($0.statusAt ?? $0.createdAt) >= since
                && work.usage.conversations.host(of: $0) == nil
        }
        for session in rest.sorted(by: { ($1.running(work), $1.createdAt) < ($0.running(work), $0.createdAt) }) {
            guard let agent = session.agent else { continue }
            let live = work.live[session.id], name: String?
            if agent == Session.codexAgent {
                let open = live.flatMap { Conversations.openRollout(pid: $0.snapshot.pid) }
                name =
                    open.map { conversation($0.path, agent: agent) }
                    ?? rollouts.since(session.createdAt, in: session.cwd).first { out[$0] == nil }
            } else {
                name = work.usage.conversations.conversationFile(of: session, live: live)
                    .map { conversation($0.path, agent: agent) }
            }
            if let name, out[name] == nil { out[name] = session.id }
        }
        return out
    }

    /// Codex's conversations by folder. A Codex that isn't running doesn't say which was its own: it is the first one
    /// begun in its folder after it started that no newer chat has.
    /// Limit: a Codex run there outside Kelp in between is taken for the chat's.
    private struct Rollouts {
        private var names: [String: Set<String>] = [:]   // by folder: "rollout-<time>-<thread>"
        private let stamp = DateFormatter()

        init(_ rows: [AgentUsage.AgentRow]) {
            for (agent, row) in rows where agent == Session.codexAgent {
                names[Paths.real(row.cwd) ?? row.cwd, default: []].insert((row.file as NSString).lastPathComponent)
            }
            stamp.locale = Locale(identifier: "en_US_POSIX")
            stamp.dateFormat = "'rollout-'yyyy-MM-dd'T'HH-mm-ss"
        }

        /// The conversations begun in `folder` since `start`, the oldest first.
        func since(_ start: Date, in folder: String) -> [String] {
            let first = stamp.string(from: start)
            return (names[Paths.real(folder) ?? folder] ?? []).filter { $0 >= first }.sorted()
                .map { conversation($0, agent: Session.codexAgent) }
        }
    }

    private static func title(_ rows: [AgentUsage.AgentRow], agent: String) -> String? {
        if let title = rows.lazy.compactMap({ $0.row.chat?.title }).first { return title }
        let log = rows.first { !$0.row.file.isEmpty && !$0.row.file.contains("/subagents/") }
        return log.flatMap { AgentUsage.title(URL(fileURLWithPath: $0.row.file), agent: agent) }
    }
}

extension Session {
    fileprivate func running(_ work: WorkReader) -> Int { work.live[id] == nil ? 0 : 1 }
}

/// Which project and branch a folder's work belongs to.
private final class WorkPlaces {
    struct Place: Hashable { var project: String, repo: String?, branch: String? }
    private let repos: [String: Repo], worktrees: [Worktree]
    private var found: [String: (repo: Repo?, branch: String?)] = [:]   // rows share a few folders
    /// The branch most of the work in each worktree folder was logged on, by the folder's path.
    private var worked: [String: String] = [:]

    init(_ store: Store, _ rows: [AgentUsage.AgentRow]) throws {
        repos = Dictionary(try store.repos().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        worktrees = try store.worktrees().sorted { $0.path.count > $1.path.count }
        var costs: [String: [String: Double]] = [:]
        for (_, row) in rows {
            guard let folder = linked(row.cwd), let branch = task(row.branch, in: look(row.cwd).repo) else { continue }
            costs[folder, default: [:]][branch, default: 0] += row.tally.cost
        }
        worked = costs.compactMapValues { $0.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
    }

    /// `branch` is what the log says. Where it doesn't, the folder's workspace tells. In a worktree's folder the main
    /// branch or none is what Claude Code still logs from the folder it came from, for some calls after it moved: that
    /// work is the folder's own branch's.
    /// Limit: that is the workspace's branch now, not when the call was made, and the folder's most used one.
    func place(_ cwd: String, branch: String?) -> Place {
        let (repo, own) = look(cwd)
        let name = repo?.name ?? (cwd.isEmpty ? "Other" : (cwd as NSString).lastPathComponent)
        return Place(
            project: name, repo: repo?.id,
            branch: task(branch, in: repo) ?? linked(cwd).flatMap { worked[$0] }
                ?? (branch == nil ? task(own, in: repo) : nil))
    }

    /// The branch when it is a task's: not the project's main one, nor none.
    private func task(_ branch: String?, in repo: Repo?) -> String? {
        ["", "HEAD", "main", "master", repo?.baseBranch].contains(branch) ? nil : branch
    }

    /// The worktree's folder that `cwd` is in, also one that is gone by now: Claude Code's, or a workspace of Kelp's
    /// beside the project's own folder.
    private func linked(_ cwd: String) -> String? {
        if let made = cwd.range(of: "/.claude/worktrees/") {
            let name = cwd[made.upperBound...].prefix { $0 != "/" }
            return name.isEmpty ? nil : String(cwd[..<made.upperBound] + name)
        }
        let worktree = worktrees.first { Paths.inside(cwd, $0.path) }
        return worktree.flatMap { $0.path == repos[$0.repoId]?.path ? nil : $0.path }
    }

    private func look(_ cwd: String) -> (repo: Repo?, branch: String?) {
        if let known = found[cwd] { return known }
        let place = read(cwd)
        found[cwd] = place
        return place
    }

    private func read(_ cwd: String) -> (repo: Repo?, branch: String?) {
        guard !cwd.isEmpty else { return (nil, nil) }
        let worktree = worktrees.first { Paths.inside(cwd, $0.path) }
        let repo =
            worktree.flatMap { repos[$0.repoId] }
            ?? repos.values.filter { Paths.inside(cwd, $0.path) }.max { $0.path.count < $1.path.count }
        return (repo, worktree?.branch)
    }
}

/// How an agent's work is paid for.
private struct PaidBy {
    private let agents: [String: AgentManifest], profiles: [Profile], plans: [String: Bool]

    init(_ usage: AgentUsage) {
        agents = Dictionary(
            AgentManifest.load(dir: Paths.agents(in: usage.root)).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        profiles = Profile.list(stored: usage.settings[SettingKeys.kelpProfiles])
        plans = usage.plansKnown()
    }

    /// Whether the agent pays the API: its settings, its Kelp profile (the default one for work that is no chat of
    /// Kelp's now) or the chat itself name a provider's key, or it has no plan. nil when neither is known. Only names
    /// are looked at, never a key.
    /// Limit: a key that only the login shell exports isn't enough to say so, because Codex on a plan ignores it.
    func api(_ agent: String, session: Session?) -> Bool? {
        if let manifest = agents[agent] {
            let profile = profiles.first { $0.id == session?.kelpProfile ?? Profile.defaultId }
            let set = Set(manifest.env.merging(session?.env ?? [:]) { $1 }.filter { !$0.value.isEmpty }.keys)
                .union(profile?.env ?? [])
            let keys = manifest.providers.compactMap { $0.env.first?.split(separator: "=").first.map(String.init) }
            if keys.contains(where: set.contains) { return true }
        }
        return plans[agent].map { !$0 }
    }
}

extension AgentUsage {
    /// Which agents are known to be on a plan (true) or without one (false): those with a limit read, and those whose
    /// limits were looked for more than once in vain or that name each call's price themselves.
    fileprivate func plansKnown() -> [String: Bool] {
        var known: [String: Bool] = [:]
        for agent in UsageFormat.allCases.filter(\.ownPrice).map(\.rawValue) + AgentDatabases.ownPrice
        where !Self.planProbes.contains(where: { $0.agent == agent }) {
            known[agent] = false
        }
        for (agent, plan) in plans.withLock({ $0 }) {
            if !plan.readings.isEmpty { known[agent] = true } else if plan.fails > 1 { known[agent] = false }
        }
        if !claudeLimits.withLock({ $0 }).isEmpty { known[Session.claudeAgent] = true }
        let codex = codexLive.withLock { ($0.limits != nil, $0.at > .distantPast && !$0.running) }
        if codex.0 || conversations.roots().codex.contains(where: { CodexUsage.latest(root: $0) != nil }) {
            known[Session.codexAgent] = true
        } else if codex.1 {
            known[Session.codexAgent] = false
        }
        return known
    }

    /// When each Kelp chat last had its work committed in its project's main checkout, by session id: a commit is of
    /// the chat whose turn there began last before it.
    /// Limit: of two chats at work there at once, the later one gets both's commits.
    fileprivate func committed(since: Date) -> [String: Date] {
        var out: [String: Date] = [:]
        for repo in store.localRepos(remotes) {
            let marks = store.look("the turns") { try $0.turns(folder: repo.path) } ?? []
            guard let first = marks.first?.at else { continue }
            let commits =
                Log.session.attempt("reading \(repo.name)'s commits") {
                    try Git.commitsMade(repo.path, since: max(first, since), remotes: remotes)
                } ?? []
            for commit in commits.reversed() {
                if let mark = marks.last(where: { $0.at <= commit }) { out[mark.session] = commit }
            }
        }
        return out
    }
}
