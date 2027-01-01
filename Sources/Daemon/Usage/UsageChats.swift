import AgentData
import Core
import CoreUsage
import Foundation

// The Usage tab's chats: what each conversation used over the span, and since its agent's plan week began.
extension AgentUsage {
    /// How many chats an answer lists, the most expensive first.
    static let chatsListed = 100

    /// Sums `span` (the span's rows) by the log each was read from, one log being one conversation. `all` reaches back
    /// further, for the weeks: a week that began before the span still counts from its start. `weeks` gives when each
    /// agent's week began; an agent without one has no week cost.
    /// Limit: a Kelp chat is found by the conversation id it was started or resumed with; one that went on in a new
    /// log (after /clear) shows that log under its own title.
    func chats(
        span: [AgentRow], all: [AgentRow], weeks: [String: Double], project: (String) -> String
    ) -> (chats: [UsageAgents.Chat], weekCosts: [UsageAgents.Group]) {
        let starts = weeks.mapValues { UsageIndex.day(Date(timeIntervalSince1970: $0)) }
        func inWeek(_ row: AgentRow) -> Bool { starts[row.agent].map { row.row.day >= $0 } ?? false }
        let weekRows = all.filter(inWeek)
        let weekCost = Dictionary(grouping: weekRows.filter { !$0.row.file.isEmpty }) { $0.row.file }.mapValues {
            $0.reduce(0) { $0 + $1.row.tally.cost }
        }
        let sessions = kelpChats()
        let byFile = Dictionary(grouping: span.filter { !$0.row.file.isEmpty }) { $0.row.file }.map {
            file, rows in
            (
                file: file, rows: rows, cost: rows.reduce(0) { $0 + $1.row.tally.cost },
                tokens: rows.reduce(0) { $0 + $1.row.tally.tokens.total }
            )
        }
        // Only the listed logs are opened for their titles: an agent's history is thousands of them.
        let chats = byFile.sorted { ($0.cost, $0.tokens) > ($1.cost, $1.tokens) }.prefix(Self.chatsListed).map {
            chat -> UsageAgents.Chat in
            let url = URL(fileURLWithPath: chat.file), id = Self.chatId(chat.file)
            let agent = chat.rows[0].agent   // a group is never empty
            return UsageAgents.Chat(
                id: id, agent: agent, title: Self.title(url, agent: agent), project: project(chat.rows[0].row.cwd),
                session: sessions[id], cost: chat.cost, tokens: chat.tokens,
                weekCost: starts[agent] == nil ? nil : weekCost[chat.file] ?? 0)
        }
        return (chats, AgentUsage.groups(weekRows) { $0.agent })
    }

    /// A chat's id: the name of the log it was read from, without its extension. Grok and Kimi call every log the same,
    /// in a folder of the chat's own.
    static func chatId(_ file: String) -> String {
        var log = URL(fileURLWithPath: file)
        let up = ["updates.jsonl": 1, "wire.jsonl": 3][log.lastPathComponent] ?? 0   // session_<id>/agents/<agent>/
        for _ in 0..<up { log.deleteLastPathComponent() }
        return log.deletingPathExtension().lastPathComponent
    }

    /// The title an agent keeps for the conversation in `url`: Claude Code's and Codex's, nil for the others'.
    static func title(_ url: URL, agent: String) -> String? {
        let info =
            agent == Session.claudeAgent
            ? ClaudeHistory.info(url) : agent == Session.codexAgent ? CodexHistory.info(url) : nil
        return info.map(\.title).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The agents that name a conversation's log by the id Kelp starts it with.
    static let told: Set = [Session.claudeAgent, "grok"]

    /// Kelp's chats with those by the conversation id they were started or resumed with.
    func kelpChats() -> [String: String] {
        let all = store.look("the chats") { try $0.sessions() } ?? []
        var out: [String: String] = [:]
        for session in all where Self.told.contains(session.agent ?? "") {
            let argv = session.argv
            guard let flag = argv.lastIndex(where: { $0 == "--session-id" || $0 == "--resume" }), flag + 1 < argv.count
            else { continue }
            out[argv[flag + 1]] = session.id
        }
        return out
    }
}
