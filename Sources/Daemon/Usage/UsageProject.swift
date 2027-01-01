import AgentData
import Core
import CoreUsage
import Foundation
import GitKit

/// A project's statistics for its start page: the agents' logs and the project's commits, by day.
extension UsageProject: Handled {
    static let agents = AgentAccess.reads
    func handle(_ usage: AgentUsage) throws -> Result {
        let place = try usage.store.gitPlace(named: worktreeId)
        guard let repo = try usage.store.repo(place.repoId) else { throw RPCError.noWorkspace(worktreeId) }
        let since = Self.start(of: Date()), project = usage.projects()
        let rows = usage.agentRows(since: since).filter { project($0.row.cwd) == repo.name }
        // A folder of repositories (`RepoKey`) counts the commits of each.
        let nested = Git.nestedRepos(repo.path)
        let commits = try (nested.isEmpty ? [repo.path] : nested.map { repo.path + "/" + $0 })
            .map { try Git.commitsByDay($0, since: since, remotes: usage.remotes) }
            .reduce(into: [:]) { $0.merge($1, uniquingKeysWith: +) }
        let byDay = Dictionary(grouping: rows, by: \.row.day)
        let month = UsageIndex.day(AgentUsage.since(days: 30)), recent = rows.filter { $0.row.day >= month }
        return Result(
            since: UsageIndex.day(since),
            days: Set(byDay.keys).union(commits.keys).sorted().map { day in
                let used = byDay[day] ?? []
                return Day(
                    day: day, commits: commits[day] ?? 0, chats: Self.chats(used),
                    cost: used.reduce(0) { $0 + $1.row.tally.cost })
            },
            commits: commits.filter { $0.key >= month }.values.reduce(0, +), chats: Self.chats(recent),
            agents: AgentUsage.groups(recent) { $0.agent })
    }

    /// The Monday 52 weeks before `now`'s week, so the weeks to today are 53.
    static func start(of now: Date) -> Date {
        var cal = Calendar.current
        cal.firstWeekday = 2
        let monday = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)
        return cal.date(byAdding: .day, value: -52 * 7, to: monday) ?? monday
    }

    /// How many conversations `rows` are from, one log being one. A Claude Code subagent's log, kept under its
    /// chat's (`<chat>/subagents/…`), is that chat's.
    /// Limit: the agents that keep their calls in a database (`AgentDatabases`) name no conversation, so none is
    /// counted for them.
    private static func chats(_ rows: [AgentUsage.AgentRow]) -> Int {
        let logs = Set(rows.map(\.row.file)).subtracting([""])
        return Set(
            logs.map { ($0.components(separatedBy: "/subagents/")[0] as NSString).deletingPathExtension }
        ).count
    }
}
