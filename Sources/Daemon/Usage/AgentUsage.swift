import AgentData
import Agents
import Core
import CoreDatabases
import CoreUsage
import Foundation
import os

/// What the agents leave on disk and what their plans allow: conversations (`history.list`; `Conversations` knows which
/// file is whose), token usage (`usage.get`, `usage.agents`), context windows and plan limits. Reading them takes long
/// (gigabytes of transcripts), so what was read is kept here.
final class AgentUsage: Sendable {
    let root: URL
    let settings: SettingsStore
    let store: Store
    let usageCache = OSAllocatedUnfairLock<(at: Date, value: UsageGet.Result)?>(initialState: nil)
    /// Claude models with the 1M context window (contextWindow); nil until first asked.
    let longContextModels = OSAllocatedUnfairLock<Set<String>?>(initialState: nil)
    /// Claude Code's usage by day / model / folder, read incrementally (usage.agents, usage.get).
    let usageIndex: UsageIndex
    /// The other agents' logs (Codex, Grok, Kimi Code, pi, oh-my-pi, Qwen Code, Gemini CLI), read the same way (usage.agents).
    let agentIndexes: [UsageFormat: UsageIndex]
    /// Latest Claude plan usage by kind ("weekly", "session"…), as printed by Claude Code.
    let claudeLimits = OSAllocatedUnfairLock<[String: UsageGet.Limit]>(initialState: [:])
    /// The plan readings from the agents' own /usage screens, by agent id (UsageProbe).
    let plans = OSAllocatedUnfairLock<[String: PlanState]>(initialState: [:])
    /// OpenCode's spend and OpenRouter's free requests today (UsageProbe+OpenCode).
    let openCode = OSAllocatedUnfairLock(initialState: OpenCodeState())
    /// Codex's limits as its app server last gave them, and when it was last asked (UsageProbe).
    let codexLive = OSAllocatedUnfairLock<(limits: CodexLimits?, at: Date, running: Bool)>(
        initialState: (nil, .distantPast, false))
    /// Each running subagent's last step (`session.subagentSteps`, asked every 3 s while a card shows it); a subagent's
    /// transcript tail is read again only once the file has grown.
    let subagentTails = StatMemo<SessionSubagentSteps.Last?>()
    /// The conversations read for agents' work maps (`session.work`), each read only by what it grew.
    let work = WorkIndex()
    /// The agents used lately, and when that was read (`usedLately`).
    let usedLatelyRead = OSAllocatedUnfairLock<(at: Date, agents: Set<String>)?>(initialState: nil)
    /// The usage probes running now, so they end when the daemon ends.
    let openProbes: OpenProbes
    /// Which file each session's agent keeps its conversation in, and the Codex thread a transcript becomes.
    let conversations: Conversations
    /// The plan limits' readings over their windows (`usage.limitHistory`).
    let limitHistory: LimitHistory
    /// The transcripts history.list read last, keyed by the folders it read. Its search field asks on every keystroke,
    /// and each read parses the head and tail of every conversation on disk, so a search reuses the list read when the
    /// window opened (or a minute ago).
    let historyRead = OSAllocatedUnfairLock<[[URL]: (at: Date, list: [AgentSessionInfo])]>(initialState: [:])

    /// The words of every chat, for ⌘P (`chat.find`).
    let chatIndex: ChatIndex

    let remotes: Remotes

    init(root: URL, settings: SettingsStore, store: Store, remotes: Remotes) {
        self.root = root
        self.settings = settings
        self.store = store
        self.remotes = remotes
        self.limitHistory = LimitHistory(store: store)
        self.chatIndex = ChatIndex(root: root)
        let probes = OpenProbes()
        self.openProbes = probes
        self.conversations = Conversations(
            history: root.appendingPathComponent("history"), settings: settings, store: store, openProbes: probes,
            remotes: remotes)
        // A parser or price change bumps the number in the name, so everything is read again.
        let others = Dictionary(
            uniqueKeysWithValues: UsageFormat.allCases.filter { $0 != .claude }.map {
                ($0, "usage-index-\($0.rawValue)-3.json")
            })
        self.usageIndex = UsageIndex(cache: root.appendingPathComponent(Self.claudeIndex))
        self.agentIndexes = Dictionary(
            uniqueKeysWithValues: others.map {
                ($0.key, UsageIndex(cache: root.appendingPathComponent($0.value), format: $0.key))
            })
        Self.dropOldIndexes(in: root, keeping: Set(others.values).union([Self.claudeIndex]))
    }

    private static let claudeIndex = "usage-index-4.json"

    /// Removes the indexes an older parser or price left behind (usage-index-3.json once it is 4): nothing reads them
    /// again, and the last of each was megabytes.
    static func dropOldIndexes(in root: URL, keeping: Set<String>) {
        let names = Log.session.attempt("listing \(root.path)") {
            try FileManager.default.contentsOfDirectory(atPath: root.path)
        }
        for name in names ?? []
        where name.hasPrefix("usage-index") && name.hasSuffix(".json") && !keeping.contains(name) {
            Log.session.attempt("removing the old usage index \(name)") {
                try FileManager.default.removeItem(at: root.appendingPathComponent(name))
            }
        }
    }

    func recordLimits(_ readings: [LimitScreens.Reading]) {
        let now = Date().timeIntervalSince1970
        claudeLimits.withLock {
            for var reading in readings {
                reading.observedAt = now
                $0[reading.kind] = reading
            }
        }
    }

    /// Every agent's usage since `since`, by agent id, from the logs each keeps on this Mac (every account profile's
    /// for Claude and Codex). Cursor, Amp and fx keep no token counts there. Droid, Goose, Hermes and Kiro keep counts
    /// only per session, which aren't read.
    typealias AgentRow = (agent: String, row: UsageIndex.Row)
    func agentRows(since: Date) -> [AgentRow] {
        let roots = conversations.roots(), exists = { (url: URL) in FileManager.default.fileExists(atPath: url.path) }
        var out: [AgentRow] = usageIndex.rows(roots: roots.claude.filter(exists), since: since).map {
            (Session.claudeAgent, $0)
        }
        for (format, index) in agentIndexes {
            let folders = format == .codex ? roots.codex : [format.defaultRoot].compactMap { $0 }
            out += index.rows(roots: folders.filter(exists), since: since).map { (format.rawValue, $0) }
        }
        return out + databaseRows(since: since)
    }

    /// The usage of the agents that keep their calls in SQLite (`AgentDatabases`). Each database is copied with its WAL
    /// to be read. A copy on the same disk is a clone, so it takes no time or room however big the database.
    private func databaseRows(since: Date) -> [AgentRow] {
        let fm = FileManager.default,
            dir = fm.temporaryDirectory.appendingPathComponent("kelp-usage-\(UUID().uuidString)")
        defer {
            if fm.fileExists(atPath: dir.path) {
                Log.session.attempt("removing the agents' copied usage") { try fm.removeItem(at: dir) }
            }
        }
        return AgentDatabases.agents.flatMap { agent -> [AgentRow] in
            let copies = AgentDatabases.files(agent, changedSince: since).enumerated().compactMap {
                offset, db -> URL? in
                let copy = dir.appendingPathComponent("\(agent)-\(offset).db")
                return Log.session.attempt("copying \(agent)'s usage") {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    for part in ["", "-wal"] where part.isEmpty || fm.fileExists(atPath: db.path + part) {
                        try fm.copyItem(atPath: db.path + part, toPath: copy.path + part)
                    }
                    return copy
                }
            }
            return AgentDatabases.rows(agent, copies: copies, since: since).map { (agent, $0) }
        }
    }

    /// Claude Code's context window for `model`. Transcripts don't name it, so it is 1M for the models that have it
    /// natively (Claude Code's catalog says `native_1m`). Otherwise it is 1M once the model was seen past 200k tokens
    /// here (an older model with the [1m] opt-in), first in the newest transcripts and then in any reading. Otherwise
    /// it is 200k.
    /// Limit: an older model with the opt-in that never went past 200k on this Mac reads as 200k until it does.
    func contextWindow(model: String, peak: Int) -> Int {
        if Self.nativeMillion(model) { return 1_000_000 }
        var long = longContextModels.withLock { $0 } ?? Self.longContextModels(in: conversations.roots().claude)
        if peak > 200_000 { long.insert(model) }
        longContextModels.withLock { [long] in $0 = long }
        return long.contains(model) ? 1_000_000 : 200_000
    }

    /// Opus 4.7 and later, every Claude 5 model and later (Haiku 5.5, Sonnet 5, Fable…): "claude-opus-4-7", "claude-sonnet-5".
    static func nativeMillion(_ model: String) -> Bool {
        let parts = model.lowercased().split(separator: "-")
        // "claude-3-7-sonnet": the old order puts the version before the family, and no 3.x model has 1M.
        guard parts.count >= 3, parts[0] == "claude", Int(parts[1]) == nil, let major = Int(parts[2]) else {
            return false
        }
        let minor = parts.count > 3 ? Int(parts[3]) ?? 0 : 0   // "claude-sonnet-4-20250514": a date, not a minor version
        return major >= 5 || (parts[1] == "opus" && major == 4 && (7..<100).contains(minor))
    }

    /// Models past 200k tokens at the end of the 20 newest transcripts.
    static func longContextModels(in roots: [URL]) -> Set<String> {
        let all: [URL] = roots.flatMap { root -> [URL] in
            (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
        }
        let files = all.filter { $0.pathExtension == "jsonl" }.map {
            ($0, FileManager.default.modified($0.path) ?? .distantPast)
        }
        let newest = files.sorted { $0.1 > $1.1 }.prefix(20).map(\.0)
        return Set(newest.compactMap { ClaudeContext.usage(transcript: $0) }.filter { $0.peak > 200_000 }.map(\.model))
    }

    static func block(_ block: ClaudeUsage.Block) -> UsageGet.Block {
        UsageGet.Block(
            start: block.start.timeIntervalSince1970, end: block.end.timeIntervalSince1970, input: block.tokens.input,
            output: block.tokens.output,
            cacheWrite: block.tokens.cacheWrite, cacheRead: block.tokens.cacheRead, cost: block.estimatedCostUSD,
            models: block.models)
    }

    static func codex(_ limits: CodexLimits) -> UsageGet.Codex {
        UsageGet.Codex(
            observedAt: limits.observedAt.timeIntervalSince1970, primaryUsedPercent: limits.primaryUsedPercent,
            primaryResetsAt: limits.primaryResetsAt?.timeIntervalSince1970,
            secondaryUsedPercent: limits.secondaryUsedPercent,
            secondaryResetsAt: limits.secondaryResetsAt?.timeIntervalSince1970,
            primaryWindowMinutes: limits.primaryWindowMinutes, secondaryWindowMinutes: limits.secondaryWindowMinutes)
    }

    /// Returns `usage` with the plans' readings, Codex's limits and OpenCode's spend added, and Claude's own
    /// percentages from the last 12 hours only (they reset, so older readings mislead).
    func withLimits(_ usage: UsageGet.Result) -> UsageGet.Result {
        var result = usage
        refreshPlansIfStale()
        refreshCodexIfStale()
        let plans = self.plans.withLock { $0 }
        result.plans = plans.filter { !$0.value.readings.isEmpty }.mapValues(\.readings)
        // When each plan was last read: an old reading is shown as old, not as today's.
        result.plansReadAt = plans.compactMapValues { s in s.readAt.map(\.timeIntervalSince1970) }
        let now = Date().timeIntervalSince1970
        result.claudeLimits = claudeLimits.withLock { $0 }.values.filter { now - ($0.observedAt ?? 0) < 12 * 3600 }
            .sorted { $0.kind < $1.kind }
        withOpenCode(&result)
        limitHistory.record(result.fresh())
        return result
    }
}
