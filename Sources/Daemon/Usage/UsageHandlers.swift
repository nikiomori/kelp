import AgentData
import Agents
import Core
import CoreDatabases
import CoreUsage
import Foundation
import os

/// Usage per account: Claude's 5-hour block, today and the week, and Codex's limits.
extension UsageGet: Handled {
    static let agents = AgentAccess.reads
    func handle(_ usage: AgentUsage) throws -> Result {
        // Limit: one cached answer for 60 s (a scan reads GBs of transcripts); per-file incremental parsing if it gets slow
        let cached = usage.usageCache.withLock { $0 }
        if let cached, cachedTokens == true || Date().timeIntervalSince(cached.at) < 60, force != true {
            return usage.withLimits(cached.value)
        }
        let roots = usage.conversations.roots()
        var claude: [Claude] = [], codex: [Codex] = []
        let names = ["Default"] + usage.settings[SettingKeys.accounts].compactMap { $0["name"]?.string }
        for (index, root) in roots.claude.enumerated() where FileManager.default.fileExists(atPath: root.path) {
            // Today, the week and the 5-hour block from the index (read incrementally).
            let cal = Calendar.current, today = cal.startOfDay(for: Date()), now = Date()
            let weekStart = cal.date(byAdding: .day, value: -6, to: today) ?? today
            let rows = usage.usageIndex.rows(roots: [root], since: weekStart)
            claude.append(
                Claude(
                    account: index == 0 ? "Default" : names[min(index, names.count - 1)],
                    today: AgentUsage.block(UsageIndex.block(rows, from: today, to: now)),
                    week: AgentUsage.block(UsageIndex.block(rows, from: weekStart, to: now)),
                    block: usage.usageIndex.currentBlock(roots: [root], now: now, fresh: true).map(AgentUsage.block)))
        }
        let live = usage.codexLive.withLock { $0.limits }
        for (index, root) in roots.codex.enumerated()
        where index == 0 || FileManager.default.fileExists(atPath: root.path) {
            // The default account (the first) is also asked through its app server (UsageProbe), and the newer reading
            // wins.
            let latest = [CodexUsage.latest(root: root), index == 0 ? live : nil].compactMap { $0 }.max {
                $0.observedAt < $1.observedAt
            }
            if let latest { codex.append(AgentUsage.codex(latest)) }
        }
        let result = Result(claude: claude, codex: codex)
        usage.usageCache.withLock { $0 = (Date(), result) }
        return usage.withLimits(result)
    }
}

/// What every agent used: by day and agent, and by agent, by model and by project.
extension UsageAgents: Handled {
    static let agents = AgentAccess.reads
    func handle(_ usage: AgentUsage) throws -> Result {
        let since = AgentUsage.since(days: self.days), span = max(1, min(371, self.days ?? 30))
        let project = usage.projects()
        // Reads the span before it too, for "on the 30 days before" (but not past the year the logs are read for).
        let compared = 2 * span <= 371
        var all = usage.agentRows(since: compared ? AgentUsage.since(days: 2 * span) : since)
        if let only = self.project { all = all.filter { project($0.row.cwd) == only } }
        if let only = model { all = all.filter { $0.row.model == only } }
        if let only = agent { all = all.filter { $0.agent == only } }
        let first = UsageIndex.day(since)
        let rows = all.filter { $0.row.day >= first }
        func group(_ key: (AgentUsage.AgentRow) -> String) -> [UsageAgents.Group] { AgentUsage.groups(rows, by: key) }
        let days = Dictionary(grouping: rows) { [$0.row.day, $0.agent] }.map { key, rs in
            Day(
                day: key[0], agent: key[1], cost: rs.reduce(0) { $0 + $1.row.tally.cost },
                tokens: rs.reduce(0) { $0 + $1.row.tally.tokens.total })
        }
        .sorted { ($0.day, $0.agent) < ($1.day, $1.agent) }
        let agents = Dictionary(grouping: rows, by: \.agent).map { id, rs in
            // a group is never empty
            let tokens = rs.dropFirst().reduce(rs[0].row.tally.tokens) { $0 + $1.row.tally.tokens }
            let costs = rs.compactMap { AgentUsage.costs($0.row.model, $0.row.tally.tokens, $0.row.tally.cost) }
            return Agent(
                id: id, cost: rs.reduce(0) { $0 + $1.row.tally.cost }, tokens: tokens.total, input: tokens.input,
                output: tokens.output,
                cacheWrite: tokens.cacheWrite, cacheRead: tokens.cacheRead,
                models: AgentUsage.groups(rs) { $0.row.model }, projects: AgentUsage.groups(rs) { project($0.row.cwd) },
                costs: costs.first.map { costs.dropFirst().reduce($0) { $0.plus($1) } })
        }
        .sorted { ($0.cost, $0.tokens) > ($1.cost, $1.tokens) }
        let chats = usage.chats(span: rows, all: all, weeks: weeks ?? [:], project: project)
        let listed = Set(chats.chats.map(\.id))
        return Result(
            days: days, agents: agents, models: group { $0.row.model }, projects: group { project($0.row.cwd) },
            since: since.timeIntervalSince1970,
            counted: UsageFormat.allCases.map(\.rawValue) + AgentDatabases.agents,
            ownPrice: UsageFormat.allCases.filter(\.ownPrice).map(\.rawValue) + AgentDatabases.ownPrice,
            previous: compared ? AgentUsage.groups(all.filter { $0.row.day < first }) { $0.agent } : nil,
            chats: chats.chats, weekCosts: weeks == nil ? nil : chats.weekCosts,
            parts: Parts(
                models: AgentUsage.parts(rows) { $0.row.model },
                projects: AgentUsage.parts(rows) { project($0.row.cwd) },
                chats: AgentUsage.parts(rows.filter { listed.contains(AgentUsage.chatId($0.row.file)) }) {
                    AgentUsage.chatId($0.row.file)
                }))
    }
}

extension AgentUsage {
    /// Midnight on the first of the last `days` days (1–371, the Usage tab's year of weeks; 30 if not given).
    static func since(days: Int?) -> Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: 1 - max(1, min(371, days ?? 30)), to: cal.startOfDay(for: Date()))
            ?? Date()
    }

    /// Returns a lookup from a folder to the Kelp project it is in, or else to the folder's name. The projects are read
    /// once, because a reply names the project of thousands of rows.
    func projects() -> (String) -> String {
        let repos = store.look("the projects") { try $0.repos() } ?? []
        var named: [String: String] = [:]   // each folder is looked up once, because rows share a few folders
        return { cwd in
            if let name = named[cwd] { return name }
            let name =
                repos.first { !cwd.isEmpty && Paths.inside(cwd, $0.path) }?.name
                ?? (cwd.isEmpty ? "Other" : (cwd as NSString).lastPathComponent)
            named[cwd] = name
            return name
        }
    }

    /// Splits a row's cost by kind of token, in the shares its list price gives them, so they add up to its cost (the
    /// hour writes and long prompts included). Returns nil for a model without a list price.
    static func costs(_ model: String, _ tokenCounts: TokenCounts, _ cost: Double) -> UsageAgents.Costs? {
        guard let price = Pricing.of(model) else { return nil }
        let parts = [
            Double(tokenCounts.input) * price.input, Double(tokenCounts.output) * price.output,
            Double(tokenCounts.cacheWrite) * price.cacheWrite,
            Double(tokenCounts.cacheRead) * price.cacheRead
        ]
        let sum = parts.reduce(0, +)
        guard sum > 0 else { return nil }
        let share = cost / sum
        return UsageAgents.Costs(
            input: parts[0] * share, output: parts[1] * share, cacheWrite: parts[2] * share, cacheRead: parts[3] * share
        )
    }

    /// Sums `rows` by day and a key, in order of day and then key.
    static func parts(_ rows: [AgentRow], by key: (AgentRow) -> String) -> [UsageAgents.Part] {
        Dictionary(grouping: rows) { [$0.row.day, key($0)] }.map { pair, rs in
            UsageAgents.Part(
                day: pair[0], name: pair[1], cost: rs.reduce(0) { $0 + $1.row.tally.cost },
                tokens: rs.reduce(0) { $0 + $1.row.tally.tokens.total })
        }
        .sorted { ($0.day, $0.name) < ($1.day, $1.name) }
    }

    /// Sums `rows` by a key, most expensive first (then most tokens: a model with no list price costs 0).
    static func groups(_ rows: [AgentRow], by key: (AgentRow) -> String) -> [UsageAgents.Group] {
        Dictionary(grouping: rows, by: key).map { name, rs in
            UsageAgents.Group(
                name: name, cost: rs.reduce(0) { $0 + $1.row.tally.cost },
                tokens: rs.reduce(0) { $0 + $1.row.tally.tokens.total })
        }
        .sorted { ($0.cost, $0.tokens) > ($1.cost, $1.tokens) }
    }
}

extension HistoryList: Handled {
    static let agents = AgentAccess.reads
    func handle(_ usage: AgentUsage) throws -> [AgentSessionInfo] {
        let roots = usage.conversations.roots(), key = roots.claude + roots.codex
        var all: [AgentSessionInfo]
        if query?.isEmpty == false, let read = usage.historyRead.withLock({ $0[key] }),
            Date().timeIntervalSince(read.at) < 60
        {
            all = read.list
        } else {
            all =
                roots.claude.flatMap { ClaudeHistory.sessions(root: $0) }
                + roots.codex.flatMap { CodexHistory.sessions(root: $0) }
            all.sort { $0.updated > $1.updated }
            usage.historyRead.withLock { [all] in $0[key] = (Date(), all) }
        }
        if let query, !query.isEmpty {
            all =
                fullText == true
                ? History.fullTextSearch(query: query, in: all, limit: 100) : History.search(all, query: query)
        }
        if let cwd = cwd { all = all.filter { $0.cwd == cwd } }
        return Array(all.prefix(max(0, limit ?? 400)))
    }
}

extension Methods {
    static let usageMethods: [any Answered.Type] = [
        UsageGet.self, UsageAgents.self, UsageProject.self, UsageTasks.self, UsageLimitHistory.self, HistoryList.self,
        ChatFind.self, ChatOpen.self
    ]
}
